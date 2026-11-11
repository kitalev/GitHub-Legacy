#import "GHThemeManager.h"
#import <QuartzCore/QuartzCore.h>
#import "GHCompat.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"

NSString * const kGHThemeDidChangeNotification = @"GHThemeDidChangeNotification";
static NSString * const kDarkModeDefaultsKey = @"GHDarkModeEnabled";

@interface UINavigationBar (GHBarTintCompat)
- (void)setBarTintColor:(UIColor *)color;
- (void)setTranslucent:(BOOL)translucent;
@end

@interface UITabBar (GHBarTintCompat)
- (void)setBarTintColor:(UIColor *)color;
- (void)setTranslucent:(BOOL)translucent;

- (void)setBarStyle:(UIBarStyle)barStyle;
@end

@implementation GHThemeManager

+ (instancetype)sharedManager {
    static GHThemeManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[GHThemeManager alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _darkModeEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:kDarkModeDefaultsKey];
    }
    return self;
}

- (void)setDarkModeEnabled:(BOOL)darkModeEnabled {
    if (_darkModeEnabled == darkModeEnabled) return;
    _darkModeEnabled = darkModeEnabled;

    [[NSUserDefaults standardUserDefaults] setBool:darkModeEnabled forKey:kDarkModeDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    [self applyToWindow:[[UIApplication sharedApplication] keyWindow]];
    [[NSNotificationCenter defaultCenter] postNotificationName:kGHThemeDidChangeNotification object:self];
}

- (void)applyToWindow:(UIWindow *)window {

    BOOL supportsBarTintColor = [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];

    UIColor *barBackground = self.darkModeEnabled ? [UIColor colorWithWhite:0.11 alpha:1.0] : nil;

    UIColor *barButtonTint = supportsBarTintColor ? (self.darkModeEnabled ? GHTintColor() : nil) : barBackground;
    NSDictionary *titleAttrs = self.darkModeEnabled ? @{GHForegroundColorAttributeName(): [UIColor whiteColor]} : nil;

    UIBarStyle barStyle = self.darkModeEnabled ? UIBarStyleBlack : UIBarStyleDefault;
    [[UINavigationBar appearance] setBarStyle:barStyle];

    BOOL supportsTabBarStyle = [UITabBar instancesRespondToSelector:@selector(setBarStyle:)];
    if (supportsTabBarStyle) {
        [[UITabBar appearance] setBarStyle:barStyle];
    }

    if (supportsBarTintColor) {
        [[UINavigationBar appearance] setBarTintColor:barBackground];
        [[UITabBar appearance] setBarTintColor:barBackground];
    }
    [[UINavigationBar appearance] setTintColor:barButtonTint];
    [[UINavigationBar appearance] setTitleTextAttributes:titleAttrs];
    [[UITabBar appearance] setTintColor:barButtonTint];

    void (^styleNav)(UINavigationController *) = ^(UINavigationController *nav) {
        nav.navigationBar.barStyle = barStyle;
        if (supportsBarTintColor) {
            nav.navigationBar.barTintColor = barBackground;
            nav.navigationBar.translucent = NO;
        }
        nav.navigationBar.tintColor = barButtonTint;
        nav.navigationBar.titleTextAttributes = titleAttrs;
    };

    UIViewController *root = window.rootViewController;
    if ([root isKindOfClass:[UITabBarController class]]) {
        UITabBarController *tabBarController = (UITabBarController *)root;
        if (supportsTabBarStyle) {
            tabBarController.tabBar.barStyle = barStyle;
        }
        if (supportsBarTintColor) {
            tabBarController.tabBar.barTintColor = barBackground;
            tabBarController.tabBar.translucent = NO;
        }
        tabBarController.tabBar.tintColor = barButtonTint;
        for (id vc in tabBarController.viewControllers) {
            if ([vc isKindOfClass:[UINavigationController class]]) {
                styleNav(vc);
            }
        }
    } else if ([root isKindOfClass:[UINavigationController class]]) {
        styleNav((UINavigationController *)root);
    } else if ([root respondsToSelector:@selector(gh_themedNavigationControllers)]) {
        for (id vc in [root performSelector:@selector(gh_themedNavigationControllers)]) {
            if ([vc isKindOfClass:[UINavigationController class]]) styleNav(vc);
        }
    }

    UIStatusBarStyle statusBarStyle = self.darkModeEnabled ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
    [[UIApplication sharedApplication] setStatusBarStyle:statusBarStyle animated:YES];
}

@end

UIColor *GHBackgroundColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.07 alpha:1.0]
        : [UIColor colorWithWhite:0.93 alpha:1.0];
}

