#import "PHController.h"
#import "PHKeys.h"

/* Objective-C 1.0, 10.4 API only: no properties, no NSInteger, no fast
   enumeration, manual retain/release. The UI is built in code because there
   is no ibtool on the Linux side to compile nibs. */

/* Public in practice but undeclared in the 10.4 headers. Without it, a nib-less
   app has no working application menu on Tiger. */
@interface NSApplication (PHAppleMenu)
- (void)setAppleMenu:(NSMenu *)menu;
@end

static NSMenu *PHAddMenu(NSMenu *bar, NSString *title)
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:title] autorelease];
    NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""] autorelease];
    [item setSubmenu:menu];
    [bar addItem:item];
    return menu;
}

static void PHBuildMenu(id controller, PHKeys *keys)
{
    NSMenu *bar = [[[NSMenu alloc] initWithTitle:@""] autorelease], *m;
    NSArray *modes = [NSArray arrayWithObjects:@"Repeat Off", @"Repeat All", @"Repeat One", nil];    /* as PH_REPEAT_... */
    int i;
    unichar right = NSRightArrowFunctionKey, left = NSLeftArrowFunctionKey;

    m = PHAddMenu(bar, @"");
    [m addItemWithTitle:@"About PowerHonk" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [m addItem:[NSMenuItem separatorItem]];
    [[m addItemWithTitle:@"Connect to Server..." action:@selector(showLogin:) keyEquivalent:@"k"] setTarget:controller];
    [[m addItemWithTitle:@"Keyboard Shortcuts..." action:@selector(show:) keyEquivalent:@""] setTarget:keys];
    [m addItem:[NSMenuItem separatorItem]];
    [m addItemWithTitle:@"Hide PowerHonk" action:@selector(hide:) keyEquivalent:@"h"];
    [m addItem:[NSMenuItem separatorItem]];
    [m addItemWithTitle:@"Quit PowerHonk" action:@selector(terminate:) keyEquivalent:@"q"];
    [NSApp setMainMenu:bar];
    if ([NSApp respondsToSelector:@selector(setAppleMenu:)])
        [NSApp setAppleMenu:m];

    m = PHAddMenu(bar, @"File");
    [[m addItemWithTitle:@"New Playlist..." action:@selector(newPlaylist:) keyEquivalent:@"n"] setTarget:controller];
    [[m addItemWithTitle:@"New Playlist from Selection..." action:@selector(newPlaylistFromSelection:)
           keyEquivalent:@"N"] setTarget:controller];
    [m addItem:[NSMenuItem separatorItem]];
    [[m addItemWithTitle:@"Rename Playlist..." action:@selector(renamePlaylist:) keyEquivalent:@""] setTarget:controller];
    [[m addItemWithTitle:@"Delete Playlist..." action:@selector(deletePlaylist:) keyEquivalent:@""] setTarget:controller];
    [m addItem:[NSMenuItem separatorItem]];
    [[m addItemWithTitle:@"Remove Songs from Playlist" action:@selector(removeSongs:) keyEquivalent:@""] setTarget:controller];

    m = PHAddMenu(bar, @"Edit");        /* text fields get these from the menu */
    [m addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [m addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [m addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [m addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [m addItem:[NSMenuItem separatorItem]];
    [[m addItemWithTitle:@"Find" action:@selector(find:) keyEquivalent:@"f"] setTarget:controller];

    m = PHAddMenu(bar, @"View");
    [[m addItemWithTitle:@"Albums" action:@selector(showAlbums:) keyEquivalent:@"1"] setTarget:controller];
    [[m addItemWithTitle:@"Playlists" action:@selector(showPlaylists:) keyEquivalent:@"2"] setTarget:controller];

    m = PHAddMenu(bar, @"Controls");
    [[m addItemWithTitle:@"Play/Pause" action:@selector(togglePlay:) keyEquivalent:@"p"] setTarget:controller];
    [[m addItemWithTitle:@"Next" action:@selector(next:)
           keyEquivalent:[NSString stringWithCharacters:&right length:1]] setTarget:controller];
    [[m addItemWithTitle:@"Previous" action:@selector(previous:)
           keyEquivalent:[NSString stringWithCharacters:&left length:1]] setTarget:controller];
    [m addItem:[NSMenuItem separatorItem]];
    [[m addItemWithTitle:@"Star" action:@selector(toggleStar:) keyEquivalent:@"d"] setTarget:controller];
    [m addItem:[NSMenuItem separatorItem]];
    [[m addItemWithTitle:@"Shuffle" action:@selector(toggleShuffle:) keyEquivalent:@"s"] setTarget:controller];
    [[m addItemWithTitle:@"Shuffle All Songs" action:@selector(shuffleAll:) keyEquivalent:@"S"] setTarget:controller];
    [m addItem:[NSMenuItem separatorItem]];
    for (i = 0; i < 3; i++) {
        NSMenuItem *item = (NSMenuItem *)[m addItemWithTitle:[modes objectAtIndex:i] action:@selector(chooseRepeat:) keyEquivalent:@""];
        [item setTarget:controller];
        [item setTag:i];
    }
}

@interface PHAppDelegate : NSObject
{
    PHController *controller;
    PHKeys *keys;
}
@end

@implementation PHAppDelegate

- (void)applicationWillFinishLaunching:(NSNotification *)note
{
    controller = [[PHController alloc] init];
    keys = [[PHKeys alloc] initWithTarget:controller];
    PHBuildMenu(controller, keys);
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    [controller start];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)applicationWillTerminate:(NSNotification *)note
{
    [controller stop];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return YES;
}

@end

int main(void)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    PHAppDelegate *delegate;

    [PHApplication sharedApplication];
    delegate = [[PHAppDelegate alloc] init];
    [NSApp setDelegate:delegate];
    [NSApp run];

    [delegate release];
    [pool release];
    return 0;
}
