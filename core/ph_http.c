#include "ph_http.h"
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0          /* Mac OS X uses SO_NOSIGPIPE instead */
#endif

/* Not documented as thread-safe on 10.4. */
static pthread_mutex_t lookup = PTHREAD_MUTEX_INITIALIZER;

static int connect_to(const char *host, const char *port, int timeout, char *err)
{
    struct addrinfo hints, *list, *a;
    int rc, fd = -1, last = 0;

    memset(&hints, 0, sizeof(hints));
    hints.ai_socktype = SOCK_STREAM;
    pthread_mutex_lock(&lookup);
    rc = getaddrinfo(host, port, &hints, &list);
    pthread_mutex_unlock(&lookup);
    if (rc != 0) {
        snprintf(err, PH_ERR_MAX, "cannot look up %s: %s", host, gai_strerror(rc));
        return -1;
    }
    for (a = list; a; a = a->ai_next) {
        struct timeval tv;
        fd_set w;
        int flags, so = 0;
        socklen_t sl = sizeof(so);

        fd = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
        if (fd < 0) { last = errno; continue; }
        if (fd >= FD_SETSIZE) { last = EMFILE; close(fd); fd = -1; continue; }
        flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        if (connect(fd, a->ai_addr, a->ai_addrlen) != 0) {
            last = errno;
            if (last == EINPROGRESS) {
                do {
                    FD_ZERO(&w); FD_SET(fd, &w);
                    tv.tv_sec = timeout; tv.tv_usec = 0;
                    rc = select(fd + 1, NULL, &w, NULL, &tv);
                } while (rc < 0 && errno == EINTR);
                if (rc == 0) last = ETIMEDOUT;
                else if (rc < 0) last = errno;
                else if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so, &sl) == 0) last = so;
                else last = errno;
            }
        } else last = 0;
        if (last == 0) {
            fcntl(fd, F_SETFL, flags);
            tv.tv_sec = timeout; tv.tv_usec = 0;
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
#ifdef SO_NOSIGPIPE
            { int on = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on)); }
#endif
            break;
        }
        close(fd);
        fd = -1;
    }
    freeaddrinfo(list);
    if (fd < 0) snprintf(err, PH_ERR_MAX, "cannot connect to %s:%s: %s", host, port, strerror(last));
    return fd;
}

static long fill(ph_http *h, void *out, size_t max, char *err)
{
    ssize_t n;
    do n = recv(h->fd, out, max, 0); while (n < 0 && errno == EINTR);
    if (n < 0) {
        int timed = errno == EAGAIN || errno == EWOULDBLOCK;
        snprintf(err, PH_ERR_MAX, "network read failed: %s", timed ? "timed out" : strerror(errno));
    }
    return (long)n;
}

/* One header line without its line ending. */
static int line(ph_http *h, char *out, size_t max, char *err)
{
    size_t n = 0;
    for (;;) {
        char c;
        if (h->pos == h->avail) {
            long got = fill(h, h->buf, sizeof(h->buf), err);
            if (got == 0) snprintf(err, PH_ERR_MAX, "server closed the connection early");
            if (got <= 0) return -1;
            h->pos = 0;
            h->avail = (size_t)got;
        }
        c = h->buf[h->pos++];
        if (c == '\n') break;
        if (n + 1 < max) out[n++] = c;      /* overlong lines are cut */
    }
    if (n && out[n - 1] == '\r') n--;
    out[n] = '\0';
    return 0;
}

