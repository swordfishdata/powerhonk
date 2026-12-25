#import <Cocoa/Cocoa.h>
#include <sys/types.h>
#include <sys/sysctl.h>

/* Objective-C 1.0, 10.4 API only: no properties, no NSInteger, no fast
   enumeration, manual retain/release. The UI is built in code because there
   is no ibtool on the Linux side to compile nibs. */

/* Public in practice but undeclared in the 10.4 headers. Without it, a nib-less
   app has no working application menu on Tiger. */
@interface NSApplication (PHAppleMenu)
- (void)setAppleMenu:(NSMenu *)menu;
@end

@interface PHAppDelegate : NSObject
{
    NSWindow *window;
}
@end

static NSString *PHMachineModel(void)
{
    char model[64];
    size_t len = sizeof(model);

    if (sysctlbyname("hw.model", model, &len, NULL, 0) != 0)
        return @"unknown Mac";
    model[sizeof(model) - 1] = '\0';
    return [NSString stringWithUTF8String:model];
}

static void PHBuildMenu(void)
{
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];

    [appMenu addItemWithTitle:@"About PowerHonk"
                       action:@selector(orderFrontStandardAboutPanel:)
                keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Hide PowerHonk" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit PowerHonk" action:@selector(terminate:) keyEquivalent:@"q"];

    [appItem setSubmenu:appMenu];
    [bar addItem:appItem];
    [NSApp setMainMenu:bar];
    if ([NSApp respondsToSelector:@selector(setAppleMenu:)])
        [NSApp setAppleMenu:appMenu];

    [appItem release];
    [appMenu release];
    [bar release];
}

@implementation PHAppDelegate

- (void)applicationWillFinishLaunching:(NSNotification *)note
{
    PHBuildMenu();
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSRect frame = NSMakeRect(0, 0, 420, 160);
    NSTextField *label;

    window = [[NSWindow alloc] initWithContentRect:frame
                                         styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask
                                           backing:NSBackingStoreBuffered
                                             defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:@"PowerHonk"];

    label = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 40, 380, 80)];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label setBordered:NO];
    [label setDrawsBackground:NO];
    [label setAlignment:NSCenterTextAlignment];
    [label setFont:[NSFont systemFontOfSize:16.0]];
    [label setStringValue:[NSString stringWithFormat:@"Hello from Linux!\n%@\nMac OS X %@",
        PHMachineModel(),
        [[NSProcessInfo processInfo] operatingSystemVersionString]]];
    [[window contentView] addSubview:label];
    [label release];

    [window center];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return YES;
}

- (void)dealloc
{
    [window release];
    [super dealloc];
}

@end

int main(void)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    PHAppDelegate *delegate;

    [NSApplication sharedApplication];
    delegate = [[PHAppDelegate alloc] init];
    [NSApp setDelegate:delegate];
    [NSApp run];

    [delegate release];
    [pool release];
    return 0;
}
