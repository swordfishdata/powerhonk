#import "PHController.h"
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <unistd.h>

#define PAGE 500
#define ART_SIZE 256
#define ART_CACHE 100         /* covers, about 260 KB each */
#define MIX 500               /* songs in a random mix, the most the server gives */
#define HITS 500              /* songs a search shows */
#define BATCH 100             /* songs added per request, to keep the URL short */
#define SONGS @"PowerHonkSongs"  /* dragged song ids */

enum { ALBUM, PLAYLIST, RANDOM_MIX, FOUND, STARRED };       /* "kind" of a list of tracks */

@interface NSObject (PHStarClick)
- (void)starClickedAt:(int)row;
@end

/* A click on a star changes the star and not the selection. Return, space and
   Delete act on the list instead of starting a type-ahead. */
@interface PHTableView : NSTableView
@end
@implementation PHTableView
- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    int row = [self rowAtPoint:p], column = [self columnAtPoint:p];

    if (row >= 0 && column >= 0
        && [[[[self tableColumns] objectAtIndex:column] identifier] isEqualToString:@"star"])
        [[self target] starClickedAt:row];
    else [super mouseDown:event];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *s = [event charactersIgnoringModifiers];
    unichar c = [s length] ? [s characterAtIndex:0] : 0;

    if (c == ' ') [NSApp sendAction:@selector(togglePlay:) to:[self target] from:self];
    else if (c == '\r' || c == 3) [NSApp sendAction:[self doubleAction] to:[self target] from:self];
    else if (c == 0x7f || c == 8 || c == NSDeleteFunctionKey) [NSApp sendAction:@selector(deleteKey:) to:[self target] from:self];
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

/* number is what the # column shows, 0 for nothing. */
static NSDictionary *PHSong(const ph_json *s, long number)
{
    long d = ph_json_int(s, "duration", 0);
    return [NSDictionary dictionaryWithObjectsAndKeys:PHString(s, "id"), @"id",
        number ? [NSString stringWithFormat:@"%ld", number] : @"", @"#", PHString(s, "title"), @"Title",
        PHTime(d), @"Time", [NSNumber numberWithLong:d], @"seconds",
        PHString(s, "artist"), @"artist", PHString(s, "album"), @"album", PHString(s, "suffix"), @"suffix",
        PHNumber(s, "bitRate"), @"kbps", PHNumber(s, "samplingRate"), @"rate", PHNumber(s, "bitDepth"), @"bits",
        PHNumber(s, "channelCount"), @"channels", PHNumber(s, "size"), @"size",
        [NSNumber numberWithBool:*ph_json_str(s, "starred", "") != 0], @"starred", nil];
}

static int PHKind(NSDictionary *item) { return [[item objectForKey:@"kind"] intValue]; }

static BOOL PHSameItem(NSDictionary *a, NSDictionary *b)
{
    return a && b && PHKind(a) == PHKind(b) && [[a objectForKey:@"id"] isEqualToString:[b objectForKey:@"id"]];
}

/* A playlist this account may change. */
static BOOL PHOwn(NSDictionary *item)
{
    return PHKind(item) == PLAYLIST && ![[item objectForKey:@"locked"] boolValue];
}

/* The first entry among the playlists. */
static NSDictionary *PHMix(void)
{
    return [NSDictionary dictionaryWithObjectsAndKeys:@"", @"id", [NSNumber numberWithInt:RANDOM_MIX], @"kind",
            @"Random Mix", @"Artist", @"From all songs", @"Album", nil];
}

/* These come before the server's own playlists. */
static NSArray *PHFixedLists(void)
{
    return [NSArray arrayWithObjects:PHMix(), [NSDictionary dictionaryWithObjectsAndKeys:@"", @"id",
        [NSNumber numberWithInt:STARRED], @"kind", @"Starred Songs", @"Artist", @"Your favorites", @"Album", nil], nil];
}

/* The songs a search finds, listed while no album or playlist is selected. */
static NSDictionary *PHFound(NSString *text)
{
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([text length] == 0) return nil;
    if ([text length] > 60) text = [text substringToIndex:60];
    return [NSDictionary dictionaryWithObjectsAndKeys:text, @"id", [NSNumber numberWithInt:FOUND], @"kind",
            @"Search Results", @"Artist", nil];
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

/* Tiger has no stock transport icons. kind: 0 play, 1 pause, 2 previous, 3 next,
   4 shuffle, 5 plus,
   6 repeat, 7 repeat one. */
static NSImage *PHIcon(int kind)
{
    /* Measured on Tiger: the middle of a round button falls on (8, 7) here, and that
       of a segment, an odd number of pixels each way, on (7.5, 9.5), or (10.5, 9.5)
       in the wider image. The symbols are drawn around those points. */
    NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(kind < 4 ? 18 : kind == 7 ? 22 : 16, 16)] autorelease];
    NSBezierPath *p = [NSBezierPath bezierPath], *line = [NSBezierPath bezierPath];
    int i;

    [image lockFocus];
    [[NSColor colorWithCalibratedWhite:0.2 alpha:1.0] set];
    [line setLineWidth:1.8];
    if (kind == 0) {                    /* all three corners 7.2 from the middle */
        [p moveToPoint:NSMakePoint(4, 1)];
        [p lineToPoint:NSMakePoint(15.2, 7)];
        [p lineToPoint:NSMakePoint(4, 13)];
        [p closePath];
    } else if (kind == 1) {
        [p appendBezierPathWithRect:NSMakeRect(3, 1, 4, 12)];
        [p appendBezierPathWithRect:NSMakeRect(9, 1, 4, 12)];
    } else if (kind < 4) {              /* outer corners and tip 8 from the middle */
        float k = kind == 2 ? -1 : 1;
        for (i = 0; i < 2; i++) {
            float back = 8 + k * (7 * i - 6);
            [p moveToPoint:NSMakePoint(back, 7 - 5.29)];
            [p lineToPoint:NSMakePoint(back + 7 * k, 7)];
            [p lineToPoint:NSMakePoint(back, 7 + 5.29)];
            [p closePath];
        }
    } else if (kind == 4) {             /* two crossing arrows */
        for (i = 0; i < 2; i++) {
            float from = i ? 5.5 : 13.5, to = 19 - from;
            [line moveToPoint:NSMakePoint(0, from)];
            [line lineToPoint:NSMakePoint(2, from)];
            [line curveToPoint:NSMakePoint(10, to) controlPoint1:NSMakePoint(6, from) controlPoint2:NSMakePoint(6, to)];
            [p moveToPoint:NSMakePoint(10, to - 2.5)];
            [p lineToPoint:NSMakePoint(15, to)];
            [p lineToPoint:NSMakePoint(10, to + 2.5)];
            [p closePath];
        }
    } else if (kind == 5) {
        [line moveToPoint:NSMakePoint(2, 9.5)];
        [line lineToPoint:NSMakePoint(13, 9.5)];
        [line moveToPoint:NSMakePoint(7.5, 4)];
        [line lineToPoint:NSMakePoint(7.5, 15)];
    } else {                            /* two arrows chasing each other */
        for (i = 0; i < 2; i++) {
            float x = i ? 15 : 0, k = i ? -1 : 1, y = i ? 5.5 : 13.5;
            [line moveToPoint:NSMakePoint(x + 1.5 * k, 9.5 + 0.5 * k)];
            [line curveToPoint:NSMakePoint(x + 5 * k, y) controlPoint1:NSMakePoint(x + 1.5 * k, 9.5 + 3 * k)
                 controlPoint2:NSMakePoint(x + 2.5 * k, y)];
            [line lineToPoint:NSMakePoint(x + 9 * k, y)];
            [p moveToPoint:NSMakePoint(x + 9 * k, y - 2.5)];
            [p lineToPoint:NSMakePoint(x + 14 * k, y)];
            [p lineToPoint:NSMakePoint(x + 9 * k, y + 2.5)];
            [p closePath];
        }
        if (kind == 7) {                /* 1 */
            [p moveToPoint:NSMakePoint(20, 5)];
            [p lineToPoint:NSMakePoint(20, 14)];
            [p lineToPoint:NSMakePoint(18.5, 14)];
            [p lineToPoint:NSMakePoint(16, 12.5)];
            [p lineToPoint:NSMakePoint(16, 11)];
            [p lineToPoint:NSMakePoint(18, 11.8)];
            [p lineToPoint:NSMakePoint(18, 5)];
            [p closePath];
        }
    }
    [line stroke];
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
- (NSDictionary *)following;
- (int)enterNext:(BOOL)skipped;
- (int)rowOfSong:(NSDictionary *)song;
- (void)startAudio;
- (void)loadPlaylists;
- (NSArray *)selectedSongs;
- (NSArray *)songsToStar;
- (BOOL)allStarred:(NSArray *)ids;
- (void)noteStars;
- (void)showStars;
- (void)star:(NSArray *)ids on:(BOOL)on;
- (NSDictionary *)chosenPlaylist;
- (void)showItem:(NSDictionary *)item play:(BOOL)play;
- (void)showAlbum:(NSDictionary *)album;
- (void)updateButton;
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
        NSMakeRect(x, [view bounds].size.height - 39 - w / 2, w, w)      /* drawn 2 above its middle */] autorelease];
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

