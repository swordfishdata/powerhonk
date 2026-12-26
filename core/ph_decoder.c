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
#define DECODER_DELAY 529       /* every MP3 decoder's own delay, in samples */
#define FIFO 6144               /* above the largest hold plus a frame */

struct ph_decoder {
    ph_read_fn read;
    ph_seek_fn seek;            /* NULL unless opened at a time */
    void *ctx;
    long long filePos;          /* source offset of in[avail] */
    long long origin;           /* where the FLAC stream starts */
    int ended, failed, rate;
    unsigned char in[IN_SIZE];
    size_t pos, avail;          /* unread input is in[pos..avail) */
    drflac *flac;               /* NULL for MP3 */
    mp3dec_t mp3;
    size_t junk;                /* bytes skipped before the first frame */
    int16_t pcm[MINIMP3_MAX_SAMPLES_PER_FRAME];     /* stereo */
    int16_t fifo[2 * FIFO];     /* decoded MP3 not yet handed out */
    long fifoLen;               /* frames */
    long skip;                  /* still to drop at the start */
    long hold;                  /* kept back, and dropped at the end */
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
        else { d->avail += (size_t)n; d->filePos += n; }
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

static int go_to(ph_decoder *d, long long offset)
{
    long long start = d->filePos - (long long)d->avail;     /* offset of in[0] */
    if (offset >= start && offset <= d->filePos) { d->pos = (size_t)(offset - start); return 0; }
    if (d->seek(d->ctx, offset)) { d->ended = d->failed = 1; d->pos = d->avail; return -1; }
    d->filePos = offset;
    d->pos = d->avail = 0;
    d->ended = d->failed = 0;
    return 0;
}

static size_t flac_read(void *u, void *out, size_t n) { return take(u, out, n); }

static drflac_bool32 flac_seek(void *u, int offset, drflac_seek_origin origin)
{
    ph_decoder *d = u;
    if (d->seek && origin == DRFLAC_SEEK_SET && offset >= 0) return go_to(d, d->origin + offset) == 0;
    if (d->seek && origin == DRFLAC_SEEK_CUR)
        return go_to(d, d->filePos - (long long)(d->avail - d->pos) + offset) == 0;
    /* Otherwise only forward skips, which is all that skipping metadata needs. */
    if (origin != DRFLAC_SEEK_CUR || offset < 0) return DRFLAC_FALSE;
    return take(u, NULL, (size_t)offset) == (size_t)offset;
}

static drflac_bool32 flac_tell(void *u, drflac_int64 *at) { (void)u; (void)at; return DRFLAC_FALSE; }

/* Decodes the next MP3 frame into the fifo. 0 at the end. */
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
        i = d->skip < n ? (int)d->skip : n;
        d->skip -= i;
        memcpy(d->fifo + 2 * d->fifoLen, d->pcm + 2 * i, (size_t)(n - i) * 4);
        d->fifoLen += n - i;
        return 1;
    }
}

static unsigned long be32(const unsigned char *p)
{
    return (unsigned long)p[0] << 24 | (unsigned long)p[1] << 16 | (unsigned long)p[2] << 8 | p[3];
}

/* The Xing/Info frame some encoders put first: an index for variable bit rates
   and, from LAME and libav, how much silence was added at either end. */
typedef struct { int found, delay, padding; long long bytes; const unsigned char *toc; } mp3_tag;

/* Input is positioned at the first MP3 frame. */
static mp3_tag read_tag(ph_decoder *d)
{
    mp3_tag t = {0, -1, -1, 0, NULL};
    const unsigned char *p, *end, *stop;

    refill(d, IN_LOW);
    p = d->in + d->pos;
    end = d->in + d->avail;
    stop = end - p > 512 ? p + 512 : end;
    for (; stop - p >= 8; p++) {
        unsigned long flags;
        if (memcmp(p, "Xing", 4) != 0 && memcmp(p, "Info", 4) != 0) continue;
        if (end - p < 160) break;
        t.found = 1;
        flags = be32(p + 4);
        p += 8;
        if (flags & 1) p += 4;
        if (flags & 2) { t.bytes = (long long)be32(p); p += 4; }
        if (flags & 4) { t.toc = p; p += 100; }
        if (flags & 8) p += 4;
        if (!memcmp(p, "LAME", 4) || !memcmp(p, "Lavc", 4) || !memcmp(p, "Lavf", 4)) {
            t.delay = p[21] << 4 | p[22] >> 4;
            t.padding = (p[22] & 15) << 8 | p[23];
        }
        break;
    }
    return t;
}

