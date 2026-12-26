#import "PHName.h"

@implementation PHName

- (void)button:(NSString *)title at:(float)x action:(SEL)a key:(NSString *)key
{
    NSButton *b = [[[NSButton alloc] initWithFrame:NSMakeRect(x, 12, 100, 32)] autorelease];
    [b setBezelStyle:NSRoundedBezelStyle];
    [b setTitle:title];
    [b setTarget:self];
    [b setAction:a];
    [b setKeyEquivalent:key];
    [[panel contentView] addSubview:b];
}

- (id)initWithTarget:(id)t action:(SEL)a
{
    if ((self = [super init]) == nil) return nil;
    target = t;
    action = a;
    panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 124) styleMask:NSTitledWindowMask
                                         backing:NSBackingStoreBuffered defer:YES];
    message = [[[NSTextField alloc] initWithFrame:NSMakeRect(20, 90, 340, 17)] autorelease];
    [message setEditable:NO];
    [message setBordered:NO];
    [message setDrawsBackground:NO];
    [[panel contentView] addSubview:message];
    field = [[[NSTextField alloc] initWithFrame:NSMakeRect(20, 60, 340, 22)] autorelease];
    [[panel contentView] addSubview:field];
    [panel setInitialFirstResponder:field];
    [self button:@"OK" at:265 action:@selector(accept:) key:@"\r"];
    [self button:@"Cancel" at:165 action:@selector(cancel:) key:@"\033"];
    return self;
}

- (void)showOnWindow:(NSWindow *)window message:(NSString *)text name:(NSString *)name
{
    if ([panel isVisible] || [window attachedSheet]) return;
    [message setStringValue:text];
    [field setStringValue:name];
    [panel makeFirstResponder:field];
    [field selectText:nil];
    [NSApp beginSheet:panel modalForWindow:window modalDelegate:nil didEndSelector:NULL contextInfo:NULL];
}

- (NSString *)name
{
    NSString *s = [[field stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [s length] > 100 ? [s substringToIndex:100] : s;
}

- (void)cancel:(id)sender
{
    [NSApp endSheet:panel];
    [panel orderOut:nil];
}

- (void)accept:(id)sender
{
    if ([[self name] length] == 0) { NSBeep(); return; }
    [self cancel:nil];
    [NSApp sendAction:action to:target from:self];
}

@end