- (NSTableColumn *)column:(NSString *)name width:(float)width
{
    NSTableColumn *c = [[[NSTableColumn alloc] initWithIdentifier:name] autorelease];

    [[c headerCell] setStringValue:[name capitalizedString]];
    [c setWidth:width];
    [c setEditable:NO];
    [[c dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
    if (width < 60) {                   /* numbers: fixed width, right-aligned */
        [c setResizingMask:NSTableColumnUserResizingMask];
        [[c dataCell] setAlignment:NSRightTextAlignment];
        [[c headerCell] setAlignment:NSRightTextAlignment];
    }
    return c;
}

- (NSTableView *)table:(NSRect)frame columns:(NSArray *)columns widths:(const float *)widths in:(NSView *)view
{
    NSScrollView *scroll = [[[NSScrollView alloc] initWithFrame:frame] autorelease];
    PHTableView *t = [[[PHTableView alloc] initWithFrame:[[scroll contentView] bounds]] autorelease];
    unsigned i;

    for (i = 0; i < [columns count]; i++)
        [t addTableColumn:[self column:[columns objectAtIndex:i] width:widths[i]]];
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
    static const float albumWidths[] = { 150, 170 }, trackWidths[] = { 32, 20, 330, 50 };
    NSTableColumn *starColumn;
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

    [[self button:2 at:14 size:36 action:@selector(previous:) in:v] setToolTip:@"Previous"];
    playButton = [self button:0 at:52 size:44 action:@selector(togglePlay:) in:v];
    [playButton setToolTip:@"Play/Pause"];
    [[self button:3 at:98 size:36 action:@selector(next:) in:v] setToolTip:@"Next"];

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
    [display setTarget:self action:@selector(jump:) starAction:@selector(starPlaying:)];
    [v addSubview:display];

    search = [[[NSSearchField alloc] initWithFrame:NSMakeRect(676, 552, 188, 22)] autorelease];
    [[search cell] setPlaceholderString:@"Artist, album or song"];
    [[search cell] setSendsActionOnEndEditing:NO];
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
    switcher = [[[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 472, 200, 24)] autorelease];
    [switcher setSegmentCount:2];
    [switcher setLabel:@"Albums" forSegment:0];
    [switcher setLabel:@"Playlists" forSegment:1];
    [switcher setWidth:90 forSegment:0];
    [switcher setWidth:90 forSegment:1];
    [switcher setSelectedSegment:0];
    [switcher setTarget:self];
    [switcher setAction:@selector(switchList:)];
    [switcher setAutoresizingMask:NSViewMaxXMargin | NSViewMinYMargin];
    [left addSubview:switcher];
    shuffleButton = [[[NSSegmentedControl alloc] initWithFrame:NSMakeRect(194, 472, 50, 24)] autorelease];
    [shuffleButton setSegmentCount:1];
    [[shuffleButton cell] setTrackingMode:NSSegmentSwitchTrackingSelectAny];
    [shuffleButton setImage:PHIcon(4) forSegment:0];
    [shuffleButton setWidth:36 forSegment:0];
    [shuffleButton setToolTip:@"Shuffle"];
    [shuffleButton setTarget:self];
    [shuffleButton setAction:@selector(toggleShuffle:)];
    [shuffleButton setAutoresizingMask:NSViewMaxXMargin | NSViewMinYMargin];
    [left addSubview:shuffleButton];
    repeatButton = [[[NSSegmentedControl alloc] initWithFrame:NSMakeRect(238, 472, 50, 24)] autorelease];
    [repeatButton setSegmentCount:1];
    [[repeatButton cell] setTrackingMode:NSSegmentSwitchTrackingSelectAny];
    [repeatButton setWidth:36 forSegment:0];
    [repeatButton setTarget:self];
    [repeatButton setAction:@selector(cycleRepeat:)];
    [repeatButton setAutoresizingMask:NSViewMaxXMargin | NSViewMinYMargin];
    [left addSubview:repeatButton];
    addButton = [[[NSSegmentedControl alloc] initWithFrame:NSMakeRect(282, 472, 50, 24)] autorelease];
    [addButton setSegmentCount:1];
    [[addButton cell] setTrackingMode:NSSegmentSwitchTrackingMomentary];
    [addButton setImage:PHIcon(5) forSegment:0];
    [addButton setWidth:36 forSegment:0];
    [addButton setToolTip:@"New Playlist"];
    [addButton setTarget:self];
    [addButton setAction:@selector(newPlaylist:)];
    [addButton setAutoresizingMask:NSViewMaxXMargin | NSViewMinYMargin];
    [left addSubview:addButton];
    [self updateButton];
    albumTable = [self table:NSMakeRect(0, 164, 390, 302)
                     columns:[NSArray arrayWithObjects:@"Artist", @"Album", nil] widths:albumWidths in:left];
    [[albumTable enclosingScrollView] setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    art = [[[PHArtView alloc] initWithFrame:NSMakeRect(0, 0, 154, 154)] autorelease];
    [art setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    [left addSubview:art];
    artAlbum = [self label:NSMakeRect(164, 118, 222, 34) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [[artAlbum cell] setLineBreakMode:NSLineBreakByWordWrapping];
    [artAlbum setFont:[NSFont boldSystemFontOfSize:13]];
    artArtist = [self label:NSMakeRect(164, 98, 222, 17) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    artDetail = [self label:NSMakeRect(164, 80, 222, 15) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [artDetail setFont:[NSFont systemFontOfSize:11]];
    fileTitle = [self label:NSMakeRect(164, 46, 222, 15) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [fileTitle setFont:[NSFont boldSystemFontOfSize:11]];
    fileAlbum = [self label:NSMakeRect(164, 46, 222, 15) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [fileAlbum setFont:[NSFont systemFontOfSize:11]];
    fileInfo = [self label:NSMakeRect(164, 0, 222, 45) mask:NSViewWidthSizable | NSViewMaxYMargin in:left];
    [[fileInfo cell] setLineBreakMode:NSLineBreakByWordWrapping];
    [fileInfo setFont:[NSFont systemFontOfSize:11]];

    trackTable = [self table:NSMakeRect(399, 0, 457, 496)
                     columns:[NSArray arrayWithObjects:@"#", @"star", @"Title", @"Time", nil] widths:trackWidths in:split];
    starColumn = [trackTable tableColumnWithIdentifier:@"star"];
    [[starColumn headerCell] setStringValue:@""];
    [starColumn setDataCell:[[[NSImageCell alloc] init] autorelease]];
    [albumTable setDoubleAction:@selector(playAlbum:)];
    [trackTable setDoubleAction:@selector(playTrack:)];
    [trackTable setAllowsMultipleSelection:YES];
    [trackTable setDraggingSourceOperationMask:NSDragOperationCopy | NSDragOperationMove forLocal:YES];
    [trackTable registerForDraggedTypes:[NSArray arrayWithObject:SONGS]];
    [trackTable setDraggingSourceOperationMask:NSDragOperationNone forLocal:NO];
    [albumTable registerForDraggedTypes:[NSArray arrayWithObject:SONGS]];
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

- (float)splitView:(NSSplitView *)s constrainMinCoordinate:(float)least ofSubviewAt:(int)i { return 340; }
- (float)splitView:(NSSplitView *)s constrainMaxCoordinate:(float)most ofSubviewAt:(int)i { return most - 220; }

- (void)start
{
    NSTimer *timer;

    [[NSUserDefaults standardUserDefaults] registerDefaults:
        [NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.8] forKey:@"volume"]];
    artCache = [[NSMutableDictionary alloc] init];
    shuffle = [[NSUserDefaults standardUserDefaults] boolForKey:@"shuffle"];
    repeat = [[NSUserDefaults standardUserDefaults] integerForKey:@"repeat"];
    if (repeat < PH_REPEAT_OFF || repeat > PH_REPEAT_ONE) repeat = PH_REPEAT_OFF;
    allPlaylists = [PHFixedLists() retain];
    stars = [[NSMutableSet alloc] init];
    starsWanted = [[NSMutableDictionary alloc] init];
    ph_listen_start(&listen);
    [self buildWindow];
    edits = [[NSMutableArray alloc] init];
    namer = [[PHName alloc] initWithTarget:self action:@selector(playlistNamed:)];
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
    if (saveLogin) {
        PHSaveLogin([login server], [login user], [login password]);
        [self showItem:nil play:NO];        /* could be from another server */
    }
    saveLogin = NO;
    [allAlbums release];
    allAlbums = [[reply objectForKey:@"albums"] retain];
    [self filter:nil];
    [self loadPlaylists];
}

/* Fetched again each time they are shown, since they change more often. */
- (void)loadPlaylists
{
    [NSThread detachNewThreadSelector:@selector(playlistsThread:) toTarget:self withObject:[self job:++playlistRequest]];
}

- (void)playlistsThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    /* those that can be changed go first, close at hand for dropping songs on */
    NSMutableArray *list = [NSMutableArray arrayWithArray:PHFixedLists()], *locked = [NSMutableArray array];
    const ph_client *c = [[job objectForKey:@"client"] bytes];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObject:[job objectForKey:@"request"] forKey:@"request"];
    char err[PH_ERR_MAX];
    const ph_json *body, *p;
    ph_json_doc *doc = ph_client_call(c, "getPlaylists", NULL, &body, err);

    if (doc == NULL) [reply setObject:[NSString stringWithFormat:@"%s", err] forKey:@"error"];
    else {
        p = ph_json_get(ph_json_get(body, "playlists"), "playlist");
        for (p = p ? p->child : NULL; p; p = p->next) {
            long n = ph_json_int(p, "songCount", 0);
            const ph_json *flag = ph_json_get(p, "readonly");       /* not from every server */
            BOOL fixed = flag ? flag->type == PH_TRUE : strcasecmp(ph_json_str(p, "owner", c->user), c->user) != 0;
            NSString *length = [NSString stringWithFormat:@"%ld %@, %@", n, n == 1 ? @"track" : @"tracks",
                                PHTime(ph_json_int(p, "duration", 0))];
            [fixed ? locked : list addObject:[NSDictionary dictionaryWithObjectsAndKeys:PHString(p, "id"), @"id",
                [NSNumber numberWithBool:fixed], @"locked",
                [NSNumber numberWithInt:PLAYLIST], @"kind", PHString(p, "name"), @"Artist", length, @"Album",
                PHString(p, "owner"), @"owner", PHString(p, "coverArt"), @"cover", nil]];
        }
        ph_json_free(doc);
        [list addObjectsFromArray:locked];
        [reply setObject:list forKey:@"playlists"];
    }
    [self performSelectorOnMainThread:@selector(playlistsLoaded:) withObject:reply waitUntilDone:NO];
    [pool release];
}

- (void)playlistsLoaded:(NSDictionary *)reply
{
    BOOL found = NO;
    unsigned i;

    if ([[reply objectForKey:@"request"] intValue] != playlistRequest || [edits count]) return;
    if ([reply objectForKey:@"error"]) {
        if (inPlaylists) [status setStringValue:[reply objectForKey:@"error"]];
        return;
    }
    [allPlaylists release];
    allPlaylists = [[reply objectForKey:@"playlists"] retain];
    if (inPlaylists) [self filter:nil];
    for (i = 0; PHKind(shown) == PLAYLIST && !found && i < [allPlaylists count]; i++) {
        NSDictionary *item = [allPlaylists objectAtIndex:i];
        if (!PHSameItem(item, shown)) continue;
        found = YES;
        if (reloadShown) [self showItem:item play:NO];
        else {                          /* only its name, length or cover changed */
            [item retain];
            [shown release];
            shown = item;
            [self showAlbum:item];
        }
    }
    if (PHKind(shown) == PLAYLIST && !found) [self showItem:nil play:NO];       /* deleted */
    reloadShown = NO;
    if (notice) [status setStringValue:notice];
    [notice release];
    notice = nil;
}

- (void)showCount
{
    unsigned i, n = 0;

    if (!connected) return;
    for (i = 0; i < [albums count]; i++) {
        int kind = PHKind([albums objectAtIndex:i]);
        n += kind == ALBUM || kind == PLAYLIST;
    }
    [status setStringValue:[NSString stringWithFormat:@"%u %@%@", n, inPlaylists ? @"playlist" : @"album", n == 1 ? @"" : @"s"]];
}

/* sender is the search field when the user typed, or pressed Return in it to get
   back from an album or playlist to the songs found. */
- (void)filter:(id)sender
{
    NSString *want = [[[search stringValue] copy] autorelease];
    BOOL typed = sender == search && [want length] > 0;
    NSArray *all = inPlaylists ? allPlaylists : allAlbums;
    NSMutableArray *hits = [NSMutableArray array];
    unsigned i, n = [all count];
    int row = [albumTable selectedRow];
    NSDictionary *chosen = row >= 0 && row < (int)[albums count] ? [albums objectAtIndex:row] : nil;

    if (sender == search && [want isEqualToString:searched] && [[NSApp currentEvent] type] != NSKeyDown) return;
    [searched release];
    searched = [want retain];
    row = -1;
    for (i = 0; i < n; i++) {
        NSDictionary *a = [all objectAtIndex:i];
        if (inPlaylists || [want length] == 0         /* playlists stay, to drop songs on */
            || [[a objectForKey:@"Artist"] rangeOfString:want options:NSCaseInsensitiveSearch].location != NSNotFound
            || [[a objectForKey:@"Album"] rangeOfString:want options:NSCaseInsensitiveSearch].location != NSNotFound) {
            if (!typed && (PHSameItem(a, chosen) || (row < 0 && PHSameItem(a, shown)))) row = [hits count];
            [hits addObject:a];
        }
    }
    [albumTable deselectAll:nil];
    [albums release];
    albums = [hits retain];
    [albumTable reloadData];
    if (row >= 0) [albumTable selectRow:row byExtendingSelection:NO];
    if (row >= 0) [albumTable scrollRowToVisible:row];
    else if (!inPlaylists) [albumTable scrollRowToVisible:0];
    [self showCount];
    /* New text changes the songs even if the selection stays the same. Otherwise the
       songs on show stay, unless a click was still waiting to be acted on. */
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadSelection) object:nil];
    if (sender == search || (row >= 0 && !PHSameItem([albums objectAtIndex:row], shown)))
        [self performSelector:@selector(loadSelection) withObject:nil afterDelay:0.25];
}

- (void)find:(id)sender
{
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:search];
}

- (void)switchTo:(BOOL)want force:(BOOL)force
{
    [switcher setSelectedSegment:want ? 1 : 0];
    if (want == inPlaylists && !force) return;
    inPlaylists = want;
    [[[albumTable tableColumnWithIdentifier:@"Artist"] headerCell] setStringValue:want ? @"Playlist" : @"Artist"];
    [[[albumTable tableColumnWithIdentifier:@"Album"] headerCell] setStringValue:want ? @"Length" : @"Album"];
    [[albumTable headerView] setNeedsDisplay:YES];
    [self filter:nil];
    if (want && [albumTable selectedRow] < 0) [albumTable scrollRowToVisible:0];
    if (want && connected) [self loadPlaylists];
}

- (void)switchList:(id)sender { [self switchTo:[switcher selectedSegment] == 1 force:NO]; }
- (void)showAlbums:(id)sender { [self switchTo:NO force:NO]; }
- (void)showPlaylists:(id)sender { [self switchTo:YES force:NO]; }

- (void)shuffleAll:(id)sender
{
    if (!connected) return;
    [search setStringValue:@""];
    [self switchTo:YES force:YES];
    [albumTable selectRow:0 byExtendingSelection:NO];
    [albumTable scrollRowToVisible:0];
    [self loadTracksAndPlay:YES];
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
    int kind = PHKind(album), year = [[album objectForKey:@"year"] intValue], songs = [[album objectForKey:@"songs"] intValue];
    NSString *title = [album objectForKey:kind == ALBUM ? @"Album" : @"Artist"], *by, *detail;
    NSImage *image = cover ? [artCache objectForKey:cover] : nil;
    NSMutableDictionary *job;

    if (kind == ALBUM) {
        by = [album objectForKey:@"Artist"];
        detail = [NSString stringWithFormat:@"%@%d %@, %@", year ? [NSString stringWithFormat:@"%d, ", year] : @"",
                  songs, songs == 1 ? @"track" : @"tracks", PHTime([[album objectForKey:@"seconds"] longValue])];
    } else if (kind == PLAYLIST) {
        by = [NSString stringWithFormat:[[album objectForKey:@"locked"] boolValue] ? @"Read-only, by %@" : @"Playlist by %@",
              [album objectForKey:@"owner"]];
        detail = [album objectForKey:@"Album"];
    } else if (kind == FOUND) {
        by = [NSString stringWithFormat:@"For \"%@\"", [album objectForKey:@"id"]];
        detail = @"Searching...";
    } else if (kind == STARRED) {
        by = [album objectForKey:@"Album"];
        detail = @"Loading...";
    } else {
        by = @"From your whole library";
        detail = [NSString stringWithFormat:@"Up to %d songs, new each time", MIX];
    }
    [artAlbum setStringValue:album ? title : @""];
    [self layoutInfo];
    [artArtist setStringValue:album ? by : @""];
    [artDetail setStringValue:album ? detail : @""];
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
    /* Tiger cannot read WebP. The server makes it from some originals that Tiger can. */
    if (data && code == 200 && len > 12 && !memcmp(data, "RIFF", 4) && !memcmp(data + 8, "WEBP", 4)) {
        free(data);
        data = NULL;
        if ((path = ph_client_path(c, "getCoverArt", strstr(params, "id="))) != NULL)
            data = ph_http_get(c->host, c->port, path, c->timeout, 4 * 1024 * 1024, &len, &code, err);
        free(path);
    }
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
    unsigned i = song && tracks ? [tracks indexOfObjectIdenticalTo:song] : NSNotFound;

    if (i != NSNotFound) return i;      /* a playlist can hold a song twice */
    for (i = 0; song && i < [tracks count]; i++)
        if ([[[tracks objectAtIndex:i] objectForKey:@"id"] isEqualToString:[song objectForKey:@"id"]]) return i;
    return -1;
}

- (NSArray *)songsAt:(NSIndexSet *)rows
{
    NSMutableArray *some = [NSMutableArray array];
    unsigned i;
    for (i = [rows firstIndex]; i != NSNotFound && i < [tracks count]; i = [rows indexGreaterThanIndex:i])
        [some addObject:[tracks objectAtIndex:i]];
    return some;
}

- (NSArray *)selectedSongs { return [self songsAt:[trackTable selectedRowIndexes]]; }

/* The selected track, or else the one playing if it is on this album. */
- (void)showFile
{
    int row = [trackTable selectedRow];
    NSDictionary *song;

    if ([trackTable numberOfSelectedRows] > 1) {
        NSArray *some = [self selectedSongs];
        double seconds = 0, bytes = 0;
        unsigned i;
        for (i = 0; i < [some count]; i++) {
            seconds += [[[some objectAtIndex:i] objectForKey:@"seconds"] longValue];
            bytes += [[[some objectAtIndex:i] objectForKey:@"size"] longValue];
        }
        [fileTitle setFrameOrigin:NSMakePoint(NSMinX([fileTitle frame]), 46)];
        [fileTitle setStringValue:[NSString stringWithFormat:@"%u songs selected", [some count]]];
        [fileAlbum setStringValue:@""];
        [fileInfo setStringValue:[NSString stringWithFormat:@"%@, %.1f MB", PHTime((long)seconds), bytes / 1e6]];
        [[fileTitle superview] setNeedsDisplay:YES];
        return;
    }
    if (row < 0 && queue) row = [self rowOfSong:[queue objectAtIndex:current]];
    song = row >= 0 && row < (int)[tracks count] ? [tracks objectAtIndex:row] : nil;
    [fileTitle setStringValue:song ? [song objectForKey:@"Title"] : @""];
    /* on an album both names are already above; elsewhere they get a line */
    [fileTitle setFrameOrigin:NSMakePoint(NSMinX([fileTitle frame]), PHKind(shown) == ALBUM ? 46 : 60)];
    [fileAlbum setStringValue:song && PHKind(shown) != ALBUM ? [NSString stringWithFormat:@"%@ - %@",
        [song objectForKey:@"artist"], [song objectForKey:@"album"]] : @""];
    [[fileTitle superview] setNeedsDisplay:YES];
    [fileInfo setStringValue:song ? PHDescribeFile(song) : @""];
}

- (void)loadSelection
{
    int row = [albumTable selectedRow];
    NSDictionary *item = nil;

    if (row >= 0 && row < (int)[albums count]) item = [albums objectAtIndex:row];
    else if (connected) item = PHFound([search stringValue]);
    if (item == nil && PHKind(shown) != FOUND) return;      /* nothing new: keep what is there */
    /* still the same one after the list was filtered or fetched again */
    if (item == shown || PHSameItem(item, shown)) return;
    [self showItem:item play:NO];
}

/* On an album the artist is already on show. */
- (void)showArtistColumn:(BOOL)want
{
    NSTableColumn *artist = [trackTable tableColumnWithIdentifier:@"artist"];
    NSTableColumn *title = [trackTable tableColumnWithIdentifier:@"Title"];

    if (want == (artist != nil)) return;
    if (want) {
        float w = [title width];
        [title setWidth:w * 0.6];
        [trackTable addTableColumn:[self column:@"artist" width:w * 0.4 < 60 ? 60 : w * 0.4]];
        [trackTable moveColumn:4 toColumn:3];
    } else [trackTable removeTableColumn:artist];
    [trackTable sizeToFit];
}

- (void)loadTracksAndPlay:(BOOL)play
{
    int row = [albumTable selectedRow];

    [self showItem:row >= 0 && row < (int)[albums count] ? [albums objectAtIndex:row] : nil play:play];
}

- (void)showItem:(NSDictionary *)item play:(BOOL)play
{
    /* while typing, the last songs found stay until the next ones arrive */
    BOOL keep = item && PHKind(item) == FOUND && PHKind(shown) == FOUND;
    NSMutableDictionary *job;

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadSelection) object:nil];
    trackRequest++;
    [item retain];
    [shown release];
    shown = item;
    if (!keep) {
        [tracks release];
        tracks = nil;
        [trackTable deselectAll:nil];
        [trackTable reloadData];
    }
    if (item) [self showArtistColumn:PHKind(item) != ALBUM];
    [self showFile];
    [self showAlbum:item];
    if (item == nil) return;
    job = [NSMutableDictionary dictionaryWithDictionary:[self job:trackRequest]];
    [job setObject:item forKey:@"item"];
    [job setObject:[NSNumber numberWithBool:play] forKey:@"play"];
    [NSThread detachNewThreadSelector:@selector(trackThread:) toTarget:self withObject:job];
}

- (void)trackThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithDictionary:job];
    NSMutableArray *list = [NSMutableArray array];
    static const char *methods[] = { "getAlbum", "getPlaylist", "getRandomSongs", "search3", "getStarred2" };
    static const char *outer[] = { "album", "playlist", "randomSongs", "searchResult3", "starred2" };
    static const char *inner[] = { "song", "entry", "song", "song", "song" };
    NSDictionary *item = [job objectForKey:@"item"];
    int kind = PHKind(item);
    size_t used;
    char err[PH_ERR_MAX], params[900] = "id=";       /* 60 characters escape to 540 at most */
    const ph_json *body, *s;
    ph_json_doc *doc;

    if (kind == RANDOM_MIX) snprintf(params, sizeof(params), "size=%d", MIX);
    else if (kind == STARRED) params[0] = '\0';
    else {
        if (kind == FOUND) snprintf(params, sizeof(params), "artistCount=0&albumCount=0&songCount=%d&query=", HITS);
        used = strlen(params);
        ph_url_escape([[item objectForKey:@"id"] UTF8String], params + used, sizeof(params) - used);
    }
    if ((doc = ph_client_call([[job objectForKey:@"client"] bytes], methods[kind], params, &body, err)) == NULL)
        [reply setObject:[NSString stringWithFormat:@"%s", err] forKey:@"error"];
    else {
        s = ph_json_get(ph_json_get(body, outer[kind]), inner[kind]);
        for (s = s ? s->child : NULL; s; s = s->next)
            [list addObject:PHSong(s, kind == ALBUM ? ph_json_int(s, "track", 0) : (long)[list count] + 1)];
        ph_json_free(doc);
    }
    [reply setObject:list forKey:@"tracks"];
    [self performSelectorOnMainThread:@selector(tracksLoaded:) withObject:reply waitUntilDone:NO];
    [pool release];
}

