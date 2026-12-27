#import "PHKeys.h"
#include <IOKit/hidsystem/IOLLEvent.h>
#include <IOKit/hidsystem/ev_keymap.h>

#define SIGNATURE 'PHnk'

static PHKeys *shared;

@interface PHKeys (Private)
- (void)mediaKey:(int)key down:(BOOL)down repeat:(BOOL)repeat;
- (void)perform:(int)which;
- (void)registerAll;
@end

@implementation PHApplication

- (void)sendEvent:(NSEvent *)event
{
    if ([event type] == NSSystemDefined && [event subtype] == NX_SUBTYPE_AUX_CONTROL_BUTTONS) {
        int data = [event data1];       /* key, then state (10 is down), then repeat */
        [shared mediaKey:(data >> 16) & 0xffff down:((data >> 8) & 0xff) == NX_KEYDOWN repeat:data & 1];
    }
    [super sendEvent:event];
}

@end

static OSStatus PHHotKey(EventHandlerCallRef next, EventRef event, void *ctx)
{
    EventHotKeyID key;

    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr
        || key.signature != SIGNATURE) return eventNotHandledErr;
    [(PHKeys *)ctx perform:key.id];
    return noErr;
}

static NSString *PHSlot(int which) { return [NSString stringWithFormat:@"shortcut%d", which]; }

/* What to call a key press, e.g. "Cmd-Opt-P" or "F6". A key the system has no
   character for is still usable, by number. */
static NSString *PHKeyName(NSEvent *event)
{
    static const struct { unichar c; NSString *name; } named[] = {
        { ' ', @"Space" }, { '\r', @"Return" }, { 3, @"Enter" }, { '\t', @"Tab" }, { 25, @"Tab" },
        { NSUpArrowFunctionKey, @"Up" }, { NSDownArrowFunctionKey, @"Down" }, { NSLeftArrowFunctionKey, @"Left" },
        { NSRightArrowFunctionKey, @"Right" }, { NSHomeFunctionKey, @"Home" }, { NSEndFunctionKey, @"End" },
        { NSPageUpFunctionKey, @"Page Up" }, { NSPageDownFunctionKey, @"Page Down" }, { NSHelpFunctionKey, @"Help" },
        { NSInsertFunctionKey, @"Insert" }, { NSPauseFunctionKey, @"Pause" } };
    NSMutableString *s = [NSMutableString string];
    NSString *text = [event charactersIgnoringModifiers], *key = nil;
    unichar c = [text length] ? [text characterAtIndex:0] : 0;
    unsigned mods = [event modifierFlags], i;

    if (mods & NSControlKeyMask) [s appendString:@"Ctrl-"];
    if (mods & NSAlternateKeyMask) [s appendString:@"Opt-"];
    if (mods & NSShiftKeyMask) [s appendString:@"Shift-"];
    if (mods & NSCommandKeyMask) [s appendString:@"Cmd-"];
    for (i = 0; i < sizeof(named) / sizeof(named[0]); i++) if (c == named[i].c) key = named[i].name;
    if (c >= NSF1FunctionKey && c <= NSF35FunctionKey) key = [NSString stringWithFormat:@"F%d", c - NSF1FunctionKey + 1];
    if (key == nil && c > ' ' && c < 0xf700 && c != 0x7f) key = [[text substringToIndex:1] uppercaseString];
    if (key == nil) key = [NSString stringWithFormat:@"Key %d", [event keyCode]];
    [s appendString:key];
    return s;
}

@implementation PHKeys

- (id)initWithTarget:(id)t
{
    EventTypeSpec pressed = { kEventClassKeyboard, kEventHotKeyPressed };

    if ((self = [super init]) == nil) return nil;
    target = t;
    shared = self;
    InstallEventHandler(GetApplicationEventTarget(), NewEventHandlerUPP(PHHotKey), 1, &pressed, self, NULL);
    [self registerAll];
    return self;
}

- (void)perform:(int)which
{
    if (recording) return;
    if (which == PH_KEY_PLAY) [NSApp sendAction:@selector(togglePlay:) to:target from:self];
    if (which == PH_KEY_NEXT) [NSApp sendAction:@selector(next:) to:target from:self];
    if (which == PH_KEY_PREVIOUS) [NSApp sendAction:@selector(previous:) to:target from:self];
}

- (void)mediaKey:(int)key down:(BOOL)down repeat:(BOOL)repeat
{
    NSString *name = [NSString stringWithFormat:@"number %d", key];
    int which = -1;

    if (!down || repeat) return;
    switch (key) {
    case NX_KEYTYPE_PLAY: which = PH_KEY_PLAY; name = @"Play/Pause"; break;
    /* some keyboards send fast forward and rewind from their skip keys */
    case NX_KEYTYPE_NEXT: case NX_KEYTYPE_FAST: which = PH_KEY_NEXT; name = @"Next"; break;
    case NX_KEYTYPE_PREVIOUS: case NX_KEYTYPE_REWIND: which = PH_KEY_PREVIOUS; name = @"Previous"; break;
    case NX_KEYTYPE_SOUND_UP: name = @"Volume Up"; break;
    case NX_KEYTYPE_SOUND_DOWN: name = @"Volume Down"; break;
    case NX_KEYTYPE_MUTE: name = @"Mute"; break;
    case NX_KEYTYPE_CAPS_LOCK: return;
    }
    [seen setStringValue:[NSString stringWithFormat:@"Last media key pressed: %@", name]];
    if (which >= 0) [self perform:which];
}

/* ---- shortcuts ---- */

