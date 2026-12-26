#import "PHController.h"
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define PAGE 500
#define ART_SIZE 256
#define ART_CACHE 100         /* covers, about 260 KB each */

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
    if (s >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, s / 60 % 60, s % 60];
    return [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

static NSNumber *PHNumber(const ph_json *o, const char *key)
{
    return [NSNumber numberWithLong:ph_json_int(o, key, 0)];
}

/* Three lines about a file, leaving out whatever the server does not know. */
static NSString *PHDescribeFile(NSDictionary *song)
{
    NSString *suffix = [song objectForKey:@"suffix"];
    long kbps = [[song objectForKey:@"kbps"] longValue], rate = [[song objectForKey:@"rate"] longValue];
    long bits = [[song objectForKey:@"bits"] longValue], size = [[song objectForKey:@"size"] longValue];
    int channels = [[song objectForKey:@"channels"] intValue];
    BOOL native = [suffix isEqualToString:@"mp3"] || [suffix isEqualToString:@"flac"];
    NSMutableArray *a = [NSMutableArray arrayWithObject:[suffix uppercaseString]];
    NSMutableArray *b = [NSMutableArray array], *c = [NSMutableArray arrayWithObject:[song objectForKey:@"Time"]];

    if (kbps > 0) [a addObject:[NSString stringWithFormat:@"%ld kbps", kbps]];
    if (!native) [a addObject:@"plays as MP3"];
    if (rate > 0) [b addObject:[NSString stringWithFormat:@"%g kHz", rate / 1000.0]];
    if (bits > 0) [b addObject:[NSString stringWithFormat:@"%ld-bit", bits]];
    if (channels == 1 || channels == 2) [b addObject:channels == 1 ? @"mono" : @"stereo"];
    else if (channels > 2) [b addObject:[NSString stringWithFormat:@"%d channels", channels]];
    if (size > 0) [c addObject:[NSString stringWithFormat:@"%.1f MB", size / 1e6]];
    return [NSString stringWithFormat:@"%@\n%@%@%@", [a componentsJoinedByString:@", "],
            [b componentsJoinedByString:@", "], [b count] ? @"\n" : @"", [c componentsJoinedByString:@", "]];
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

static void PHFeed(void *ctx, int16_t *out, long frames)
{
    ph_player_render(*(ph_player *volatile *)ctx, out, frames);
}

@interface PHController (Private)
- (void)loadLibrary;
- (void)loadTracksAndPlay:(BOOL)play;
- (void)filter:(id)sender;
- (void)playQueue:(NSArray *)list from:(int)index;
- (void)playIndex:(int)index;
- (void)playIndex:(int)index at:(long)seconds;
- (void)showFile;
- (void)advance;
- (int)rowOfSong:(NSDictionary *)song;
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

- (NSButton *)button:(int)icon at:(float)x size:(float)w action:(SEL)action in:(NSView *)view
{
    NSButton *b = [[[NSButton alloc] initWithFrame:
        NSMakeRect(x, [view bounds].size.height - 37 - w / 2, w, w)] autorelease];
    [b setButtonType:NSMomentaryPushInButton];
    [b setBezelStyle:NSCircularBezelStyle];
    [b setImagePosition:NSImageOnly];
    [b setImage:PHIcon(icon)];
    [b setTitle:@""];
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
        if (widths[i] < 100) {          /* numbers: fixed width, right-aligned */
            [c setResizingMask:NSTableColumnUserResizingMask];
            [[c dataCell] setAlignment:NSRightTextAlignment];
            [[c headerCell] setAlignment:NSRightTextAlignment];
        }
        [t addTableColumn:c];
    }
    [t setDataSource:self];
    [t setDelegate:self];
    [t setTarget:self];
    [t setAllowsMultipleSelection:NO];
    [t setUsesAlternatingRowBackgroundColors:YES];
    [t setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
    [scroll setHasVerticalScroller:YES];
    [scroll setAutohidesScrollers:YES];
    [scroll setBorderType:NSBezelBorder];
    [scroll setDocumentView:t];
    [view addSubview:scroll];
    return t;
}

- (void)buildWindow
{
    static const float albumWidths[] = { 150, 170 }, trackWidths[] = { 32, 330, 50 };
    NSRect r = NSMakeRect(0, 0, 880, 600);
    NSView *v, *left;
    NSSplitView *split;

    window = [[NSWindow alloc] initWithContentRect:r
        styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
                | NSTexturedBackgroundWindowMask
        backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:@"PowerHonk"];
    [window setMinSize:NSMakeSize(740, 420)];
    v = [window contentView];

    [self button:2 at:14 size:36 action:@selector(previous:) in:v];
    playButton = [self button:0 at:52 size:44 action:@selector(togglePlay:) in:v];
    [self button:3 at:98 size:36 action:@selector(next:) in:v];

    volume = [[[NSSlider alloc] initWithFrame:NSMakeRect(144, 553, 96, 17)] autorelease];
    [[volume cell] setControlSize:NSSmallControlSize];
    [volume setMinValue:0];
    [volume setMaxValue:1];
    [volume setFloatValue:[[NSUserDefaults standardUserDefaults] floatForKey:@"volume"]];
    [volume setTarget:self];
    [volume setAction:@selector(volumeChanged:)];
    [volume setToolTip:@"Volume"];
    [volume setAutoresizingMask:NSViewMinYMargin];
    [v addSubview:volume];

    display = [[[PHDisplay alloc] initWithFrame:NSMakeRect(256, 535, 404, 56)] autorelease];
    [display setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [display setTarget:self action:@selector(jump:)];
    [v addSubview:display];

    search = [[[NSSearchField alloc] initWithFrame:NSMakeRect(676, 552, 188, 22)] autorelease];
    [[search cell] setPlaceholderString:@"Artist or album"];
    [search setTarget:self];
    [search setAction:@selector(filter:)];
    [search setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
    [v addSubview:search];

    split = [[[NSSplitView alloc] initWithFrame:NSMakeRect(12, 28, 856, 496)] autorelease];
    [split setVertical:YES];
    [split setDelegate:self];
    [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [v addSubview:split];

    /* albums above, cover of the selected one below */
    left = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 390, 496)] autorelease];
    [split addSubview:left];
    albumTable = [self table:NSMakeRect(0, 150, 390, 346)
                     columns:[NSArray arrayWithObjects:@"Artist", @"Album", nil] widths:albumWidths in:left];
    [[albumTable enclosingScrollView] setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    art = [[[PHArtView alloc] initWithFrame:NSMakeRect(0, 0, 140, 140)] autorelease];
    [art setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    [left addSubview:art];
    artAlbum = [self label:NSMakeRect(150, 104, 236, 34) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [[artAlbum cell] setLineBreakMode:NSLineBreakByWordWrapping];
    [artAlbum setFont:[NSFont boldSystemFontOfSize:13]];
    artArtist = [self label:NSMakeRect(150, 84, 236, 17) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    artDetail = [self label:NSMakeRect(150, 66, 236, 15) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [artDetail setFont:[NSFont systemFontOfSize:11]];
    fileTitle = [self label:NSMakeRect(150, 46, 236, 15) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [fileTitle setFont:[NSFont boldSystemFontOfSize:11]];
    fileInfo = [self label:NSMakeRect(150, 0, 236, 45) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [[fileInfo cell] setLineBreakMode:NSLineBreakByWordWrapping];
    [fileInfo setFont:[NSFont systemFontOfSize:11]];

    trackTable = [self table:NSMakeRect(399, 0, 457, 496)
                     columns:[NSArray arrayWithObjects:@"#", @"Title", @"Time", nil] widths:trackWidths in:split];
    [albumTable setDoubleAction:@selector(playAlbum:)];
    [trackTable setDoubleAction:@selector(playTrack:)];
    [split adjustSubviews];
    [albumTable sizeToFit];
    [trackTable sizeToFit];

    status = [self label:NSMakeRect(200, 6, 480, 16) mask:NSViewWidthSizable | NSViewMaxYMargin in:v];
    [status setAlignment:NSCenterTextAlignment];
    [status setFont:[NSFont systemFontOfSize:11]];

    [window center];
    [window setFrameAutosaveName:@"Player"];
    [window setInitialFirstResponder:albumTable];
    [window makeKeyAndOrderFront:nil];
}

- (float)splitView:(NSSplitView *)s constrainMinCoordinate:(float)least ofSubviewAt:(int)i { return 260; }
- (float)splitView:(NSSplitView *)s constrainMaxCoordinate:(float)most ofSubviewAt:(int)i { return most - 220; }

- (void)start
{
    NSTimer *timer;

    [[NSUserDefaults standardUserDefaults] registerDefaults:
        [NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.8] forKey:@"volume"]];
    artCache = [[NSMutableDictionary alloc] init];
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
                             PHString(a, "artist"), @"Artist", PHString(a, "name"), @"Album",
                             PHString(a, "coverArt"), @"cover", PHNumber(a, "year"), @"year",
                             PHNumber(a, "songCount"), @"songs", PHNumber(a, "duration"), @"seconds", nil]];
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

/* ---- cover art ---- */

/* The album name takes one or two lines; the rest sits right below it. */
- (void)layoutInfo
{
    NSRect r = [artAlbum frame];
    float top = NSMaxY(r), h = [[artAlbum cell] cellSizeForBounds:NSMakeRect(0, 0, NSWidth(r), 1000)].height;

    r.size.height = h > 36 ? 36 : h;
    r.origin.y = top - r.size.height;
    [artAlbum setFrame:r];
    [artArtist setFrameOrigin:NSMakePoint(NSMinX(r), NSMinY(r) - 20)];
    [artDetail setFrameOrigin:NSMakePoint(NSMinX(r), NSMinY(r) - 37)];
    [[artAlbum superview] setNeedsDisplay:YES];
}

- (void)showAlbum:(NSDictionary *)album
{
    NSString *cover = [album objectForKey:@"cover"];
    int year = [[album objectForKey:@"year"] intValue], songs = [[album objectForKey:@"songs"] intValue];
    NSImage *image = cover ? [artCache objectForKey:cover] : nil;
    NSMutableDictionary *job;

    [artAlbum setStringValue:album ? [album objectForKey:@"Album"] : @""];
    [self layoutInfo];
    [artArtist setStringValue:album ? [album objectForKey:@"Artist"] : @""];
    [artDetail setStringValue:album == nil ? @"" : [NSString stringWithFormat:@"%@%d %@, %@",
        year ? [NSString stringWithFormat:@"%d, ", year] : @"", songs, songs == 1 ? @"track" : @"tracks",
        PHTime([[album objectForKey:@"seconds"] longValue])]];
    [art setImage:image];
    if (image || [cover length] == 0) return;
    job = [NSMutableDictionary dictionaryWithDictionary:[self job:trackRequest]];
    [job setObject:cover forKey:@"cover"];
    [NSThread detachNewThreadSelector:@selector(artThread:) toTarget:self withObject:job];
}

- (void)artThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    const ph_client *c = [[job objectForKey:@"client"] bytes];
    char err[PH_ERR_MAX], params[400], *path, *data = NULL;
    size_t len = 0, used;
    int code = 0;

    used = (size_t)sprintf(params, "size=%d&id=", ART_SIZE);
    ph_url_escape([[job objectForKey:@"cover"] UTF8String], params + used, sizeof(params) - used);
    if ((path = ph_client_path(c, "getCoverArt", params)) != NULL)
        data = ph_http_get(c->host, c->port, path, c->timeout, 4 * 1024 * 1024, &len, &code, err);
    free(path);
    if (data && code == 200) {
        NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithDictionary:job];
        [reply setObject:[NSData dataWithBytes:data length:len] forKey:@"data"];
        [self performSelectorOnMainThread:@selector(artLoaded:) withObject:reply waitUntilDone:NO];
    }
    free(data);
    [pool release];
}

- (void)artLoaded:(NSDictionary *)reply
{
    NSImage *image = [[[NSImage alloc] initWithData:[reply objectForKey:@"data"]] autorelease];

    if (image == nil || [image size].width < 1 || [image size].height < 1) return;     /* not an image */
    if ([artCache count] >= ART_CACHE) [artCache removeAllObjects];
    [artCache setObject:image forKey:[reply objectForKey:@"cover"]];
    if ([[reply objectForKey:@"request"] intValue] == trackRequest) [art setImage:image];
}

/* ---- tracks ---- */

- (int)rowOfSong:(NSDictionary *)song
{
    unsigned i;
    for (i = 0; song && i < [tracks count]; i++)
        if ([[[tracks objectAtIndex:i] objectForKey:@"id"] isEqualToString:[song objectForKey:@"id"]]) return i;
    return -1;
}

/* The selected track, or else the one playing if it is on this album. */
- (void)showFile
{
    int row = [trackTable selectedRow];
    NSDictionary *song;

    if (row < 0 && queue) row = [self rowOfSong:[queue objectAtIndex:current]];
    song = row >= 0 && row < (int)[tracks count] ? [tracks objectAtIndex:row] : nil;
    [fileTitle setStringValue:song ? [song objectForKey:@"Title"] : @""];
    [fileInfo setStringValue:song ? PHDescribeFile(song) : @""];
}

- (void)loadSelection
{
    [self loadTracksAndPlay:NO];
}

- (void)loadTracksAndPlay:(BOOL)play
{
    int row = [albumTable selectedRow];
    NSMutableDictionary *job;

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadSelection) object:nil];
    trackRequest++;
    [tracks release];
    tracks = nil;
    [trackTable deselectAll:nil];
    [trackTable reloadData];
    [self showFile];
    if (row < 0 || row >= (int)[albums count]) { [self showAlbum:nil]; return; }
    [self showAlbum:[albums objectAtIndex:row]];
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
                PHString(s, "artist"), @"artist", PHString(s, "album"), @"album", PHString(s, "suffix"), @"suffix",
                PHNumber(s, "bitRate"), @"kbps", PHNumber(s, "samplingRate"), @"rate", PHNumber(s, "bitDepth"), @"bits",
                PHNumber(s, "channelCount"), @"channels", PHNumber(s, "size"), @"size", nil]];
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
    [self showFile];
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

/* The track being played is bold. */
- (void)tableView:(NSTableView *)t willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)c row:(int)row
{
    float size = [NSFont systemFontSize];
    BOOL playing = t == trackTable && queue && row < (int)[tracks count]
        && [[[tracks objectAtIndex:row] objectForKey:@"id"] isEqualToString:[[queue objectAtIndex:current] objectForKey:@"id"]];
    [cell setFont:playing ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size]];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    /* wait a moment, so that holding an arrow key does not fetch every album */
    if ([note object] != albumTable) { [self showFile]; return; }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadSelection) object:nil];
    [self performSelector:@selector(loadSelection) withObject:nil afterDelay:0.15];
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