- (void)tracksLoaded:(NSDictionary *)reply
{
    if ([[reply objectForKey:@"request"] intValue] != trackRequest) return;
    if ([reply objectForKey:@"error"]) [status setStringValue:[reply objectForKey:@"error"]];
    [trackTable deselectAll:nil];
    [tracks release];
    tracks = [[reply objectForKey:@"tracks"] retain];       /* empty after an error */
    [self noteStars];
    if (PHKind(shown) == STARRED) {
        unsigned i, n = [tracks count];
        long seconds = 0;
        for (i = 0; i < n; i++) seconds += [[[tracks objectAtIndex:i] objectForKey:@"seconds"] longValue];
        [artDetail setStringValue:[reply objectForKey:@"error"] ? @"" : n == 0 ? @"None yet: click a song's star"
            : [NSString stringWithFormat:@"%u %@, %@", n, n == 1 ? @"song" : @"songs", PHTime(seconds)]];
    }
    if (PHKind(shown) == FOUND) {
        unsigned n = [tracks count];
        [artDetail setStringValue:[reply objectForKey:@"error"] ? @"" : n == 0 ? @"No songs found"
            : [NSString stringWithFormat:n < HITS ? @"%u %@" : @"First %u %@", n, n == 1 ? @"song" : @"songs"]];
        [trackTable scrollRowToVisible:0];
    }
    [trackTable reloadData];
    [self showFile];
    if ([[reply objectForKey:@"play"] boolValue]) [self playQueue:tracks from:-1];
}

