/* Core tests. Self-contained (forks its own loopback server), so the same
   program runs on Linux and, big-endian, on the iMac. */
#include "../core/ph_md5.h"
#include "../core/ph_queue.h"
#include "../core/ph_subsonic.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int checks, failures;
#define CHECK(x) do { checks++; if (!(x)) { failures++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)

static ph_json_doc *parse(const char *s)
{
    size_t n = strlen(s);
    char *b = malloc(n + 1);
    memcpy(b, s, n);
    return ph_json_parse(b, n);
}

static void test_md5(void)
{
    char h[33], a[130];
    static const struct { int n; const char *hex; } edge[] = {  /* padding boundaries */
        {55, "ef1772b6dff9a122358552954ad0df65"}, {56, "3b0c8ac703f828b04c6c197006d17218"},
        {63, "b06521f39153d618550606be297466d5"}, {64, "014842d480b571495a4a0363793f7367"},
        {119, "8a7bd0732ed6a28ce75f6dabc90e1613"}, {120, "5f61c0ccad4cac44c75ff505e1f1e537"} };
    unsigned i;
    ph_md5_hex("", 0, h);    CHECK(!strcmp(h, "d41d8cd98f00b204e9800998ecf8427e"));
    ph_md5_hex("abc", 3, h); CHECK(!strcmp(h, "900150983cd24fb0d6963f7d28e17f72"));
    ph_md5_hex("sesamec19b2d", 12, h);      /* example in the Subsonic API docs */
    CHECK(!strcmp(h, "26719a1196d2a940705a59634eb18eab"));
    memset(a, 'a', sizeof(a));
    for (i = 0; i < sizeof(edge) / sizeof(edge[0]); i++) {
        ph_md5_hex(a, (size_t)edge[i].n, h);
        CHECK(!strcmp(h, edge[i].hex));
    }
}

static void test_json(void)
{
    static const char *bad[] = { "", "{", "[1,]", "{\"a\"}", "{\"a\":}", "{a:1}", "\"abc", "\"\\u12", "\"\\x\"",
        "tru", "1 2", "-", "1.", "1e", "[1 2]", "{\"a\":1,}", "\"\n\"", "]", "nan", "{\"a\":\"b" };
    char deep[400];
    const ph_json *r, *n;
    ph_json_doc *d;
    unsigned i;

    d = parse(" {\"s\":\"a\\\"\\\\\\/\\n\\u00e9\\u20ac\\ud83d\\ude00\",\"n\":-12.5e1,\"t\":true,"
              "\"list\":[1,\"two\",null,{}],\"o\":{\"x\":7},\"big\":99999999999,\"lone\":\"\\ud800x\",\"e\":[]} ");
    r = ph_json_root(d);
    CHECK(r && r->type == PH_OBJECT);
    CHECK(!strcmp(ph_json_str(r, "s", ""), "a\"\\/\n\xc3\xa9\xe2\x82\xac\xf0\x9f\x98\x80"));
    CHECK(ph_json_int(r, "n", 0) == -125);
    CHECK((n = ph_json_get(r, "t")) && n->type == PH_TRUE);
    CHECK((n = ph_json_get(r, "list")) && n->child->next->type == PH_STRING
          && n->child->next->next->type == PH_NULL && !n->child->next->next->next->next);
    CHECK(ph_json_int(ph_json_get(r, "o"), "x", 0) == 7);
    CHECK(ph_json_int(r, "big", 0) == 2147483647L);
    CHECK(!strcmp(ph_json_str(r, "lone", ""), "\xef\xbf\xbdx"));
    CHECK((n = ph_json_get(r, "e")) && n->type == PH_ARRAY && !n->child);
    CHECK(ph_json_int(r, "s", 5) == 5 && ph_json_str(r, "missing", NULL) == NULL);
    CHECK(ph_json_get(NULL, "x") == NULL);
    ph_json_free(d);
    for (i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
        d = parse(bad[i]);
        if (d) printf("accepted: %s\n", bad[i]);
        CHECK(d == NULL);
        ph_json_free(d);
    }
    memset(deep, '[', 300); deep[300] = '\0';
    CHECK(parse(deep) == NULL);
}