UIColor *GHWebViewBackgroundColor(void) {

    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0x12/255.0 green:0x12/255.0 blue:0x12/255.0 alpha:1.0]
        : [UIColor whiteColor];
}

UIColor *GHCellBackgroundColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.15 alpha:1.0]
        : [UIColor whiteColor];
}

UIColor *GHPrimaryTextColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor whiteColor]
        : [UIColor blackColor];
}

UIColor *GHSecondaryTextColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.6 alpha:1.0]
        : [UIColor grayColor];
}

UIColor *GHProfileHeaderSecondaryTextColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.8 alpha:1.0]
        : [UIColor grayColor];
}

UIColor *GHSeparatorColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.22 alpha:1.0]
        : [UIColor colorWithWhite:0.85 alpha:1.0];
}

UIColor *GHTintColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.25 green:0.55 blue:1.0 alpha:1.0]
        : nil;
}

UIColor *GHAccentColor(void) {
    return [UIColor colorWithRed:0.25 green:0.55 blue:1.0 alpha:1.0];
}

UIColor *GHReactionAccentColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.25 green:0.55 blue:1.0 alpha:1.0]
        : [UIColor colorWithRed:0.0 green:122.0/255.0 blue:1.0 alpha:1.0];
}

UIColor *GHReactionPillBackgroundColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.22 alpha:1.0]
        : [UIColor colorWithWhite:0.88 alpha:1.0];
}

UIColor *GHReactionPillBorderColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.32 alpha:1.0]
        : [UIColor colorWithWhite:0.78 alpha:1.0];
}

UIColor *GHReactionSelectedBackgroundColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.25 green:0.55 blue:1.0 alpha:0.22]
        : [UIColor colorWithRed:0.0 green:122.0/255.0 blue:1.0 alpha:0.14];
}

UIActivityIndicatorViewStyle GHSpinnerStyle(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? UIActivityIndicatorViewStyleWhite
        : UIActivityIndicatorViewStyleGray;
}

UIColor *GHSettingsIconColor(void) {
    if ([GHThemeManager sharedManager].darkModeEnabled) {
        return [UIColor whiteColor];
    }

    BOOL supportsBarTintColor = [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
    if (supportsBarTintColor) {

        return [UIColor colorWithRed:0.0 green:122.0/255.0 blue:1.0 alpha:1.0];
    }
    return [UIColor whiteColor];
}

void GHApplyDisclosureIndicator(UITableViewCell *cell) {
    static UIImage *chevronImage = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        chevronImage = [GHIconRenderer disclosureChevronWithColor:[UIColor colorWithWhite:0.62 alpha:1.0]
                                                                size:CGSizeMake(12, 20)];
    });
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = [[UIImageView alloc] initWithImage:chevronImage];
}

UIView *GHThemedSectionHeaderView(NSString *title) {

    if (title.length == 0) {
        UIView *spacer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 8)];

        spacer.backgroundColor = GHBackgroundColor();
        return spacer;
    }

    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 30)];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    container.backgroundColor = GHBackgroundColor();

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(15, 6, 290, 20)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.text = title;
    label.font = [UIFont boldSystemFontOfSize:17];
    label.backgroundColor = [UIColor clearColor];

    label.textColor = [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.6 alpha:1.0]
        : [UIColor colorWithWhite:0.3 alpha:1.0];
    [container addSubview:label];

    return container;
}