/* ---- tables ---- */

- (int)numberOfRowsInTableView:(NSTableView *)t
{
    return [(t == albumTable ? albums : tracks) count];
}

- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(int)row
{
    NSArray *list = t == albumTable ? albums : tracks;
    if (row >= (int)[list count]) return nil;
    if ([[c identifier] isEqualToString:@"star"])
        return PHStar([stars containsObject:[[list objectAtIndex:row] objectForKey:@"id"]]);
    if (t == trackTable && PHKind(shown) != ALBUM && [[c identifier] isEqualToString:@"#"])
        return [NSString stringWithFormat:@"%d", row + 1];      /* follows reordering */
    return [[list objectAtIndex:row] objectForKey:[c identifier]];
}

/* The track being played is bold. */
- (void)tableView:(NSTableView *)t willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)c row:(int)row
{
    float size = [NSFont systemFontSize];
    BOOL playing = t == trackTable && queue && row < (int)[tracks count]
        && [[[tracks objectAtIndex:row] objectForKey:@"id"] isEqualToString:[[queue objectAtIndex:current] objectForKey:@"id"]];
    if ([[c identifier] isEqualToString:@"star"]) return;       /* an image, which a font would turn into text */
    [cell setFont:playing ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size]];
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    /* wait a moment, so that holding an arrow key does not fetch every album */
    if ([note object] != albumTable) { [self showFile]; return; }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadSelection) object:nil];
    [self performSelector:@selector(loadSelection) withObject:nil afterDelay:0.15];
}