static void test_client(void)
{
    char out[64], small[5], err[PH_ERR_MAX], file[] = "/tmp/phtestXXXXXX", *p, *q, tok[33], both[64];
    ph_client c;
    int fd = mkstemp(file);
    FILE *f = fdopen(fd, "w");

    CHECK(ph_url_escape("AC/DC & caf\xc3\xa9", out, sizeof(out)) == 25);
    CHECK(!strcmp(out, "AC%2FDC%20%26%20caf%C3%A9"));
    CHECK(ph_url_escape("abc&", small, sizeof(small)) == 6 && !strcmp(small, "abc"));
    CHECK(ph_url_escape("", out, sizeof(out)) == 0 && out[0] == '\0');

    fputs("# comment\nserver = http://10.0.0.5:4533/\r\n user=a b\npassword = p=w#d \n", f);
    fclose(f);
    CHECK(ph_client_load(&c, file, err) == 0);
    CHECK(!strcmp(c.host, "10.0.0.5") && !strcmp(c.port, "4533"));
    CHECK(!strcmp(c.user, "a b") && !strcmp(c.password, "p=w#d"));
    p = ph_client_path(&c, "getAlbum", "id=1");
    q = ph_client_path(&c, "getAlbum", "id=1");
    CHECK(p && q && strcmp(p, q) != 0);         /* fresh salt each time */
    CHECK(p && strstr(p, "/rest/getAlbum.view?u=a%20b&t=") == p && strstr(p, "&f=json&id=1"));
    CHECK(p && !strstr(p, "p=w#d"));
    if (p) {
        snprintf(both, sizeof(both), "p=w#d%.16s", strstr(p, "&s=") + 3);
        ph_md5_hex(both, strlen(both), tok);
        CHECK(!strncmp(strstr(p, "&t=") + 3, tok, 32));
    }
    free(p); free(q);
    f = fopen(file, "w"); fputs("server=x\nuser=\n", f); fclose(f);
    CHECK(ph_client_load(&c, file, err) == -1);
    CHECK(ph_client_set(&c, "music.local", "u", "p") == 0 && !strcmp(c.port, "80"));
    CHECK(ph_client_set(&c, "https://x", "u", "p") == -1 && ph_client_set(&c, "x", "", "p") == -1);
    unlink(file);
    CHECK(ph_client_load(&c, file, err) == -1);
}

