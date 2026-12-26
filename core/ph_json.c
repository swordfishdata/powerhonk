#include "ph_json.h"
#include <limits.h>
#include <stdlib.h>
#include <string.h>

#define MAX_DEPTH 64
#define CHUNK 512

typedef struct chunk { struct chunk *next; int used; ph_json nodes[CHUNK]; } chunk;
struct ph_json_doc { char *buf; chunk *chunks; ph_json *root; };
typedef struct { char *p, *end; ph_json_doc *doc; } parser;

static ph_json *node(ph_json_doc *d)
{
    chunk *c = d->chunks;
    ph_json *n;
    if (c == NULL || c->used == CHUNK) {
        c = malloc(sizeof(*c));
        if (c == NULL) return NULL;
        c->used = 0;
        c->next = d->chunks;
        d->chunks = c;
    }
    n = &c->nodes[c->used++];
    memset(n, 0, sizeof(*n));
    return n;
}

static void skip(parser *s)
{
    while (s->p < s->end && (*s->p == ' ' || *s->p == '\t' || *s->p == '\n' || *s->p == '\r'))
        s->p++;
}

static int hex4(parser *s, unsigned *out)
{
    unsigned v = 0;
    int i;
    if (s->end - s->p < 4) return 0;
    for (i = 0; i < 4; i++) {
        char c = *s->p++;
        v <<= 4;
        if (c >= '0' && c <= '9') v |= (unsigned)(c - '0');
        else if (c >= 'a' && c <= 'f') v |= (unsigned)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v |= (unsigned)(c - 'A' + 10);
        else return 0;
    }
    *out = v;
    return 1;
}

static char *utf8(char *w, unsigned u)
{
    if (u < 0x80) *w++ = (char)u;
    else if (u < 0x800) { *w++ = (char)(0xC0 | u >> 6); *w++ = (char)(0x80 | (u & 63)); }
    else if (u < 0x10000) {
        *w++ = (char)(0xE0 | u >> 12); *w++ = (char)(0x80 | (u >> 6 & 63)); *w++ = (char)(0x80 | (u & 63));
    } else {
        *w++ = (char)(0xF0 | u >> 18); *w++ = (char)(0x80 | (u >> 12 & 63));
        *w++ = (char)(0x80 | (u >> 6 & 63)); *w++ = (char)(0x80 | (u & 63));
    }
    return w;
}

/* Unescapes in place: output is never longer than input. */
static char *string(parser *s)
{
    char *start, *w;
    if (s->p >= s->end || *s->p != '"') return NULL;
    start = w = ++s->p;
    while (s->p < s->end) {
        char c = *s->p++;
        if (c == '"') { *w = '\0'; return start; }
        if ((unsigned char)c < 0x20) return NULL;
        if (c != '\\') { *w++ = c; continue; }
        if (s->p >= s->end) return NULL;
        c = *s->p++;
        switch (c) {
        case '"': case '\\': case '/': *w++ = c; break;
        case 'b': *w++ = '\b'; break;
        case 'f': *w++ = '\f'; break;
        case 'n': *w++ = '\n'; break;
        case 'r': *w++ = '\r'; break;
        case 't': *w++ = '\t'; break;
        case 'u': {
            unsigned u, lo;
            if (!hex4(s, &u)) return NULL;
            if (u >= 0xD800 && u < 0xDC00 && s->end - s->p >= 6 && s->p[0] == '\\' && s->p[1] == 'u') {
                char *save = s->p;
                s->p += 2;
                if (!hex4(s, &lo)) return NULL;
                if (lo >= 0xDC00 && lo < 0xE000) u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00);
                else s->p = save;
            }
            /* lone surrogates and embedded NULs become U+FFFD */
            if (u == 0 || (u >= 0xD800 && u < 0xE000)) u = 0xFFFD;
            w = utf8(w, u);
            break;
        }
        default: return NULL;
        }
    }
    return NULL;
}

static int digits(parser *s)
{
    char *start = s->p;
    while (s->p < s->end && *s->p >= '0' && *s->p <= '9') s->p++;
    return s->p > start;
}

