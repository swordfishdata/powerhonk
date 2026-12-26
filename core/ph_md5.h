#ifndef PH_MD5_H
#define PH_MD5_H
#include <stddef.h>
/* Lowercase hex MD5 of data. Subsonic token authentication needs it. */
void ph_md5_hex(const void *data, size_t len, char out[33]);
#endif
