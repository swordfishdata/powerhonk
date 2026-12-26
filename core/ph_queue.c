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
