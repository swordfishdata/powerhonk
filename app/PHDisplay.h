#import <Cocoa/Cocoa.h>

/* The rounded "LCD" panel: track, artist and album, and progress. */
@interface PHDisplay : NSView
{
    NSString *title, *subtitle;
    long elapsed, total;
    BOOL dragging;
    id target;
    SEL action;
}
/* Sent when the user picks a new position; read it with elapsed. */
- (void)setTarget:(id)t action:(SEL)a;
- (long)elapsed;
/* nil title: idle */
- (void)setTitle:(NSString *)t subtitle:(NSString *)s total:(long)seconds;
- (void)setElapsed:(long)seconds;
@end

/* Cover art, scaled to fit, with a placeholder when there is none. */
@interface PHArtView : NSView
{
    NSImage *image;
}
- (void)setImage:(NSImage *)i;
@end
