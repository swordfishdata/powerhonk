#ifndef PH_DECODER_H
#define PH_DECODER_H
#include "ph_http.h"
#include <stdint.h>

/* Source of compressed bytes: count read, 0 at the end, -1 on error. */
typedef long (*ph_read_fn)(void *ctx, void *out, size_t max);

typedef struct ph_decoder ph_decoder;

/* Detects MP3 or FLAC from the data and decodes it as it arrives, without
   seeking. Silence that LAME says it added to an MP3 is removed, so that tracks
   can join without a gap. Output is always native-endian interleaved 16-bit stereo. */
ph_decoder *ph_decoder_open(ph_read_fn read, void *ctx, char err[PH_ERR_MAX]);
int ph_decoder_rate(const ph_decoder *d);
/* Frames written, 0 at the end, -1 if the source failed. */
long ph_decoder_read(ph_decoder *d, int16_t *out, long frames);

/* Repositions the source to an absolute byte offset; 0 on success. */
typedef int (*ph_seek_fn)(void *ctx, long long offset);

/* Like ph_decoder_open, but starts at a time. length is the file size and
   duration the track's length in seconds. FLAC is exact; MP3 uses the VBR index
   if the file has one and otherwise assumes a steady bit rate. */
ph_decoder *ph_decoder_open_at(ph_read_fn read, ph_seek_fn seek, void *ctx, long long length,
                               double start, double duration, char err[PH_ERR_MAX]);
void ph_decoder_close(ph_decoder *d);
#endif
