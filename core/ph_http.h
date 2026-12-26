#ifndef PH_HTTP_H
#define PH_HTTP_H
#include <stddef.h>

#define PH_ERR_MAX 200

typedef struct ph_http {
    int fd;
    int status;
    long long length;           /* Content-Length, or -1 if not given */
    long long received;
    char type[64];              /* Content-Type */
    char buf[4096];
    size_t pos, avail;
} ph_http;

/* Plain HTTP GET. Speaks HTTP/1.0 so replies are never chunked and the
   connection closes at the end. Blocking: call off the main thread. The
   from is the byte to start at; a server that ignores it is an error. The
   timeout covers connecting and each wait for data, not the whole transfer.
   0 on success, -1 with a message in err. */
int ph_http_open(ph_http *h, const char *host, const char *port, const char *path,
                 long long from, int timeout_sec, char err[PH_ERR_MAX]);
/* Bytes read, 0 at the end, -1 on error (including a short body). */
long ph_http_read(ph_http *h, void *out, size_t max, char err[PH_ERR_MAX]);
void ph_http_close(ph_http *h);

/* Whole body into a malloc'd buffer with a trailing NUL. Fails above max. */
char *ph_http_get(const char *host, const char *port, const char *path, int timeout_sec,
                  size_t max, size_t *len, int *status, char err[PH_ERR_MAX]);
#endif
