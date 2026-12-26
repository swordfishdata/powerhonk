/* Decoder and player tests against tests/fixtures. Linux only. */
#include "../core/ph_decoder.h"
#include "../core/ph_md5.h"
#include "../core/ph_player.h"
#include <arpa/inet.h>
#include <math.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

static int checks, failures;
#define CHECK(x) do { checks++; if (!(x)) { failures++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)

typedef struct { unsigned char *data; size_t len, pos, step, failAt; } mem;

static mem load(const char *name)
{
    char path[256];
    mem m = {0};
    FILE *f;
    snprintf(path, sizeof(path), "tests/fixtures/%s", name);
    if ((f = fopen(path, "rb")) == NULL) { perror(path); exit(1); }
    fseek(f, 0, SEEK_END); m.len = (size_t)ftell(f); rewind(f);
    m.data = malloc(m.len);
    if (fread(m.data, 1, m.len, f) != m.len) exit(1);
    fclose(f);
    m.step = 1 << 30;
    return m;
}

static long mem_read(void *ctx, void *out, size_t max)
{
    mem *m = ctx;
    size_t n = m->len - m->pos;
    if (m->failAt && m->pos >= m->failAt) return -1;
    if (n > max) n = max;
    if (n > m->step) n = m->step;
    if (n == 0) return 0;
    memcpy(out, m->data + m->pos, n);
    m->pos += n;
    return (long)n;
}

/* Everything, read in odd-sized pieces. */
static int16_t *decode(mem *m, long *frames, int *rate, long *last)
{
    char err[PH_ERR_MAX];
    ph_decoder *d = ph_decoder_open(mem_read, m, err);
    int16_t *pcm = malloc(4 * 600000);
    long n;
    *frames = 0;
    if (d == NULL) { free(pcm); return NULL; }
    *rate = ph_decoder_rate(d);
    while ((n = ph_decoder_read(d, pcm + 2 * *frames, 997)) > 0) *frames += n;
    *last = n;
    ph_decoder_close(d);
    return pcm;
}

/* Amplitude of one frequency in one channel, relative to full scale. */
static double level(const int16_t *pcm, int ch, int rate, double hz)
{
    double re = 0, im = 0;
    int i;
    for (i = 0; i < rate; i++) {        /* one second, away from the start */
        double a = 2 * M_PI * hz * i / rate, v = pcm[2 * (i + 5000) + ch] / 32768.0;
        re += v * cos(a); im += v * sin(a);
    }
    return 2 * sqrt(re * re + im * im) / rate;
}
#define NEAR(a, b) (fabs((a) - (b)) < 0.002)

static void test_decoder(void)
{
    static const size_t steps[] = {1, 777, 5000};
    int16_t *a, *b;
    long n, k, last;
    int rate;
    unsigned i;
    char hex[33], err[PH_ERR_MAX];
    ph_decoder *d;
    mem m = load("cd.flac"), t;

    a = decode(&m, &n, &rate, &last);
    CHECK(a && n == 132300 && rate == 44100 && last == 0);
    ph_md5_hex(a, (size_t)n * 4, hex);      /* reference: flac -d */
    CHECK(!strcmp(hex, "e4f00f14b50c7aafa57e638773bfe48c"));
    CHECK(NEAR(level(a, 0, rate, 440), 0.4) && NEAR(level(a, 1, rate, 660), 0.4) && NEAR(level(a, 1, rate, 440), 0));
    free(a);
    m.pos = 0; m.failAt = m.len / 2; m.step = 1000;
    a = decode(&m, &n, &rate, &last); CHECK(a && n > 0 && n < 132300 && last == -1); free(a);
    free(m.data);

    m = load("hires.flac");
    a = decode(&m, &n, &rate, &last);
    CHECK(a && n == 96000 && rate == 96000 && NEAR(level(a, 0, 48000, 220), 0.4));
    free(a); free(m.data);

    m = load("stereo.mp3");
    a = decode(&m, &n, &rate, &last);
    CHECK(a && n == 132300 && rate == 44100 && last == 0);     /* padding removed */
    /* LAME scales its input by 0.95; ffmpeg decodes the same levels */
    CHECK(NEAR(level(a, 0, rate, 440), 0.38) && NEAR(level(a, 0, rate, 3000), 0.095) && NEAR(level(a, 1, rate, 660), 0.38));
    for (i = 0; i < 3; i++) {               /* arrival pattern must not matter */
        m.pos = 0; m.step = steps[i];
        b = decode(&m, &k, &rate, &last);
        CHECK(b && k == n && !memcmp(a, b, (size_t)n * 4));
        free(b);
    }
    t = m; t.len = m.len + 200010; t.pos = 0;       /* large cover art first */
    t.data = calloc(1, t.len);
    memcpy(t.data, "ID3\3\0\0\0\14\32\100", 10);     /* syncsafe 200000 */
    memset(t.data + 10, 0xff, 200000);
    memcpy(t.data + 200010, m.data, m.len);
    b = decode(&t, &k, &rate, &last);
    CHECK(b && k == n && !memcmp(a, b, (size_t)n * 4));
    free(a); free(b); free(t.data); free(m.data);

    m = load("mono.mp3");
    a = decode(&m, &n, &rate, &last);
    CHECK(a && rate == 22050 && NEAR(level(a, 0, rate, 440), 0.38) && NEAR(level(a, 1, rate, 440), 0.38));
    free(a); free(m.data);

    memset(&m, 0, sizeof(m)); m.step = 4096;        /* not audio */
    d = ph_decoder_open(mem_read, &m, err); CHECK(!d);
    m.len = 2000000; m.data = calloc(1, m.len); m.pos = 0;
    d = ph_decoder_open(mem_read, &m, err); CHECK(!d && m.pos < 600000);
    free(m.data);
}