static const struct { const char *path, *reply; } routes[] = {
    {"/ok",      "HTTP/1.0 200 OK\r\ncontent-length: 5\r\nContent-Type: text/plain\r\n\r\nhelloEXTRA"},
    {"/nolen",   "HTTP/1.1 200 OK\r\n\r\nuntil close"},
    {"/short",   "HTTP/1.0 200 OK\r\nContent-Length: 50\r\n\r\ncut"},
    {"/chunked", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n"},
    {"/junk",    "SSH-2.0-nope\r\n"},
    {"/huge",    "HTTP/1.0 200 OK\r\nContent-Length: 99999999999\r\n\r\n"},
    {"/neg",     "HTTP/1.0 200 OK\r\nContent-Length: -4\r\n\r\nabcd"},
    {"/rest/ping.view",  "HTTP/1.0 200 OK\r\n\r\n{\"subsonic-response\":{\"status\":\"ok\",\"type\":\"mock\"}}"},
    {"/rest/deny.view",  "HTTP/1.0 200 OK\r\n\r\n{\"subsonic-response\":{\"status\":\"failed\",\"error\":{\"code\":40,\"message\":\"Wrong username or password\"}}}"},
    {"/rest/html.view",  "HTTP/1.0 200 OK\r\n\r\n<html>"},
    {"/rest/gone.view",  "HTTP/1.0 404 Not Found\r\n\r\n{}"},
};

static void serve(int s)
{
    for (;;) {
        char req[2048];
        size_t n = 0;
        unsigned i;
        int c = accept(s, NULL, NULL);
        if (c < 0) _exit(1);
        for (;;) {
            ssize_t r = read(c, req + n, sizeof(req) - 1 - n);
            if (r <= 0) break;
            n += (size_t)r;
            req[n] = '\0';
            if (strstr(req, "\r\n\r\n")) break;
        }
        req[n] = '\0';
        for (i = 0; i < sizeof(routes) / sizeof(routes[0]); i++) {
            size_t k = strlen(routes[i].path);
            if (n > 4 + k && !strncmp(req + 4, routes[i].path, k) && (req[4 + k] == ' ' || req[4 + k] == '?'))
                if (write(c, routes[i].reply, strlen(routes[i].reply)) < 0) _exit(1);
        }
        if (strstr(req, "/stall")) sleep(3);
        close(c);
    }
}

static void test_http(void)
{
    struct sockaddr_in a;
    socklen_t al = sizeof(a);
    int s = socket(AF_INET, SOCK_STREAM, 0), status = 0;
    char err[PH_ERR_MAX], *b, port[8];
    const ph_json *body;
    ph_json_doc *d;
    ph_client c;
    size_t len = 0;
    time_t t;
    pid_t pid;

    memset(&a, 0, sizeof(a));
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(s, (struct sockaddr *)&a, sizeof(a)) || listen(s, 8)
        || getsockname(s, (struct sockaddr *)&a, &al)) { CHECK(!"loopback server"); return; }
    fflush(stdout);
    if ((pid = fork()) == 0) serve(s);
    close(s);
    snprintf(port, sizeof(port), "%d", ntohs(a.sin_port));
#define GET(path, max) ph_http_get("127.0.0.1", port, path, 1, max, &len, &status, err)
    b = GET("/ok", 100);     CHECK(b && len == 5 && status == 200 && !strcmp(b, "hello")); free(b);
    b = GET("/ok", 3);       CHECK(!b); free(b);
    b = GET("/nolen", 100);  CHECK(b && !strcmp(b, "until close")); free(b);
    b = GET("/nolen", 5);    CHECK(!b); free(b);
    b = GET("/short", 100);  CHECK(!b && strstr(err, "connection lost")); free(b);
    b = GET("/chunked", 99); CHECK(!b && strstr(err, "transfer encoding")); free(b);
    b = GET("/junk", 100);   CHECK(!b); free(b);
    b = GET("/huge", 100);   CHECK(!b && strstr(err, "too large")); free(b);
    b = GET("/neg", 100);    CHECK(!b); free(b);
    b = GET("/empty", 100);  CHECK(!b); free(b);
    t = time(NULL);
    b = GET("/stall", 100);  CHECK(!b && strstr(err, "timed out") && time(NULL) - t < 3); free(b);

    memset(&c, 0, sizeof(c));
    strcpy(c.host, "127.0.0.1"); strcpy(c.port, port); strcpy(c.user, "u"); strcpy(c.password, "p");
    c.timeout = 5;
    d = ph_client_call(&c, "ping", NULL, &body, err);
    CHECK(d && !strcmp(ph_json_str(body, "type", ""), "mock")); ph_json_free(d);
    CHECK(!ph_client_call(&c, "deny", NULL, &body, err) && !strcmp(err, "Wrong username or password (error 40)"));
    CHECK(!ph_client_call(&c, "html", NULL, &body, err) && !body);
    CHECK(!ph_client_call(&c, "gone", NULL, &body, err) && strstr(err, "404"));
    kill(pid, SIGKILL);
    waitpid(pid, NULL, 0);
    b = GET("/ok", 100);     CHECK(!b && strstr(err, "cannot connect")); free(b);
}

static void test_shuffle(void)
{
    int order[200], seen[200], counts[5] = {0}, n, k, i, bad = 0, moved = 0;

    for (n = 0; n <= 200; n += n < 5 ? 1 : 39)
        for (k = -1; k < n; k++) {
            memset(seen, 0, sizeof(seen));
            ph_shuffle(order, n, k);
            for (i = 0; i < n; i++) {
                if (order[i] < 0 || order[i] >= n || seen[order[i]]++) bad++;
                moved += order[i] != i;
            }
            if (k >= 0 && order[0] != k) bad++;
        }
    CHECK(bad == 0 && moved > 0);
    for (i = 0; i < 10000; i++) { ph_shuffle(order, 5, 3); counts[order[1]]++; }
    CHECK(counts[3] == 0);
    for (i = 0; i < 5; i++) CHECK(i == 3 || (counts[i] > 2200 && counts[i] < 2800));     /* even */
}

