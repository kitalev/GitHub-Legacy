#import "GHThemeManager.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// Only vertical gradients are used by the app.
@interface GHVerticalGradient : CALayer
@property(nonatomic, copy) NSArray *colors;
@property(nonatomic, copy) NSArray *locations;
@end

@implementation GHVerticalGradient
- (void)dealloc {
    [_colors release];
    [_locations release];
    [super dealloc];
}
- (void)setColors:(NSArray *)colors {
    if (_colors == colors) return;
    [_colors release];
    _colors = [colors copy];
    [self setNeedsDisplay];
}
- (void)setLocations:(NSArray *)locations {
    if (_locations == locations) return;
    [_locations release];
    _locations = [locations copy];
    [self setNeedsDisplay];
}
- (void)drawInContext:(CGContextRef)context {
    NSUInteger count = _colors.count;
    if (count < 2 || count > 4) return;
    CGFloat stops[4];
    BOOL explicitStops = _locations.count == count;
    if (explicitStops) {
        for (NSUInteger i = 0; i < count; i++) stops[i] = [[_locations objectAtIndex:i] floatValue];
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (CFArrayRef)_colors, explicitStops ? stops : NULL);
    CGColorSpaceRelease(space);
    if (!gradient) return;
    CGContextDrawLinearGradient(context, gradient, CGPointZero, CGPointMake(0, self.bounds.size.height), 0);
    CGGradientRelease(gradient);
}
@end

CAGradientLayer *GHCreateGradientLayer(void) {
    Class gradient = NSClassFromString(@"CAGradientLayer");
    if (gradient) return [gradient layer];
    GHVerticalGradient *layer = [GHVerticalGradient layer];
    layer.needsDisplayOnBoundsChange = YES;
    return (CAGradientLayer *)layer;
}

static char titleKey, detailKey, imageKey, cellStyleKey;
static IMP originalLayout;

static id GHInitCell(UITableViewCell *cell, SEL selector, UITableViewCellStyle style, NSString *identifier) {
    cell = [cell initWithFrame:CGRectMake(0, 0, 320, 44) reuseIdentifier:identifier];
    if (cell) objc_setAssociatedObject(cell, &cellStyleKey, [NSNumber numberWithInteger:style], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return cell;
}

static id GHCellComponent(UITableViewCell *cell, SEL selector) {
    BOOL image = selector == @selector(imageView);
    BOOL detail = selector == @selector(detailTextLabel);
    char *key = image ? &imageKey : (detail ? &detailKey : &titleKey);
    UIView *view = objc_getAssociatedObject(cell, key);
    if (view) {
        [cell setNeedsLayout];
        return view;
    }
    if (image) {
        view = [[[UIImageView alloc] initWithFrame:CGRectZero] autorelease];
        view.contentMode = UIViewContentModeScaleAspectFit;
    } else {
        UILabel *label = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
        NSInteger style = [objc_getAssociatedObject(cell, &cellStyleKey) integerValue];
        if (detail) {
            label.font = (style == UITableViewCellStyleValue1) ? [UIFont systemFontOfSize:17] : [UIFont systemFontOfSize:14];
            if (style == UITableViewCellStyleValue1) label.textAlignment = NSTextAlignmentRight;
        } else {
            label.font = [UIFont boldSystemFontOfSize:17];
        }
        label.textColor = detail ? [UIColor grayColor] : [UIColor blackColor];
        label.highlightedTextColor = [UIColor whiteColor];
        view = label;
    }
    view.backgroundColor = [UIColor clearColor];
    objc_setAssociatedObject(cell, key, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [cell.contentView addSubview:view];
    [cell setNeedsLayout];
    return view;
}

@interface GHLegacyGroupedCellBackground : UIView {
    UIColor *_fillColor;
    UIColor *_borderColor;
    UIRectCorner _roundedCorners;
    BOOL _drawBottomSeparator;
}
@property (nonatomic, retain) UIColor *fillColor;
@property (nonatomic, retain) UIColor *borderColor;
@property (nonatomic, assign) UIRectCorner roundedCorners;
@property (nonatomic, assign) BOOL drawBottomSeparator;
@end

@implementation GHLegacyGroupedCellBackground
@synthesize fillColor = _fillColor;
@synthesize borderColor = _borderColor;
@synthesize roundedCorners = _roundedCorners;
@synthesize drawBottomSeparator = _drawBottomSeparator;

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)dealloc {
    [_fillColor release];
    [_borderColor release];
    [super dealloc];
}

- (void)drawRect:(CGRect)rect {
    CGRect bounds = self.bounds;
    if (bounds.size.width <= 2 || bounds.size.height <= 2) return;
    CGRect cardRect = CGRectInset(bounds, 0.5f, 0.0f);
    if (self.roundedCorners & (UIRectCornerTopLeft | UIRectCornerTopRight)) {
        cardRect.origin.y += 0.5f;
        cardRect.size.height -= 0.5f;
    }
    if (self.roundedCorners & (UIRectCornerBottomLeft | UIRectCornerBottomRight)) {
        cardRect.size.height -= 0.5f;
    }
    CGSize radii = CGSizeMake(10.0f, 10.0f);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:cardRect
                                               byRoundingCorners:self.roundedCorners
                                                     cornerRadii:radii];
    if (self.fillColor) {
        [self.fillColor setFill];
        [path fill];
    }
    if (self.borderColor) {
        [self.borderColor setStroke];
        path.lineWidth = 1.0f;
        [path stroke];
    }
    if (self.drawBottomSeparator && self.borderColor) {
        [self.borderColor setFill];
        UIRectFill(CGRectMake(cardRect.origin.x, bounds.size.height - 1.0f, cardRect.size.width, 1.0f));
    }
}

