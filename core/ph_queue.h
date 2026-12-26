#ifndef PH_QUEUE_H
#define PH_QUEUE_H

/* Fills order with 0..n-1 in random order. first, unless -1, comes first. */
void ph_shuffle(int *order, int n, int first);

enum { PH_REPEAT_OFF, PH_REPEAT_ALL, PH_REPEAT_ONE };

/* The index that follows current out of n, or -1 to stop. Skipping by hand leaves
   a repeated track, and then goes round like PH_REPEAT_ALL. */
int ph_next(int current, int n, int repeat, int skipped);

/* Fills order with 0..n-1 after moving the rows marked in picked, together and in
   their own order, to just before row to (n for the end). Returns 0 if that
   changes nothing. */
int ph_move(int *order, int n, const char *picked, int to);

/* Decides when a play is reported to the server. It counts once half the track,
   or four minutes, has actually been heard; skipping ahead does not add up. */
typedef struct ph_listen {
    double heard;               /* seconds */
    long last;                  /* position at the last update, -1 unknown */
    int announced, counted;
} ph_listen;

enum { PH_LISTEN_STARTED = 1, PH_LISTEN_COUNTS = 2 };

void ph_listen_start(ph_listen *l);     /* a new play */
void ph_listen_moved(ph_listen *l);     /* a jump within the same play */

/* played is the position in frames, duration in seconds (0 if unknown).
   Returns the events that just happened; each happens once per play. */
int ph_listen_update(ph_listen *l, long played, int rate, long duration);
#endif