/* For a player the audio thread was just switched away from: give a render call
   that already picked it up ample time to return. */
- (void)retireThread:(NSValue *)old
{
    sleep(1);
    ph_player_close([old pointerValue]);
}

- (void)closePlayer
{
    ph_audio_stop(audio);
    audio = NULL;
    if (player)
        [NSThread detachNewThreadSelector:@selector(closeThread:) toTarget:self
                               withObject:[NSValue valueWithPointer:player]];
    if (nextPlayer)
        [NSThread detachNewThreadSelector:@selector(closeThread:) toTarget:self
                               withObject:[NSValue valueWithPointer:nextPlayer]];
    player = feeding = nextPlayer = NULL;
    chained = preloading = NO;
    endTicks = 0;
    [self updateButton];
}

- (void)playQueue:(NSArray *)list from:(int)index
{
    [list retain];
    [queue release];
    queue = list;
    current = index;
    [self playIndex:index];
}

- (void)playIndex:(int)index
{
    stayPaused = NO;
    [self playIndex:index at:0];
}

- (void)jump:(id)sender
{
    if (queue == nil) return;
    stayPaused = stayPaused || (player && !audio);
    [self playIndex:current at:[display elapsed]];
}

/* Opens a track in the background; playerOpened: gets it. */
- (void)openIndex:(int)index at:(long)seconds preload:(BOOL)preload
{
    NSMutableDictionary *job = [NSMutableDictionary dictionaryWithDictionary:[self job:playRequest]];

    [job setObject:[queue objectAtIndex:index] forKey:@"song"];
    [job setObject:[NSNumber numberWithLong:seconds] forKey:@"start"];
    [job setObject:[NSNumber numberWithBool:preload] forKey:@"preload"];
    [NSThread detachNewThreadSelector:@selector(openThread:) toTarget:self withObject:job];
}