/* ---- stars ---- */

- (void)showStars
{
    [trackTable setNeedsDisplay:YES];
    [display setStarred:queue && [stars containsObject:[[queue objectAtIndex:current] objectForKey:@"id"]]];
}

/* The star in the display. */
- (void)starPlaying:(id)sender
{
    NSString *key;

    if (queue == nil) return;
    key = [[queue objectAtIndex:current] objectForKey:@"id"];
    [self star:[NSArray arrayWithObject:key] on:![stars containsObject:key]];
}

/* The server's word on the songs just loaded, except where a change is under way. */
- (void)noteStars
{
    unsigned i;

    for (i = 0; i < [tracks count]; i++) {
        NSDictionary *song = [tracks objectAtIndex:i];
        NSString *key = [song objectForKey:@"id"];
        if ([starsWanted objectForKey:key] || [starsSending containsObject:key]) continue;
        if ([[song objectForKey:@"starred"] boolValue]) [stars addObject:key];
        else [stars removeObject:key];
    }
    [self showStars];
}

/* One batch at a time, so that the last click on a song is the one that counts. */
- (void)sendStars
{
    NSMutableDictionary *job;
    NSNumber *on;

    if (starsSending || [starsWanted count] == 0) return;
    on = [[[[starsWanted allValues] objectAtIndex:0] retain] autorelease];
    starsSending = [[starsWanted allKeysForObject:on] retain];
    [starsWanted removeObjectsForKeys:starsSending];
    job = [NSMutableDictionary dictionaryWithDictionary:[self job:0]];
    [job setObject:starsSending forKey:@"songs"];
    [job setObject:on forKey:@"on"];
    [NSThread detachNewThreadSelector:@selector(starThread:) toTarget:self withObject:job];
}

- (void)starThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSArray *songs = [job objectForKey:@"songs"];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObject:[job objectForKey:@"on"] forKey:@"on"];
    unsigned i, n = [songs count];
    char err[PH_ERR_MAX], params[400] = "id=";

    for (i = 0; i < n; i++) {
        const ph_json *body;
        ph_json_doc *doc;
        ph_url_escape([[songs objectAtIndex:i] UTF8String], params + 3, sizeof(params) - 3);
        doc = ph_client_call([[job objectForKey:@"client"] bytes], [[job objectForKey:@"on"] boolValue] ? "star" : "unstar",
                             params, &body, err);
        if (doc == NULL) {
            [reply setObject:[NSString stringWithFormat:@"Star not saved: %s", err] forKey:@"error"];
            break;
        }
        ph_json_free(doc);
    }
    [reply setObject:[songs subarrayWithRange:NSMakeRange(i, n - i)] forKey:@"failed"];
    [self performSelectorOnMainThread:@selector(starsSent:) withObject:reply waitUntilDone:NO];
    [pool release];
}

- (void)starsSent:(NSDictionary *)reply
{
    NSArray *failed = [reply objectForKey:@"failed"];
    unsigned i;

    [starsSending release];
    starsSending = nil;
    for (i = 0; i < [failed count]; i++) {      /* back to how it was */
        NSString *key = [failed objectAtIndex:i];
        if ([starsWanted objectForKey:key]) continue;
        if ([[reply objectForKey:@"on"] boolValue]) [stars removeObject:key];
        else [stars addObject:key];
    }
    if ([reply objectForKey:@"error"]) [status setStringValue:[reply objectForKey:@"error"]];
    [self showStars];
    [self sendStars];
}

- (void)star:(NSArray *)ids on:(BOOL)on
{
    unsigned i;

    for (i = 0; i < [ids count]; i++) {
        NSString *key = [ids objectAtIndex:i];
        if ([stars containsObject:key] == on) continue;
        if (on) [stars addObject:key];
        else [stars removeObject:key];
        [starsWanted setObject:[NSNumber numberWithBool:on] forKey:key];
    }
    [self showStars];
    [self sendStars];
}

- (void)starClickedAt:(int)row
{
    NSString *key;

    if (row >= (int)[tracks count]) return;
    key = [[tracks objectAtIndex:row] objectForKey:@"id"];
    [self star:[NSArray arrayWithObject:key] on:![stars containsObject:key]];
}

/* The selected songs, or else the one playing. */
- (NSArray *)songsToStar
{
    NSArray *some = [self selectedSongs];
    if ([some count] == 0 && queue) some = [NSArray arrayWithObject:[queue objectAtIndex:current]];
    return [some valueForKey:@"id"];
}

- (BOOL)allStarred:(NSArray *)ids
{
    return [ids count] > 0 && [[NSSet setWithArray:ids] isSubsetOfSet:stars];
}

- (void)toggleStar:(id)sender
{
    NSArray *ids = [self songsToStar];
    [self star:ids on:![self allStarred:ids]];
}

/* ---- changing playlists ---- */

/* Changes go to the server one after another, each a dictionary with "op":
     create   name, songs
     add      playlist, name, songs
     rename   playlist, name
     delete   playlist, name
     remove   playlist, name, before, rows
     reorder  playlist, name, before, songs
   songs and before are ids; before is what the playlist should hold until then. */

- (void)startEdit
{
    NSMutableDictionary *job = [NSMutableDictionary dictionaryWithDictionary:[self job:0]];

    [job addEntriesFromDictionary:[edits objectAtIndex:0]];
    [NSThread detachNewThreadSelector:@selector(editThread:) toTarget:self withObject:job];
}

- (void)edit:(NSString *)op playlist:(NSDictionary *)item name:(NSString *)name key:(NSString *)key value:(id)value
{
    NSMutableDictionary *e = [NSMutableDictionary dictionaryWithObjectsAndKeys:op, @"op", name, @"name", nil];

    if (item) [e setObject:[item objectForKey:@"id"] forKey:@"playlist"];
    if ([[item objectForKey:@"cover"] length]) [artCache removeObjectForKey:[item objectForKey:@"cover"]];
    if (value) [e setObject:value forKey:key];
    if ([op isEqualToString:@"remove"] || [op isEqualToString:@"reorder"])
        [e setObject:[tracks valueForKey:@"id"] forKey:@"before"];
    [edits addObject:e];
    if ([edits count] == 1) [self startEdit];
}