static int number(parser *s, double *out)
{
    char *start = s->p;
    if (*s->p == '-') s->p++;
    if (!digits(s)) return 0;
    if (s->p < s->end && *s->p == '.') { s->p++; if (!digits(s)) return 0; }
    if (s->p < s->end && (*s->p == 'e' || *s->p == 'E')) {
        s->p++;
        if (s->p < s->end && (*s->p == '+' || *s->p == '-')) s->p++;
        if (!digits(s)) return 0;
    }
    *out = strtod(start, NULL);     /* buf is NUL-terminated */
    return 1;
}

static int literal(parser *s, const char *word)
{
    size_t n = strlen(word);
    if ((size_t)(s->end - s->p) < n || memcmp(s->p, word, n) != 0) return 0;
    s->p += n;
    return 1;
}

static ph_json *value(parser *s, int depth)
{
    ph_json *n;
    skip(s);
    if (s->p >= s->end || depth > MAX_DEPTH || (n = node(s->doc)) == NULL) return NULL;
    switch (*s->p) {
    case '"':
        n->type = PH_STRING;
        return (n->str = string(s)) ? n : NULL;
    case 't': n->type = PH_TRUE;  return literal(s, "true") ? n : NULL;
    case 'f': n->type = PH_FALSE; return literal(s, "false") ? n : NULL;
    case 'n': n->type = PH_NULL;  return literal(s, "null") ? n : NULL;
    case '{': case '[': {
        int obj = *s->p == '{';
        char close = obj ? '}' : ']';
        ph_json **link = &n->child;
        n->type = obj ? PH_OBJECT : PH_ARRAY;
        s->p++;
        skip(s);
        if (s->p < s->end && *s->p == close) { s->p++; return n; }
        for (;;) {
            char *key = NULL;
            ph_json *c;
            if (obj) {
                skip(s);
                if ((key = string(s)) == NULL) return NULL;
                skip(s);
                if (s->p >= s->end || *s->p++ != ':') return NULL;
            }
            if ((c = value(s, depth + 1)) == NULL) return NULL;
            c->key = key;
            *link = c;
            link = &c->next;
            skip(s);
            if (s->p >= s->end) return NULL;
            if (*s->p == close) { s->p++; return n; }
            if (*s->p++ != ',') return NULL;
        }
    }
    default:
        n->type = PH_NUMBER;
        return number(s, &n->num) ? n : NULL;
    }
}

ph_json_doc *ph_json_parse(char *buf, size_t len)
{
    parser s;
    ph_json_doc *d = calloc(1, sizeof(*d));
    if (d == NULL) { free(buf); return NULL; }
    d->buf = buf;
    buf[len] = '\0';
    s.p = buf; s.end = buf + len; s.doc = d;
    d->root = value(&s, 0);
    skip(&s);
    if (d->root == NULL || s.p != s.end) { ph_json_free(d); return NULL; }
    return d;
}

const ph_json *ph_json_root(const ph_json_doc *d) { return d ? d->root : NULL; }

void ph_json_free(ph_json_doc *d)
{
    chunk *c;
    if (d == NULL) return;
    while ((c = d->chunks) != NULL) { d->chunks = c->next; free(c); }
    free(d->buf);
    free(d);
}

const ph_json *ph_json_get(const ph_json *obj, const char *key)
{
    const ph_json *c;
    if (obj == NULL || obj->type != PH_OBJECT) return NULL;
    for (c = obj->child; c; c = c->next)
        if (strcmp(c->key, key) == 0) return c;
    return NULL;
}

const char *ph_json_str(const ph_json *obj, const char *key, const char *fallback)
{
    const ph_json *n = ph_json_get(obj, key);
    return n && n->type == PH_STRING ? n->str : fallback;
}

long ph_json_int(const ph_json *obj, const char *key, long fallback)
{
    const ph_json *n = ph_json_get(obj, key);
    if (n == NULL || n->type != PH_NUMBER) return fallback;
    /* long is 32 bits on the target: clamp instead of overflowing */
    if (n->num >= 2147483647.0) return 2147483647L;
    if (n->num <= -2147483647.0) return -2147483647L;
    return (long)n->num;
}
