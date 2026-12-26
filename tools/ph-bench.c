/* ph-bench --pick           scan the library for representative tracks and
                             print lines for bench.txt
   ph-bench [bench.txt]      download and decode each listed track, reporting
                             CPU use relative to real-time playback
   The PCM checksum is over little-endian samples, so it can be compared
   between Linux and the iMac. */
#define MINIMP3_IMPLEMENTATION
#define MINIMP3_ONLY_MP3
#include "../third_party/minimp3.h"
#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_STDIO
#define DR_FLAC_NO_OGG
#include "../third_party/dr_flac.h"
#include "../core/ph_subsonic.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>

#define MAX_TRACK (400 * 1024 * 1024)

static ph_client client;
static char err[PH_ERR_MAX];

static double wall(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec + tv.tv_usec / 1e6;
}

static double cpu(void)
{
    struct rusage u;
    getrusage(RUSAGE_SELF, &u);
    return u.ru_utime.tv_sec + u.ru_stime.tv_sec + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6;
}

/* Checksum kept out of the timing: called with the clock stopped. */
static unsigned long adler(unsigned long sum, const short *s, size_t n)
{
    unsigned long a = sum & 0xffff, b = sum >> 16 & 0xffff;
    size_t i;
    for (i = 0; i < n; i++) {
        a = (a + ((unsigned short)s[i] & 255)) % 65521; b = (b + a) % 65521;
        a = (a + ((unsigned short)s[i] >> 8)) % 65521;  b = (b + a) % 65521;
    }
    return b << 16 | a;
}

typedef struct { double cpu, seconds, worst; unsigned long sum; int rate, channels; } result;
#define BLOCK 4608              /* frames per timed block, about 0.1 s */

static int bench_mp3(const unsigned char *p, size_t len, result *r)
{
    static short pcm[BLOCK * 2 + MINIMP3_MAX_SAMPLES_PER_FRAME];
    static mp3dec_t dec;
    size_t fill = 0;
    double t = cpu(), dt;

    mp3dec_init(&dec);
    if (len > 10 && memcmp(p, "ID3", 3) == 0) {     /* skip tags and cover art */
        size_t tag = 10 + ((size_t)(p[6] & 127) << 21 | (size_t)(p[7] & 127) << 14
                         | (size_t)(p[8] & 127) << 7 | (size_t)(p[9] & 127));
        if (tag < len) { p += tag; len -= tag; }
    }
    for (;;) {
        mp3dec_frame_info_t info;
        int n = mp3dec_decode_frame(&dec, p, len > 0x7fffffff ? 0x7fffffff : (int)len, pcm + fill, &info);
        if (n > 0) { r->rate = info.hz; r->channels = info.channels; fill += (size_t)(n * info.channels); }
        if (info.frame_bytes > 0) { p += info.frame_bytes; len -= (size_t)info.frame_bytes; }
        if (r->channels && (fill >= (size_t)(BLOCK * r->channels) || info.frame_bytes == 0)) {
            double secs = (double)fill / r->channels / r->rate;
            dt = cpu() - t;
            r->cpu += dt;
            if (secs > 0.05 && dt / secs > r->worst) r->worst = dt / secs;
            r->seconds += secs;
            r->sum = adler(r->sum, pcm, fill);
            fill = 0;
            t = cpu();
        }
        if (info.frame_bytes == 0) break;
    }
    return r->seconds > 0 ? 0 : -1;
}

static int bench_flac(const unsigned char *p, size_t len, result *r)
{
    static short pcm[BLOCK * 8];
    double t = cpu(), dt;
    drflac *f = drflac_open_memory(p, len, NULL);
    drflac_uint64 n;

    if (f == NULL) return -1;
    r->rate = (int)f->sampleRate;
    r->channels = f->channels;
    while ((n = drflac_read_pcm_frames_s16(f, BLOCK, pcm)) > 0) {
        double secs = (double)(long)n / r->rate;    /* libgcc lacks uint64 to double */
        dt = cpu() - t;
        r->cpu += dt;
        if (n == BLOCK && dt / secs > r->worst) r->worst = dt / secs;
        r->seconds += secs;
        r->sum = adler(r->sum, pcm, (size_t)n * f->channels);
        t = cpu();
    }
    drflac_close(f);
    return 0;
}