static int mem_seek(void *ctx, long long to)
{
    mem *m = ctx;
    if (to < 0 || to > (long long)m->len) return -1;
    m->pos = (size_t)to;
    return 0;
}

/* steps.*: ten seconds, one tone per second, 300 Hz to 3000 Hz, much noisier in
   the second half so that the VBR file's bit rate varies a lot. */
static double heard(const int16_t *pcm, int rate, long at)
{
    double best = -1, top = 0;
    int k;
    for (k = 0; k < 10; k++) {
        double re = 0, im = 0, hz = 300 * (k + 1);
        int i;
        for (i = 0; i < rate / 10; i++) {
            double a = 2 * M_PI * hz * i / rate, v = pcm[2 * (at + i)];
            re += v * cos(a); im += v * sin(a);
        }
        if (re * re + im * im > top) { top = re * re + im * im; best = k; }
    }
    return best;
}

static void test_seek(void)
{
    static const char *names[] = {"steps.flac", "steps-table.flac", "steps-vbr.mp3", "steps-cbr.mp3"};
    static const double at[] = {0.25, 1.3, 4.6, 7.4, 9.5};
    int16_t *all, *pcm = malloc(4 * 600000);
    int f, i, rate;
    long n, k, last;
    char err[PH_ERR_MAX];
    ph_decoder *d;

    for (f = 0; f < 4; f++) {
        mem m = load(names[f]);
        all = decode(&m, &n, &rate, &last);
        CHECK(all && n >= 441000);
        for (i = 0; i < 5; i++) {
            m.pos = 0;
            m.step = 3000;
            d = ph_decoder_open_at(mem_read, mem_seek, &m, (long long)m.len, at[i], 10, err);
            CHECK(d != NULL);
            if (d == NULL) continue;
            for (k = 0; (last = ph_decoder_read(d, pcm + 2 * k, 1000)) > 0; ) k += last;
            CHECK(last == 0);
            if (f < 2) {                    /* FLAC: to the sample */
                long want = (long)(at[i] * rate);
                CHECK(k == n - want && !memcmp(pcm, all + 2 * want, (size_t)k * 4));
            } else {                        /* MP3: the index is coarse, and frames are lost until
                                               the bit reservoir refills */
                if (labs(k - (n - (long)(at[i] * rate))) > rate * 3 / 10) printf("%s at %.2f: off by %.3f s\n", names[f], at[i], (double)(n - k) / rate - at[i]);
                CHECK(labs(k - (n - (long)(at[i] * rate))) <= rate * 3 / 10);
                CHECK(heard(pcm, rate, rate / 10) == (int)(at[i] + 0.1));
            }
            ph_decoder_close(d);
        }
        d = ph_decoder_open_at(mem_read, mem_seek, &m, (long long)m.len, 99, 10, err);
        ph_decoder_close(d);                /* past the end: must not hang */
        free(all); free(m.data);
    }
    free(pcm);
}

