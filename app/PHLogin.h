#import <Cocoa/Cocoa.h>
#include "../core/ph_subsonic.h"

/* Server and user live in the preferences, the password in the Keychain. */
BOOL PHLoadLogin(ph_client *client);
void PHSaveLogin(NSString *server, NSString *user, NSString *password);

/* The connection sheet. Calls action on target when Connect is pressed. */
@interface PHLogin : NSObject
{
    NSWindow *panel;
    NSTextField *server, *user, *password, *message;
    id target;
    SEL action;
}
- (id)initWithTarget:(id)t action:(SEL)a;
- (void)showOnWindow:(NSWindow *)window message:(NSString *)text;
- (NSString *)server;
- (NSString *)user;
- (NSString *)password;
@end