static int bench(const char *id, const char *kind, const char *label)
{
    char params[400], *path, *data;
    size_t len;
    int status, rc;
    double t0 = wall(), dl;
    result r;

    memset(&r, 0, sizeof(r));
    r.sum = 1;
    snprintf(params, sizeof(params), "id=%s&format=raw", id);
    if ((path = ph_client_path(&client, "stream", params)) == NULL) return -1;
    data = ph_http_get(client.host, client.port, path, client.timeout, MAX_TRACK, &len, &status, err);
    free(path);
    if (data == NULL || status != 200) {
        printf("%s: download failed: %s\n", label, data ? "bad HTTP status" : err);
        free(data);
        return -1;
    }
    dl = wall() - t0;
    rc = strcmp(kind, "flac") == 0 ? bench_flac((unsigned char *)data, len, &r)
                                   : bench_mp3((unsigned char *)data, len, &r);
    free(data);
    if (rc) { printf("%s: cannot decode\n", label); return -1; }
    printf("%s\n  %d Hz, %d ch, %.0f s of audio\n  download %.1f MB at %.1f MB/s\n"
           "  CPU %.2f%% average, %.2f%% worst block\n  sum %08lx\n",
           label, r.rate, r.channels, r.seconds, len / 1e6, len / 1e6 / (dl > 0 ? dl : 1),
           100 * r.cpu / r.seconds, 100 * r.worst, r.sum);
    fflush(stdout);
    return 0;
}

/* A 3-6 minute track with the highest bit rate in each class. CD-quality FLAC is
   capped, since near 1411 kbps it is stored uncompressed and trivial to decode. */
static int pick(void)
{
    static const char *names[] = { "MP3 VBR or lower rate", "MP3 320k", "FLAC CD quality", "FLAC hi-res" };
    char best[4][64] = { "", "", "", "" }, params[128];
    long rate[4] = { 0, 0, 0, 0 }, offset = 0, got, count[4] = { 0, 0, 0, 0 }, other = 0;
    int k;
    do {
        const ph_json *body, *s;
        ph_json_doc *d;
        snprintf(params, sizeof(params), "query=&artistCount=0&albumCount=0&songCount=500&songOffset=%ld", offset);
        if ((d = ph_client_call(&client, "search3", params, &body, err)) == NULL) return -1;
        s = ph_json_get(ph_json_get(body, "searchResult3"), "song");
        got = 0;
        for (s = s ? s->child : NULL; s; s = s->next) {
            const char *suf = ph_json_str(s, "suffix", "");
            long br = ph_json_int(s, "bitRate", 0), dur = ph_json_int(s, "duration", 0);
            got++;
            if (!strcmp(suf, "mp3")) k = br >= 320;
            else if (!strcmp(suf, "flac"))
                k = 2 + (ph_json_int(s, "samplingRate", 44100) > 48000 || ph_json_int(s, "bitDepth", 16) > 16);
            else { other++; continue; }
            count[k]++;
            if (dur >= 180 && dur <= 360 && br > rate[k] && !(k == 2 && br > 1150)) {
                rate[k] = br;
                snprintf(best[k], sizeof(best[k]), "%s", ph_json_str(s, "id", ""));
            }
        }
        offset += got;
        ph_json_free(d);
    } while (got == 500);
    for (k = 0; k < 4; k++) {
        fprintf(stderr, "%-22s %6ld tracks\n", names[k], count[k]);
        if (best[k][0]) printf("%s %s %s (%ld kbps)\n", best[k], k < 2 ? "mp3" : "flac", names[k], rate[k]);
    }
    fprintf(stderr, "%-22s %6ld tracks\n", "other formats", other);
    return 0;
}

int main(int argc, char **argv)
{
    char ln[256];
    FILE *f;
    int bad = 0;

    if (ph_client_load(&client, "navidrome.conf", err)) { fprintf(stderr, "ph-bench: %s\n", err); return 1; }
    if (argc > 1 && !strcmp(argv[1], "--pick")) {
        if (pick()) { fprintf(stderr, "ph-bench: %s\n", err); return 1; }
        return 0;
    }
    if ((f = fopen(argc > 1 ? argv[1] : "bench.txt", "r")) == NULL) { fprintf(stderr, "ph-bench: no bench.txt\n"); return 1; }
    while (fgets(ln, sizeof(ln), f)) {
        char id[64], kind[8];
        int at = 0;
        ln[strcspn(ln, "\r\n")] = '\0';
        if (sscanf(ln, "%63s %7s %n", id, kind, &at) == 2) bad |= bench(id, kind, ln + at);
    }
    fclose(f);
    return bad != 0;
}