/* Makes index the current track, on screen. */
- (void)showIndex:(int)index at:(long)seconds
{
    NSDictionary *song = [queue objectAtIndex:index];

    /* a selection on the track that was playing moves along with playback */
    if (index != current && [trackTable selectedRow] >= 0
        && [trackTable selectedRow] == [self rowOfSong:[queue objectAtIndex:current]]
        && [self rowOfSong:song] >= 0) {
        current = index;
        [trackTable selectRow:[self rowOfSong:song] byExtendingSelection:NO];
        [trackTable scrollRowToVisible:[trackTable selectedRow]];
    }
    current = index;
    [self showFile];
    [trackTable setNeedsDisplay:YES];       /* moves the bold row */
    [display setTitle:[song objectForKey:@"Title"]
            subtitle:[NSString stringWithFormat:@"%@ - %@", [song objectForKey:@"artist"], [song objectForKey:@"album"]]
               total:[[song objectForKey:@"seconds"] longValue]];
    [display setElapsed:seconds];
}

- (void)playIndex:(int)index at:(long)seconds
{
    playRequest++;                  /* drops any track still being opened */
    [self closePlayer];
    if (index < 0 || index >= (int)[queue count]) {
        [display setTitle:nil subtitle:nil total:0];
        [queue release];
        queue = nil;
        [self showFile];
        [trackTable setNeedsDisplay:YES];
        return;
    }
    [self showIndex:index at:seconds];
    [self openIndex:index at:seconds preload:NO];
}

