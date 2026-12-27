#import <Cocoa/Cocoa.h>
#include <Carbon/Carbon.h>

/* Control from the keyboard while any program is in front, in two ways:
   - Media keys. The system turns those of any keyboard it understands into the
     same events, which PHApplication picks up. Nothing here depends on a model.
   - Shortcuts: any key or combination the user assigns, for keyboards without
     media keys. Volume keys are left to the system. */

enum { PH_KEY_PLAY, PH_KEY_NEXT, PH_KEY_PREVIOUS, PH_KEYS };

@interface PHApplication : NSApplication
@end

/* Sends togglePlay:, next: and previous: to its target. */
@interface PHKeys : NSObject
{
    id target;
    NSWindow *panel;
    NSButton *buttons[PH_KEYS];
    NSTextField *seen;                  /* the last media key, to try out a keyboard */
    EventHotKeyRef refs[PH_KEYS];
    BOOL recording;
}
- (id)initWithTarget:(id)t;
- (void)show:(id)sender;
@end
