#ifndef PH_JSON_H
#define PH_JSON_H
#include <stddef.h>

typedef enum { PH_NULL, PH_FALSE, PH_TRUE, PH_NUMBER, PH_STRING, PH_ARRAY, PH_OBJECT } ph_json_type;

typedef struct ph_json {
    ph_json_type type;
    const char *key;            /* set when the parent is an object */
    const char *str;            /* PH_STRING, UTF-8 */
    double num;                 /* PH_NUMBER */
    struct ph_json *child, *next;
} ph_json;

typedef struct ph_json_doc ph_json_doc;

/* Takes ownership of buf (malloc'd, len bytes plus one spare for a NUL) and
   parses it in place; strings point into it. NULL on malformed input or out of
   memory, with buf freed. */
ph_json_doc *ph_json_parse(char *buf, size_t len);
const ph_json *ph_json_root(const ph_json_doc *doc);
void ph_json_free(ph_json_doc *doc);

/* All accept NULL nodes, so lookups can be chained. */
const ph_json *ph_json_get(const ph_json *obj, const char *key);
const char *ph_json_str(const ph_json *obj, const char *key, const char *fallback);
long ph_json_int(const ph_json *obj, const char *key, long fallback);
#endif
