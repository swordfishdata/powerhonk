#import "PHLogin.h"
#include <Security/Security.h>
#include <string.h>

static const char service[] = "PowerHonk";

static NSString *PHFindPassword(NSString *user, SecKeychainItemRef *item)
{
    const char *account = [user UTF8String];
    UInt32 len = 0;
    void *data = NULL;
    NSString *found = nil;

    if (SecKeychainFindGenericPassword(NULL, strlen(service), service, strlen(account), account,
                                       &len, &data, item) == noErr) {
        found = [[[NSString alloc] initWithBytes:data length:len encoding:NSUTF8StringEncoding] autorelease];
        SecKeychainItemFreeContent(NULL, data);
    }
    return found;
}

BOOL PHLoadLogin(ph_client *client)
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *server = [d stringForKey:@"server"], *user = [d stringForKey:@"user"], *password;

    if (server == nil || user == nil || (password = PHFindPassword(user, NULL)) == nil)
        return NO;
    return ph_client_set(client, [server UTF8String], [user UTF8String], [password UTF8String]) == 0;
}

void PHSaveLogin(NSString *server, NSString *user, NSString *password)
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    const char *account = [user UTF8String], *secret = [password UTF8String];
    SecKeychainItemRef item = NULL;
    NSString *old = PHFindPassword(user, &item);

    [d setObject:server forKey:@"server"];
    [d setObject:user forKey:@"user"];
    [d synchronize];
    if (item == NULL)
        SecKeychainAddGenericPassword(NULL, strlen(service), service, strlen(account), account,
                                      strlen(secret), secret, NULL);
    else {
        if (![old isEqualToString:password])
            SecKeychainItemModifyContent(item, NULL, strlen(secret), secret);
        CFRelease(item);
    }
}

@implementation PHLogin

- (NSTextField *)labelAt:(NSRect)frame text:(NSString *)text
{
    NSTextField *f = [[[NSTextField alloc] initWithFrame:frame] autorelease];
    [f setStringValue:text];
    [f setEditable:NO];
    [f setBordered:NO];
    [f setDrawsBackground:NO];
    [[panel contentView] addSubview:f];
    return f;
}

- (NSTextField *)field:(Class)c at:(float)y label:(NSString *)text
{
    NSTextField *f = [[[c alloc] initWithFrame:NSMakeRect(110, y, 250, 22)] autorelease];
    [[self labelAt:NSMakeRect(15, y - 2, 90, 20) text:text] setAlignment:NSRightTextAlignment];
    [[panel contentView] addSubview:f];
    return f;
}

- (NSButton *)button:(NSString *)title at:(float)x action:(SEL)a key:(NSString *)key
{
    NSButton *b = [[[NSButton alloc] initWithFrame:NSMakeRect(x, 12, 100, 32)] autorelease];
    [b setTitle:title];
    [b setBezelStyle:NSRoundedBezelStyle];
    [b setTarget:self];
    [b setAction:a];
    [b setKeyEquivalent:key];
    [[panel contentView] addSubview:b];
    return b;
}

- (id)initWithTarget:(id)t action:(SEL)a
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    if ((self = [super init]) == nil) return nil;
    target = t;
    action = a;
    panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 200) styleMask:NSTitledWindowMask
                                         backing:NSBackingStoreBuffered defer:YES];
    message = [self labelAt:NSMakeRect(20, 154, 340, 36) text:@""];
    server = [self field:[NSTextField class] at:122 label:@"Server:"];
    user = [self field:[NSTextField class] at:90 label:@"User:"];
    password = [self field:[NSSecureTextField class] at:58 label:@"Password:"];
    [server setNextKeyView:user];
    [user setNextKeyView:password];
    [password setNextKeyView:server];
    [panel setInitialFirstResponder:server];
    [[server cell] setPlaceholderString:@"10.0.0.5:4533"];
    if ([d stringForKey:@"server"]) [server setStringValue:[d stringForKey:@"server"]];
    if ([d stringForKey:@"user"]) [user setStringValue:[d stringForKey:@"user"]];
    [self button:@"Connect" at:265 action:@selector(connect:) key:@"\r"];
    [self button:@"Cancel" at:165 action:@selector(cancel:) key:@"\033"];
    return self;
}

- (void)showOnWindow:(NSWindow *)window message:(NSString *)text
{
    [message setStringValue:text];
    if ([panel isVisible]) return;
    [NSApp beginSheet:panel modalForWindow:window modalDelegate:nil didEndSelector:NULL contextInfo:NULL];
}

- (void)cancel:(id)sender
{
    [NSApp endSheet:panel];
    [panel orderOut:nil];
}

- (void)connect:(id)sender
{
    [self cancel:sender];
    [target performSelector:action withObject:self];
}

- (NSString *)server { return [server stringValue]; }
- (NSString *)user { return [user stringValue]; }
- (NSString *)password { return [password stringValue]; }

- (void)dealloc
{
    [panel release];
    [super dealloc];
}

@end
