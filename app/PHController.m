#import "PHController.h"
#include <stdio.h>
#include <unistd.h>

#define PAGE 500

/* Return and space act on the list instead of starting a type-ahead. */
@interface PHTableView : NSTableView
@end
@implementation PHTableView
- (void)keyDown:(NSEvent *)event
{
    NSString *s = [event charactersIgnoringModifiers];
    unichar c = [s length] ? [s characterAtIndex:0] : 0;

    if (c == ' ') [NSApp sendAction:@selector(togglePlay:) to:[self target] from:self];
    else if (c == '\r' || c == 3) [NSApp sendAction:[self doubleAction] to:[self target] from:self];
    else [super keyDown:event];
}
@end

static NSString *PHString(const ph_json *o, const char *key)
{
    NSString *s = [NSString stringWithUTF8String:ph_json_str(o, key, "")];
    return s ? s : @"?";
}

static NSString *PHTime(long s)
{
    return [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

/* Tiger has no stock transport icons. kind: 0 play, 1 pause, 2 previous, 3 next. */
static NSImage *PHIcon(int kind)
{
    NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(16, 14)] autorelease];
    NSBezierPath *p = [NSBezierPath bezierPath];
    int i;

    [image lockFocus];
    [[NSColor colorWithCalibratedWhite:0.2 alpha:1.0] set];
    if (kind == 0) {
        [p moveToPoint:NSMakePoint(3, 1)];
        [p lineToPoint:NSMakePoint(14, 7)];
        [p lineToPoint:NSMakePoint(3, 13)];
        [p closePath];
    } else if (kind == 1) {
        [p appendBezierPathWithRect:NSMakeRect(3, 1, 4, 12)];
        [p appendBezierPathWithRect:NSMakeRect(9, 1, 4, 12)];
    } else {
        for (i = 0; i < 2; i++) {
            float back = kind == 2 ? 15 - 7 * i : 1 + 7 * i, tip = kind == 2 ? back - 7 : back + 7;
            [p moveToPoint:NSMakePoint(back, 2)];
            [p lineToPoint:NSMakePoint(tip, 7)];
            [p lineToPoint:NSMakePoint(back, 12)];
            [p closePath];
        }
    }
    [p fill];
    [image unlockFocus];
    return image;
}

static void PHFeed(void *ctx, int16_t *out, long frames) { ph_player_render(ctx, out, frames); }

@interface PHController (Private)
- (void)loadLibrary;
- (void)filter:(id)sender;
- (void)playQueue:(NSArray *)list from:(int)index;
- (void)playIndex:(int)index;
- (void)startAudio;
@end

/* A double-click on a column header also sends the table's double action. */
static BOOL PHOnRow(NSTableView *t)
{
    NSEventType type = [[NSApp currentEvent] type];
    BOOL mouse = type == NSLeftMouseDown || type == NSLeftMouseUp;
    return [t selectedRow] >= 0 && !(mouse && [t clickedRow] < 0);
}

@implementation PHController

/* ---- window ---- */

- (NSButton *)button:(int)icon at:(float)x width:(float)w action:(SEL)action in:(NSView *)view
{
    NSButton *b = [[[NSButton alloc] initWithFrame:NSMakeRect(x, [view bounds].size.height - 44, w, 32)] autorelease];
    [b setButtonType:NSMomentaryPushInButton];
    [b setBezelStyle:NSRegularSquareBezelStyle];
    [b setImagePosition:NSImageOnly];
    [b setImage:PHIcon(icon)];
    [b setTarget:self];
    [b setAction:action];
    [b setAutoresizingMask:NSViewMinYMargin];
    [view addSubview:b];
    return b;
}