CGFloat GHThemedSectionHeaderHeight(NSString *title) {
    return title.length > 0 ? 30 : 8;
}

static UIImage *GHButtonBackgroundImage(UIColor *fill, UIColor *stroke) {
    CGFloat radius = 12;
    CGSize size = CGSizeMake(radius * 2 + 1, radius * 2 + 1);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, size.width, size.height), 0.5, 0.5)
                                                    cornerRadius:radius];
    [fill setFill];
    [path fill];
    if (stroke) {
        [stroke setStroke];
        path.lineWidth = 1;
        [path stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(radius, radius, radius, radius)];
}

static BOOL GHButtonsAreFlat(void) {
    return [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
}

static UIImage *GHDrawGlossyButtonImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha);

static UIImage *GHGlossyButtonImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha) {
    static NSMutableDictionary *images = nil;
    if (images == nil) images = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%.2f", top, bottom, border, (double)highlightAlpha];
    UIImage *image = images[key];
    if (image == nil) {
        image = GHDrawGlossyButtonImage(top, bottom, border, highlightAlpha);
        if (image) images[key] = image;
    }
    return image;
}

static UIImage *GHDrawGlossyButtonImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha) {
    CGFloat radius = 8;
    CGFloat height = 44;
    CGSize size = CGSizeMake(radius * 2 + 1, height);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect bounds = CGRectMake(0, 0, size.width, size.height);

    [border setFill];
    [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius] fill];

    CGRect inner = CGRectInset(bounds, 1, 1);
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:inner cornerRadius:radius - 1] addClip];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat components[8];
    UIColor *stops[2] = { top, bottom };
    for (int i = 0; i < 2; i++) {
        const CGFloat *source = CGColorGetComponents(stops[i].CGColor);
        size_t count = CGColorGetNumberOfComponents(stops[i].CGColor);
        if (count >= 4) {
            memcpy(&components[i * 4], source, sizeof(CGFloat) * 4);
        } else {
            components[i * 4] = components[i * 4 + 1] = components[i * 4 + 2] = source[0];
            components[i * 4 + 3] = count > 1 ? source[1] : 1;
        }
    }
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, CGRectGetMinY(inner)), CGPointMake(0, CGRectGetMaxY(inner)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    if (highlightAlpha > 0) {
        [[UIColor colorWithWhite:1.0 alpha:highlightAlpha] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(inner.origin.x, inner.origin.y, inner.size.width, inner.size.height / 2.0)
                                    cornerRadius:radius - 1] fill];
    }
    CGContextRestoreGState(context);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:(NSInteger)radius topCapHeight:0];
}

