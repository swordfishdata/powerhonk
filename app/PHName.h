#import <Cocoa/Cocoa.h>

/* A sheet asking for a name. Calls action on target when OK is pressed. */
@interface PHName : NSObject
{
    NSWindow *panel;
    NSTextField *message, *field;
    id target;
    SEL action;
}
- (id)initWithTarget:(id)t action:(SEL)a;
- (void)showOnWindow:(NSWindow *)window message:(NSString *)text name:(NSString *)name;
- (NSString *)name;
@end
