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
    if (view) return view;
    if (image) {
        view = [[[UIImageView alloc] initWithFrame:CGRectZero] autorelease];
        view.contentMode = UIViewContentModeScaleAspectFit;
    } else {
        UILabel *label = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
        label.font = detail ? [UIFont systemFontOfSize:14] : [UIFont boldSystemFontOfSize:17];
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

static void GHLayoutCell(UITableViewCell *cell, SEL selector) {
    ((void (*)(id, SEL))originalLayout)(cell, selector);
    UILabel *title = objc_getAssociatedObject(cell, &titleKey);
    UILabel *detail = objc_getAssociatedObject(cell, &detailKey);
    UIImageView *icon = objc_getAssociatedObject(cell, &imageKey);
    if (!title && !detail && !icon) return;
    CGSize size = cell.contentView.bounds.size;
    CGFloat side = icon.image ? MIN(36, MAX(0, size.height - 6)) : 0;
    icon.frame = CGRectMake(8, floor((size.height - side) / 2), side, side);
    CGFloat x = side ? side + 16 : 10;
    CGFloat width = MAX(0, size.width - x - 10);
    NSInteger style = [objc_getAssociatedObject(cell, &cellStyleKey) integerValue];
    if (style == UITableViewCellStyleSubtitle && detail.text.length) {
        CGFloat split = floor(size.height * 0.54);
        title.frame = CGRectMake(x, 0, width, split);
        detail.frame = CGRectMake(x, split, width, size.height - split);
    } else {
        CGFloat trailing = detail.text.length ? MIN(width * 0.6, ceil([detail.text sizeWithFont:detail.font].width)) : 0;
        title.frame = CGRectMake(x, 0, MAX(0, width - trailing - (trailing ? 6 : 0)), size.height);
        detail.frame = CGRectMake(x + width - trailing, 0, trailing, size.height);
    }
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

void GHInstallIOS2Methods(void) {
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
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
    class_addMethod([UIButton class], @selector(titleLabel), (IMP)GHFindSubview, "@@:");
    class_addMethod([UIButton class], @selector(imageView), (IMP)GHFindSubview, "@@:");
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