static void GHStyleGlossyButton(UIButton *button, GHButtonStyle style) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *shadow = nil;
    if (style == GHButtonStylePrimary) {
        UIColor *border = [UIColor colorWithRed:0.05 green:0.20 blue:0.48 alpha:1.0];
        UIImage *normal = GHGlossyButtonImage([UIColor colorWithRed:0.36 green:0.62 blue:0.98 alpha:1.0],
                                              [UIColor colorWithRed:0.10 green:0.36 blue:0.80 alpha:1.0], border, 0.16);
        UIImage *pressed = GHGlossyButtonImage([UIColor colorWithRed:0.16 green:0.38 blue:0.74 alpha:1.0],
                                               [UIColor colorWithRed:0.06 green:0.24 blue:0.60 alpha:1.0], border, 0.06);
        UIImage *disabled = dark
            ? GHGlossyButtonImage([UIColor colorWithWhite:0.30 alpha:1.0], [UIColor colorWithWhite:0.20 alpha:1.0], [UIColor colorWithWhite:0.08 alpha:1.0], 0.05)
            : GHGlossyButtonImage([UIColor colorWithRed:0.68 green:0.78 blue:0.92 alpha:1.0],
                                  [UIColor colorWithRed:0.55 green:0.67 blue:0.85 alpha:1.0],
                                  [UIColor colorWithRed:0.42 green:0.52 blue:0.68 alpha:1.0], 0.12);
        [button setBackgroundImage:normal forState:UIControlStateNormal];
        [button setBackgroundImage:pressed forState:UIControlStateHighlighted];
        [button setBackgroundImage:disabled forState:UIControlStateDisabled];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.85] forState:UIControlStateHighlighted];
        [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.6] forState:UIControlStateDisabled];
        shadow = [UIColor colorWithWhite:0.0 alpha:0.45];
        button.titleLabel.shadowOffset = CGSizeMake(0, -1);
    } else if (dark) {
        UIColor *border = [UIColor colorWithWhite:0.04 alpha:1.0];
        [button setBackgroundImage:GHGlossyButtonImage([UIColor colorWithWhite:0.34 alpha:1.0], [UIColor colorWithWhite:0.20 alpha:1.0], border, 0.07)
                          forState:UIControlStateNormal];
        [button setBackgroundImage:GHGlossyButtonImage([UIColor colorWithWhite:0.18 alpha:1.0], [UIColor colorWithWhite:0.12 alpha:1.0], border, 0.03)
                          forState:UIControlStateHighlighted];
        [button setBackgroundImage:GHGlossyButtonImage([UIColor colorWithWhite:0.24 alpha:1.0], [UIColor colorWithWhite:0.18 alpha:1.0], border, 0.03)
                          forState:UIControlStateDisabled];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.85] forState:UIControlStateHighlighted];
        [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.4] forState:UIControlStateDisabled];
        shadow = [UIColor colorWithWhite:0.0 alpha:0.6];
        button.titleLabel.shadowOffset = CGSizeMake(0, -1);
    } else {
        UIColor *border = [UIColor colorWithWhite:0.62 alpha:1.0];
        [button setBackgroundImage:GHGlossyButtonImage([UIColor colorWithWhite:1.0 alpha:1.0], [UIColor colorWithWhite:0.87 alpha:1.0], border, 0)
                          forState:UIControlStateNormal];
        [button setBackgroundImage:GHGlossyButtonImage([UIColor colorWithWhite:0.80 alpha:1.0], [UIColor colorWithWhite:0.72 alpha:1.0], border, 0)
                          forState:UIControlStateHighlighted];
        [button setBackgroundImage:GHGlossyButtonImage([UIColor colorWithWhite:0.95 alpha:1.0], [UIColor colorWithWhite:0.90 alpha:1.0], border, 0)
                          forState:UIControlStateDisabled];
        UIColor *title = [UIColor colorWithRed:0.20 green:0.31 blue:0.52 alpha:1.0];
        [button setTitleColor:title forState:UIControlStateNormal];
        [button setTitleColor:title forState:UIControlStateHighlighted];
        [button setTitleColor:[UIColor colorWithWhite:0.6 alpha:1.0] forState:UIControlStateDisabled];
        shadow = [UIColor colorWithWhite:1.0 alpha:0.8];
        button.titleLabel.shadowOffset = CGSizeMake(0, 1);
    }
    [button setTitleShadowColor:shadow forState:UIControlStateNormal];
    [button setTitleShadowColor:shadow forState:UIControlStateHighlighted];
    [button setTitleShadowColor:[UIColor clearColor] forState:UIControlStateDisabled];
}