- (NSTextField *)label:(NSRect)frame mask:(unsigned)mask in:(NSView *)view
{
    NSTextField *f = [[[NSTextField alloc] initWithFrame:frame] autorelease];
    [f setEditable:NO];
    [f setBordered:NO];
    [f setDrawsBackground:NO];
    [f setAutoresizingMask:mask];
    [[f cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [f setStringValue:@""];
    [view addSubview:f];
    return f;
}

- (NSTableView *)table:(NSRect)frame columns:(NSArray *)columns widths:(const float *)widths in:(NSView *)view
{
    NSScrollView *scroll = [[[NSScrollView alloc] initWithFrame:frame] autorelease];
    PHTableView *t = [[[PHTableView alloc] initWithFrame:[[scroll contentView] bounds]] autorelease];
    unsigned i;

    for (i = 0; i < [columns count]; i++) {
        NSString *name = [columns objectAtIndex:i];
        NSTableColumn *c = [[[NSTableColumn alloc] initWithIdentifier:name] autorelease];
        [[c headerCell] setStringValue:name];
        [c setWidth:widths[i]];
        [c setEditable:NO];
        [[c dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [t addTableColumn:c];
    }
    [t setDataSource:self];
    [t setDelegate:self];
    [t setTarget:self];
    [t setAllowsMultipleSelection:NO];
    [t setUsesAlternatingRowBackgroundColors:YES];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setDocumentView:t];
    [view addSubview:scroll];
    return t;
}

- (void)buildWindow
{
    static const float albumWidths[] = { 150, 190 }, trackWidths[] = { 32, 270, 50 };
    NSRect r = NSMakeRect(0, 0, 820, 540);
    NSView *v;
    NSSplitView *split;

    window = [[NSWindow alloc] initWithContentRect:r
        styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
        backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:@"PowerHonk"];
    [window setMinSize:NSMakeSize(640, 340)];
    v = [window contentView];

    [self button:2 at:12 width:40 action:@selector(previous:) in:v];
    playButton = [self button:0 at:54 width:48 action:@selector(togglePlay:) in:v];
    [self button:3 at:104 width:40 action:@selector(next:) in:v];

    titleLabel = [self label:NSMakeRect(156, 508, 330, 18) mask:NSViewWidthSizable | NSViewMinYMargin in:v];
    [titleLabel setFont:[NSFont boldSystemFontOfSize:12]];
    progress = [[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(158, 494, 240, 12)] autorelease];
    [progress setIndeterminate:NO];
    [progress setControlSize:NSSmallControlSize];
    [progress setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [v addSubview:progress];
    timeLabel = [self label:NSMakeRect(402, 492, 90, 16) mask:NSViewMinXMargin | NSViewMinYMargin in:v];
    [timeLabel setFont:[NSFont systemFontOfSize:11]];

    volume = [[[NSSlider alloc] initWithFrame:NSMakeRect(500, 498, 100, 21)] autorelease];
    [volume setMinValue:0];
    [volume setMaxValue:1];
    [volume setFloatValue:[[NSUserDefaults standardUserDefaults] floatForKey:@"volume"]];
    [volume setTarget:self];
    [volume setAction:@selector(volumeChanged:)];
    [volume setToolTip:@"Volume"];
    [volume setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
    [v addSubview:volume];
    search = [[[NSSearchField alloc] initWithFrame:NSMakeRect(616, 498, 192, 22)] autorelease];
    [[search cell] setPlaceholderString:@"Artist or album"];
    [search setTarget:self];
    [search setAction:@selector(filter:)];
    [search setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
    [v addSubview:search];

    split = [[[NSSplitView alloc] initWithFrame:NSMakeRect(12, 30, 796, 452)] autorelease];
    [split setVertical:YES];
    [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [v addSubview:split];
    albumTable = [self table:NSMakeRect(0, 0, 400, 452)
                     columns:[NSArray arrayWithObjects:@"Artist", @"Album", nil] widths:albumWidths in:split];
    trackTable = [self table:NSMakeRect(409, 0, 387, 452)
                     columns:[NSArray arrayWithObjects:@"#", @"Title", @"Time", nil] widths:trackWidths in:split];
    [albumTable setDoubleAction:@selector(playAlbum:)];
    [trackTable setDoubleAction:@selector(playTrack:)];
    [split adjustSubviews];

    status = [self label:NSMakeRect(12, 7, 796, 17) mask:NSViewWidthSizable | NSViewMaxYMargin in:v];
    [status setFont:[NSFont systemFontOfSize:11]];

    [window center];
    [window setFrameAutosaveName:@"Main"];
    [window makeFirstResponder:albumTable];
    [window makeKeyAndOrderFront:nil];
}

- (void)start
{
    NSTimer *timer;

    [[NSUserDefaults standardUserDefaults] registerDefaults:
        [NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.8] forKey:@"volume"]];
    [self buildWindow];
    login = [[PHLogin alloc] initWithTarget:self action:@selector(loginEntered:)];
    timer = [NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    /* keep advancing tracks while a menu or scroll bar is held */
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSEventTrackingRunLoopMode];
    if (PHLoadLogin(&client)) [self loadLibrary];
    else [self showLogin:nil];
}

/* ---- library ---- */

- (void)showLogin:(id)sender
{
    [login showOnWindow:window message:@"Connect to a Navidrome or Subsonic server on your network."];
}

- (void)loginEntered:(PHLogin *)sender
{
    if (ph_client_set(&client, [[sender server] UTF8String], [[sender user] UTF8String],
                      [[sender password] UTF8String])) {
        [login showOnWindow:window message:@"Fill in all three fields. The server must use plain http."];
        return;
    }
    saveLogin = YES;
    [self loadLibrary];
}

- (NSDictionary *)job:(int)request
{
    return [NSDictionary dictionaryWithObjectsAndKeys:[NSData dataWithBytes:&client length:sizeof(client)], @"client",
            [NSNumber numberWithInt:request], @"request", nil];
}

- (void)loadLibrary
{
    [status setStringValue:@"Loading library..."];
    [NSThread detachNewThreadSelector:@selector(libraryThread:) toTarget:self withObject:[self job:++libraryRequest]];
}

/* The ...Thread: methods run off the main thread and touch only their job. */
- (void)libraryThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    const ph_client *c = [[job objectForKey:@"client"] bytes];
    NSMutableArray *list = [NSMutableArray array];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObject:[job objectForKey:@"request"] forKey:@"request"];
    char err[PH_ERR_MAX], params[100];
    long got;

    do {
        const ph_json *body, *a;
        ph_json_doc *doc;

        snprintf(params, sizeof(params), "type=alphabeticalByArtist&size=%d&offset=%u", PAGE, [list count]);
        if ((doc = ph_client_call(c, "getAlbumList2", params, &body, err)) == NULL) {
            [reply setObject:[NSString stringWithFormat:@"%s", err] forKey:@"error"];
            break;
        }
        a = ph_json_get(ph_json_get(body, "albumList2"), "album");
        got = 0;
        for (a = a ? a->child : NULL; a; a = a->next, got++)
            [list addObject:[NSDictionary dictionaryWithObjectsAndKeys:PHString(a, "id"), @"id",
                             PHString(a, "artist"), @"Artist", PHString(a, "name"), @"Album", nil]];
        ph_json_free(doc);
    } while (got == PAGE);
    [reply setObject:list forKey:@"albums"];
    [self performSelectorOnMainThread:@selector(libraryLoaded:) withObject:reply waitUntilDone:NO];
    [pool release];
}

- (void)libraryLoaded:(NSDictionary *)reply
{
    NSString *error = [reply objectForKey:@"error"];

    if ([[reply objectForKey:@"request"] intValue] != libraryRequest) return;
    if (error) {
        [status setStringValue:error];
        [login showOnWindow:window message:error];
        return;
    }
    connected = YES;
    if (saveLogin) PHSaveLogin([login server], [login user], [login password]);
    saveLogin = NO;
    [allAlbums release];
    allAlbums = [[reply objectForKey:@"albums"] retain];
    [self filter:nil];
}

- (void)filter:(id)sender
{
    NSString *want = [search stringValue];
    NSMutableArray *hits = [NSMutableArray array];
    unsigned i, n = [allAlbums count];

    for (i = 0; i < n; i++) {
        NSDictionary *a = [allAlbums objectAtIndex:i];
        if ([want length] == 0
            || [[a objectForKey:@"Artist"] rangeOfString:want options:NSCaseInsensitiveSearch].location != NSNotFound
            || [[a objectForKey:@"Album"] rangeOfString:want options:NSCaseInsensitiveSearch].location != NSNotFound)
            [hits addObject:a];
    }
    [albumTable deselectAll:nil];
    [albums release];
    albums = [hits retain];
    [albumTable reloadData];
    [albumTable scrollRowToVisible:0];
    if (connected) [status setStringValue:[NSString stringWithFormat:@"%u albums", [albums count]]];
}

- (void)loadTracksAndPlay:(BOOL)play
{
    int row = [albumTable selectedRow];
    NSMutableDictionary *job;

    trackRequest++;
    [tracks release];
    tracks = nil;
    [trackTable deselectAll:nil];
    [trackTable reloadData];
    if (row < 0 || row >= (int)[albums count]) return;
    job = [NSMutableDictionary dictionaryWithDictionary:[self job:trackRequest]];
    [job setObject:[[albums objectAtIndex:row] objectForKey:@"id"] forKey:@"id"];
    [job setObject:[NSNumber numberWithBool:play] forKey:@"play"];
    [NSThread detachNewThreadSelector:@selector(trackThread:) toTarget:self withObject:job];
}

- (void)trackThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithDictionary:job];
    NSMutableArray *list = [NSMutableArray array];
    char err[PH_ERR_MAX], params[400] = "id=";
    const ph_json *body, *s;
    ph_json_doc *doc;

    ph_url_escape([[job objectForKey:@"id"] UTF8String], params + 3, sizeof(params) - 3);
    if ((doc = ph_client_call([[job objectForKey:@"client"] bytes], "getAlbum", params, &body, err)) == NULL)
        [reply setObject:[NSString stringWithFormat:@"%s", err] forKey:@"error"];
    else {
        s = ph_json_get(ph_json_get(body, "album"), "song");
        for (s = s ? s->child : NULL; s; s = s->next) {
            long d = ph_json_int(s, "duration", 0), n = ph_json_int(s, "track", 0);
            [list addObject:[NSDictionary dictionaryWithObjectsAndKeys:PHString(s, "id"), @"id",
                n ? [NSString stringWithFormat:@"%ld", n] : @"", @"#", PHString(s, "title"), @"Title",
                PHTime(d), @"Time", [NSNumber numberWithLong:d], @"seconds",
                PHString(s, "artist"), @"artist", PHString(s, "suffix"), @"suffix", nil]];
        }
        ph_json_free(doc);
    }
    [reply setObject:list forKey:@"tracks"];
    [self performSelectorOnMainThread:@selector(tracksLoaded:) withObject:reply waitUntilDone:NO];
    [pool release];
}

- (void)tracksLoaded:(NSDictionary *)reply
{
    if ([[reply objectForKey:@"request"] intValue] != trackRequest) return;
    if ([reply objectForKey:@"error"]) { [status setStringValue:[reply objectForKey:@"error"]]; return; }
    [tracks release];
    tracks = [[reply objectForKey:@"tracks"] retain];
    [trackTable reloadData];
    if ([[reply objectForKey:@"play"] boolValue]) [self playQueue:tracks from:0];
}

/* ---- tables ---- */

- (int)numberOfRowsInTableView:(NSTableView *)t
{
    return [(t == albumTable ? albums : tracks) count];
}

- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(int)row
{
    NSArray *list = t == albumTable ? albums : tracks;
    return row < (int)[list count] ? [[list objectAtIndex:row] objectForKey:[c identifier]] : nil;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    if ([note object] == albumTable) [self loadTracksAndPlay:NO];
}

- (void)playAlbum:(id)sender
{
    if (sender ? PHOnRow(albumTable) : [albumTable selectedRow] >= 0) [self loadTracksAndPlay:YES];
}

- (void)playTrack:(id)sender
{
    if (sender ? PHOnRow(trackTable) : [trackTable selectedRow] >= 0) [self playQueue:tracks from:[trackTable selectedRow]];
}

/* ---- playback ---- */

- (void)updateButton
{
    [playButton setImage:PHIcon(audio ? 1 : 0)];
}

- (void)closeThread:(NSValue *)old
{
    ph_player_close([old pointerValue]);
}

- (void)closePlayer
{
    ph_audio_stop(audio);
    audio = NULL;
    if (player)
        [NSThread detachNewThreadSelector:@selector(closeThread:) toTarget:self
                               withObject:[NSValue valueWithPointer:player]];
    player = NULL;
    [self updateButton];
}

- (void)playQueue:(NSArray *)list from:(int)index
{
    [list retain];
    [queue release];
    queue = list;
    [self playIndex:index];
}

- (void)playIndex:(int)index
{
    NSDictionary *song;
    NSMutableDictionary *job;

    playRequest++;                  /* drops any track still being opened */
    [self closePlayer];
    [progress setDoubleValue:0];
    [timeLabel setStringValue:@""];
    if (index < 0 || index >= (int)[queue count]) {
        [titleLabel setStringValue:@""];
        [queue release];
        queue = nil;
        return;
    }
    current = index;
    song = [queue objectAtIndex:index];
    [titleLabel setStringValue:[NSString stringWithFormat:@"%@ - %@", [song objectForKey:@"artist"], [song objectForKey:@"Title"]]];
    job = [NSMutableDictionary dictionaryWithDictionary:[self job:playRequest]];
    [job setObject:song forKey:@"song"];
    [NSThread detachNewThreadSelector:@selector(openThread:) toTarget:self withObject:job];
}

- (void)openThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObject:[job objectForKey:@"request"] forKey:@"request"];
    NSDictionary *song = [job objectForKey:@"song"];
    char err[PH_ERR_MAX];
    ph_player_status s;
    ph_player *p = ph_player_open([[job objectForKey:@"client"] bytes], [[song objectForKey:@"id"] UTF8String],
                                  [[song objectForKey:@"suffix"] UTF8String], err);

    if (p == NULL) [reply setObject:[NSString stringWithFormat:@"%s", err] forKey:@"error"];
    else {
        for (;;) {                  /* half a second in hand before starting */
            ph_player_get_status(p, &s);
            if (s.loaded || s.buffered >= ph_player_rate(p) / 2) break;
            usleep(10000);
        }
        [reply setObject:[NSValue valueWithPointer:p] forKey:@"player"];
    }
    [self performSelectorOnMainThread:@selector(playerOpened:) withObject:reply waitUntilDone:NO];
    [pool release];
}

