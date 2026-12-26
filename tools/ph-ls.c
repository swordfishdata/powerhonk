/* ph-ls [-c conf]            list every album
   ph-ls [-c conf] ALBUM-ID   list an album's tracks
   Runs on both Linux and the iMac to exercise the core. */
#include "../core/ph_subsonic.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

#define PAGE 500

static double now(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec + tv.tv_usec / 1e6;
}

int main(int argc, char **argv)
{
    const char *conf = "navidrome.conf", *album = NULL;
    char err[PH_ERR_MAX], params[512], id[300];
    const ph_json *body, *it;
    ph_json_doc *doc;
    ph_client c;
    long total = 0, got;
    double t0;
    int i;

    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-c") == 0 && i + 1 < argc) conf = argv[++i];
        else album = argv[i];
    }
    if (ph_client_load(&c, conf, err)) goto fail;
    t0 = now();
    if ((doc = ph_client_call(&c, "ping", NULL, &body, err)) == NULL) goto fail;
    printf("connected to %s %s\n", ph_json_str(body, "type", "server"), ph_json_str(body, "serverVersion", ""));
    ph_json_free(doc);

    if (album) {
        const ph_json *a;
        ph_url_escape(album, id, sizeof(id));
        snprintf(params, sizeof(params), "id=%s", id);
        if ((doc = ph_client_call(&c, "getAlbum", params, &body, err)) == NULL) goto fail;
        a = ph_json_get(body, "album");
        printf("%s - %s\n", ph_json_str(a, "artist", "?"), ph_json_str(a, "name", "?"));
        it = ph_json_get(a, "song");
        for (it = it ? it->child : NULL; it; it = it->next) {
            long d = ph_json_int(it, "duration", 0);
            printf("%3ld. %s (%ld:%02ld, %s %ld kbps)\n", ph_json_int(it, "track", 0),
                   ph_json_str(it, "title", "?"), d / 60, d % 60,
                   ph_json_str(it, "suffix", "?"), ph_json_int(it, "bitRate", 0));
        }
        ph_json_free(doc);
        return 0;
    }
    do {
        snprintf(params, sizeof(params), "type=alphabeticalByArtist&size=%d&offset=%ld", PAGE, total);
        if ((doc = ph_client_call(&c, "getAlbumList2", params, &body, err)) == NULL) goto fail;
        it = ph_json_get(ph_json_get(body, "albumList2"), "album");
        got = 0;
        for (it = it ? it->child : NULL; it; it = it->next, got++)
            printf("%s  %s - %s\n", ph_json_str(it, "id", "?"),
                   ph_json_str(it, "artist", "?"), ph_json_str(it, "name", "?"));
        total += got;
        ph_json_free(doc);
    } while (got == PAGE);
    printf("%ld albums in %.2f s\n", total, now() - t0);
    return 0;
fail:
    fprintf(stderr, "ph-ls: %s\n", err);
    return 1;
}