void GHStyleButton(UIButton *button, GHButtonStyle style) {
    if (!GHButtonsAreFlat()) {
        GHStyleGlossyButton(button, style);
        return;
    }
    UIColor *tint = GHAccentColor();
    if (style == GHButtonStylePrimary) {
        [button setBackgroundImage:GHButtonBackgroundImage(tint, nil) forState:UIControlStateNormal];
        [button setBackgroundImage:GHButtonBackgroundImage([tint colorWithAlphaComponent:0.75], nil) forState:UIControlStateHighlighted];
        [button setBackgroundImage:GHButtonBackgroundImage([tint colorWithAlphaComponent:0.35], nil) forState:UIControlStateDisabled];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.75] forState:UIControlStateHighlighted];
        [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.8] forState:UIControlStateDisabled];
    } else {
        UIColor *fill = GHCellBackgroundColor();
        UIColor *stroke = GHSeparatorColor();
        [button setBackgroundImage:GHButtonBackgroundImage(fill, stroke) forState:UIControlStateNormal];
        [button setBackgroundImage:GHButtonBackgroundImage([tint colorWithAlphaComponent:0.15], stroke) forState:UIControlStateHighlighted];
        [button setBackgroundImage:GHButtonBackgroundImage(fill, stroke) forState:UIControlStateDisabled];
        [button setTitleColor:tint forState:UIControlStateNormal];
        [button setTitleColor:tint forState:UIControlStateHighlighted];
        [button setTitleColor:GHSecondaryTextColor() forState:UIControlStateDisabled];
    }
}

static UIImage *GHCaptureStockSegment(BOOL selected) {
    UISegmentedControl *control = [[UISegmentedControl alloc] initWithItems:@[@""]];
    control.segmentedControlStyle = UISegmentedControlStylePlain;
    control.frame = CGRectMake(0, 0, 40, 32);
    control.selectedSegmentIndex = selected ? 0 : UISegmentedControlNoSegment;
    [control setNeedsLayout];
    [control layoutIfNeeded];
    UIGraphicsBeginImageContextWithOptions(control.bounds.size, NO, 0);
    [control.layer renderInContext:UIGraphicsGetCurrentContext()];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIImage *GHDarkenedSegmentImage(UIImage *image, CGFloat factor) {
    CGImageRef source = image.CGImage;
    if (source == NULL) return nil;
    size_t width = CGImageGetWidth(source);
    size_t height = CGImageGetHeight(source);
    uint8_t *pixels = calloc(width * height * 4, 1);
    if (pixels == NULL) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, width, height, 8, width * 4, space,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context == NULL) {
        free(pixels);
        return nil;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), source);
    for (size_t i = 0; i < width * height; i++) {
        uint8_t *pixel = pixels + i * 4;
        CGFloat luminance = (pixel[0] * 0.30 + pixel[1] * 0.59 + pixel[2] * 0.11) * factor;
        uint8_t value = (uint8_t)MIN(MAX(luminance, 0.0), (CGFloat)pixel[3]);
        pixel[0] = value;
        pixel[1] = value;
        pixel[2] = value;
    }
    CGImageRef result = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    free(pixels);
    UIImage *darkened = [UIImage imageWithCGImage:result scale:image.scale orientation:UIImageOrientationUp];
    CGImageRelease(result);
    return [darkened resizableImageWithCapInsets:UIEdgeInsetsMake(15, 12, 15, 12)];
}

static UIImage *GHDarkSegmentImage(BOOL selected) {
    static UIImage *normalImage = nil;
    static UIImage *selectedImage = nil;
    if (selected) {
        if (selectedImage == nil) selectedImage = GHDarkenedSegmentImage(GHCaptureStockSegment(YES), 0.36);
        return selectedImage;
    }
    if (normalImage == nil) normalImage = GHDarkenedSegmentImage(GHCaptureStockSegment(NO), 0.27);
    return normalImage;
}

static UIImage *GHSegmentDividerImage(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 32), NO, 0);
    [[UIColor colorWithWhite:0.12 alpha:1.0] setFill];
    UIRectFill(CGRectMake(0, 0, 1, 32));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

