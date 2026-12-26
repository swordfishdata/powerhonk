/* ph-play [seconds] [list]: streams and plays the start of each track listed
   in bench.txt, 10 seconds each by default. Mac only. */
#include "../app/ph_audio.h"
#include "../core/ph_player.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <unistd.h>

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

static void feed(void *ctx, int16_t *out, long frames) { ph_player_render(ctx, out, frames); }

static int play(const ph_client *c, const char *id, const char *label, double seconds)
{
    char err[PH_ERR_MAX];
    ph_player_status s;
    ph_player *p;
    ph_audio *a;
    double t0 = wall(), t1, c1;
    long code, min = 0, frames, before, overloads;

    printf("%s\n", label);
    fflush(stdout);
    if ((p = ph_player_open(c, id, NULL, 0, 0, err)) == NULL) { printf("  FAIL %s\n", err); return -1; }
    do {                                    /* half a second in hand first */
        ph_player_get_status(p, &s);
        if (s.loaded || s.buffered >= ph_player_rate(p) / 2) break;
        usleep(5000);
    } while (1);
    if ((a = ph_audio_start(ph_player_rate(p), feed, p, &code)) == NULL) {
        printf("  FAIL audio output: %ld\n", code);
        ph_player_close(p);
        return -1;
    }
    t1 = wall();
    c1 = cpu();
    do {
        usleep(50000);
        ph_player_get_status(p, &s);
        if (wall() - t1 > 2 && (min == 0 || s.buffered < min)) min = s.buffered;
    } while (!s.finished && wall() - t1 < seconds);
    printf("  %d Hz, started in %.2f s, CPU %.1f%%, underruns %ld, lowest buffer %.1f s\n",
           ph_player_rate(p), t1 - t0, 100 * (cpu() - c1) / (wall() - t1), s.underruns,
           (double)min / ph_player_rate(p));
    ph_audio_info(a, &frames, &before, &overloads);
    printf("  hardware buffer %ld frames (was %ld), missed deadlines %ld\n", frames, before, overloads);
    if (s.failed) printf("  FAIL %s\n", s.error);
    ph_audio_stop(a);
    t0 = wall();
    ph_player_close(p);
    printf("  stopped in %.2f s\n", wall() - t0);
    return s.failed || s.underruns ? -1 : 0;
}

int main(int argc, char **argv)
{
    double seconds = argc > 1 ? atof(argv[1]) : 10;
    char ln[256], err[PH_ERR_MAX];
    ph_client c;
    int bad = 0;
    FILE *f;

    if (ph_client_load(&c, "navidrome.conf", err)) { fprintf(stderr, "ph-play: %s\n", err); return 1; }
    if ((f = fopen(argc > 2 ? argv[2] : "bench.txt", "r")) == NULL) { fprintf(stderr, "ph-play: no track list\n"); return 1; }
    while (fgets(ln, sizeof(ln), f)) {
        char id[64], kind[8];
        int at = 0;
        ln[strcspn(ln, "\r\n")] = '\0';
        if (sscanf(ln, "%63s %7s %n", id, kind, &at) == 2 && play(&c, id, ln + at, seconds > 0 ? seconds : 10)) bad = 1;
    }
    fclose(f);
    printf("%s\n", bad ? "FAIL" : "OK");
    return bad;
}
