#include "ph_decoder.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MINIMP3_IMPLEMENTATION
#define MINIMP3_ONLY_MP3
#include "../third_party/minimp3.h"
#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_STDIO
#define DR_FLAC_NO_OGG
#include "../third_party/dr_flac.h"

#define IN_SIZE   65536
#define IN_LOW    16384         /* minimp3 wants this much to find sync */
#define GIVE_UP   (256 * 1024)  /* no MP3 frame by here: not an MP3 */
#define FLAC_STEP 1024

struct ph_decoder {
    ph_read_fn read;
    void *ctx;
    int ended, failed, rate;
    unsigned char in[IN_SIZE];
    size_t pos, avail;          /* unread input is in[pos..avail) */
    drflac *flac;               /* NULL for MP3 */
    mp3dec_t mp3;
    size_t junk;                /* bytes skipped before the first frame */
    int16_t pcm[MINIMP3_MAX_SAMPLES_PER_FRAME];     /* stereo */
    long pcmPos, pcmLen;        /* frames */
    int16_t wide[FLAC_STEP * 8];
};

/* Tops the input buffer up to at least want bytes, unless the source ends. */
static void refill(ph_decoder *d, size_t want)
{
    if (d->avail - d->pos >= want || d->ended) return;
    memmove(d->in, d->in + d->pos, d->avail - d->pos);
    d->avail -= d->pos;
    d->pos = 0;
    while (d->avail < want && !d->ended) {
        long n = d->read(d->ctx, d->in + d->avail, IN_SIZE - d->avail);
        if (n <= 0) { d->ended = 1; d->failed = n < 0; }
        else d->avail += (size_t)n;
    }
}

static size_t take(ph_decoder *d, void *out, size_t n)     /* out NULL: skip */
{
    size_t done = 0;
    while (done < n) {
        size_t k;
        refill(d, 1);
        k = d->avail - d->pos;
        if (k == 0) break;
        if (k > n - done) k = n - done;
        if (out) memcpy((char *)out + done, d->in + d->pos, k);
        d->pos += k;
        done += k;
    }
    return done;
}

static size_t flac_read(void *u, void *out, size_t n) { return take(u, out, n); }

static drflac_bool32 flac_seek(void *u, int offset, drflac_seek_origin origin)
{
    /* Only forward skips, which is all that skipping metadata needs. */
    if (origin != DRFLAC_SEEK_CUR || offset < 0) return DRFLAC_FALSE;
    return take(u, NULL, (size_t)offset) == (size_t)offset;
}

static drflac_bool32 flac_tell(void *u, drflac_int64 *at) { (void)u; (void)at; return DRFLAC_FALSE; }

/* Decodes the next MP3 frame into pcm. 0 at the end. */
static int mp3_frame(ph_decoder *d)
{
    for (;;) {
        mp3dec_frame_info_t info;
        int n, i;
        refill(d, IN_LOW);
        if (d->avail == d->pos) return 0;
        n = mp3dec_decode_frame(&d->mp3, d->in + d->pos, (int)(d->avail - d->pos), d->pcm, &info);
        if (info.frame_bytes == 0) {
            if (d->ended) return 0;
            info.frame_bytes = (int)(d->avail - d->pos) / 2;    /* no sync in sight */
        }
        d->pos += (size_t)info.frame_bytes;
        if (n == 0 || (d->rate && info.hz != d->rate)) {
            if (!d->rate && (d->junk += (size_t)info.frame_bytes) > GIVE_UP) return 0;
            continue;
        }
        d->rate = info.hz;
        if (info.channels == 1)
            for (i = n - 1; i >= 0; i--) d->pcm[2*i] = d->pcm[2*i + 1] = d->pcm[i];
        d->pcmPos = 0;
        d->pcmLen = n;
        return 1;
    }
}

ph_decoder *ph_decoder_open(ph_read_fn read, void *ctx, char err[PH_ERR_MAX])
{
    ph_decoder *d = calloc(1, sizeof(*d));
    if (d == NULL) { snprintf(err, PH_ERR_MAX, "out of memory"); return NULL; }
    d->read = read;
    d->ctx = ctx;
    for (;;) {                  /* ID3v2 tags, which may hold large cover art */
        const unsigned char *p;
        refill(d, 10);
        p = d->in + d->pos;
        if (d->avail - d->pos < 10 || memcmp(p, "ID3", 3) != 0) break;
        take(d, NULL, 10 + ((size_t)(p[6] & 127) << 21 | (size_t)(p[7] & 127) << 14
                          | (size_t)(p[8] & 127) << 7 | (size_t)(p[9] & 127)) + (p[5] & 16 ? 10 : 0));
    }
    if (d->avail - d->pos >= 4 && memcmp(d->in + d->pos, "fLaC", 4) == 0) {
        d->flac = drflac_open(flac_read, flac_seek, flac_tell, d, NULL);
        if (d->flac && d->flac->channels <= 8) d->rate = (int)d->flac->sampleRate;
    } else {
        mp3dec_init(&d->mp3);
        mp3_frame(d);
    }
    if (d->rate <= 0) {
        if (!d->failed) snprintf(err, PH_ERR_MAX, "not a playable MP3 or FLAC file");
        ph_decoder_close(d);
        return NULL;
    }
    return d;
}

int ph_decoder_rate(const ph_decoder *d) { return d->rate; }

long ph_decoder_read(ph_decoder *d, int16_t *out, long frames)
{
    long done = 0;
    while (done < frames) {
        long n = frames - done, i;
        if (d->flac) {
            int ch = d->flac->channels;
            if (n > FLAC_STEP) n = FLAC_STEP;
            n = (long)drflac_read_pcm_frames_s16(d->flac, (drflac_uint64)n, d->wide);
            if (n <= 0) break;
            for (i = 0; i < n; i++) {   /* beyond stereo, keep front left and right */
                out[2 * (done + i)] = d->wide[i * ch];
                out[2 * (done + i) + 1] = d->wide[i * ch + (ch > 1)];
            }
        } else {
            if (d->pcmPos == d->pcmLen && !mp3_frame(d)) break;
            if (n > d->pcmLen - d->pcmPos) n = d->pcmLen - d->pcmPos;
            memcpy(out + 2 * done, d->pcm + 2 * d->pcmPos, (size_t)n * 4);
            d->pcmPos += n;
        }
        done += n;
    }
    return done == 0 && d->failed ? -1 : done;
}

void ph_decoder_close(ph_decoder *d)
{
    if (d == NULL) return;
    if (d->flac) drflac_close(d->flac);
    free(d);
}