/* The track ended and nextPlayer is ready to be, or already is, playing. */
- (void)advance
{
    ph_player *old = player;

    if (!chained) {
        ph_audio_stop(audio);
        audio = NULL;
    }
    player = feeding = nextPlayer;
    nextPlayer = NULL;
    preloading = NO;
    endTicks = 0;
    [NSThread detachNewThreadSelector:@selector(retireThread:) toTarget:self withObject:[NSValue valueWithPointer:old]];
    [self showIndex:current + 1 at:0];
    if (!chained) [self startAudio];
    chained = NO;
}

- (void)openThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        [job objectForKey:@"request"], @"request", [job objectForKey:@"preload"], @"preload", nil];
    NSDictionary *song = [job objectForKey:@"song"];
    char err[PH_ERR_MAX];
    ph_player_status s;
    ph_player *p = ph_player_open([[job objectForKey:@"client"] bytes], [[song objectForKey:@"id"] UTF8String],
                                  [[song objectForKey:@"suffix"] UTF8String],
                                  [[job objectForKey:@"start"] longValue], [[song objectForKey:@"seconds"] longValue], err);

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
    if ([[reply objectForKey:@"preload"] boolValue]) {
        if (p == NULL) return;      /* tried again, and reported, when its turn comes */
        nextPlayer = p;
        chained = ph_player_rate(p) == ph_player_rate(player);
        if (chained) ph_player_set_next(player, p);
        return;
    }
    if (p == NULL) { [status setStringValue:[reply objectForKey:@"error"]]; return; }
    player = p;
    [status setStringValue:[NSString stringWithFormat:@"%u albums", [albums count]]];
    if (stayPaused) [self updateButton];
    else [self startAudio];
    stayPaused = NO;
}

- (void)startAudio
{
    long code;

    feeding = player;
    audio = ph_audio_start(ph_player_rate(player), PHFeed, (void *)&feeding, &code);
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

    if (player == NULL || audio == NULL) return;
    ph_player_get_status(player, &s);
    [display setElapsed:s.played / ph_player_rate(player)];
    /* fully decoded: some ten seconds are left, so get the next one ready */
    if (s.loaded && !s.failed && !preloading && current + 1 < (int)[queue count]) {
        preloading = YES;
        [self openIndex:current + 1 at:0 preload:YES];
    }
    if (!s.finished) return;
    if (chained) { [self advance]; return; }
    if (endTicks++ == 0) return;    /* the hardware buffer is still playing out */
    if (s.failed) {
        [status setStringValue:[NSString stringWithFormat:@"%s", s.error]];
        playRequest++;
        [self closePlayer];
    } else if (nextPlayer) [self advance];
    else [self playIndex:current + 1];
}

- (void)stop
{
    ph_audio_stop(audio);
    audio = NULL;
}

@end