int ph_http_open(ph_http *h, const char *host, const char *port, const char *path,
                 long long from, int timeout, char err[PH_ERR_MAX])
{
    char ln[1024], range[48] = "", *req;
    size_t len, sent = 0;
    int count = 0;

    memset(h, 0, sizeof(*h));
    h->length = -1;
    err[0] = '\0';
    if ((h->fd = connect_to(host, port, timeout, err)) < 0) return -1;

    if (from > 0) snprintf(range, sizeof(range), "Range: bytes=%lld-\r\n", from);
    len = strlen(host) + strlen(port) + strlen(path) + 192;
    if ((req = malloc(len)) == NULL) { snprintf(err, PH_ERR_MAX, "out of memory"); goto fail; }
    len = (size_t)snprintf(req, len, "GET %s HTTP/1.0\r\nHost: %s:%s\r\n"
                           "User-Agent: PowerHonk\r\n%sConnection: close\r\n\r\n", path, host, port, range);
    while (sent < len) {
        ssize_t n = send(h->fd, req + sent, len - sent, MSG_NOSIGNAL);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { snprintf(err, PH_ERR_MAX, "network write failed: %s", strerror(errno)); break; }
        sent += (size_t)n;
    }
    free(req);
    if (sent < len) goto fail;

    if (line(h, ln, sizeof(ln), err)) goto fail;
    if (sscanf(ln, "HTTP/1.%*d %d", &h->status) != 1) {
        snprintf(err, PH_ERR_MAX, "not an HTTP server");
        goto fail;
    }
    for (;;) {
        char *v;
        if (line(h, ln, sizeof(ln), err)) goto fail;
        if (ln[0] == '\0') break;
        if (++count > 200) { snprintf(err, PH_ERR_MAX, "too many HTTP headers"); goto fail; }
        if ((v = strchr(ln, ':')) == NULL) continue;
        *v++ = '\0';
        while (*v == ' ' || *v == '\t') v++;
        if (strcasecmp(ln, "Content-Length") == 0) {
            char *e;
            h->length = strtoll(v, &e, 10);
            if (e == v || h->length < 0) { snprintf(err, PH_ERR_MAX, "bad Content-Length"); goto fail; }
        } else if (strcasecmp(ln, "Content-Type") == 0) {
            snprintf(h->type, sizeof(h->type), "%.*s", (int)sizeof(h->type) - 1, v);
        } else if (strcasecmp(ln, "Transfer-Encoding") == 0 && strcasecmp(v, "identity") != 0) {
            snprintf(err, PH_ERR_MAX, "unsupported transfer encoding");
            goto fail;
        }
    }
    if (from > 0 && h->status == 200) {
        snprintf(err, PH_ERR_MAX, "server cannot jump within this track");
        goto fail;
    }
    return 0;
fail:
    ph_http_close(h);
    return -1;
}

long ph_http_read(ph_http *h, void *out, size_t max, char err[PH_ERR_MAX])
{
    long n;
    if (h->length >= 0 && (long long)max > h->length - h->received)
        max = (size_t)(h->length - h->received);
    if (max == 0) return 0;
    if (h->pos < h->avail) {
        n = (long)(h->avail - h->pos < max ? h->avail - h->pos : max);
        memcpy(out, h->buf + h->pos, (size_t)n);
        h->pos += (size_t)n;
    } else {
        n = fill(h, out, max, err);
        if (n == 0 && h->length >= 0) {
            snprintf(err, PH_ERR_MAX, "connection lost before the end of the data");
            return -1;
        }
    }
    if (n > 0) h->received += n;
    return n;
}

void ph_http_close(ph_http *h)
{
    if (h->fd >= 0) close(h->fd);
    h->fd = -1;
}

char *ph_http_get(const char *host, const char *port, const char *path, int timeout,
                  size_t max, size_t *len, int *status, char err[PH_ERR_MAX])
{
    ph_http h;
    size_t cap = 16384, used = 0;
    char *buf = NULL, *bigger;
    long n;

    if (ph_http_open(&h, host, port, path, 0, timeout, err)) return NULL;
    if (h.length > (long long)max) { snprintf(err, PH_ERR_MAX, "reply too large"); goto fail; }
    if (h.length >= 0) cap = (size_t)h.length + 2;
    if ((buf = malloc(cap)) == NULL) { snprintf(err, PH_ERR_MAX, "out of memory"); goto fail; }
    while ((n = ph_http_read(&h, buf + used, cap - used - 1, err)) > 0) {
        used += (size_t)n;
        if (used > max) { snprintf(err, PH_ERR_MAX, "reply too large"); goto fail; }
        if (cap - used < 2) {
            if ((bigger = realloc(buf, cap * 2)) == NULL) { snprintf(err, PH_ERR_MAX, "out of memory"); goto fail; }
            buf = bigger;
            cap *= 2;
        }
    }
    if (n < 0) goto fail;
    buf[used] = '\0';
    *len = used;
    *status = h.status;
    ph_http_close(&h);
    return buf;
fail:
    free(buf);
    ph_http_close(&h);
    return NULL;
}
