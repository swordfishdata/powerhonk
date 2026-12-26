#include "ph_subsonic.h"
#include "ph_md5.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define API_VERSION "1.16.1"
#define MAX_REPLY (16 * 1024 * 1024)

static int copy(char *dst, size_t max, const char *src)
{
    if (strlen(src) >= max) return -1;
    strcpy(dst, src);
    return 0;
}

int ph_client_load(ph_client *c, const char *file, char err[PH_ERR_MAX])
{
    char ln[512], *p;
    FILE *f = fopen(file, "r");

    memset(c, 0, sizeof(*c));
    c->timeout = 15;
    if (f == NULL) { snprintf(err, PH_ERR_MAX, "cannot open %s", file); return -1; }
    while (fgets(ln, sizeof(ln), f)) {
        char *k = ln, *v, *e;
        int bad = 0;
        ln[strcspn(ln, "\r\n")] = '\0';
        while (isspace((unsigned char)*k)) k++;
        if (*k == '#' || *k == '\0' || (v = strchr(k, '=')) == NULL) continue;
        for (e = v; e > k && isspace((unsigned char)e[-1]); e--) ;
        *e = '\0';
        v++;
        while (isspace((unsigned char)*v)) v++;
        for (e = v + strlen(v); e > v && isspace((unsigned char)e[-1]); e--) ;
        *e = '\0';
        if (strcmp(k, "server") == 0) {
            if (strncmp(v, "http://", 7) == 0) v += 7;
            v[strcspn(v, "/")] = '\0';
            if ((p = strrchr(v, ':')) != NULL) *p++ = '\0';
            bad = copy(c->host, sizeof(c->host), v) || copy(c->port, sizeof(c->port), p ? p : "80");
        } else if (strcmp(k, "user") == 0) bad = copy(c->user, sizeof(c->user), v);
        else if (strcmp(k, "password") == 0) bad = copy(c->password, sizeof(c->password), v);
        if (bad) { snprintf(err, PH_ERR_MAX, "%s: %s is too long", file, k); fclose(f); return -1; }
    }
    fclose(f);
    if (!c->host[0] || !c->user[0] || !c->password[0]) {
        snprintf(err, PH_ERR_MAX, "%s: server, user and password must all be filled in", file);
        return -1;
    }
    return 0;
}

size_t ph_url_escape(const char *s, char *out, size_t max)
{
    static const char hex[] = "0123456789ABCDEF";
    size_t n = 0;
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        int plain = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
                 || c == '-' || c == '_' || c == '.' || c == '~';
        size_t need = plain ? 1 : 3;
        if (n + need < max) {
            if (plain) out[n] = (char)c;
            else { out[n] = '%'; out[n+1] = hex[c >> 4]; out[n+2] = hex[c & 15]; }
            out[n + need] = '\0';
        } else max = 0;                     /* full: only count from here */
        n += need;
    }
    if (n == 0 && max) out[0] = '\0';
    return n;
}

char *ph_client_path(const ph_client *c, const char *method, const char *params)
{
    unsigned char rnd[8];
    char salt[17], token[33], user[3 * sizeof(c->user)], both[sizeof(c->password) + sizeof(salt)];
    size_t len;
    char *path;
    FILE *f = fopen("/dev/urandom", "rb");
    int i, ok = f && fread(rnd, 1, sizeof(rnd), f) == sizeof(rnd);

    if (f) fclose(f);
    if (!ok) return NULL;
    for (i = 0; i < 8; i++) snprintf(salt + 2*i, 3, "%02x", rnd[i]);
    snprintf(both, sizeof(both), "%s%s", c->password, salt);
    ph_md5_hex(both, strlen(both), token);
    ph_url_escape(c->user, user, sizeof(user));
    if (params == NULL) params = "";
    len = strlen(method) + strlen(user) + strlen(params) + 160;
    if ((path = malloc(len)) == NULL) return NULL;
    snprintf(path, len, "/rest/%s.view?u=%s&t=%s&s=%s&v=" API_VERSION "&c=PowerHonk&f=json%s%s",
             method, user, token, salt, *params ? "&" : "", params);
    return path;
}

ph_json_doc *ph_client_call(const ph_client *c, const char *method, const char *params,
                            const ph_json **body, char err[PH_ERR_MAX])
{
    char *path = ph_client_path(c, method, params), *reply;
    const ph_json *r, *e;
    ph_json_doc *doc;
    size_t len;
    int status;

    *body = NULL;
    if (path == NULL) { snprintf(err, PH_ERR_MAX, "cannot build request"); return NULL; }
    reply = ph_http_get(c->host, c->port, path, c->timeout, MAX_REPLY, &len, &status, err);
    free(path);
    if (reply == NULL) return NULL;
    if (status != 200) { free(reply); snprintf(err, PH_ERR_MAX, "server answered HTTP %d", status); return NULL; }
    doc = ph_json_parse(reply, len);
    r = ph_json_get(ph_json_root(doc), "subsonic-response");
    if (r == NULL) {
        snprintf(err, PH_ERR_MAX, "not a Subsonic reply");
    } else if (strcmp(ph_json_str(r, "status", ""), "ok") != 0) {
        e = ph_json_get(r, "error");
        snprintf(err, PH_ERR_MAX, "%.150s (error %ld)", ph_json_str(e, "message", "request failed"),
                 ph_json_int(e, "code", 0));
    } else {
        *body = r;
        return doc;
    }
    ph_json_free(doc);
    return NULL;
}
