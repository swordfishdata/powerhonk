#ifndef PH_PLAYER_H
#define PH_PLAYER_H
#include "ph_subsonic.h"
#include <stdint.h>

/* Streams one track: a worker thread downloads and decodes into a ring buffer
   holding several seconds of PCM, and an audio callback drains it. */
typedef struct ph_player ph_player;

typedef struct ph_player_status {
    long played;                /* frames since the start of the track */
    long buffered;              /* frames */
    long underruns;             /* render calls that ran dry mid-track */
    int loaded;                 /* the whole track is decoded, or it failed */
    int finished;               /* loaded, and everything has been played */
    int failed;                 /* message in error; stable once loaded */
    char error[PH_ERR_MAX];
} ph_player_status;

/* Blocks while connecting and reading the first audio. suffix is the file type
   Navidrome reports; anything but MP3 or FLAC is converted to MP3 by the server.
   NULL asks for the original file. start is where to begin, in seconds, and
   duration the track's length, needed only when start is not 0. */
ph_player *ph_player_open(const ph_client *c, const char *id, const char *suffix,
                          long start, long duration, char err[PH_ERR_MAX]);
int ph_player_rate(const ph_player *p);
/* For the audio thread: never blocks, locks or allocates. Always fills out
   with stereo frames, using silence when there is no data. */
void ph_player_render(ph_player *p, int16_t *out, long frames);
/* Makes render carry on with next, to the sample, once p has ended. Both must
   have the same rate. next must outlive any render call on p. */
void ph_player_set_next(ph_player *p, ph_player *next);
void ph_player_get_status(const ph_player *p, ph_player_status *s);
/* Stop the audio output first. */
void ph_player_close(ph_player *p);
#endif