static void PHAddParam(NSMutableString *s, const char *key, NSString *value)
{
    char text[1000];
    ph_url_escape([value UTF8String], text, sizeof(text));
    [s appendFormat:@"%s%s=%s", [s length] ? "&" : "", key, text];
}

/* Rows and order mean nothing if someone else changed the playlist meanwhile. A
   count above the entries means songs whose files are gone, which are not listed. */
static BOOL PHUnchanged(const ph_client *c, NSString *playlist, NSArray *before, char err[PH_ERR_MAX])
{
    NSMutableString *params = [NSMutableString string];
    const ph_json *body, *p, *s;
    unsigned i = 0, n = [before count];
    BOOL same = YES;
    ph_json_doc *doc;

    PHAddParam(params, "id", playlist);
    if ((doc = ph_client_call(c, "getPlaylist", [params UTF8String], &body, err)) == NULL) return NO;
    p = ph_json_get(body, "playlist");
    s = ph_json_get(p, "entry");
    for (s = s ? s->child : NULL; s; s = s->next, i++)
        if (i >= n || strcmp(ph_json_str(s, "id", ""), [[before objectAtIndex:i] UTF8String]) != 0) { same = NO; break; }
    if (!same || i != n) {
        same = NO;
        snprintf(err, PH_ERR_MAX, "it was changed elsewhere; try again");
    } else if (ph_json_int(p, "songCount", n) != (long)n) {
        same = NO;
        snprintf(err, PH_ERR_MAX, "it has songs whose files are missing on the server");
    }
    ph_json_free(doc);
    return same;
}

/* Never retried: a request that seemed to fail may still have gone through. */
- (void)editThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    const ph_client *c = [[job objectForKey:@"client"] bytes];
    NSString *op = [job objectForKey:@"op"], *playlist = [job objectForKey:@"playlist"], *name = [job objectForKey:@"name"];
    NSArray *songs = [job objectForKey:@"songs"], *rows = [job objectForKey:@"rows"], *before = [job objectForKey:@"before"];
    NSString *text;
    BOOL create = [op isEqualToString:@"create"], reorder = [op isEqualToString:@"reorder"];
    unsigned done = 0, n = rows ? [rows count] : [songs count], i, batch = reorder ? n : BATCH;
    char err[PH_ERR_MAX] = "";

    if (before == nil || PHUnchanged(c, playlist, before, err)) do {
        const char *method = "updatePlaylist", *songKey = "songIdToAdd";
        NSMutableString *params = [NSMutableString string];
        const ph_json *body;
        ph_json_doc *doc;

        if (playlist == nil) { method = "createPlaylist"; songKey = "songId"; PHAddParam(params, "name", name); }
        else if ([op isEqualToString:@"delete"]) { method = "deletePlaylist"; PHAddParam(params, "id", playlist); }
        else PHAddParam(params, "playlistId", playlist);
        if (reorder) { method = "createPlaylist"; songKey = "songId"; }     /* replaces what is there */
        if ([op isEqualToString:@"rename"]) PHAddParam(params, "name", name);
        for (i = 0; i < [rows count]; i++)                                  /* all at once: rows shift */
            PHAddParam(params, "songIndexToRemove", [[rows objectAtIndex:i] stringValue]);
        for (i = done; i < [songs count] && i < done + batch; i++) PHAddParam(params, songKey, [songs objectAtIndex:i]);
        if ((doc = ph_client_call(c, method, [params UTF8String], &body, err)) == NULL) break;
        done = rows ? n : i;
        if (playlist == nil) playlist = PHString(ph_json_get(body, "playlist"), "id");
        ph_json_free(doc);
        if ([playlist length] == 0 && done < n) {
            snprintf(err, sizeof(err), "the server did not say where the playlist is");
            break;
        }
    } while (done < n);

    if (err[0]) {
        text = [NSString stringWithFormat:@"\"%@\" was not changed: %s", name, err];
        if (done) text = [NSString stringWithFormat:@"\"%@\": only %u of %u songs added: %s", name, done, n, err];
    } else if (create) text = [NSString stringWithFormat:@"Created \"%@\"", name];
    else if (reorder) text = [NSString stringWithFormat:@"Reordered \"%@\"", name];
    else if ([op isEqualToString:@"rename"]) text = [NSString stringWithFormat:@"Renamed to \"%@\"", name];
    else if ([op isEqualToString:@"delete"]) text = [NSString stringWithFormat:@"Deleted \"%@\"", name];
    else text = [NSString stringWithFormat:@"%@ %u %@ \"%@\"", rows ? @"Removed" : @"Added", n,
                 rows ? n == 1 ? @"song from" : @"songs from" : n == 1 ? @"song to" : @"songs to", name];
    [self performSelectorOnMainThread:@selector(playlistEdited:)
        withObject:[NSArray arrayWithObjects:text, [NSNumber numberWithBool:err[0] != 0], nil] waitUntilDone:NO];
    [pool release];
}

- (void)playlistEdited:(NSArray *)result
{
    NSDictionary *e = [edits objectAtIndex:0];
    BOOL failed = [[result objectAtIndex:1] boolValue];

    /* removing and reordering are on show already, unless they failed */
    if ((failed || [[e objectForKey:@"op"] isEqualToString:@"add"]) && PHKind(shown) == PLAYLIST
        && [[e objectForKey:@"playlist"] isEqualToString:[shown objectForKey:@"id"]]) reloadShown = YES;
    [notice release];
    notice = [[result objectAtIndex:0] retain];
    [status setStringValue:notice];
    [edits removeObjectAtIndex:0];
    /* what was planned on top of a failed change no longer fits */
    if (failed && [edits count]) { [edits removeAllObjects]; reloadShown = YES; }
    if ([edits count]) [self startEdit];
    else [self loadPlaylists];
}

/* Shows a new order or fewer songs right away; order lists the rows to keep. */
- (void)arrangeTracks:(const int *)order count:(int)n select:(const char *)picked
{
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:n];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    int i;

    for (i = 0; i < n; i++) {
        [list addObject:[tracks objectAtIndex:order[i]]];
        if (picked && picked[order[i]]) [rows addIndex:i];
    }
    trackRequest++;                 /* a list still on its way would be out of date */
    [trackTable deselectAll:nil];
    [tracks release];
    tracks = [list retain];
    [trackTable reloadData];
    if ([rows count]) [trackTable selectRowIndexes:rows byExtendingSelection:NO];
    [self showFile];
}

/* ---- dragging ---- */

- (BOOL)tableView:(NSTableView *)t writeRowsWithIndexes:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)board
{
    if (t != trackTable) return NO;
    [dragTracks release];
    dragTracks = [tracks retain];
    [dragRows release];
    dragRows = [rows copy];
    [board declareTypes:[NSArray arrayWithObject:SONGS] owner:nil];
    return [board setPropertyList:[[self songsAt:rows] valueForKey:@"id"] forType:SONGS];
}

- (NSDragOperation)tableView:(NSTableView *)t validateDrop:(id <NSDraggingInfo>)info proposedRow:(int)row
       proposedDropOperation:(NSTableViewDropOperation)op
{
    NSDictionary *item;

    if (t == trackTable) {          /* reordering, within one of our playlists */
        if (!PHOwn(shown) || [info draggingSource] != trackTable || dragTracks != tracks) return NSDragOperationNone;
        [t setDropRow:row dropOperation:NSTableViewDropAbove];
        return NSDragOperationMove;
    }
    if (!inPlaylists) return NSDragOperationNone;
    row = [t rowAtPoint:[t convertPoint:[info draggingLocation] fromView:nil]];
    item = row >= 0 && row < (int)[albums count] ? [albums objectAtIndex:row] : nil;
    if ((!PHOwn(item) && PHKind(item) != STARRED) || PHSameItem(item, shown)) return NSDragOperationNone;
    [t setDropRow:row dropOperation:NSTableViewDropOn];
    return NSDragOperationCopy;
}

- (BOOL)reorderTo:(int)row
{
    int i, n = [tracks count], *order;
    char *picked;
    BOOL changed;

    if (!PHOwn(shown) || dragTracks != tracks || n == 0) return NO;
    order = malloc(n * sizeof(int));
    picked = calloc(n, 1);
    for (i = 0; i < n; i++) picked[i] = [dragRows containsIndex:i];
    if ((changed = ph_move(order, n, picked, row)) != 0) {
        NSMutableArray *ids = [NSMutableArray arrayWithCapacity:n];
        for (i = 0; i < n; i++) [ids addObject:[[tracks objectAtIndex:order[i]] objectForKey:@"id"]];
        [self edit:@"reorder" playlist:shown name:[shown objectForKey:@"Artist"] key:@"songs" value:ids];
        [self arrangeTracks:order count:n select:picked];
    }
    free(order);
    free(picked);
    return changed;
}

