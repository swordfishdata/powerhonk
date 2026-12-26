#include "ph_player.h"
#include "ph_decoder.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <unistd.h>

#define BUFFER_SECONDS 8        /* rounded up to a power of two frames */
#define STEP 2048               /* frames decoded at a time */

/* Single producer (worker), single consumer (audio thread). head and tail are
   free-running frame counts, each written by one side only. 32-bit loads and
   stores are atomic on every target; the barriers order them against the
   samples. */
struct ph_player {
    const ph_client *client;    /* only while opening */
    char *path;
    long base;                  /* frames before the starting point */
    ph_http http;
    ph_decoder *decoder;
    pthread_t worker;
    int started, rate;
    char error[PH_ERR_MAX];
    int16_t *ring;
    uint32_t size;
    volatile uint32_t head, tail;
    volatile uint32_t underruns;
    volatile int loaded, failed, quit;
    ph_player *volatile next;
};

static long from_http(void *ctx, void *out, size_t max)
{
    ph_player *p = ctx;
    return p->quit ? -1 : ph_http_read(&p->http, out, max, p->error);
}

static int http_seek(void *ctx, long long offset)
{
    ph_player *p = ctx;
    const ph_client *c = p->client;
    if (c == NULL) return -1;
    ph_http_close(&p->http);
    if (ph_http_open(&p->http, c->host, c->port, p->path, offset, c->timeout, p->error)) return -1;
    if (p->http.status == 206 || (offset == 0 && p->http.status == 200)) return 0;
    snprintf(p->error, sizeof(p->error), "server answered HTTP %d", p->http.status);
    return -1;
}

static void *work(void *arg)
{
    ph_player *p = arg;
    while (!p->quit) {
        uint32_t room = p->size - (p->head - p->tail), at = p->head & (p->size - 1);
        long n = STEP;
        if (room < STEP) { usleep(50000); continue; }
        __sync_synchronize();
        if ((uint32_t)n > p->size - at) n = (long)(p->size - at);
        n = ph_decoder_read(p->decoder, p->ring + 2 * at, n);
        if (n <= 0) { p->failed = n < 0; break; }
        __sync_synchronize();
        p->head += (uint32_t)n;
    }
    __sync_synchronize();
    p->loaded = 1;
    return NULL;
}

ph_player *ph_player_open(const ph_client *c, const char *id, const char *suffix,
                          long start, long duration, char err[PH_ERR_MAX])
{
    int convert = suffix && strcasecmp(suffix, "mp3") != 0 && strcasecmp(suffix, "flac") != 0;
    size_t used;
    ph_player *p = calloc(1, sizeof(*p));
    char params[400];

    if (p == NULL) { snprintf(err, PH_ERR_MAX, "out of memory"); return NULL; }
    p->http.fd = -1;
    p->client = c;
    /* A converted stream has no byte positions; the server starts it for us. */
    if (convert) snprintf(params, sizeof(params), "format=mp3&maxBitRate=320&timeOffset=%ld&id=", start);
    else strcpy(params, "format=raw&id=");
    used = strlen(params);
    if (ph_url_escape(id, params + used, sizeof(params) - used) >= sizeof(params) - used
        || (p->path = ph_client_path(c, "stream", params)) == NULL) {
        snprintf(err, PH_ERR_MAX, "cannot build request");
        goto fail;
    }
    if (ph_http_open(&p->http, c->host, c->port, p->path, 0, c->timeout, err)) goto fail;
    if (p->http.status != 200) { snprintf(err, PH_ERR_MAX, "server answered HTTP %d", p->http.status); goto fail; }
    if (strncmp(p->http.type, "audio/", 6) != 0) {  /* API errors come as JSON */
        snprintf(err, PH_ERR_MAX, "server did not send audio for this track");
        goto fail;
    }
    p->decoder = convert ? ph_decoder_open(from_http, p, p->error)
        : ph_decoder_open_at(from_http, http_seek, p, p->http.length, start, duration, p->error);
    if (p->decoder == NULL) {
        snprintf(err, PH_ERR_MAX, "%s", p->error);
        goto fail;
    }
    p->client = NULL;
    p->rate = ph_decoder_rate(p->decoder);
    p->base = start * p->rate;
    for (p->size = 65536; p->size < (uint32_t)p->rate * BUFFER_SECONDS; p->size *= 2) ;
    if ((p->ring = malloc((size_t)p->size * 4)) == NULL
        || pthread_create(&p->worker, NULL, work, p) != 0) {
        snprintf(err, PH_ERR_MAX, "out of memory");
        goto fail;
    }
    p->started = 1;
    return p;
fail:
    ph_player_close(p);
    return NULL;
}

int ph_player_rate(const ph_player *p) { return p->rate; }

void ph_player_set_next(ph_player *p, ph_player *next)
{
    __sync_synchronize();
    p->next = next;
}

void ph_player_render(ph_player *p, int16_t *out, long frames)
{
    while (frames > 0) {
        int loaded = p->loaded;     /* read before head: then head is final */
        uint32_t have, at, first, n;
        __sync_synchronize();
        have = p->head - p->tail;
        __sync_synchronize();
        n = have < (uint32_t)frames ? have : (uint32_t)frames;
        at = p->tail & (p->size - 1);
        first = n < p->size - at ? n : p->size - at;
        memcpy(out, p->ring + 2 * at, (size_t)first * 4);
        memcpy(out + 2 * first, p->ring, (size_t)(n - first) * 4);
        __sync_synchronize();
        p->tail += n;
        out += 2 * n;
        frames -= (long)n;
        if (frames > 0) {
            if (loaded && p->next) { p = p->next; continue; }
            memset(out, 0, (size_t)frames * 4);
            if (!loaded) p->underruns++;
            return;
        }
    }
}

void ph_player_get_status(const ph_player *p, ph_player_status *s)
{
    memset(s, 0, sizeof(*s));
    s->loaded = p->loaded;
    __sync_synchronize();
    s->played = (long)p->tail;
    s->buffered = (long)(p->head - (uint32_t)s->played);
    s->played += p->base;
    s->underruns = (long)p->underruns;
    s->finished = s->loaded && s->buffered == 0;
    if (s->loaded && p->failed) {
        s->failed = 1;
        memcpy(s->error, p->error, sizeof(s->error));
    }
}

void ph_player_close(ph_player *p)
{
    if (p == NULL) return;
    if (p->started) {
        p->quit = 1;
        shutdown(p->http.fd, SHUT_RDWR);    /* wakes a blocked read */
        pthread_join(p->worker, NULL);
    }
    ph_decoder_close(p->decoder);
    ph_http_close(&p->http);
    free(p->ring);
    free(p->path);
    free(p);
}
