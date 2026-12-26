#ifndef PH_AUDIO_H
#define PH_AUDIO_H
#include <stdint.h>
/* Default output device through an AudioUnit, native-endian 16-bit stereo. */
typedef void (*ph_audio_fn)(void *ctx, int16_t *out, long frames);
typedef struct ph_audio ph_audio;
/* On failure returns NULL with a CoreAudio status in *code. */
ph_audio *ph_audio_start(int rate, ph_audio_fn fn, void *ctx, long *code);
void ph_audio_volume(ph_audio *a, float volume);     /* 0 to 1 */
/* Hardware buffer in frames, its size before we changed it, and how often the
   system reported missing a deadline. */
void ph_audio_info(const ph_audio *a, long *frames, long *before, long *overloads);
void ph_audio_stop(ph_audio *a);
#endif