@end

static void GHUpdateLegacyGroupedCellBackground(UITableViewCell *cell) {
    UIView *parent = cell.superview;
    UITableView *table = nil;
    while (parent) {
        if ([parent isKindOfClass:[UITableView class]]) {
            table = (UITableView *)parent;
            break;
        }
        parent = parent.superview;
    }
    if (!table || table.style != UITableViewStyleGrouped) return;

    UIView *existingBg = cell.backgroundView;
    BOOL isOurBg = [existingBg isKindOfClass:[GHLegacyGroupedCellBackground class]];
    BOOL isSystemBg = existingBg && [NSStringFromClass([existingBg class]) rangeOfString:@"GroupTableViewCellBackground"].location != NSNotFound;
    if (existingBg && !isOurBg && !isSystemBg) return;

    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    NSIndexPath *ip = [table indexPathForCell:cell];
    NSInteger rows = ip ? [table numberOfRowsInSection:ip.section] : 1;
    UIRectCorner corners = 0;
    if (rows <= 1) {
        corners = UIRectCornerAllCorners;
    } else if (ip.row == 0) {
        corners = UIRectCornerTopLeft | UIRectCornerTopRight;
    } else if (ip.row == rows - 1) {
        corners = UIRectCornerBottomLeft | UIRectCornerBottomRight;
    }
    GHLegacyGroupedCellBackground *bg = isOurBg
        ? (GHLegacyGroupedCellBackground *)existingBg
        : [[[GHLegacyGroupedCellBackground alloc] initWithFrame:cell.bounds] autorelease];
    bg.fillColor = GHCellBackgroundColor();
    bg.borderColor = dark ? [UIColor colorWithWhite:0.24f alpha:1.0f] : [UIColor colorWithWhite:0.80f alpha:1.0f];
    bg.roundedCorners = corners;
    bg.drawBottomSeparator = (ip != nil && ip.row < rows - 1);
    if (!isOurBg) {
        cell.backgroundView = bg;
    } else {
        [bg setNeedsDisplay];
    }
    cell.contentView.backgroundColor = [UIColor clearColor];
}

static void GHLayoutCell(UITableViewCell *cell, SEL selector) {
    ((void (*)(id, SEL))originalLayout)(cell, selector);
    GHUpdateLegacyGroupedCellBackground(cell);
    UILabel *title = objc_getAssociatedObject(cell, &titleKey);
    UILabel *detail = objc_getAssociatedObject(cell, &detailKey);
    UIImageView *icon = objc_getAssociatedObject(cell, &imageKey);
    if (!title && !detail && !icon) return;
    CGSize size = cell.contentView.bounds.size;
    CGFloat iconW = 0;
    CGFloat iconH = 0;
    if (icon.image) {
        CGSize imgSize = icon.image.size;
        if (imgSize.width > 0 && imgSize.height > 0) {
            CGFloat maxH = MAX(0, size.height - 2);
            CGFloat maxW = MAX(0, size.width * 0.5f);
            CGFloat scale = 1.0f;
            if (imgSize.height > maxH && maxH > 0) scale = MIN(scale, maxH / imgSize.height);
            if (imgSize.width > maxW && maxW > 0) scale = MIN(scale, maxW / imgSize.width);
            iconW = ceilf(imgSize.width * scale);
            iconH = ceilf(imgSize.height * scale);
        }
    }
    CGFloat indent = cell.indentationLevel * cell.indentationWidth;
    if (indent > 0 && cell.contentView.frame.origin.x >= indent) indent = 0;
    BOOL grouped = cell.contentView.frame.origin.x > 0;
    CGFloat leftPad = grouped ? 10 : 14;
    CGFloat rightPad = grouped ? 10 : 12;
    icon.frame = CGRectMake(leftPad + indent, floorf((size.height - iconH) / 2.0f), iconW, iconH);
    CGFloat x = iconW > 0 ? (leftPad + indent + iconW + 10) : (leftPad + indent);
    CGFloat width = MAX(0, size.width - x - rightPad);
    NSInteger style = [objc_getAssociatedObject(cell, &cellStyleKey) integerValue];
    if (style == UITableViewCellStyleSubtitle && detail.text.length) {
        CGFloat titleH = title.font ? ceilf(title.font.lineHeight) : 20;
        CGFloat detailH = detail.font ? ceilf(detail.font.lineHeight) : 16;
        CGFloat gap = 2;
        CGFloat top = MAX(2, floorf((size.height - (titleH + gap + detailH)) / 2.0f));
        title.frame = CGRectMake(x, top, width, titleH);
        detail.frame = CGRectMake(x, top + titleH + gap, width, detailH);
    } else {
        CGFloat trailing = detail.text.length ? MIN(width * 0.6f, ceilf([detail.text sizeWithFont:detail.font].width)) : 0;
        title.frame = CGRectMake(x, 0, MAX(0, width - trailing - (trailing ? 6 : 0)), size.height);
        detail.frame = CGRectMake(x + width - trailing, 0, trailing, size.height);
    }
}