- (void)playerOpened:(NSDictionary *)reply
{
    ph_player *p = [[reply objectForKey:@"player"] pointerValue];

    if ([[reply objectForKey:@"request"] intValue] != playRequest) {
        if (p) [NSThread detachNewThreadSelector:@selector(closeThread:) toTarget:self withObject:[reply objectForKey:@"player"]];
        return;
    }
    if (p == NULL) { [status setStringValue:[reply objectForKey:@"error"]]; return; }
    player = p;
    [status setStringValue:[NSString stringWithFormat:@"%u albums", [albums count]]];
    [self startAudio];
}

- (void)startAudio
{
    long code;

    audio = ph_audio_start(ph_player_rate(player), PHFeed, player, &code);
    if (audio == NULL) [status setStringValue:[NSString stringWithFormat:@"Cannot open the audio output (error %ld)", code]];
    ph_audio_volume(audio, [volume floatValue]);
    [self updateButton];
}

- (void)togglePlay:(id)sender
{
    if (audio) {
        ph_audio_stop(audio);
        audio = NULL;
        [self updateButton];
    } else if (player) [self startAudio];
    else if (queue) [self playIndex:current];       /* retry after an error */
    else if ([trackTable selectedRow] >= 0) [self playTrack:nil];
    else [self playAlbum:nil];
}

