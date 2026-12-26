#ifndef PH_SUBSONIC_H
#define PH_SUBSONIC_H
#include "ph_http.h"
#include "ph_json.h"

typedef struct ph_client {
    char host[256], port[8];
    char user[128], password[128];
    int timeout;                /* seconds */
} ph_client;

/* server is "host", "host:port" or an http:// URL. -1 if anything is empty or
   too long, or the server needs https. */
int ph_client_set(ph_client *c, const char *server, const char *user, const char *password);

/* Reads "server = host:port", "user = ..." and "password = ..." lines. */
int ph_client_load(ph_client *c, const char *file, char err[PH_ERR_MAX]);

/* Percent-encodes s for a query value. Returns the length needed, like
   snprintf. */
size_t ph_url_escape(const char *s, char *out, size_t max);

/* malloc'd request path with fresh token authentication. params is NULL or
   already escaped, e.g. "id=42&size=10". */
char *ph_client_path(const ph_client *c, const char *method, const char *params);

/* Calls a JSON method. Returns the document and points *body at the
   "subsonic-response" object; NULL with err set on any failure, including one
   reported by the server. */
ph_json_doc *ph_client_call(const ph_client *c, const char *method, const char *params,
                            const ph_json **body, char err[PH_ERR_MAX]);
#endif
