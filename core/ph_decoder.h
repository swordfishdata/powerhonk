#ifndef PH_DECODER_H
#define PH_DECODER_H
#include "ph_http.h"
#include <stdint.h>

/* Source of compressed bytes: count read, 0 at the end, -1 on error. */
typedef long (*ph_read_fn)(void *ctx, void *out, size_t max);

typedef struct ph_decoder ph_decoder;

/* Detects MP3 or FLAC from the data and decodes it as it arrives, without
   seeking. Output is always native-endian interleaved 16-bit stereo. */
ph_decoder *ph_decoder_open(ph_read_fn read, void *ctx, char err[PH_ERR_MAX]);
int ph_decoder_rate(const ph_decoder *d);
/* Frames written, 0 at the end, -1 if the source failed. */
long ph_decoder_read(ph_decoder *d, int16_t *out, long frames);
void ph_decoder_close(ph_decoder *d);
#endif