- (void)next:(id)sender
{
    if (queue) [self playIndex:current + 1];
}

- (void)previous:(id)sender
{
    ph_player_status s;

    if (queue == nil) return;
    if (player) {                   /* past three seconds, restart the track */
        ph_player_get_status(player, &s);
        if (s.played > 3L * ph_player_rate(player)) { [self playIndex:current]; return; }
    }
    [self playIndex:current > 0 ? current - 1 : 0];
}

- (void)volumeChanged:(id)sender
{
    ph_audio_volume(audio, [volume floatValue]);
    [[NSUserDefaults standardUserDefaults] setFloat:[volume floatValue] forKey:@"volume"];
}

- (void)tick:(NSTimer *)timer
{
    ph_player_status s;
    long at, total;

    if (player == NULL || audio == NULL) return;
    ph_player_get_status(player, &s);
    total = [[[queue objectAtIndex:current] objectForKey:@"seconds"] longValue];
    at = s.played / ph_player_rate(player);
    [progress setMaxValue:total > 0 ? total : 1];
    [progress setDoubleValue:at];
    [timeLabel setStringValue:[NSString stringWithFormat:@"%@ / %@", PHTime(at), PHTime(total)]];
    if (!s.finished) return;
    if (s.failed) {
        [status setStringValue:[NSString stringWithFormat:@"%s", s.error]];
        playRequest++;
        [self closePlayer];
    } else [self playIndex:current + 1];
}

- (void)stop
{
    ph_audio_stop(audio);
    audio = NULL;
}

@end