void GHStyleSegmentedControl(UISegmentedControl *control) {
    if (control == nil) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    if (![control respondsToSelector:@selector(setBackgroundImage:forState:barMetrics:)]) {
        control.segmentedControlStyle = dark ? UISegmentedControlStyleBar : UISegmentedControlStylePlain;
        control.tintColor = dark ? [UIColor colorWithWhite:0.22 alpha:1.0] : nil;
        return;
    }
    control.segmentedControlStyle = UISegmentedControlStylePlain;
    UIImage *normal = dark ? GHDarkSegmentImage(NO) : nil;
    UIImage *selected = dark ? GHDarkSegmentImage(YES) : nil;
    UIImage *divider = dark ? GHSegmentDividerImage() : nil;
    [control setBackgroundImage:normal forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
    [control setBackgroundImage:selected forState:UIControlStateSelected barMetrics:UIBarMetricsDefault];
    [control setBackgroundImage:selected forState:UIControlStateHighlighted barMetrics:UIBarMetricsDefault];
    for (NSArray *states in @[@[@(UIControlStateNormal), @(UIControlStateNormal)],
                              @[@(UIControlStateSelected), @(UIControlStateNormal)],
                              @[@(UIControlStateNormal), @(UIControlStateSelected)]]) {
        [control setDividerImage:divider
             forLeftSegmentState:[states[0] unsignedIntegerValue]
               rightSegmentState:[states[1] unsignedIntegerValue]
                      barMetrics:UIBarMetricsDefault];
    }
    if (dark) {
        NSValue *shadowOffset = [NSValue valueWithUIOffset:UIOffsetMake(0, -1)];
        [control setTitleTextAttributes:@{UITextAttributeTextColor: [UIColor colorWithWhite:0.75 alpha:1.0],
                                          UITextAttributeTextShadowColor: [UIColor colorWithWhite:0.0 alpha:0.7],
                                          UITextAttributeTextShadowOffset: shadowOffset}
                               forState:UIControlStateNormal];
        [control setTitleTextAttributes:@{UITextAttributeTextColor: [UIColor whiteColor],
                                          UITextAttributeTextShadowColor: [UIColor colorWithWhite:0.0 alpha:0.7],
                                          UITextAttributeTextShadowOffset: shadowOffset}
                               forState:UIControlStateSelected];
    } else {
        [control setTitleTextAttributes:nil forState:UIControlStateNormal];
        [control setTitleTextAttributes:nil forState:UIControlStateSelected];
    }
}

UIButton *GHMakeButton(GHButtonStyle style) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    GHStyleButton(button, style);
    return button;
}

UIView *GHSignInPlaceholderView(NSString *message, CGFloat width, id target, SEL action) {
    CGFloat labelWidth = width - 40;
    UIFont *messageFont = [UIFont systemFontOfSize:15];
    CGSize messageSize = [message sizeWithFont:messageFont
                              constrainedToSize:CGSizeMake(labelWidth, CGFLOAT_MAX)
                                  lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat labelHeight = ceil(messageSize.height);

    CGFloat buttonY = 24 + labelHeight + 16;
    CGFloat headerHeight = buttonY + 44 + 16;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, headerHeight)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    header.backgroundColor = [UIColor clearColor];

    UILabel *messageLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 24, labelWidth, labelHeight)];
    messageLabel.text = message;
    messageLabel.textColor = GHSecondaryTextColor();
    messageLabel.backgroundColor = [UIColor clearColor];
    messageLabel.font = messageFont;
    messageLabel.textAlignment = NSTextAlignmentCenter;
    messageLabel.numberOfLines = 0;
    messageLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:messageLabel];

    UIButton *openSettingsButton = GHMakeButton(GHButtonStylePrimary);
    openSettingsButton.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [openSettingsButton setTitle:GHL(@"Открыть настройки") forState:UIControlStateNormal];
    [openSettingsButton addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [openSettingsButton sizeToFit];
    CGFloat buttonWidth = MIN(MAX(openSettingsButton.frame.size.width + 32, 200), width - 40);
    openSettingsButton.frame = CGRectMake(floor((width - buttonWidth) / 2.0), buttonY, buttonWidth, 44);
    openSettingsButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [header addSubview:openSettingsButton];

    return header;
}
