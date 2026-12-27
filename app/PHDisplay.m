#import "PHDisplay.h"
#include <math.h>

/* NSBezierPath has no rounded rectangles, and there is no NSGradient, until
   10.5. */
static NSBezierPath *PHRounded(NSRect r, float radius)
{
    NSBezierPath *p = [NSBezierPath bezierPath];
    float x0 = NSMinX(r), x1 = NSMaxX(r), y0 = NSMinY(r), y1 = NSMaxY(r);

    [p moveToPoint:NSMakePoint(x0 + radius, y0)];
    [p appendBezierPathWithArcFromPoint:NSMakePoint(x1, y0) toPoint:NSMakePoint(x1, y1) radius:radius];
    [p appendBezierPathWithArcFromPoint:NSMakePoint(x1, y1) toPoint:NSMakePoint(x0, y1) radius:radius];
    [p appendBezierPathWithArcFromPoint:NSMakePoint(x0, y1) toPoint:NSMakePoint(x0, y0) radius:radius];
    [p appendBezierPathWithArcFromPoint:NSMakePoint(x0, y0) toPoint:NSMakePoint(x1, y0) radius:radius];
    [p closePath];
    return p;
}

static void PHText(NSString *s, NSRect r, NSFont *font, float white, NSTextAlignment align)
{
    NSMutableParagraphStyle *style = [[[NSParagraphStyle defaultParagraphStyle] mutableCopy] autorelease];
    [style setAlignment:align];
    [style setLineBreakMode:NSLineBreakByTruncatingTail];
    [s drawInRect:r withAttributes:[NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName,
        [NSColor colorWithCalibratedWhite:white alpha:1], NSForegroundColorAttributeName,
        style, NSParagraphStyleAttributeName, nil]];
}