/* The MP3 must line up with its source to the sample. */
static void test_trim(void)
{
    mem f = load("cd.flac"), m = load("stereo.mp3");
    long n, k, last, i;
    int rate, lag, best = 99;
    int16_t *a = decode(&f, &n, &rate, &last), *b = decode(&m, &k, &rate, &last);
    double low = 1e30;
    for (lag = -40; lag <= 40; lag++) {
        double sum = 0;
        for (i = 1000; i < 100000; i++) sum += fabs(0.95 * a[2 * i] - b[2 * (i + lag)]);
        if (sum < low) { low = sum; best = lag; }
    }
    if (best) printf("MP3 is off by %d samples\n", best);
    CHECK(best == 0 && n == k);
    free(a); free(b); free(f.data); free(m.data);
}

static void serve(int s)
{
    signal(SIGPIPE, SIG_IGN);
    for (;;) {
        char req[2048] = "", h[200], *id;
        const char *name;
        size_t n = 0, end;
        int c = accept(s, NULL, NULL), cut, slow;
        mem m;
        while (!strstr(req, "\r\n\r\n")) {
            ssize_t r = read(c, req + n, sizeof(req) - 1 - n);
            if (r <= 0) break;
            n += (size_t)r; req[n] = '\0';
        }
        if ((id = strstr(req, "&id=")) == NULL) { close(c); continue; }
        id += 4;
        cut = !strncmp(id, "cut", 3);
        slow = !strncmp(id, "slow", 4);
        name = !strncmp(id, "mp3", 3) ? "stereo.mp3" : !strncmp(id, "long", 4) ? "steps.flac"
             : !strncmp(id, "vbr", 3) ? "steps-vbr.mp3" : !strncmp(id, "part1", 5) ? "part1.flac"
             : !strncmp(id, "part2", 5) ? "part2.flac" : "cd.flac";
        if (!strncmp(id, "json", 4)) {
            const char *e = "HTTP/1.0 200 OK\r\nContent-Type: application/json\r\n\r\n{}";
            if (write(c, e, strlen(e)) < 0) _exit(1);
            close(c);
            continue;
        }
        m = load(name);
        n = 0;
        if (strstr(req, "Range: bytes=") && strncmp(id, "long-norange", 12)) n = (size_t)atol(strstr(req, "Range: bytes=") + 13);
        snprintf(h, sizeof(h), "HTTP/1.0 %s\r\nContent-Type: audio/x\r\nContent-Length: %lu\r\n\r\n",
                 n ? "206 Partial Content" : "200 OK", (unsigned long)(m.len - n));
        if (write(c, h, strlen(h)) < 0) _exit(1);
        end = cut || slow ? m.len / 2 : m.len;
        for (; n < end; ) {
            size_t k = end - n < 7777 ? end - n : 7777;
            ssize_t w = write(c, m.data + n, k);
            if (w <= 0) break;
            n += (size_t)w;
        }
        free(m.data);
        if (slow) sleep(5);         /* stalls with the connection open */
        close(c);
    }
}

static double now(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec + tv.tv_usec / 1e6;
}