/* Byte offset for a time. */
static long long mp3_offset(ph_decoder *d, const mp3_tag *t, long long length, double start, double duration)
{
    long long first = d->filePos - (long long)(d->avail - d->pos), bytes = length - first;
    double at = duration > 0 ? start / duration : 0;

    if (t->toc) {
        double pc = 100 * at, a, b;
        int i = pc > 99 ? 99 : (int)pc;
        if (t->bytes > 0 && t->bytes < bytes) bytes = t->bytes;
        a = t->toc[i];
        b = i < 99 ? t->toc[i + 1] : 256;
        at = (a + (b - a) * (pc - i)) / 256;
    }
    return first + (long long)(at * bytes);
}

ph_decoder *ph_decoder_open(ph_read_fn read, void *ctx, char err[PH_ERR_MAX])
{
    return ph_decoder_open_at(read, NULL, ctx, 0, 0, 0, err);
}

ph_decoder *ph_decoder_open_at(ph_read_fn read, ph_seek_fn seek, void *ctx, long long length,
                               double start, double duration, char err[PH_ERR_MAX])
{
    ph_decoder *d = calloc(1, sizeof(*d));
    if (d == NULL) { snprintf(err, PH_ERR_MAX, "out of memory"); return NULL; }
    d->read = read;
    d->ctx = ctx;
    if (start > 0) d->seek = seek;
    if (duration > 0 && start > duration) start = duration;
    for (;;) {                  /* ID3v2 tags, which may hold large cover art */
        const unsigned char *p;
        refill(d, 10);
        p = d->in + d->pos;
        if (d->avail - d->pos < 10 || memcmp(p, "ID3", 3) != 0) break;
        take(d, NULL, 10 + ((size_t)(p[6] & 127) << 21 | (size_t)(p[7] & 127) << 14
                          | (size_t)(p[8] & 127) << 7 | (size_t)(p[9] & 127)) + (p[5] & 16 ? 10 : 0));
    }
    if (d->avail - d->pos >= 4 && memcmp(d->in + d->pos, "fLaC", 4) == 0) {
        d->origin = d->filePos - (long long)(d->avail - d->pos);
        d->flac = drflac_open(flac_read, flac_seek, flac_tell, d, NULL);
        if (d->flac && d->flac->channels <= 8) d->rate = (int)d->flac->sampleRate;
        if (d->rate > 0 && d->seek) {
            long long frame = (long long)(start * d->rate), last = (long long)d->flac->totalPCMFrameCount - 1;
            if (last > 0 && frame > last) frame = last;
            if (!drflac_seek_to_pcm_frame(d->flac, (drflac_uint64)frame)) d->rate = 0;
        }
    } else {
        mp3_tag t = read_tag(d);
        int at_start = !(d->seek && length > 0);
        if (!at_start) go_to(d, mp3_offset(d, &t, length, start, duration));
        mp3dec_init(&d->mp3);
        mp3_frame(d);
        if (t.delay >= 0) {
            if (t.padding > DECODER_DELAY) d->hold = t.padding - DECODER_DELAY;
            d->skip = t.delay + DECODER_DELAY;
        }
        if (at_start && t.found) d->fifoLen = 0;    /* the tag frame itself decodes to silence */
        else d->skip = 0;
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
            while (d->fifoLen <= d->hold && mp3_frame(d)) ;
            if (d->fifoLen <= d->hold) break;
            if (n > d->fifoLen - d->hold) n = d->fifoLen - d->hold;
            memcpy(out + 2 * done, d->fifo, (size_t)n * 4);
            d->fifoLen -= n;
            memmove(d->fifo, d->fifo + 2 * n, (size_t)d->fifoLen * 4);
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