- (BOOL)tableView:(NSTableView *)t acceptDrop:(id <NSDraggingInfo>)info row:(int)row dropOperation:(NSTableViewDropOperation)op
{
    NSArray *ids = [[info draggingPasteboard] propertyListForType:SONGS];
    NSDictionary *item;

    if (t == trackTable) return [self reorderTo:row];
    item = row >= 0 && row < (int)[albums count] ? [albums objectAtIndex:row] : nil;
    if (PHKind(item) == STARRED) { [self star:ids on:YES]; return YES; }
    if (!PHOwn(item) || [ids count] == 0) return NO;
    [self edit:@"add" playlist:item name:[item objectForKey:@"Artist"] key:@"songs" value:ids];
    return YES;
}

/* ---- playlist commands ---- */

/* The selected one, if it can be changed. */
- (NSDictionary *)chosenPlaylist
{
    int row = [albumTable selectedRow];
    NSDictionary *item = inPlaylists && row >= 0 && row < (int)[albums count] ? [albums objectAtIndex:row] : nil;
    return PHOwn(item) ? item : nil;
}

- (void)deleteKey:(id)sender
{
    if (sender == trackTable) [self removeSongs:sender];
    else if (inPlaylists) [self deletePlaylist:sender];
}

- (void)removeSelected
{
    int i, k = 0, n = [tracks count], *order;
    NSIndexSet *chosen = [trackTable selectedRowIndexes];
    NSMutableArray *rows = [NSMutableArray array];

    if (!PHOwn(shown) || [chosen count] == 0) return;
    order = malloc(n * sizeof(int));
    for (i = 0; i < n; i++) {
        if ([chosen containsIndex:i]) [rows addObject:[NSNumber numberWithInt:i]];
        else order[k++] = i;
    }
    [self edit:@"remove" playlist:shown name:[shown objectForKey:@"Artist"] key:@"rows" value:rows];
    [self arrangeTracks:order count:k select:NULL];
    free(order);
}

- (void)removeAnswered:(NSWindow *)sheet code:(int)code context:(void *)list
{
    if (code == NSAlertDefaultReturn && list == tracks) [self removeSelected];
    [(NSArray *)list release];
}

/* There is no undo, so more than one song takes a confirmation. */
- (void)removeSongs:(id)sender
{
    int n = [trackTable numberOfSelectedRows];

    if (!PHOwn(shown) || n == 0 || [window attachedSheet]) { NSBeep(); return; }
    if (n == 1) { [self removeSelected]; return; }
    NSBeginAlertSheet([NSString stringWithFormat:@"Remove %d songs from this playlist?", n], @"Remove", @"Cancel", nil, window,
                      self, @selector(removeAnswered:code:context:), NULL, [tracks retain],
                      @"They stay in your library. This cannot be undone.");
}

- (void)deleteAnswered:(NSWindow *)sheet code:(int)code context:(void *)item
{
    NSDictionary *playlist = item;

    if (code == NSAlertAlternateReturn)
        [self edit:@"delete" playlist:playlist name:[playlist objectForKey:@"Artist"] key:nil value:nil];
    [playlist release];
}

- (void)deletePlaylist:(id)sender
{
    NSDictionary *item = [self chosenPlaylist];

    if (item == nil || [window attachedSheet]) { NSBeep(); return; }
    NSBeginAlertSheet(@"Delete this playlist?", @"Cancel", @"Delete", nil, window,
                      self, @selector(deleteAnswered:code:context:), NULL, [item retain],
                      @"\"%@\" will be deleted from the server. Its songs stay in your library. This cannot be undone.",
                      [item objectForKey:@"Artist"]);
}

- (void)renamePlaylist:(id)sender
{
    NSDictionary *item = [self chosenPlaylist];

    if (item == nil || [window attachedSheet]) { NSBeep(); return; }
    [renaming release];
    renaming = [item retain];
    [namer showOnWindow:window message:@"New name for the playlist:" name:[item objectForKey:@"Artist"]];
}

- (void)namePlaylistWith:(NSArray *)ids
{
    unsigned n = [ids count];

    if (!connected || [window attachedSheet]) return;
    [renaming release];
    renaming = nil;
    [ids retain];
    [newSongs release];
    newSongs = ids;
    [namer showOnWindow:window message:n == 0 ? @"Name of the new playlist:"
        : [NSString stringWithFormat:@"Name of the new playlist, with %u %@:", n, n == 1 ? @"song" : @"songs"]
                   name:@"Untitled Playlist"];
}

- (void)newPlaylist:(id)sender { [self namePlaylistWith:[NSArray array]]; }
- (void)newPlaylistFromSelection:(id)sender { [self namePlaylistWith:[[self selectedSongs] valueForKey:@"id"]]; }

- (void)playlistNamed:(PHName *)sender
{
    if (renaming) {
        if (![[sender name] isEqualToString:[renaming objectForKey:@"Artist"]])
            [self edit:@"rename" playlist:renaming name:[sender name] key:nil value:nil];
        return;
    }
    [self switchTo:YES force:NO];
    [self edit:@"create" playlist:nil name:[sender name] key:@"songs" value:newSongs];
}

/* ---- playing from the tables ---- */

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
    [shuffleButton setSelected:shuffle forSegment:0];
    [repeatButton setImage:PHIcon(repeat == PH_REPEAT_ONE ? 7 : 6) forSegment:0];
    [repeatButton setSelected:repeat != PH_REPEAT_OFF forSegment:0];
    [repeatButton setToolTip:repeat == PH_REPEAT_OFF ? @"Repeat: off" : repeat == PH_REPEAT_ALL ? @"Repeat: all" : @"Repeat: one song"];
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

/* Puts playList in playing order around song, which becomes the current one;
   nil starts at the beginning, or anywhere when shuffling. */
- (void)arrange:(NSDictionary *)song
{
    int i, n = [playList count], at = song ? (int)[playList indexOfObjectIdenticalTo:song] : -1;
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:n];
    int *order = shuffle && n > 0 ? malloc(n * sizeof(int)) : NULL;

    if (order) ph_shuffle(order, n, at);
    for (i = 0; i < n; i++) [list addObject:[playList objectAtIndex:order ? order[i] : i]];
    [nextRound release];
    nextRound = nil;
    [queue release];
    queue = [list retain];
    current = order || at < 0 ? 0 : at;
    free(order);
}

/* index -1 plays the whole list, from anywhere when shuffling. */
- (void)playQueue:(NSArray *)list from:(int)index
{
    [list retain];
    [playList release];
    playList = list;
    [self arrange:index >= 0 && index < (int)[list count] ? [list objectAtIndex:index] : nil];
    [self playIndex:current];
}

/* Before the order changes: the track opened early may no longer follow. */
- (void)dropNext
{
    ph_player_status s;

    if (player && chained) {        /* already heard, though not yet on screen */
        ph_player_get_status(player, &s);
        if (s.finished) [self advance];
    }
    if (nextPlayer) {
        if (chained) ph_player_set_next(player, NULL);
        [NSThread detachNewThreadSelector:@selector(retireThread:) toTarget:self
                               withObject:[NSValue valueWithPointer:nextPlayer]];
        nextPlayer = NULL;
    }
    chained = preloading = NO;
}

- (void)toggleShuffle:(id)sender
{
    [self dropNext];
    shuffle = !shuffle;
    [[NSUserDefaults standardUserDefaults] setBool:shuffle forKey:@"shuffle"];
    [self updateButton];
    if (queue) [self arrange:[queue objectAtIndex:current]];
}

- (void)setRepeat:(int)mode
{
    [self dropNext];
    repeat = mode;
    [[NSUserDefaults standardUserDefaults] setInteger:repeat forKey:@"repeat"];
    [self updateButton];
}

- (void)chooseRepeat:(id)sender { [self setRepeat:[sender tag]]; }
- (void)cycleRepeat:(id)sender { [self setRepeat:(repeat + 1) % 3]; }

/* Whether index, which follows current, starts the list again in a new order. */
- (BOOL)reshufflesAt:(int)index
{
    return shuffle && index == 0 && current == (int)[queue count] - 1 && current > 0;
}

