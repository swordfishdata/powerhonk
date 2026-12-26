#include "ph_queue.h"
#include <stdlib.h>

void ph_shuffle(int *order, int n, int first)
{
    int i, from = 0;

    for (i = 0; i < n; i++) order[i] = i;
    if (first >= 0 && first < n) {
        order[0] = first;
        order[first] = 0;
        from = 1;
    }
    for (i = n - 1; i > from; i--) {
        int j = from + (int)(arc4random() % (unsigned)(i - from + 1)), t = order[i];
        order[i] = order[j];
        order[j] = t;
    }
}

int ph_next(int current, int n, int repeat, int skipped)
{
    if (n <= 0) return -1;
    if (repeat == PH_REPEAT_ONE && !skipped) return current;
    if (current + 1 < n) return current + 1;
    return repeat == PH_REPEAT_OFF ? -1 : 0;
}

int ph_move(int *order, int n, const char *picked, int to)
{
    int i, k = 0, changed = 0;

    for (i = 0; i < to && i < n; i++) if (!picked[i]) order[k++] = i;
    for (i = 0; i < n; i++) if (picked[i]) order[k++] = i;
    for (i = to < 0 ? 0 : to; i < n; i++) if (!picked[i]) order[k++] = i;
    for (i = 0; i < n; i++) changed |= order[i] != i;
    return changed;
}

void ph_listen_start(ph_listen *l)
{
    l->heard = 0;
    l->last = -1;
    l->announced = l->counted = 0;
}

void ph_listen_moved(ph_listen *l)
{
    l->last = -1;
}

int ph_listen_update(ph_listen *l, long played, int rate, long duration)
{
    double need = duration > 0 && duration < 480 ? duration / 2.0 : 240;
    int events = 0;

    if (l->last >= 0 && played > l->last) l->heard += (double)(played - l->last) / rate;
    l->last = played;
    if (!l->announced) { l->announced = 1; events |= PH_LISTEN_STARTED; }
    if (!l->counted && l->heard >= need) { l->counted = 1; events |= PH_LISTEN_COUNTS; }
    return events;
}