static char buttonTitleKey;

@interface GHButtonTitleProxy : UILabel {
    UIButton *_button;
}
- (id)initWithButton:(UIButton *)button;
@end

@implementation GHButtonTitleProxy

- (id)initWithButton:(UIButton *)button {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _button = button;
    }
    return self;
}

- (void)dealloc {
    [super dealloc];
}

- (UILabel *)nativeLabel {
    for (UIView *child in _button.subviews) {
        if ([child isKindOfClass:[UILabel class]]) return (UILabel *)child;
    }
    return nil;
}

- (UIFont *)font {
    return [_button font] ?: [super font];
}

- (void)setFont:(UIFont *)font {
    [super setFont:font];
    [_button setFont:font];
}

- (NSLineBreakMode)lineBreakMode {
    return [_button lineBreakMode];
}

- (void)setLineBreakMode:(NSLineBreakMode)lineBreakMode {
    [super setLineBreakMode:lineBreakMode];
    [_button setLineBreakMode:lineBreakMode];
}

- (CGSize)shadowOffset {
    return [_button titleShadowOffset];
}

- (void)setShadowOffset:(CGSize)shadowOffset {
    [super setShadowOffset:shadowOffset];
    [_button setTitleShadowOffset:shadowOffset];
}

- (NSString *)text {
    return [_button currentTitle] ?: [_button titleForState:UIControlStateNormal];
}

- (void)setTextAlignment:(NSTextAlignment)textAlignment {
    [super setTextAlignment:textAlignment];
    [[self nativeLabel] setTextAlignment:textAlignment];
}

- (void)setNumberOfLines:(NSInteger)numberOfLines {
    [super setNumberOfLines:numberOfLines];
    [[self nativeLabel] setNumberOfLines:numberOfLines];
}

- (void)setAdjustsFontSizeToFitWidth:(BOOL)adjustsFontSizeToFitWidth {
    [super setAdjustsFontSizeToFitWidth:adjustsFontSizeToFitWidth];
    [[self nativeLabel] setAdjustsFontSizeToFitWidth:adjustsFontSizeToFitWidth];
}

- (void)setMinimumFontSize:(CGFloat)minimumFontSize {
    [super setMinimumFontSize:minimumFontSize];
    [[self nativeLabel] setMinimumFontSize:minimumFontSize];
}

@end