static void test_player(void)
{
    struct sockaddr_in a;
    socklen_t al = sizeof(a);
    int s = socket(AF_INET, SOCK_STREAM, 0), rate, i;
    int16_t *want, *got = malloc(4 * 600000);
    long n, last, at;
    char err[PH_ERR_MAX];
    ph_player_status st;
    ph_player *p;
    ph_client c;
    double t;
    pid_t pid;
    mem m;

    memset(&a, 0, sizeof(a));
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(s, (struct sockaddr *)&a, sizeof(a)) || listen(s, 8) || getsockname(s, (struct sockaddr *)&a, &al)) exit(1);
    fflush(stdout);
    if ((pid = fork()) == 0) serve(s);
    close(s);
    memset(&c, 0, sizeof(c));
    strcpy(c.host, "127.0.0.1"); strcpy(c.user, "u"); strcpy(c.password, "p");
    snprintf(c.port, sizeof(c.port), "%d", ntohs(a.sin_port));
    c.timeout = 10;

    for (i = 0; i < 2; i++) {               /* rendered audio equals decoded audio */
        m = load(i ? "stereo.mp3" : "cd.flac");
        want = decode(&m, &n, &rate, &last);
        p = ph_player_open(&c, i ? "mp3" : "flac", NULL, 0, 0, err);
        CHECK(p && ph_player_rate(p) == 44100);
        for (at = 0, t = now(); p && now() - t < 5; ) {
            ph_player_get_status(p, &st);
            if (st.finished) break;
            if (st.buffered < 512 && !st.loaded) { usleep(1000); continue; }
            ph_player_render(p, got + 2 * at, 512);
            at += 512;
        }
        CHECK(st.finished && !st.failed && !st.underruns && st.played == n);
        CHECK(!memcmp(want, got, (size_t)n * 4));
        for (last = 2 * n; last < 2 * at && got[last] == 0; last++) ;
        CHECK(last == 2 * at);              /* silence after the end */
        ph_player_close(p);
        free(want); free(m.data);
    }

    p = ph_player_open(&c, "cut", NULL, 0, 0, err);     /* dropped connection */
    CHECK(p != NULL);
    for (t = now(); p && now() - t < 5; usleep(1000)) { ph_player_get_status(p, &st); if (st.loaded) break; }
    CHECK(st.failed && strstr(st.error, "connection lost") && st.buffered > 0 && !st.finished);
    ph_player_close(p);

    p = ph_player_open(&c, "slow", NULL, 0, 0, err);    /* stalled: dry buffer, prompt stop */
    CHECK(p != NULL);
    usleep(300000);
    for (i = 0; p && i < 400; i++) ph_player_render(p, got, 512);
    ph_player_get_status(p, &st);
    CHECK(st.underruns > 0 && !st.finished && got[1023] == 0);
    t = now();
    ph_player_close(p);
    CHECK(now() - t < 0.5);

    {                                       /* two halves join without a seam */
        ph_player *q = ph_player_open(&c, "part2", NULL, 0, 0, err), *third = ph_player_open(&c, "mp3", NULL, 0, 0, err);
        ph_player_status sq;
        p = ph_player_open(&c, "part1", NULL, 0, 0, err);
        CHECK(p && q && third);
        m = load("cd.flac");
        want = decode(&m, &n, &rate, &last);
        do { usleep(1000); ph_player_get_status(p, &st); ph_player_get_status(q, &sq); } while (!st.loaded || !sq.loaded);
        ph_player_set_next(p, q);
        ph_player_set_next(q, third);
        for (at = 0; at < n; at += 500) ph_player_render(p, got + 2 * at, 500);
        ph_player_get_status(p, &st); ph_player_get_status(q, &sq);
        CHECK(st.finished && sq.finished && st.played + sq.played == n && !sq.underruns);
        CHECK(!memcmp(want, got, (size_t)n * 4));
        free(want); free(m.data);
        ph_player_close(p); ph_player_close(q); ph_player_close(third);
    }

    for (i = 0; i < 2; i++) {               /* starting partway, over HTTP */
        p = ph_player_open(&c, i ? "vbr" : "long", NULL, 7, 10, err);
        CHECK(p != NULL);
        if (p == NULL) { puts(err); continue; }
        do { usleep(1000); ph_player_get_status(p, &st); } while (!st.loaded);
        CHECK(!st.failed && st.played == 7 * 44100 && labs(st.buffered - 3 * 44100) < 10000);
        ph_player_render(p, got, 8820);
        ph_player_get_status(p, &st);
        CHECK(heard(got, 44100, 2000) == 7 && st.played == 7 * 44100 + 8820);
        ph_player_close(p);
    }
    p = ph_player_open(&c, "long-norange", NULL, 7, 10, err);
    CHECK(!p && strstr(err, "cannot jump"));

    p = ph_player_open(&c, "json", NULL, 0, 0, err);
    CHECK(!p && strstr(err, "did not send audio"));
    kill(pid, SIGKILL);
    waitpid(pid, NULL, 0);
    p = ph_player_open(&c, "flac", NULL, 0, 0, err); CHECK(!p && strstr(err, "cannot connect"));
    free(got);
}

int main(void)
{
    test_decoder();
    test_seek();
    test_trim();
    test_player();
    printf("%d checks, %d failed\n%s\n", checks, failures, failures ? "FAIL" : "OK");
    return failures != 0;
}