static NSString *PHClock(long s)
{
    if (s >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, s / 60 % 60, s % 60];
    return [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

/* Gold when on, otherwise a faint outline to show where to click. */
NSImage *PHStar(BOOL on)
{
    static NSImage *images[2];
    NSBezierPath *p;
    int i;

    if (images[on]) return images[on];
    images[on] = [[NSImage alloc] initWithSize:NSMakeSize(13, 13)];
    p = [NSBezierPath bezierPath];
    for (i = 0; i < 10; i++) {
        double a = M_PI / 2 + i * M_PI / 5, r = i % 2 ? 2.5 : 6;
        NSPoint q = NSMakePoint(6.5 + r * cos(a), 5.9 + r * sin(a));
        if (i) [p lineToPoint:q]; else [p moveToPoint:q];
    }
    [p closePath];
    [images[on] lockFocus];
    if (on) {
        [[NSColor colorWithCalibratedRed:1 green:0.76 blue:0.1 alpha:1] set];
        [p fill];
        [[NSColor colorWithCalibratedRed:0.72 green:0.47 blue:0 alpha:1] set];
    } else [[NSColor colorWithCalibratedWhite:0.72 alpha:1] set];
    [p setLineWidth:0.8];
    [p stroke];
    [images[on] unlockFocus];
    return images[on];
}

@implementation PHDisplay

- (void)setTitle:(NSString *)t subtitle:(NSString *)s total:(long)seconds
{
    t = [t copy];
    s = [s copy];
    [title release];
    [subtitle release];
    title = t;
    subtitle = s;
    total = seconds;
    elapsed = 0;
    dragging = NO;
    [self setNeedsDisplay:YES];
}

- (void)setTarget:(id)t action:(SEL)a starAction:(SEL)s { target = t; action = a; starAction = s; }

- (void)setStarred:(BOOL)on
{
    if (on == starred) return;
    starred = on;
    [self setNeedsDisplay:YES];
}

/* Above the total time, level with the two lines of text. */
- (NSRect)star
{
    return NSMakeRect(NSWidth([self bounds]) - 48, NSHeight([self bounds]) - 26, 13, 13);
}
- (long)elapsed { return elapsed; }

- (void)setElapsed:(long)seconds
{
    if (dragging || seconds == elapsed) return;
    elapsed = seconds;
    [self setNeedsDisplay:YES];
}

- (NSRect)bar
{
    return NSMakeRect(58.5, 7.5, NSWidth([self bounds]) - 118, 8);
}

/* A metal window would otherwise move when dragged from here. */
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return NO; }

- (void)mouseDown:(NSEvent *)event
{
    NSRect bar = [self bar];
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    if (title && NSPointInRect(p, NSInsetRect([self star], -6, -5))) {
        [NSApp sendAction:starAction to:target from:self];
        return;
    }
    if (title == nil || total <= 0 || !NSPointInRect(p, NSInsetRect(bar, -4, -5))) return;
    dragging = YES;
    for (;;) {
        float k = (p.x - NSMinX(bar)) / NSWidth(bar);
        elapsed = (long)(total * (k < 0 ? 0 : k > 1 ? 1 : k));
        [self setNeedsDisplay:YES];
        if ([event type] == NSLeftMouseUp) break;
        event = [[self window] nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask];
        p = [self convertPoint:[event locationInWindow] fromView:nil];
    }
    dragging = NO;
    [NSApp sendAction:action to:target from:self];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect r = NSInsetRect([self bounds], 0.5, 0.5), bar;
    NSBezierPath *shape = PHRounded(r, 7);
    float y, h = NSHeight(r), w = NSWidth(r);

    [NSGraphicsContext saveGraphicsState];
    [shape addClip];
    for (y = 0; y < h + 1; y += 1) {        /* pale LCD green, lighter below */
        float k = y / h;
        [[NSColor colorWithCalibratedRed:0.96 - 0.07 * k green:0.97 - 0.06 * k blue:0.88 - 0.08 * k alpha:1] set];
        NSRectFill(NSMakeRect(0, y, w + 1, 1));
    }
    [[NSColor colorWithCalibratedWhite:0 alpha:0.10] set];      /* inset shadow */
    NSRectFillUsingOperation(NSMakeRect(0, h - 2, w + 1, 3), NSCompositeSourceOver);
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor colorWithCalibratedWhite:0.45 alpha:1] set];
    [shape stroke];

    if (title == nil) {
        PHText(@"PowerHonk", NSMakeRect(10, h / 2 - 12, w - 20, 24), [NSFont boldSystemFontOfSize:17], 0.62, NSCenterTextAlignment);
        return;
    }
    PHText(title, NSMakeRect(56, h - 20, w - 112, 17), [NSFont boldSystemFontOfSize:12], 0.1, NSCenterTextAlignment);
    PHText(subtitle, NSMakeRect(56, h - 35, w - 112, 15), [NSFont systemFontOfSize:11], 0.25, NSCenterTextAlignment);
    PHText(PHClock(elapsed), NSMakeRect(8, 5, 44, 13), [NSFont systemFontOfSize:10], 0.2, NSRightTextAlignment);
    PHText(PHClock(total), NSMakeRect(w - 52, 5, 44, 13), [NSFont systemFontOfSize:10], 0.2, NSLeftTextAlignment);

    [PHStar(starred) compositeToPoint:[self star].origin operation:NSCompositeSourceOver];

    bar = [self bar];
    [[NSColor colorWithCalibratedWhite:0.35 alpha:1] set];
    [NSBezierPath strokeRect:bar];
    if (total > 0) {
        float done = (float)elapsed / total;
        if (done > 1) done = 1;
        bar = NSInsetRect(bar, 1.5, 1.5);
        bar.size.width *= done;
        NSRectFill(bar);
        {                                   /* diamond playhead */
            float x = NSMaxX(bar), m = NSMidY(bar);
            NSBezierPath *d = [NSBezierPath bezierPath];
            [d moveToPoint:NSMakePoint(x - 5, m)];
            [d lineToPoint:NSMakePoint(x, m + 5)];
            [d lineToPoint:NSMakePoint(x + 5, m)];
            [d lineToPoint:NSMakePoint(x, m - 5)];
            [d closePath];
            [[NSColor colorWithCalibratedWhite:0.15 alpha:1] set];
            [d fill];
        }
    }
}

- (void)dealloc
{
    [title release];
    [subtitle release];
    [super dealloc];
}

@end

@implementation PHArtView

- (void)setImage:(NSImage *)i
{
    [i retain];
    [image release];
    image = i;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect r = [self bounds];

    if (image) {
        NSSize s = [image size];
        float k = MIN(NSWidth(r) / s.width, NSHeight(r) / s.height);
        NSRect fit = NSMakeRect(0, 0, floor(s.width * k), floor(s.height * k));
        fit.origin.x = floor((NSWidth(r) - fit.size.width) / 2);
        fit.origin.y = floor((NSHeight(r) - fit.size.height) / 2);
        [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
        [image drawInRect:fit fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
        r = fit;
    } else {
        [[NSColor colorWithCalibratedWhite:0.82 alpha:1] set];
        NSRectFill(r);
        PHText([NSString stringWithFormat:@"%C", 0x266B], NSMakeRect(0, NSMidY(r) - 38, NSWidth(r), 76),
               [NSFont systemFontOfSize:56], 0.68, NSCenterTextAlignment);
    }
    [[NSColor colorWithCalibratedWhite:0.4 alpha:1] set];
    NSFrameRect(r);
}

- (void)dealloc
{
    [image release];
    [super dealloc];
}

@end