- (NSArray *)roundAfter
{
    if (nextRound == nil) {
        int i, n = [queue count], *order = malloc(n * sizeof(int));
        NSMutableArray *list = [[NSMutableArray alloc] initWithCapacity:n];

        ph_shuffle(order, n, -1);
        for (i = 0; i < n; i++) [list addObject:[queue objectAtIndex:order[i]]];
        free(order);
        if ([list objectAtIndex:0] == [queue objectAtIndex:current])     /* not twice in a row */
            [list exchangeObjectAtIndex:0 withObjectAtIndex:n - 1];
        nextRound = list;
    }
    return nextRound;
}

/* The song that follows by itself, nil at the end. */
- (NSDictionary *)following
{
    int index = ph_next(current, [queue count], repeat, 0);

    if (index < 0) return nil;
    return [[self reshufflesAt:index] ? [self roundAfter] : queue objectAtIndex:index];
}

/* The index to go on with, -1 at the end. Takes up the new order if there is one. */
- (int)enterNext:(BOOL)skipped
{
    int index = ph_next(current, [queue count], repeat, skipped);

    if (index >= 0 && [self reshufflesAt:index]) {
        NSArray *old = queue;
        queue = [self roundAfter];
        nextRound = nil;
        current = [queue indexOfObjectIdenticalTo:[old objectAtIndex:current]];
        [old release];
    }
    return index;
}

- (BOOL)validateMenuItem:(id <NSMenuItem>)item
{
    SEL a = [item action];

    if (a == @selector(toggleShuffle:)) [item setState:shuffle ? NSOnState : NSOffState];
    if (a == @selector(toggleStar:)) {
        NSArray *ids = [self songsToStar];
        [item setTitle:[self allStarred:ids] ? @"Remove Star" : @"Star"];
        return connected && [ids count] > 0;
    }
    if (a == @selector(chooseRepeat:)) [item setState:[item tag] == repeat ? NSOnState : NSOffState];
    if (a == @selector(showAlbums:)) [item setState:inPlaylists ? NSOffState : NSOnState];
    if (a == @selector(showPlaylists:)) [item setState:inPlaylists ? NSOnState : NSOffState];
    if (a == @selector(renamePlaylist:) || a == @selector(deletePlaylist:)) return [self chosenPlaylist] != nil;
    if (a == @selector(removeSongs:)) return PHOwn(shown) && [trackTable numberOfSelectedRows] > 0;
    if (a == @selector(newPlaylistFromSelection:)) return connected && [trackTable numberOfSelectedRows] > 0;
    return (a != @selector(shuffleAll:) && a != @selector(newPlaylist:)) || connected;
}

- (void)playIndex:(int)index
{
    stayPaused = NO;
    ph_listen_start(&listen);
    [self playIndex:index at:0];
}

/* ---- reporting plays ---- */

- (void)report:(NSDictionary *)song counts:(BOOL)counts
{
    NSMutableDictionary *job = [NSMutableDictionary dictionaryWithDictionary:[self job:0]];

    [job setObject:song forKey:@"song"];
    [job setObject:[NSNumber numberWithBool:counts] forKey:@"counts"];
    [NSThread detachNewThreadSelector:@selector(reportThread:) toTarget:self withObject:job];
}

/* No time is sent: the server's clock is more trustworthy than an old Mac's. */
- (void)reportThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    BOOL counts = [[job objectForKey:@"counts"] boolValue];
    char err[PH_ERR_MAX], params[400];
    const ph_json *body;
    ph_json_doc *doc = NULL;
    size_t used = (size_t)sprintf(params, "submission=%s&id=", counts ? "true" : "false");
    int tries;

    ph_url_escape([[[job objectForKey:@"song"] objectForKey:@"id"] UTF8String], params + used, sizeof(params) - used);
    for (tries = 0; doc == NULL && tries < (counts ? 3 : 1); tries++) {
        if (tries) sleep(10);
        doc = ph_client_call([[job objectForKey:@"client"] bytes], "scrobble", params, &body, err);
    }
    if (doc) ph_json_free(doc);
    else if (counts)
        [self performSelectorOnMainThread:@selector(reportFailed:)
                               withObject:[NSString stringWithFormat:@"Play not recorded: %s", err] waitUntilDone:NO];
    [pool release];
}

- (void)reportFailed:(NSString *)message { [status setStringValue:message]; }

/* ---- */

- (void)jump:(id)sender
{
    if (queue == nil) return;
    ph_listen_moved(&listen);
    stayPaused = stayPaused || (player && !audio);
    [self playIndex:current at:[display elapsed]];
}

/* Opens a track in the background; playerOpened: gets it. */
- (void)openSong:(NSDictionary *)song at:(long)seconds preload:(BOOL)preload
{
    NSMutableDictionary *job = [NSMutableDictionary dictionaryWithDictionary:[self job:playRequest]];

    [job setObject:song forKey:@"song"];
    [job setObject:[NSNumber numberWithLong:seconds] forKey:@"start"];
    [job setObject:[NSNumber numberWithBool:preload] forKey:@"preload"];
    [NSThread detachNewThreadSelector:@selector(openThread:) toTarget:self withObject:job];
}

/* Makes index the current track, on screen. */
- (void)showIndex:(int)index at:(long)seconds
{
    NSDictionary *song = [queue objectAtIndex:index];

    /* a selection on the track that was playing moves along with playback */
    if (index != current && [trackTable numberOfSelectedRows] == 1
        && [trackTable selectedRow] == [self rowOfSong:[queue objectAtIndex:current]]
        && [self rowOfSong:song] >= 0) {
        current = index;
        [trackTable selectRow:[self rowOfSong:song] byExtendingSelection:NO];
        [trackTable scrollRowToVisible:[trackTable selectedRow]];
    }
    current = index;
    [self showFile];
    [self showStars];                       /* also moves the bold row */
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
        [playList release];
        [nextRound release];
        queue = playList = nextRound = nil;
        [self showFile];
        [trackTable setNeedsDisplay:YES];
        return;
    }
    [self showIndex:index at:seconds];
    [self openSong:[queue objectAtIndex:index] at:seconds preload:NO];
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
    ph_listen_start(&listen);
    [self showIndex:[self enterNext:NO] at:0];
    if (!chained) [self startAudio];
    chained = NO;
}

- (void)openThread:(NSDictionary *)job
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        [job objectForKey:@"request"], @"request", [job objectForKey:@"preload"], @"preload", [job objectForKey:@"song"], @"song", nil];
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
        /* the order may have changed since it was asked for */
        if (player == NULL || nextPlayer || [self following] != [reply objectForKey:@"song"]) {
            [NSThread detachNewThreadSelector:@selector(closeThread:) toTarget:self withObject:[reply objectForKey:@"player"]];
            return;
        }
        nextPlayer = p;
        chained = ph_player_rate(p) == ph_player_rate(player);
        if (chained) ph_player_set_next(player, p);
        return;
    }
    if (p == NULL) { [status setStringValue:[reply objectForKey:@"error"]]; return; }
    player = p;
    [self showCount];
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
    if (queue) [self playIndex:[self enterNext:YES]];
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

- (void)watchPlayer
{
    ph_player_status s;
    NSDictionary *song;
    int events;

    if (player == NULL || audio == NULL) return;
    ph_player_get_status(player, &s);
    [display setElapsed:s.played / ph_player_rate(player)];
    song = [queue objectAtIndex:current];
    events = ph_listen_update(&listen, s.played, ph_player_rate(player), [[song objectForKey:@"seconds"] longValue]);
    if (events & PH_LISTEN_STARTED) [self report:song counts:NO];
    if (events & PH_LISTEN_COUNTS) [self report:song counts:YES];
    /* fully decoded: some ten seconds are left, so get the next one ready */
    if (s.loaded && !s.failed && !preloading && (song = [self following]) != nil) {
        preloading = YES;
        [self openSong:song at:0 preload:YES];
    }
    if (!s.finished) return;
    if (chained) { [self advance]; return; }
    if (endTicks++ == 0) return;    /* the hardware buffer is still playing out */
    if (s.failed) {
        [status setStringValue:[NSString stringWithFormat:@"%s", s.error]];
        playRequest++;
        [self closePlayer];
    } else if (nextPlayer) [self advance];
    else [self playIndex:[self enterNext:NO]];
}

/* Tiger only frees autoreleased objects after an event. With nobody at the keyboard
   those from timers and drawing would pile up for hours, so this frees its own at
   once, and sends an empty event twice a minute for the rest. */
- (void)tick:(NSTimer *)timer
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];

    [self watchPlayer];
    if (++ticks % 120 == 0)
        [NSApp postEvent:[NSEvent otherEventWithType:NSApplicationDefined location:NSZeroPoint modifierFlags:0
            timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
    [pool release];
}

- (void)stop
{
    ph_audio_stop(audio);
    audio = NULL;
}

@end