static id GHButtonTitleLabel(UIButton *button, SEL selector) {
    GHButtonTitleProxy *proxy = objc_getAssociatedObject(button, &buttonTitleKey);
    if (proxy) return proxy;
    proxy = [[[GHButtonTitleProxy alloc] initWithButton:button] autorelease];
    objc_setAssociatedObject(button, &buttonTitleKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return proxy;
}

static IMP originalSendEvent;

typedef struct {
    UIScrollView *inner;
    UIScrollView *outer;
    UIControl *control;
    UITouch *touch;
    CGPoint startPt;
    CGPoint lastPt;
    NSTimeInterval lastTime;
    CGFloat velocityX;
    CGFloat startOffsetX;
    int state; // 0=none, 1=undecided, 2=horizontal, 3=vertical
    BOOL outerWasEnabled;
    BOOL innerWasEnabled;
    BOOL disabledScrolls;
} GHNestedScrollState;

@interface NSObject (GHiOS2WebScroller)
- (BOOL)scrollingEnabled;
- (void)setScrollingEnabled:(BOOL)enabled;
- (CGPoint)offset;
@end

typedef struct {
    UIWebView *webView;
    UIView *touchView;
    UIView *webScroller;
    UIView *webDocView;
    UIScrollView *outer;
    UITouch *touch;
    CGPoint startPt;
    CGPoint lastPt;
    NSTimeInterval lastTime;
    CGFloat velocityX;
    int state; // 0=none, 1=undecided, 2=horizontal, 3=vertical/passthrough
    BOOL outerWasEnabled;
    BOOL disabledOuter;
    BOOL scrollerWasEnabled;
    BOOL disabledScroller;
} GHWebHScrollState;

static GHWebHScrollState gGHWebHScroll;

static void GHResetWebHScroll(void) {
    if (gGHWebHScroll.disabledOuter && gGHWebHScroll.outer) {
        gGHWebHScroll.outer.scrollEnabled = gGHWebHScroll.outerWasEnabled;
    }
    if (gGHWebHScroll.disabledScroller && gGHWebHScroll.webScroller) {
        if ([gGHWebHScroll.webScroller respondsToSelector:@selector(setScrollingEnabled:)]) {
            [gGHWebHScroll.webScroller setScrollingEnabled:gGHWebHScroll.scrollerWasEnabled];
        } else if ([gGHWebHScroll.webScroller isKindOfClass:[UIScrollView class]]) {
            ((UIScrollView *)gGHWebHScroll.webScroller).scrollEnabled = gGHWebHScroll.scrollerWasEnabled;
        }
    }
    [gGHWebHScroll.webView release];
    [gGHWebHScroll.touchView release];
    [gGHWebHScroll.webScroller release];
    [gGHWebHScroll.webDocView release];
    [gGHWebHScroll.outer release];
    memset(&gGHWebHScroll, 0, sizeof(gGHWebHScroll));
}

static UIWebView *GHFindWebViewAtPoint(UIView *root, CGPoint windowPoint, UIWindow *window) {
    if (!root || root.hidden || root.alpha <= 0.01f || !root.userInteractionEnabled) return nil;
    CGPoint localPoint = [window convertPoint:windowPoint toView:root];
    if (!CGRectContainsPoint(root.bounds, localPoint)) return nil;
    NSArray *subviews = root.subviews;
    for (NSInteger i = (NSInteger)subviews.count - 1; i >= 0; i--) {
        UIWebView *found = GHFindWebViewAtPoint([subviews objectAtIndex:(NSUInteger)i], windowPoint, window);
        if (found) return found;
    }
    if ([root isKindOfClass:[UIWebView class]]) return (UIWebView *)root;
    return nil;
}

static void GHInspectWebViewHierarchy(UIView *root, UIWebView *webView, UIView **outScroller, UIView **outDocView) {
    if (!root) return;
    if (root != webView) {
        if (!*outScroller && ([root isKindOfClass:[UIScrollView class]] || [root respondsToSelector:@selector(setScrollingEnabled:)])) {
            *outScroller = root;
        }
        NSString *clsName = NSStringFromClass([root class]);
        if (!*outDocView &&
            ([clsName rangeOfString:@"WebDocumentView"].location != NSNotFound ||
             [clsName rangeOfString:@"WebBrowserView"].location != NSNotFound ||
             [clsName rangeOfString:@"WebHTMLView"].location != NSNotFound ||
             [clsName rangeOfString:@"WebTiledView"].location != NSNotFound)) {
            *outDocView = root;
        }
    }
    NSArray *subviews = root.subviews;
    for (NSUInteger i = 0; i < subviews.count; i++) {
        GHInspectWebViewHierarchy([subviews objectAtIndex:i], webView, outScroller, outDocView);
    }
}

static GHNestedScrollState gGHNestedScroll;
static CFAbsoluteTime gGHNestedScrollLastEndTime = 0;

BOOL GHLegacyNestedScrollRecentlyEnded(void) {
    return (CFAbsoluteTimeGetCurrent() - gGHNestedScrollLastEndTime) < 0.35;
}

static void GHResetNestedScroll(void) {
    if (gGHNestedScroll.disabledScrolls) {
        if (gGHNestedScroll.outer) gGHNestedScroll.outer.scrollEnabled = gGHNestedScroll.outerWasEnabled;
    }
    [gGHNestedScroll.inner release];
    [gGHNestedScroll.outer release];
    [gGHNestedScroll.control release];
    memset(&gGHNestedScroll, 0, sizeof(gGHNestedScroll));
}

static UIControl *GHFindControlAtPoint(UIView *root, CGPoint windowPoint, UIWindow *window) {
    if (!root || root.hidden || root.alpha <= 0.01f || !root.userInteractionEnabled) return nil;
    CGPoint localPoint = [window convertPoint:windowPoint toView:root];
    if (!CGRectContainsPoint(root.bounds, localPoint)) return nil;
    NSArray *subviews = root.subviews;
    for (NSInteger i = (NSInteger)subviews.count - 1; i >= 0; i--) {
        UIControl *found = GHFindControlAtPoint([subviews objectAtIndex:(NSUInteger)i], windowPoint, window);
        if (found) return found;
    }
    if ([root isKindOfClass:[UIControl class]]) return (UIControl *)root;
    return nil;
}

static UIScrollView *GHFindHorizontalScrollViewAtPoint(UIView *root, CGPoint windowPoint, UIWindow *window) {
    if (!root || root.hidden || root.alpha <= 0.01f || !root.userInteractionEnabled) return nil;
    CGPoint localPoint = [window convertPoint:windowPoint toView:root];
    if (!CGRectContainsPoint(root.bounds, localPoint)) return nil;
    NSArray *subviews = root.subviews;
    for (NSInteger i = (NSInteger)subviews.count - 1; i >= 0; i--) {
        UIScrollView *found = GHFindHorizontalScrollViewAtPoint([subviews objectAtIndex:(NSUInteger)i], windowPoint, window);
        if (found) return found;
    }
    if ([root isKindOfClass:[UIScrollView class]]) {
        UIScrollView *scroll = (UIScrollView *)root;
        if (scroll.scrollEnabled &&
            scroll.contentSize.width > scroll.bounds.size.width + 1.0f &&
            scroll.contentSize.height <= scroll.bounds.size.height + 2.0f) {
            return scroll;
        }
    }
    return nil;
}

static void GHSendEvent(UIWindow *window, SEL selector, UIEvent *event) {
    if ([event respondsToSelector:@selector(type)] && event.type != UIEventTypeTouches) {
        ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
        return;
    }
    NSSet *touches = [event allTouches];
    if (touches.count != 1) {
        GHResetNestedScroll();
        GHResetWebHScroll();
        ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
        return;
    }
    UITouch *touch = [touches anyObject];
    UITouchPhase phase = touch.phase;

    if (phase == UITouchPhaseBegan) {
        GHResetNestedScroll();
        GHResetWebHScroll();
        CGPoint pt = [touch locationInView:window];
        UIScrollView *inner = nil;
        UIScrollView *outer = nil;
        UIControl *control = nil;
        for (UIView *view = touch.view; view != nil; view = view.superview) {
            if (!inner && !control && [view isKindOfClass:[UIControl class]]) {
                control = (UIControl *)view;
            }
            if ([view isKindOfClass:[UIScrollView class]]) {
                UIScrollView *scroll = (UIScrollView *)view;
                if (!inner) {
                    if (scroll.scrollEnabled &&
                        scroll.contentSize.width > scroll.bounds.size.width + 1.0f &&
                        scroll.contentSize.height <= scroll.bounds.size.height + 2.0f) {
                        inner = scroll;
                    } else {
                        break;
                    }
                } else {
                    outer = scroll;
                    break;
                }
            }
        }
        if (!inner) {
            inner = GHFindHorizontalScrollViewAtPoint(window, pt, window);
            if (inner) {
                for (UIView *view = inner.superview; view != nil; view = view.superview) {
                    if ([view isKindOfClass:[UIScrollView class]]) {
                        outer = (UIScrollView *)view;
                        break;
                    }
                }
                if (!control) {
                    control = GHFindControlAtPoint(inner, pt, window);
                }
            }
        }
        if (inner && outer) {
            gGHNestedScroll.inner = [inner retain];
            gGHNestedScroll.outer = [outer retain];
            gGHNestedScroll.control = [control retain];
            gGHNestedScroll.touch = touch;
            gGHNestedScroll.startPt = pt;
            gGHNestedScroll.lastPt = pt;
            gGHNestedScroll.lastTime = touch.timestamp;
            gGHNestedScroll.velocityX = 0;
            gGHNestedScroll.startOffsetX = inner.contentOffset.x;
            gGHNestedScroll.state = 1;
        } else {
            UIWebView *webView = nil;
            UIScrollView *webOuter = nil;
            for (UIView *view = touch.view; view != nil; view = view.superview) {
                if (!webView && [view isKindOfClass:[UIWebView class]]) {
                    webView = (UIWebView *)view;
                } else if (webView && !webOuter && [view isKindOfClass:[UIScrollView class]]) {
                    webOuter = (UIScrollView *)view;
                    break;
                }
            }
            if (!webView) {
                webView = GHFindWebViewAtPoint(window, pt, window);
                if (webView) {
                    for (UIView *view = webView.superview; view != nil; view = view.superview) {
                        if ([view isKindOfClass:[UIScrollView class]]) {
                            webOuter = (UIScrollView *)view;
                            break;
                        }
                    }
                }
            }
            if (webView) {
                UIView *webScroller = nil;
                UIView *webDocView = nil;
                GHInspectWebViewHierarchy(webView, webView, &webScroller, &webDocView);
                gGHWebHScroll.webView = [webView retain];
                gGHWebHScroll.touchView = [touch.view retain];
                gGHWebHScroll.webScroller = [webScroller retain];
                gGHWebHScroll.webDocView = [webDocView retain];
                gGHWebHScroll.outer = [webOuter retain];
                gGHWebHScroll.touch = touch;
                gGHWebHScroll.startPt = pt;
                gGHWebHScroll.lastPt = pt;
                gGHWebHScroll.lastTime = touch.timestamp;
                gGHWebHScroll.velocityX = 0;
                gGHWebHScroll.state = 1;
            }
        }
        ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
        return;
    }

    if (gGHWebHScroll.state != 0 && touch == gGHWebHScroll.touch) {
        if (phase == UITouchPhaseMoved) {
            CGPoint pt = [touch locationInView:window];
            CGFloat dx = pt.x - gGHWebHScroll.startPt.x;
            CGFloat dy = pt.y - gGHWebHScroll.startPt.y;

            if (gGHWebHScroll.state == 1) {
                if (fabs(dx) < 6.0f && fabs(dy) < 6.0f) {
                    ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
                    return;
                }
                if (fabs(dx) > fabs(dy)) {
                    CGPoint viewPt = [window convertPoint:gGHWebHScroll.startPt toView:gGHWebHScroll.webView];
                    UIView *docTarget = gGHWebHScroll.webDocView ?: gGHWebHScroll.touchView;
                    CGPoint docPt = docTarget
                        ? [window convertPoint:gGHWebHScroll.startPt toView:docTarget]
                        : viewPt;
                    if (fabs(docPt.y - viewPt.y) < 0.5f && gGHWebHScroll.webScroller) {
                        CGPoint origin = CGPointZero;
                        if ([gGHWebHScroll.webScroller respondsToSelector:@selector(offset)]) {
                            origin = [gGHWebHScroll.webScroller offset];
                        } else if ([gGHWebHScroll.webScroller isKindOfClass:[UIScrollView class]]) {
                            origin = ((UIScrollView *)gGHWebHScroll.webScroller).contentOffset;
                        } else {
                            origin = gGHWebHScroll.webScroller.bounds.origin;
                        }
                        if (origin.y != 0 || origin.x != 0) {
                            docPt.x += origin.x;
                            docPt.y += origin.y;
                        }
                    }
                    NSString *js = [NSString stringWithFormat:@"window.__ghHScrollStart?window.__ghHScrollStart(%.1f,%.1f,%.1f,%.1f):'0'",
                                    (double)docPt.x, (double)docPt.y, (double)viewPt.x, (double)viewPt.y];
                    NSString *res = [gGHWebHScroll.webView stringByEvaluatingJavaScriptFromString:js];
                    if ([res isEqualToString:@"1"]) {
                        gGHWebHScroll.state = 2;
                        if (gGHWebHScroll.outer) {
                            gGHWebHScroll.outerWasEnabled = gGHWebHScroll.outer.scrollEnabled;
                            gGHWebHScroll.outer.scrollEnabled = NO;
                            gGHWebHScroll.disabledOuter = YES;
                        }
                        if (gGHWebHScroll.webScroller) {
                            if ([gGHWebHScroll.webScroller respondsToSelector:@selector(setScrollingEnabled:)]) {
                                gGHWebHScroll.scrollerWasEnabled = [gGHWebHScroll.webScroller respondsToSelector:@selector(scrollingEnabled)]
                                    ? [gGHWebHScroll.webScroller scrollingEnabled] : YES;
                                [gGHWebHScroll.webScroller setScrollingEnabled:NO];
                                gGHWebHScroll.disabledScroller = YES;
                            } else if ([gGHWebHScroll.webScroller isKindOfClass:[UIScrollView class]]) {
                                UIScrollView *sv = (UIScrollView *)gGHWebHScroll.webScroller;
                                gGHWebHScroll.scrollerWasEnabled = sv.scrollEnabled;
                                sv.scrollEnabled = NO;
                                gGHWebHScroll.disabledScroller = YES;
                            }
                        }
                        gGHWebHScroll.startPt = pt;
                        gGHWebHScroll.lastPt = pt;
                        gGHWebHScroll.lastTime = touch.timestamp;
                        gGHWebHScroll.velocityX = 0;
                        return;
                    }
                }
                gGHWebHScroll.state = 3;
                ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
                return;
            }

            if (gGHWebHScroll.state == 2) {
                NSTimeInterval dt = touch.timestamp - gGHWebHScroll.lastTime;
                if (dt > 0.001) {
                    gGHWebHScroll.velocityX = (pt.x - gGHWebHScroll.lastPt.x) / (CGFloat)dt;
                }
                gGHWebHScroll.lastPt = pt;
                gGHWebHScroll.lastTime = touch.timestamp;
                NSString *js = [NSString stringWithFormat:@"window.__ghHScrollMove&&window.__ghHScrollMove(%.1f)",
                                (double)(pt.x - gGHWebHScroll.startPt.x)];
                [gGHWebHScroll.webView stringByEvaluatingJavaScriptFromString:js];
                return;
            }

            ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
            return;
        }

        if (phase == UITouchPhaseEnded || phase == UITouchPhaseCancelled) {
            if (gGHWebHScroll.state == 2) {
                CGFloat vel = (phase == UITouchPhaseEnded) ? gGHWebHScroll.velocityX : 0.0f;
                NSString *js = [NSString stringWithFormat:@"window.__ghHScrollEnd&&window.__ghHScrollEnd(%.1f)", (double)vel];
                [gGHWebHScroll.webView stringByEvaluatingJavaScriptFromString:js];
                // Finish touch tracking while outer.scrollEnabled is still NO so outer doesn't scroll.
                ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
                GHResetWebHScroll();
                return;
            }
            GHResetWebHScroll();
            ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
            return;
        }
    }

    if (gGHNestedScroll.state == 0 || touch != gGHNestedScroll.touch) {
        ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
        return;
    }

    if (phase == UITouchPhaseMoved) {
        CGPoint pt = [touch locationInView:window];
        CGFloat dx = pt.x - gGHNestedScroll.startPt.x;
        CGFloat dy = pt.y - gGHNestedScroll.startPt.y;

        if (gGHNestedScroll.state == 1) {
            if (fabs(dx) >= 4.0 || fabs(dy) >= 4.0) {
                if (fabs(dx) > fabs(dy)) {
                    gGHNestedScroll.state = 2;
                    gGHNestedScroll.outerWasEnabled = gGHNestedScroll.outer.scrollEnabled;
                    gGHNestedScroll.outer.scrollEnabled = NO;
                    gGHNestedScroll.disabledScrolls = YES;
                    if (gGHNestedScroll.control) {
                        [gGHNestedScroll.control cancelTrackingWithEvent:event];
                        gGHNestedScroll.control.highlighted = NO;
                    }
                    gGHNestedScroll.startPt = pt;
                    gGHNestedScroll.lastPt = pt;
                    gGHNestedScroll.lastTime = touch.timestamp;
                    gGHNestedScroll.velocityX = 0;
                    gGHNestedScroll.startOffsetX = gGHNestedScroll.inner.contentOffset.x;
                } else {
                    gGHNestedScroll.state = 3;
                }
            }
            if (gGHNestedScroll.state != 2) {
                ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
                return;
            }
        }

        if (gGHNestedScroll.state == 2) {
            NSTimeInterval dt = touch.timestamp - gGHNestedScroll.lastTime;
            if (dt > 0.001) {
                gGHNestedScroll.velocityX = (pt.x - gGHNestedScroll.lastPt.x) / (CGFloat)dt;
            }
            gGHNestedScroll.lastPt = pt;
            gGHNestedScroll.lastTime = touch.timestamp;

            UIScrollView *inner = gGHNestedScroll.inner;
            CGFloat maxX = MAX(0.0f, inner.contentSize.width - inner.bounds.size.width);
            CGFloat rawX = gGHNestedScroll.startOffsetX - (pt.x - gGHNestedScroll.startPt.x);
            if (rawX < 0.0f) {
                rawX *= 0.35f;
            } else if (rawX > maxX) {
                rawX = maxX + (rawX - maxX) * 0.35f;
            }
            inner.contentOffset = CGPointMake(rawX, inner.contentOffset.y);
            return;
        }

        ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
        return;
    }

    if (phase == UITouchPhaseEnded || phase == UITouchPhaseCancelled) {
        if (gGHNestedScroll.state == 2) {
            gGHNestedScrollLastEndTime = CFAbsoluteTimeGetCurrent();
            // Finish touch tracking while scrollEnabled is still NO so outer doesn't scroll and taps don't fire.
            ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
            UIScrollView *targetInner = [gGHNestedScroll.inner retain];
            CGFloat vel = gGHNestedScroll.velocityX;
            BOOL isEnd = (phase == UITouchPhaseEnded);
            GHResetNestedScroll();
            CGFloat maxX = MAX(0.0f, targetInner.contentSize.width - targetInner.bounds.size.width);
            CGFloat curX = targetInner.contentOffset.x;
            CGFloat inertia = (isEnd && fabs(vel) > 60.0) ? MAX(-420.0, MIN(420.0, -vel * 0.18)) : 0.0;
            CGFloat targetX = MAX(0.0, MIN(maxX, curX + inertia));
            if (fabs(targetX - curX) > 0.5) {
                [targetInner setContentOffset:CGPointMake(targetX, targetInner.contentOffset.y) animated:YES];
            }
            [targetInner release];
            return;
        }
        GHResetNestedScroll();
        ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
        return;
    }

    ((void (*)(id, SEL, UIEvent *))originalSendEvent)(window, selector, event);
}

static id GHFindSubview(UIView *view, SEL selector) {
    Class type = selector == @selector(titleLabel) ? [UILabel class] : [UIImageView class];
    for (UIView *child in view.subviews) if ([child isKindOfClass:type]) return child;
    return nil;
}

static UITabBar *GHFindTabBar(UITabBarController *controller, SEL selector) {
    for (UIView *child in controller.view.subviews) if ([child isKindOfClass:[UITabBar class]]) return (UITabBar *)child;
    return nil;
}

static BOOL GHViewLoaded(UIViewController *controller, SEL selector) {
    Ivar view = class_getInstanceVariable([UIViewController class], "_view");
    return view && object_getIvar(controller, view) != nil;
}

static void GHSetStack(UINavigationController *controller, SEL selector, NSArray *stack, BOOL animated) {
    controller.viewControllers = stack;
}

static void GHReloadTable(UITableView *table, SEL selector, id rows, NSInteger animation) {
    [NSObject cancelPreviousPerformRequestsWithTarget:table selector:@selector(reloadData) object:nil];
    [table performSelector:@selector(reloadData) withObject:nil afterDelay:0];
}

static void GHCancelButton(UISearchBar *bar, SEL selector, BOOL visible, BOOL animated) {
    bar.showsCancelButton = visible;
}

static void GHSetSelection(UITableView *table, SEL selector, BOOL enabled) {
    table.userInteractionEnabled = enabled;
}

static void GHSetDetectors(UIWebView *view, SEL selector, NSUInteger types) {
    if ([view respondsToSelector:@selector(setDetectsPhoneNumbers:)]) view.detectsPhoneNumbers = types != 0;
}

static void GHIgnoreFlag(id object, SEL selector, BOOL flag) {}

// Keep values readable on OS 2: release images also use the label as a reuse key.
static char accessibilityLabelKey, accessibilityValueKey;

static void GHSetAccessibilityText(id object, SEL selector, NSString *text) {
    char *key = selector == @selector(setAccessibilityLabel:) ? &accessibilityLabelKey : &accessibilityValueKey;
    objc_setAssociatedObject(object, key, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static NSString *GHAccessibilityText(id object, SEL selector) {
    char *key = selector == @selector(accessibilityLabel) ? &accessibilityLabelKey : &accessibilityValueKey;
    return objc_getAssociatedObject(object, key);
}

static IMP originalLabelSetTextColor;

static void GHLabelSetTextColor(UILabel *label, SEL selector, UIColor *color) {
    if (!color) color = [UIColor blackColor];
    ((void (*)(id, SEL, UIColor *))originalLabelSetTextColor)(label, selector, color);
}

void GHInstallIOS2Methods(void) {
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        Method setTextColor = class_getInstanceMethod([UILabel class], @selector(setTextColor:));
        if (setTextColor) {
            originalLabelSetTextColor = method_getImplementation(setTextColor);
            class_replaceMethod([UILabel class], @selector(setTextColor:), (IMP)GHLabelSetTextColor, method_getTypeEncoding(setTextColor));
        }
        Class targets[] = { [UIView class], [UIBarItem class] };
        for (unsigned i = 0; i < sizeof(targets) / sizeof(targets[0]); i++) {
            Class target = targets[i];
            class_addMethod(target, @selector(setAccessibilityLabel:), (IMP)GHSetAccessibilityText, "v@:@");
            class_addMethod(target, @selector(accessibilityLabel), (IMP)GHAccessibilityText, "@@:");
            class_addMethod(target, @selector(setAccessibilityValue:), (IMP)GHSetAccessibilityText, "v@:@");
            class_addMethod(target, @selector(accessibilityValue), (IMP)GHAccessibilityText, "@@:");
        }
    }
    Class cell = [UITableViewCell class];
    if ([cell instancesRespondToSelector:@selector(initWithStyle:reuseIdentifier:)]) return;
    class_addMethod(cell, @selector(initWithStyle:reuseIdentifier:), (IMP)GHInitCell, "@@:i@");
    class_addMethod(cell, @selector(textLabel), (IMP)GHCellComponent, "@@:");
    class_addMethod(cell, @selector(detailTextLabel), (IMP)GHCellComponent, "@@:");
    class_addMethod(cell, @selector(imageView), (IMP)GHCellComponent, "@@:");
    Method layout = class_getInstanceMethod(cell, @selector(layoutSubviews));
    originalLayout = method_getImplementation(layout);
    class_replaceMethod(cell, @selector(layoutSubviews), (IMP)GHLayoutCell, method_getTypeEncoding(layout));
    class_addMethod([UIButton class], @selector(titleLabel), (IMP)GHButtonTitleLabel, "@@:");
    class_addMethod([UIButton class], @selector(imageView), (IMP)GHFindSubview, "@@:");
    Method sendEvent = class_getInstanceMethod([UIWindow class], @selector(sendEvent:));
    if (sendEvent) {
        originalSendEvent = method_getImplementation(sendEvent);
        class_replaceMethod([UIWindow class], @selector(sendEvent:), (IMP)GHSendEvent, method_getTypeEncoding(sendEvent));
    }
    class_addMethod([UITabBarController class], @selector(tabBar), (IMP)GHFindTabBar, "@@:");
    class_addMethod([UIViewController class], @selector(isViewLoaded), (IMP)GHViewLoaded, "c@:");
    class_addMethod([UINavigationController class], @selector(setViewControllers:animated:), (IMP)GHSetStack, "v@:@c");
    class_addMethod([UITableView class], @selector(reloadRowsAtIndexPaths:withRowAnimation:), (IMP)GHReloadTable, "v@:@i");
    class_addMethod([UITableView class], @selector(reloadSections:withRowAnimation:), (IMP)GHReloadTable, "v@:@i");
    class_addMethod([UITableView class], @selector(setAllowsSelection:), (IMP)GHSetSelection, "v@:c");
    class_addMethod([UISearchBar class], @selector(setShowsCancelButton:animated:), (IMP)GHCancelButton, "v@:cc");
    class_addMethod([UIWebView class], @selector(setDataDetectorTypes:), (IMP)GHSetDetectors, "v@:I");
    class_addMethod([UIToolbar class], @selector(setTranslucent:), (IMP)GHIgnoreFlag, "v@:c");
    class_addMethod([UINavigationBar class], @selector(setTranslucent:), (IMP)GHIgnoreFlag, "v@:c");
}