static int moves_to(const char *picked, int to, const char *want)
{
    char flags[10] = "", got[10];
    int order[10], n = (int)strlen(picked), i, changed;

    for (i = 0; i < n; i++) flags[i] = picked[i] == 'x';
    changed = ph_move(order, n, flags, to);
    for (i = 0; i < n; i++) got[i] = (char)('0' + order[i]);
    got[n] = '\0';
    return !strcmp(got, want) && changed == (strcmp(want, "01234") != 0);
}

static void test_move(void)
{
    CHECK(moves_to("x....", 5, "12340"));
    CHECK(moves_to("....x", 0, "40123"));
    CHECK(moves_to("x.x..", 4, "13024"));
    CHECK(moves_to(".x.x.", 2, "01324"));
    CHECK(moves_to(".x...", 1, "01234"));       /* onto itself, either edge */
    CHECK(moves_to(".x...", 2, "01234"));
    CHECK(moves_to("xxxxx", 3, "01234"));
}

static void test_next(void)
{
    CHECK(ph_next(0, 3, PH_REPEAT_OFF, 0) == 1 && ph_next(2, 3, PH_REPEAT_OFF, 0) == -1);
    CHECK(ph_next(2, 3, PH_REPEAT_OFF, 1) == -1);
    CHECK(ph_next(1, 3, PH_REPEAT_ALL, 0) == 2 && ph_next(2, 3, PH_REPEAT_ALL, 0) == 0);
    CHECK(ph_next(2, 3, PH_REPEAT_ONE, 0) == 2 && ph_next(0, 1, PH_REPEAT_ALL, 0) == 0);
    CHECK(ph_next(1, 3, PH_REPEAT_ONE, 1) == 2 && ph_next(2, 3, PH_REPEAT_ONE, 1) == 0);
    CHECK(ph_next(0, 0, PH_REPEAT_ALL, 0) == -1);
}

/* Plays from one second to another in quarter seconds; returns when it counted. */
static double listen_to(ph_listen *l, double from, double to, long duration, int *events)
{
    double t, when = -1;
    for (t = from; t <= to; t += 0.25) {
        int e = ph_listen_update(l, (long)(t * 44100), 44100, duration);
        if (e & PH_LISTEN_STARTED) events[0]++;
        if (e & PH_LISTEN_COUNTS) { events[1]++; when = t; }
    }
    return when;
}

static void test_listen(void)
{
    ph_listen l;
    int e[2] = {0, 0};

    ph_listen_start(&l);
    CHECK(listen_to(&l, 0, 200, 200, e) == 100 && e[0] == 1 && e[1] == 1);
    ph_listen_start(&l);                    /* long tracks: four minutes */
    CHECK(listen_to(&l, 0, 3600, 3600, e) == 240 && e[0] == 2 && e[1] == 2);
    ph_listen_start(&l);                    /* jumping to the end is not listening */
    listen_to(&l, 0, 10, 200, e);
    ph_listen_moved(&l);
    listen_to(&l, 180, 200, 200, e);
    CHECK(e[0] == 3 && e[1] == 2);
    ph_listen_moved(&l);                    /* but what was heard adds up, once */
    CHECK(listen_to(&l, 0, 200, 200, e) == 70 && e[0] == 3 && e[1] == 3);
    ph_listen_start(&l);                    /* paused: no progress */
    ph_listen_update(&l, 0, 44100, 0);
    ph_listen_update(&l, 0, 44100, 0);
    CHECK(l.heard == 0 && !l.counted);
}

int main(void)
{
    test_md5();
    test_json();
    test_client();
    test_http();
    test_shuffle();
    test_move();
    test_next();
    test_listen();
    printf("%d checks, %d failed\n%s\n", checks, failures, failures ? "FAIL" : "OK");
    return failures != 0;
}