- (void)unregisterAll
{
    int i;
    for (i = 0; i < PH_KEYS; i++) {
        if (refs[i]) UnregisterEventHotKey(refs[i]);
        refs[i] = NULL;
    }
}

- (void)registerAll
{
    int i;

    [self unregisterAll];
    for (i = 0; i < PH_KEYS; i++) {
        NSDictionary *d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:PHSlot(i)];
        EventHotKeyID key = { SIGNATURE, i };
        NSString *label = d ? [d objectForKey:@"label"] : @"None";
        if (d && RegisterEventHotKey([[d objectForKey:@"code"] intValue], [[d objectForKey:@"modifiers"] intValue], key,
                                     GetApplicationEventTarget(), 0, &refs[i]) != noErr) {
            refs[i] = NULL;
            label = [label stringByAppendingString:@" (taken)"];
        }
        [buttons[i] setTitle:label];
    }
}

- (void)assign:(NSEvent *)event to:(int)which
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    unsigned mods = [event modifierFlags];
    int i, code = [event keyCode], carbon = 0;

    if (mods & NSCommandKeyMask) carbon |= cmdKey;
    if (mods & NSAlternateKeyMask) carbon |= optionKey;
    if (mods & NSControlKeyMask) carbon |= controlKey;
    if (mods & NSShiftKeyMask) carbon |= shiftKey;
    for (i = 0; i < PH_KEYS; i++) {         /* one key, one meaning */
        NSDictionary *d = [defaults dictionaryForKey:PHSlot(i)];
        if (d && [[d objectForKey:@"code"] intValue] == code && [[d objectForKey:@"modifiers"] intValue] == carbon)
            [defaults removeObjectForKey:PHSlot(i)];
    }
    [defaults setObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithInt:code], @"code",
        [NSNumber numberWithInt:carbon], @"modifiers", PHKeyName(event), @"label", nil] forKey:PHSlot(which)];
}

/* Waits for a key. A plain letter or digit is refused, since it would no longer
   reach any program; Escape or a click leaves things as they were. */
- (void)record:(NSButton *)sender
{
    int which = [sender tag];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:15];

    if (recording) return;
    recording = YES;
    [self unregisterAll];
    [sender setTitle:@"Press a key..."];
    for (;;) {
        NSEvent *event = [NSApp nextEventMatchingMask:NSKeyDownMask | NSLeftMouseDownMask untilDate:until
                                               inMode:NSEventTrackingRunLoopMode dequeue:YES];
        NSString *text;
        unichar c;
        BOOL modified;

        if (event == nil || [event type] != NSKeyDown) break;
        if ([event isARepeat]) continue;
        text = [event charactersIgnoringModifiers];
        c = [text length] ? [text characterAtIndex:0] : 0;
        modified = ([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask | NSAlternateKeyMask)) != 0;
        if (!modified && c == 27) break;
        if (!modified && (c == 0x7f || c == 8 || c == NSDeleteFunctionKey)) {
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:PHSlot(which)];
            break;
        }
        if (!modified && c != 0 && c < 0xf700) { NSBeep(); continue; }
        if (!modified && c >= NSUpArrowFunctionKey && c <= NSRightArrowFunctionKey) { NSBeep(); continue; }
        [self assign:event to:which];
        break;
    }
    recording = NO;
    [self registerAll];
}

- (NSTextField *)text:(NSString *)s at:(NSRect)frame small:(BOOL)small
{
    NSTextField *f = [[[NSTextField alloc] initWithFrame:frame] autorelease];

    [f setEditable:NO];
    [f setBordered:NO];
    [f setDrawsBackground:NO];
    [f setStringValue:s];
    if (small) [f setFont:[NSFont systemFontOfSize:11]];
    [[panel contentView] addSubview:f];
    return f;
}

- (void)build
{
    NSArray *names = [NSArray arrayWithObjects:@"Play/Pause:", @"Next:", @"Previous:", nil];
    int i;

    panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 360, 262)
        styleMask:NSTitledWindowMask | NSClosableWindowMask backing:NSBackingStoreBuffered defer:YES];
    [panel setTitle:@"Keyboard Shortcuts"];
    [panel setReleasedWhenClosed:NO];
    [self text:@"These work while any program is in front. Click a button, then press a function key or a combination "
               @"with Cmd, Opt or Ctrl. Delete clears it, Esc cancels." at:NSMakeRect(20, 198, 320, 46) small:YES];
    for (i = 0; i < PH_KEYS; i++) {
        float y = 158 - 34 * i;
        [[self text:[names objectAtIndex:i] at:NSMakeRect(20, y + 7, 110, 17) small:NO] setAlignment:NSRightTextAlignment];
        buttons[i] = [[[NSButton alloc] initWithFrame:NSMakeRect(134, y, 190, 32)] autorelease];
        [buttons[i] setBezelStyle:NSRoundedBezelStyle];
        [buttons[i] setTag:i];
        [buttons[i] setTarget:self];
        [buttons[i] setAction:@selector(record:)];
        [[panel contentView] addSubview:buttons[i]];
    }
    [self text:@"Play and skip keys on a keyboard that has them work without any setup." at:NSMakeRect(20, 40, 320, 32) small:YES];
    seen = [self text:@"Last media key pressed: none yet" at:NSMakeRect(20, 16, 320, 15) small:YES];
    [panel center];
}

- (void)show:(id)sender
{
    if (panel == nil) {
        [self build];
        [self registerAll];             /* fills in the buttons */
    }
    [panel makeKeyAndOrderFront:nil];
}

@end
