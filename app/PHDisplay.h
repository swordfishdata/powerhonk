#import <Cocoa/Cocoa.h>

/* A star, 13 by 13: gold when on, otherwise a faint outline. */
NSImage *PHStar(BOOL on);

/* The rounded "LCD" panel: track, artist and album, and progress. */
@interface PHDisplay : NSView
{
    NSString *title, *subtitle;
    long elapsed, total;
    BOOL dragging, starred;
    id target;
    SEL action, starAction;
}
/* action is sent when the user picks a new position; read it with elapsed.
   starAction is sent when the star is clicked. */
- (void)setTarget:(id)t action:(SEL)a starAction:(SEL)s;
- (void)setStarred:(BOOL)on;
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
