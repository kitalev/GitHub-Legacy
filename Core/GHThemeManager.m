#import "GHThemeManager.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "GHCompat.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "AppDelegate.h"
#import "SettingsViewController.h"
#import "DownloadHistoryViewController.h"

NSString * const kGHThemeDidChangeNotification = @"GHThemeDidChangeNotification";
static NSString * const kDarkModeDefaultsKey = @"GHDarkModeEnabled";
static NSString * const kInterfaceStyleDefaultsKey = @"GHInterfaceStyle";
static UIImage *GHNavigationBarGradient(BOOL dark);
static UIImage *GHFlatNavigationBarImage(BOOL dark);
static UIImage *GHGlossyBackButtonImage(BOOL dark, BOOL pressed, UIBarMetrics metrics);

@interface UIWindow (GHThemeCompat)
- (void)setOverrideUserInterfaceStyle:(NSInteger)style;
@end

@interface UINavigationBar (GHBarTintCompat)
- (void)setBarTintColor:(UIColor *)color;
- (void)setTranslucent:(BOOL)translucent;
@end

@interface UITabBar (GHBarTintCompat)
- (void)setBarTintColor:(UIColor *)color;
- (void)setTranslucent:(BOOL)translucent;

- (void)setBarStyle:(UIBarStyle)barStyle;
@end

static UIColor *GHFlatTabColor(BOOL selected) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    if (!selected) return [UIColor colorWithWhite:dark ? 0.68 : 0.35 alpha:1];
    return dark ? [UIColor colorWithRed:0.36 green:0.65 blue:1 alpha:1]
                : [UIColor colorWithRed:0 green:0.36 blue:0.78 alpha:1];
}

static UIImage *GHFlatTabIcon(UIImage *source, UIColor *color) {
    if (!source) return nil;
    UIGraphicsBeginImageContextWithOptions(source.size, NO, 0);
    CGRect bounds = CGRectMake(0, 0, source.size.width, source.size.height);
    [source drawInRect:bounds];
    [color setFill];
    UIRectFillUsingBlendMode(bounds, kCGBlendModeSourceIn);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// Before iOS 5 the system always applies highlights to the tab icon masks.
// Leave the native tab controls in place to handle taps and accessibility.
@interface GHFlatTabBarOverlay : UIView
@end

@implementation GHFlatTabBarOverlay

- (UIImage *)renderedIcon:(UIImage *)source color:(UIColor *)color {
    if (!source) return nil;
    static NSCache *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 24;
    });
    NSArray *key = @[source, color];
    UIImage *icon = [cache objectForKey:key];
    if (!icon) {
        icon = GHFlatTabIcon(source, color);
        if (icon) [cache setObject:icon forKey:key];
    }
    return icon;
}


- (void)drawRect:(CGRect)rect {
    UITabBar *tabBar = (UITabBar *)self.superview;
    NSArray *items = tabBar.items;
    if (items.count == 0) return;
    CGFloat width = self.bounds.size.width / items.count;
    CGFloat height = self.bounds.size.height;
    UIColor *normal = GHFlatTabColor(NO);
    UIColor *selected = GHFlatTabColor(YES);
    UIFont *font = [UIFont boldSystemFontOfSize:10];
    for (NSUInteger index = 0; index < items.count; index++) {
        UITabBarItem *item = items[index];
        UIColor *color = item == tabBar.selectedItem ? selected : normal;
        UIImage *icon = [self renderedIcon:item.image color:color];
        CGFloat x = width * index;
        [icon drawAtPoint:CGPointMake(floor(x + (width - icon.size.width) / 2), MAX(0, floor((height - 14 - icon.size.height) / 2)))];
        [color set];
        [item.title drawInRect:CGRectMake(x + 2, MAX(0, height - 15), width - 4, 13)
                      withFont:font lineBreakMode:NSLineBreakByTruncatingTail alignment:NSTextAlignmentCenter];
        if (item.badgeValue.length > 0) {
            CGFloat badgeWidth = MAX(16, ceil([item.badgeValue sizeWithFont:font].width) + 8);
            CGFloat badgeX = MIN(x + width - badgeWidth - 2, x + width / 2 + 5);
            [[UIColor colorWithRed:0.82 green:0.20 blue:0.18 alpha:1] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(badgeX, 2, badgeWidth, 16) cornerRadius:8] fill];
            [[UIColor whiteColor] set];
            [item.badgeValue drawInRect:CGRectMake(badgeX, 3, badgeWidth, 13)
                              withFont:font lineBreakMode:NSLineBreakByClipping alignment:NSTextAlignmentCenter];
        }
    }
}

@end

static BOOL GHSupportsOriginalTabImages(void) {
    return [UIImage instancesRespondToSelector:@selector(imageWithRenderingMode:)] ||
        [UITabBarItem instancesRespondToSelector:@selector(setFinishedSelectedImage:withFinishedUnselectedImage:)];
}

void GHRefreshFlatTabBar(UITabBar *tabBar) {
    static const NSInteger overlayTag = 3408;
    UIView *overlay = [tabBar viewWithTag:overlayTag];
    if (GHUsesLegacyLook() || GHSupportsOriginalTabImages()) {
        [overlay removeFromSuperview];
        return;
    }
    if (!tabBar) return;
    if (!overlay) {
        overlay = [[GHFlatTabBarOverlay alloc] initWithFrame:tabBar.bounds];
        overlay.tag = overlayTag;
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        overlay.contentMode = UIViewContentModeRedraw;
        overlay.userInteractionEnabled = NO;
        [tabBar addSubview:overlay];
    }
    overlay.backgroundColor = GHCellBackgroundColor();
    [tabBar bringSubviewToFront:overlay];
    [overlay setNeedsDisplay];
}

static void GHStyleFlatTabItems(UITabBar *tabBar) {
    if (!GHSupportsOriginalTabImages()) {
        GHRefreshFlatTabBar(tabBar);
        return;
    }
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0);
    tabBar.selectionIndicatorImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIColor *normal = GHFlatTabColor(NO);
    UIColor *selected = GHFlatTabColor(YES);
    for (UITabBarItem *item in tabBar.items) {
        UIImage *normalImage = GHFlatTabIcon(item.image, normal);
        UIImage *selectedImage = GHFlatTabIcon(item.image, selected);
        if ([normalImage respondsToSelector:@selector(imageWithRenderingMode:)]) {
            item.image = [normalImage imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
            item.selectedImage = [selectedImage imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        } else if ([item respondsToSelector:@selector(setFinishedSelectedImage:withFinishedUnselectedImage:)]) {
            [item setFinishedSelectedImage:selectedImage withFinishedUnselectedImage:normalImage];
        }
        UIColor *clear = [UIColor clearColor];
        [item setTitleTextAttributes:@{UITextAttributeTextColor: normal, UITextAttributeTextShadowColor: clear} forState:UIControlStateNormal];
        [item setTitleTextAttributes:@{UITextAttributeTextColor: selected, UITextAttributeTextShadowColor: clear} forState:UIControlStateSelected];
    }
}

@interface GHFlatNavigationTitle : UILabel
@end

@implementation GHFlatNavigationTitle
@end

static void GHPrepareFlatNavigationTitle(UINavigationItem *item, BOOL create) {
    if (item.title.length == 0 || (item.titleView && ![item.titleView isKindOfClass:[GHFlatNavigationTitle class]])) return;
    UILabel *title = (UILabel *)item.titleView;
    if (!title && create) {
        title = [[GHFlatNavigationTitle alloc] init];
        title.backgroundColor = [UIColor clearColor];
        title.textAlignment = NSTextAlignmentCenter;
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        title.font = [UIFont boldSystemFontOfSize:19];
    }
    if (!title) return;
    if (![title.text isEqualToString:item.title]) {
        title.text = item.title;
        [title sizeToFit];
    }
    title.textColor = GHPrimaryTextColor();
    if (!item.titleView) item.titleView = title;
}

@interface GHThemedNavigationBar : UINavigationBar
@end

@implementation GHThemedNavigationBar

- (void)layoutSubviews {
    GHPrepareFlatNavigationTitle(self.topItem, NO);
    [super layoutSubviews];
}

@end

@interface GHFlatNavigationController : UINavigationController
- (void)refreshBackButtons;
@end

@interface GHFlatBackButton : UIButton
@end

@implementation GHFlatBackButton
@end

@implementation GHFlatNavigationController

- (void)prepareBackButtonForItem:(UINavigationItem *)item previousItem:(UINavigationItem *)previousItem {
    UIBarButtonItem *leftItem = item.leftBarButtonItem;
    GHFlatBackButton *button = [leftItem.customView isKindOfClass:[GHFlatBackButton class]] ? (GHFlatBackButton *)leftItem.customView : nil;
    if (!previousItem) {
        if (button) item.leftBarButtonItem = nil;
        return;
    }
    if (leftItem && !button) return;

    NSString *title = previousItem.backBarButtonItem ? previousItem.backBarButtonItem.title : previousItem.title;
    if (title == nil) title = GHL(@"Назад");
    UIColor *color = GHFlatTabColor(YES);
    CGSize chevronSize = CGSizeMake(10, 18);
    UIImage *chevron = [GHIconRenderer disclosureChevronWithColor:color size:chevronSize];
    UIGraphicsBeginImageContextWithOptions(chevronSize, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextTranslateCTM(context, chevronSize.width, 0);
    CGContextScaleCTM(context, -1, 1);
    [chevron drawInRect:(CGRect){CGPointZero, chevronSize}];
    UIImage *backImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (!button) {
        button = [[GHFlatBackButton alloc] initWithFrame:CGRectZero];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        button.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 9);
        button.titleEdgeInsets = UIEdgeInsetsMake(0, 5, 0, -5);
        button.titleLabel.font = [UIFont systemFontOfSize:17];
        button.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [button addTarget:self action:@selector(popFromBackButton) forControlEvents:UIControlEventTouchUpInside];
    }
    [button setImage:backImage forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:color forState:UIControlStateNormal];
    [button setTitleColor:[color colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    button.accessibilityLabel = title.length > 0 ? title : GHL(@"Назад");
    CGFloat width = ceil([title sizeWithFont:button.titleLabel.font].width) + 24;
    button.frame = CGRectMake(0, 0, MAX(36, MIN(width, 124)), 32);
    if (!leftItem) item.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:button];
}

- (void)popFromBackButton {
    [self popViewControllerAnimated:YES];
}

- (void)refreshBackButtons {
    UINavigationItem *previous = nil;
    for (UIViewController *controller in self.viewControllers) {
        [self prepareBackButtonForItem:controller.navigationItem previousItem:previous];
        previous = controller.navigationItem;
    }
}

- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    GHPrepareFlatNavigationTitle(controller.navigationItem, YES);
    [self prepareBackButtonForItem:controller.navigationItem previousItem:self.topViewController.navigationItem];
    if ([[UIDevice currentDevice].systemVersion integerValue] <= 3 &&
        ([controller isKindOfClass:[SettingsViewController class]] || [controller isKindOfClass:[DownloadHistoryViewController class]])) {
        animated = NO;
    }
    [super pushViewController:controller animated:animated];
}

- (void)setViewControllers:(NSArray *)controllers animated:(BOOL)animated {
    UINavigationItem *previous = nil;
    for (UIViewController *controller in controllers) {
        GHPrepareFlatNavigationTitle(controller.navigationItem, YES);
        [self prepareBackButtonForItem:controller.navigationItem previousItem:previous];
        previous = controller.navigationItem;
    }
    [super setViewControllers:controllers animated:animated];
}

@end

@interface GHLegacyPadNavigationController : UINavigationController
@end

@implementation GHLegacyPadNavigationController

- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    UINavigationItem *previous = self.topViewController.navigationItem;
    if (previous && !previous.backBarButtonItem && previous.title.length > 0) {
        previous.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:previous.title
                                                                    style:UIBarButtonItemStylePlain target:nil action:NULL];
    }
    GHStyleNavigationTextBarButton(previous.backBarButtonItem);
    [super pushViewController:controller animated:animated];
}

@end

// iOS 3/4 have no supported navigation bar background-image API.
static IMP GHOriginalLegacyNavigationLayout;
static void GHLegacyNavigationLayout(UINavigationBar *bar, SEL selector) {
    BOOL flat = !GHUsesLegacyLook();
    if (flat) GHPrepareFlatNavigationTitle(bar.topItem, YES);
    ((void (*)(id, SEL))GHOriginalLegacyNavigationLayout)(bar, selector);
    const NSInteger backgroundTag = 175404;
    UIView *background = [bar viewWithTag:backgroundTag];
    if (!flat) {
        [background removeFromSuperview];
        if ([bar.topItem.titleView isKindOfClass:[GHFlatNavigationTitle class]]) bar.topItem.titleView = nil;
        return;
    }
    if (!background) {
        background = [[UIView alloc] initWithFrame:bar.bounds];
        background.tag = backgroundTag;
        background.userInteractionEnabled = NO;
    }
    background.frame = bar.bounds;
    background.backgroundColor = [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.11 alpha:1] : [UIColor colorWithWhite:0.97 alpha:1];
    UIView *stockBackground = nil;
    for (UIView *view in bar.subviews) {
        if (view == background || view == bar.topItem.titleView || [view isKindOfClass:[UIControl class]]) continue;
        if (CGRectContainsRect(CGRectInset(view.frame, -1, -1), bar.bounds)) stockBackground = view;
    }
    NSArray *subviews = bar.subviews;
    NSUInteger desiredIndex = stockBackground ? [subviews indexOfObjectIdenticalTo:stockBackground] + 1 : 0;
    if ([subviews indexOfObjectIdenticalTo:background] != desiredIndex) {
        if (stockBackground) [bar insertSubview:background aboveSubview:stockBackground];
        else [bar insertSubview:background atIndex:0];
    }
}

UINavigationController *GHMakeNavigationController(UIViewController *root) {
    if ([[UIDevice currentDevice].systemVersion floatValue] < 5.0) {
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            Class cls = [UINavigationBar class];
            SEL selector = @selector(layoutSubviews);
            Method method = class_getInstanceMethod(cls, selector);
            GHOriginalLegacyNavigationLayout = method_getImplementation(method);
            if (!class_addMethod(cls, selector, (IMP)GHLegacyNavigationLayout, method_getTypeEncoding(method))) {
                method_setImplementation(method, (IMP)GHLegacyNavigationLayout);
            }
        });
    }
    if (!GHUsesLegacyLook() && ![UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)]) {
        if ([UINavigationController instancesRespondToSelector:@selector(initWithNavigationBarClass:toolbarClass:)]) {
            UINavigationController *navigation = [[GHFlatNavigationController alloc] initWithNavigationBarClass:[GHThemedNavigationBar class]
                                                                                                   toolbarClass:nil];
            [navigation setViewControllers:@[root] animated:NO];
            return navigation;
        }
        GHPrepareFlatNavigationTitle(root.navigationItem, YES);
        return [[GHFlatNavigationController alloc] initWithRootViewController:root];
    }
    if (GHUsesLegacyLook() && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad &&
        ![UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)]) {
        return [[GHLegacyPadNavigationController alloc] initWithRootViewController:root];
    }
    return [[UINavigationController alloc] initWithRootViewController:root];
}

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
        NSInteger style = [[NSUserDefaults standardUserDefaults] integerForKey:kInterfaceStyleDefaultsKey];
        _interfaceStyle = style >= GHInterfaceStyleAutomatic && style <= GHInterfaceStyleMinimal ? style : GHInterfaceStyleAutomatic;
    }
    return self;
}

- (void)setDarkModeEnabled:(BOOL)darkModeEnabled {
    if (_darkModeEnabled == darkModeEnabled) return;
    _darkModeEnabled = darkModeEnabled;

    [[NSUserDefaults standardUserDefaults] setBool:darkModeEnabled forKey:kDarkModeDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    UIApplication *application = [UIApplication sharedApplication];
    AppDelegate *delegate = (AppDelegate *)application.delegate;
    [[NSNotificationCenter defaultCenter] postNotificationName:kGHThemeDidChangeNotification object:self];
    [self applyToWindow:delegate.window ?: application.keyWindow];
}

- (void)setInterfaceStyle:(GHInterfaceStyle)interfaceStyle {
    _interfaceStyle = interfaceStyle;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:interfaceStyle forKey:kInterfaceStyleDefaultsKey];
    [defaults synchronize];
}

- (void)applyToWindow:(UIWindow *)window {
    if ([window respondsToSelector:@selector(setOverrideUserInterfaceStyle:)]) {
        [window setOverrideUserInterfaceStyle:(self.darkModeEnabled ? 2 : 1)];
    }

    BOOL supportsBarTintColor = [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
    BOOL legacyPad = !supportsBarTintColor && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
    BOOL customGloss = supportsBarTintColor && GHUsesLegacyLook();
    BOOL customFlat = !supportsBarTintColor && !GHUsesLegacyLook();

    UIColor *barBackground = self.darkModeEnabled ? [UIColor colorWithWhite:0.11 alpha:1.0] : nil;

    UIColor *barButtonTint = customGloss ? [UIColor whiteColor] : (supportsBarTintColor ? GHTintColor() : barBackground);
    NSDictionary *titleAttrs = (self.darkModeEnabled || customGloss) ? @{GHForegroundColorAttributeName(): [UIColor whiteColor]} : nil;
    if (supportsBarTintColor && !customGloss) titleAttrs = @{GHForegroundColorAttributeName(): GHPrimaryTextColor()};
    UINavigationBar *navAppearance = [UINavigationBar appearance];
    if (customFlat && [[UIDevice currentDevice].systemVersion floatValue] >= 5.0) {
        titleAttrs = @{UITextAttributeTextColor: self.darkModeEnabled ? [UIColor whiteColor] : [UIColor blackColor],
                       UITextAttributeTextShadowColor: [UIColor clearColor]};
    }
    BOOL barButtonAppearanceAvailable = [UIBarButtonItem instancesRespondToSelector:@selector(setBackButtonBackgroundImage:forState:barMetrics:)];
    UIImage *flatButton = nil;
    if (barButtonAppearanceAvailable) {
        UIBarButtonItem *appearance = [UIBarButtonItem appearanceWhenContainedIn:[UINavigationBar class], nil];
        if (customFlat) {
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0);
            flatButton = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }
        for (NSUInteger m = UIBarMetricsDefault; m <= UIBarMetricsLandscapePhone; m++) {
            UIImage *image = customGloss ? GHGlossyBackButtonImage(self.darkModeEnabled, NO, (UIBarMetrics)m) : nil;
            UIImage *pressed = customGloss ? GHGlossyBackButtonImage(self.darkModeEnabled, YES, (UIBarMetrics)m) : image;
            [appearance setBackButtonBackgroundImage:image forState:UIControlStateNormal barMetrics:(UIBarMetrics)m];
            [appearance setBackButtonBackgroundImage:pressed forState:UIControlStateHighlighted barMetrics:(UIBarMetrics)m];
            [appearance setBackButtonTitlePositionAdjustment:UIOffsetMake(customGloss ? 5 : 0, 0) forBarMetrics:(UIBarMetrics)m];
            [appearance setBackgroundImage:flatButton forState:UIControlStateNormal barMetrics:(UIBarMetrics)m];
            [appearance setBackgroundImage:flatButton forState:UIControlStateHighlighted barMetrics:(UIBarMetrics)m];
        }
        if (customFlat) {
            NSDictionary *attrs = @{UITextAttributeTextColor: GHFlatTabColor(YES),
                                          UITextAttributeFont: [UIFont systemFontOfSize:16],
                                     UITextAttributeTextShadowColor: [UIColor clearColor]};
            [appearance setTitleTextAttributes:attrs forState:UIControlStateNormal];
        } else if (customGloss || legacyPad) {
            GHStyleNavigationTextBarButton(appearance);
        } else if (supportsBarTintColor) {
            NSDictionary *attrs = @{GHForegroundColorAttributeName(): barButtonTint ?: GHReactionAccentColor()};
            [appearance setTitleTextAttributes:attrs forState:UIControlStateNormal];
            [appearance setTitleTextAttributes:attrs forState:UIControlStateHighlighted];
            [appearance setTitleTextAttributes:nil forState:UIControlStateDisabled];
        }
    }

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
    [navAppearance setTitleTextAttributes:titleAttrs];
    [[UITabBar appearance] setTintColor:barButtonTint];

    UIImage *navBackground = customGloss || (legacyPad && self.darkModeEnabled) ? GHNavigationBarGradient(self.darkModeEnabled) : nil;
    if (customFlat) navBackground = GHFlatNavigationBarImage(self.darkModeEnabled);
    void (^styleNav)(UINavigationController *) = ^(UINavigationController *nav) {
        UINavigationBar *bar = nav.navigationBar;
        bar.barStyle = barStyle;
        if (supportsBarTintColor) {
            bar.barTintColor = barBackground;
            bar.translucent = NO;
        }
        bar.tintColor = barButtonTint;
        bar.titleTextAttributes = titleAttrs;
        if ([bar respondsToSelector:@selector(setBackIndicatorImage:)]) {
            static UIImage *clearIndicator;
            if (customGloss && !clearIndicator) {
                UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0);
                clearIndicator = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
            }
            bar.backIndicatorImage = customGloss ? clearIndicator : nil;
            bar.backIndicatorTransitionMaskImage = customGloss ? clearIndicator : nil;
        }
        if (legacyPad || supportsBarTintColor || customFlat) {
            [bar setBackgroundImage:navBackground forBarMetrics:UIBarMetricsDefault];
            if (customFlat) [bar setBackgroundImage:navBackground forBarMetrics:UIBarMetricsLandscapePhone];
        }
        if ([nav isKindOfClass:[GHFlatNavigationController class]]) {
            [(GHFlatNavigationController *)nav refreshBackButtons];
        }
        if (customFlat && barButtonAppearanceAvailable) {
            NSDictionary *buttonAttrs = @{UITextAttributeTextColor: GHFlatTabColor(YES),
                                          UITextAttributeFont: [UIFont systemFontOfSize:16],
                                          UITextAttributeTextShadowColor: [UIColor clearColor]};
            for (UIBarButtonItem *item in nav.topViewController.navigationItem.rightBarButtonItems) {
                if (item.customView) continue;
                [item setTitleTextAttributes:buttonAttrs forState:UIControlStateNormal];
                [item setTitleTextAttributes:buttonAttrs forState:UIControlStateHighlighted];
                [item setBackgroundImage:flatButton forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
                [item setBackgroundImage:flatButton forState:UIControlStateNormal barMetrics:UIBarMetricsLandscapePhone];
            }
        }
        if (GHUsesLegacyLook()) {
            for (UIViewController *controller in nav.viewControllers) {
                if (legacyPad) GHStyleNavigationTextBarButton(controller.navigationItem.backBarButtonItem);
                for (UIBarButtonItem *item in controller.navigationItem.leftBarButtonItems) if (!item.customView) GHStyleNavigationTextBarButton(item);
                for (UIBarButtonItem *item in controller.navigationItem.rightBarButtonItems) if (!item.customView) GHStyleNavigationTextBarButton(item);
            }
        }
        [bar setNeedsLayout];
        if (bar.window) [bar layoutIfNeeded];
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
        tabBarController.tabBar.tintColor = customGloss ? GHAccentColor() : barButtonTint;
        if (customGloss) {
            tabBarController.tabBar.backgroundImage = GHNavigationBarGradient(YES);
        } else if (customFlat) {
            tabBarController.tabBar.backgroundImage = GHFlatNavigationBarImage(self.darkModeEnabled);
        }
        if (!GHUsesLegacyLook()) GHStyleFlatTabItems(tabBarController.tabBar);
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

    [self updateStatusBarBackgroundForWindow:window];

    UIStatusBarStyle statusBarStyle = self.darkModeEnabled ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
    [[UIApplication sharedApplication] setStatusBarStyle:statusBarStyle animated:YES];
}

- (void)updateStatusBarBackgroundForWindow:(UIWindow *)window {
    if (window && [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)]) {
        const NSInteger statusBackdropTag = 175402;
        UIView *backdrop = [window viewWithTag:statusBackdropTag];
        if (GHUsesLegacyLook()) {
            if (!backdrop) {
                backdrop = [[UIView alloc] initWithFrame:CGRectZero];
                backdrop.tag = statusBackdropTag;
                backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth;
                backdrop.userInteractionEnabled = NO;
            }
            CGRect frame = [window convertRect:[UIApplication sharedApplication].statusBarFrame fromWindow:nil];
            CGRect visible = CGRectIntersection(window.bounds, frame);
            backdrop.frame = CGRectIsNull(visible) ? CGRectZero : visible;
            backdrop.backgroundColor = self.darkModeEnabled ? [UIColor colorWithWhite:0.35 alpha:1]
                : [UIColor colorWithRed:0.72 green:0.77 blue:0.84 alpha:1];
            [window addSubview:backdrop];
        } else {
            [backdrop removeFromSuperview];
        }
    }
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

UIColor *GHFlatAccentColor(void) {
    return GHFlatTabColor(YES);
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
    return GHUsesLegacyLook() ? [UIColor whiteColor] : GHFlatTabColor(YES);
}

void GHApplyDisclosureIndicator(UITableViewCell *cell) {
    static UIImage *chevronImage = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        chevronImage = [GHIconRenderer disclosureChevronWithColor:[UIColor colorWithWhite:0.62 alpha:1.0]
                                                                size:CGSizeMake(12, 20)];
    });
    cell.accessoryType = UITableViewCellAccessoryNone;
    if ([cell.accessoryView isKindOfClass:[UIImageView class]] &&
        ((UIImageView *)cell.accessoryView).image == chevronImage) {
        return;
    }
    cell.accessoryView = [[UIImageView alloc] initWithImage:chevronImage];
}

UIView *GHThemedSectionHeaderView(NSString *title) {

    UIColor *background = GHUsesLegacyLook() ? GHLegacyGroupBackgroundColor() : GHBackgroundColor();
    if (title.length == 0) {
        UIView *spacer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 8)];

        spacer.backgroundColor = background;
        return spacer;
    }

    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 30)];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    container.backgroundColor = background;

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

static void GHGradientComponents(UIColor *color, CGFloat *out) {
    const CGFloat *source = CGColorGetComponents(color.CGColor);
    size_t count = CGColorGetNumberOfComponents(color.CGColor);
    if (count >= 4) {
        memcpy(out, source, sizeof(CGFloat) * 4);
    } else {
        out[0] = out[1] = out[2] = source[0];
        out[3] = count > 1 ? source[1] : 1;
    }
}

static void GHFillVerticalGradient(CGContextRef context, CGRect rect, UIColor *top, UIColor *bottom) {
    CGFloat components[8];
    GHGradientComponents(top, components);
    GHGradientComponents(bottom, components + 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, CGRectGetMinY(rect)), CGPointMake(0, CGRectGetMaxY(rect)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

static NSString *GHThemeBase64String(NSData *data) {
    static const char kTable[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger length = data.length;
    if (!bytes || length == 0) return @"";
    NSUInteger outLen = ((length + 2) / 3) * 4;
    char *output = (char *)malloc(outLen + 1);
    if (!output) return @"";
    NSUInteger i = 0, j = 0;
    while (i < length) {
        uint32_t a = bytes[i++];
        uint32_t b = (i < length) ? bytes[i++] : 0;
        uint32_t c = (i < length) ? bytes[i++] : 0;
        uint32_t triple = (a << 16) | (b << 8) | c;
        output[j++] = kTable[(triple >> 18) & 0x3F];
        output[j++] = kTable[(triple >> 12) & 0x3F];
        output[j++] = (i > length + 1) ? '=' : kTable[(triple >> 6) & 0x3F];
        output[j++] = (i > length) ? '=' : kTable[triple & 0x3F];
    }
    NSUInteger pad = length % 3;
    if (pad == 1) {
        output[j - 1] = '=';
        output[j - 2] = '=';
    } else if (pad == 2) {
        output[j - 1] = '=';
    }
    output[j] = '\0';
    NSString *result = [[NSString alloc] initWithBytesNoCopy:output length:j encoding:NSASCIIStringEncoding freeWhenDone:YES];
    return result ?: @"";
}

NSString *GHVerticalGradientDataURI(UIColor *top, UIColor *bottom, CGFloat height) {
    if (!top || !bottom || height < 1.0) return @"";
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 32;
    });
    CGFloat c1[4], c2[4];
    GHGradientComponents(top, c1);
    GHGradientComponents(bottom, c2);
    NSInteger h = (NSInteger)ceil(height);
    NSString *key = [NSString stringWithFormat:@"%.3f,%.3f,%.3f,%.3f|%.3f,%.3f,%.3f,%.3f|%ld",
                     c1[0], c1[1], c1[2], c1[3], c2[0], c2[1], c2[2], c2[3], (long)h];
    NSString *cached = [cache objectForKey:key];
    if (cached) return cached;

    CGSize size = CGSizeMake(1.0, (CGFloat)h);
    UIGraphicsBeginImageContextWithOptions(size, NO, 1.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    GHFillVerticalGradient(context, CGRectMake(0, 0, size.width, size.height), top, bottom);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *png = image ? UIImagePNGRepresentation(image) : nil;
    if (!png.length) return @"";
    NSString *uri = [@"data:image/png;base64," stringByAppendingString:GHThemeBase64String(png)];
    [cache setObject:uri forKey:key];
    return uri;
}

NSString *GHGlossyButtonDataURI(BOOL dark, CGFloat height) {
    if (height < 2.0) return @"";
    static NSMutableDictionary *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSMutableDictionary alloc] init];
    });
    NSInteger h = (NSInteger)ceil(height);
    NSString *key = [NSString stringWithFormat:@"%d|%ld", dark ? 1 : 0, (long)h];
    @synchronized (cache) {
        NSString *cached = cache[key];
        if (cached) return cached;
    }

    UIColor *topA = dark ? [UIColor colorWithRed:0x73/255.0 green:0x73/255.0 blue:0x73/255.0 alpha:1.0]
                         : [UIColor colorWithRed:0x96/255.0 green:0xac/255.0 blue:0xcb/255.0 alpha:1.0];
    UIColor *topB = dark ? [UIColor colorWithRed:0x59/255.0 green:0x59/255.0 blue:0x59/255.0 alpha:1.0]
                         : [UIColor colorWithRed:0x7a/255.0 green:0x90/255.0 blue:0xb1/255.0 alpha:1.0];
    UIColor *botA = dark ? [UIColor colorWithRed:0x47/255.0 green:0x47/255.0 blue:0x47/255.0 alpha:1.0]
                         : [UIColor colorWithRed:0x65/255.0 green:0x7e/255.0 blue:0xa4/255.0 alpha:1.0];
    UIColor *botB = dark ? [UIColor colorWithRed:0x29/255.0 green:0x29/255.0 blue:0x29/255.0 alpha:1.0]
                         : [UIColor colorWithRed:0x45/255.0 green:0x5e/255.0 blue:0x87/255.0 alpha:1.0];

    CGSize size = CGSizeMake(1.0, (CGFloat)h);
    CGFloat half = floor(size.height / 2.0);
    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    GHFillVerticalGradient(context, CGRectMake(0, 0, 1.0, half), topA, topB);
    GHFillVerticalGradient(context, CGRectMake(0, half, 1.0, size.height - half), botA, botB);
    [[UIColor colorWithWhite:1.0 alpha:(dark ? 0.25 : 0.45)] setFill];
    UIRectFillUsingBlendMode(CGRectMake(0, 0, 1.0, 1.0), kCGBlendModeSourceAtop);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    NSData *png = image ? UIImagePNGRepresentation(image) : nil;
    if (!png.length) return @"";
    NSString *uri = [@"data:image/png;base64," stringByAppendingString:GHThemeBase64String(png)];
    @synchronized (cache) {
        cache[key] = uri;
    }
    return uri;
}

// Rounded glossy plate: border, vertical gradient, lighter upper half. With `emboss`, a 1 pt
// light line under the plate, as bar buttons have.
static UIImage *GHDrawGlossyImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha,
                                  CGFloat radius, CGFloat height, UIColor *emboss) {
    CGFloat plateHeight = emboss ? height - 1 : height;
    CGSize size = CGSizeMake(radius * 2 + 1, height);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect plate = CGRectMake(0, 0, size.width, plateHeight);

    if (emboss) {
        [emboss setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectOffset(plate, 0, 1) cornerRadius:radius] fill];
    }
    [border setFill];
    [[UIBezierPath bezierPathWithRoundedRect:plate cornerRadius:radius] fill];

    CGRect inner = CGRectInset(plate, 1, 1);
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:inner cornerRadius:MAX(radius - 1, 1)] addClip];
    GHFillVerticalGradient(context, inner, top, bottom);
    if (highlightAlpha > 0) {
        [[UIColor colorWithWhite:1.0 alpha:highlightAlpha] setFill];
        UIRectFillUsingBlendMode(CGRectMake(inner.origin.x, inner.origin.y, inner.size.width, floor(inner.size.height / 2.0)),
                                 kCGBlendModeNormal);
    }
    [[UIColor colorWithWhite:1.0 alpha:0.25] setFill];
    UIRectFillUsingBlendMode(CGRectMake(inner.origin.x, inner.origin.y, inner.size.width, 1), kCGBlendModeNormal);
    CGContextRestoreGState(context);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:(NSInteger)radius topCapHeight:0];
}

static UIImage *GHDrawGlossyButtonImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha);

static UIImage *GHGlossyButtonImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha) {
    static NSMutableDictionary *images = nil;
    if (images == nil) images = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%.2f", [GHIconRenderer cacheKeyForColor:top], [GHIconRenderer cacheKeyForColor:bottom], [GHIconRenderer cacheKeyForColor:border], (double)highlightAlpha];
    UIImage *image = images[key];
    if (image == nil) {
        image = GHDrawGlossyButtonImage(top, bottom, border, highlightAlpha);
        if (image) images[key] = image;
    }
    return image;
}

static UIImage *GHDrawGlossyButtonImage(UIColor *top, UIColor *bottom, UIColor *border, CGFloat highlightAlpha) {
    return GHDrawGlossyImage(top, bottom, border, highlightAlpha, 8, 44, nil);
}

static void GHStyleGlossyButton(UIButton *button, GHButtonStyle style) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *shadow = nil;
    if (style == GHButtonStylePrimary) {
        // The slate blue of the navigation bar, so the main button reads as part of the same chrome.
        UIImage *normal, *pressed, *disabled;
        if (dark) {
            UIColor *border = [UIColor colorWithWhite:0.02 alpha:1.0];
            normal = GHGlossyButtonImage([UIColor colorWithWhite:0.40 alpha:1.0], [UIColor colorWithWhite:0.16 alpha:1.0], border, 0.10);
            pressed = GHGlossyButtonImage([UIColor colorWithWhite:0.22 alpha:1.0], [UIColor colorWithWhite:0.10 alpha:1.0], border, 0.04);
            disabled = GHGlossyButtonImage([UIColor colorWithWhite:0.26 alpha:1.0], [UIColor colorWithWhite:0.18 alpha:1.0], border, 0.03);
        } else {
            UIColor *border = [UIColor colorWithRed:0.18 green:0.25 blue:0.37 alpha:1.0];
            normal = GHGlossyButtonImage([UIColor colorWithRed:0.52 green:0.62 blue:0.76 alpha:1.0],
                                        [UIColor colorWithRed:0.27 green:0.37 blue:0.53 alpha:1.0], border, 0.14);
            pressed = GHGlossyButtonImage([UIColor colorWithRed:0.33 green:0.42 blue:0.57 alpha:1.0],
                                          [UIColor colorWithRed:0.19 green:0.27 blue:0.41 alpha:1.0], border, 0.05);
            disabled = GHGlossyButtonImage([UIColor colorWithRed:0.72 green:0.77 blue:0.84 alpha:1.0],
                                           [UIColor colorWithRed:0.60 green:0.66 blue:0.75 alpha:1.0],
                                           [UIColor colorWithRed:0.50 green:0.56 blue:0.65 alpha:1.0], 0.10);
        }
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
    if (GHUsesLegacyLook()) {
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

UIFont *GHFlatSegmentFont(void) {
    return [UIFont fontWithName:@"HelveticaNeue" size:13] ?: [UIFont systemFontOfSize:13];
}

UIColor *GHFlatSegmentTintColor(void) {
    return GHFlatTabColor(YES);
}

UIColor *GHFlatSegmentSelectionColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.20 green:0.38 blue:0.57 alpha:1] : GHFlatSegmentTintColor();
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
    if (!GHUsesLegacyLook() && ![UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)]) {
        UIColor *accent = GHFlatSegmentTintColor();
        control.layer.cornerRadius = 6;
        control.layer.borderWidth = 1;
        control.layer.borderColor = accent.CGColor;
        control.clipsToBounds = YES;
        UIColor *selectedFill = GHFlatSegmentSelectionColor();
        NSMutableArray *images = [NSMutableArray array];
        NSArray *fills = @[[UIColor clearColor], selectedFill, accent];
        for (NSUInteger i = 0; i < fills.count; i++) {
            CGSize size = CGSizeMake(i == 2 ? 1 : 5, 29);
            UIGraphicsBeginImageContextWithOptions(size, NO, 0);
            [fills[i] setFill];
            UIRectFill((CGRect){CGPointZero, size});
            UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            [images addObject:i == 2 ? image : [image stretchableImageWithLeftCapWidth:2 topCapHeight:0]];
        }
        for (NSUInteger metrics = UIBarMetricsDefault; metrics <= UIBarMetricsLandscapePhone; metrics++) {
            [control setBackgroundImage:images[0] forState:UIControlStateNormal barMetrics:(UIBarMetrics)metrics];
            [control setBackgroundImage:images[1] forState:UIControlStateSelected barMetrics:(UIBarMetrics)metrics];
            [control setBackgroundImage:images[1] forState:UIControlStateHighlighted barMetrics:(UIBarMetrics)metrics];
            for (NSNumber *left in @[@(UIControlStateNormal), @(UIControlStateSelected)]) {
                for (NSNumber *right in @[@(UIControlStateNormal), @(UIControlStateSelected)]) {
                    [control setDividerImage:images[2] forLeftSegmentState:left.unsignedIntegerValue
                           rightSegmentState:right.unsignedIntegerValue barMetrics:(UIBarMetrics)metrics];
                }
            }
        }
        UIFont *font = GHFlatSegmentFont();
        [control setTitleTextAttributes:@{UITextAttributeFont: font, UITextAttributeTextColor: accent,
                                          UITextAttributeTextShadowColor: [UIColor clearColor]}
                               forState:UIControlStateNormal];
        NSDictionary *selectedText = @{UITextAttributeFont: font, UITextAttributeTextColor: [UIColor whiteColor],
                                       UITextAttributeTextShadowColor: [UIColor clearColor]};
        [control setTitleTextAttributes:selectedText forState:UIControlStateSelected];
        [control setTitleTextAttributes:selectedText forState:UIControlStateHighlighted];
        return;
    }
    BOOL glossy = GHUsesLegacyLook() && [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
    if (glossy) {
        static UIImage *gloss[2][2];
        static UIImage *divider;
        if (!gloss[dark][0]) {
            for (NSUInteger selected = 0; selected < 2; selected++) {
                CGSize size = CGSizeMake(13, 30);
                UIGraphicsBeginImageContextWithOptions(size, NO, 0);
                CGContextRef context = UIGraphicsGetCurrentContext();
                CGRect frame = CGRectInset((CGRect){CGPointZero, size}, 0.5, 0.5);
                UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:5];
                CGContextSaveGState(context);
                [path addClip];
                UIColor *top = dark ? [UIColor colorWithWhite:selected ? 0.41 : 0.31 alpha:1]
                    : (selected ? [UIColor colorWithRed:0.54 green:0.63 blue:0.76 alpha:1] : [UIColor colorWithWhite:0.99 alpha:1]);
                UIColor *bottom = dark ? [UIColor colorWithWhite:selected ? 0.23 : 0.08 alpha:1]
                    : (selected ? [UIColor colorWithRed:0.26 green:0.38 blue:0.56 alpha:1] : [UIColor colorWithRed:0.68 green:0.73 blue:0.79 alpha:1]);
                GHFillVerticalGradient(context, frame, top, bottom);
                CGContextRestoreGState(context);
                [[UIColor colorWithWhite:dark ? 0.12 : 0.46 alpha:1] setStroke];
                [path stroke];
                gloss[dark][selected] = [UIGraphicsGetImageFromCurrentImageContext() stretchableImageWithLeftCapWidth:6 topCapHeight:0];
                UIGraphicsEndImageContext();
            }
        }
        if (!divider) divider = GHSegmentDividerImage();
        [control setBackgroundImage:gloss[dark][0] forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
        [control setBackgroundImage:gloss[dark][1] forState:UIControlStateSelected barMetrics:UIBarMetricsDefault];
        [control setBackgroundImage:gloss[dark][1] forState:UIControlStateHighlighted barMetrics:UIBarMetricsDefault];
        for (NSNumber *left in @[@(UIControlStateNormal), @(UIControlStateSelected)]) {
            for (NSNumber *right in @[@(UIControlStateNormal), @(UIControlStateSelected)]) {
                [control setDividerImage:divider forLeftSegmentState:left.unsignedIntegerValue
                       rightSegmentState:right.unsignedIntegerValue barMetrics:UIBarMetricsDefault];
            }
        }
        UIFont *font = [UIFont boldSystemFontOfSize:13];
        [control setTitleTextAttributes:@{GHFontAttributeName(): font, GHForegroundColorAttributeName(): dark ? [UIColor whiteColor] : [UIColor colorWithWhite:0.22 alpha:1]} forState:UIControlStateNormal];
        NSDictionary *selectedAttrs = @{GHFontAttributeName(): font, GHForegroundColorAttributeName(): [UIColor whiteColor]};
        [control setTitleTextAttributes:selectedAttrs forState:UIControlStateSelected];
        [control setTitleTextAttributes:selectedAttrs forState:UIControlStateHighlighted];
        return;
    }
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

@interface GHLegacySwitchFaceView : UIView
@property (nonatomic, assign) BOOL on;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL legacy;
@property (nonatomic, assign) BOOL enabled;
@end

@implementation GHLegacySwitchFaceView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = GHCellBackgroundColor();
        self.opaque = YES;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGRect bounds = self.bounds;
    CGFloat height = MIN(self.legacy ? 26.0 : 28.0, CGRectGetHeight(bounds));
    CGFloat width = MIN(50.0, CGRectGetWidth(bounds));
    if (height <= 4.0 || width <= 4.0) return;

    CGFloat inset = 2.0;
    CGFloat diameter = MAX(0.0, height - 2.0 * inset);
    CGRect trackFrame = CGRectMake(CGRectGetWidth(bounds) - width,
                                   floor((CGRectGetHeight(bounds) - height) / 2.0),
                                   width, height);
    CGRect thumbFrame = CGRectMake(CGRectGetMinX(trackFrame) + (self.on ? width - diameter - inset : inset),
                                   CGRectGetMinY(trackFrame) + inset,
                                   diameter, diameter);

    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    if (!self.enabled) CGContextSetAlpha(context, 0.6);

    UIBezierPath *trackPath = [UIBezierPath bezierPathWithRoundedRect:trackFrame cornerRadius:height / 2.0];
    if (self.legacy) {
        UIColor *top = self.on ? [UIColor colorWithRed:0.14 green:0.34 blue:0.59 alpha:1.0]
                               : [UIColor colorWithWhite:(self.dark ? 0.16 : 0.51) alpha:1.0];
        UIColor *bottom = self.on ? [UIColor colorWithRed:0.38 green:0.64 blue:0.88 alpha:1.0]
                                  : [UIColor colorWithWhite:(self.dark ? 0.35 : 0.83) alpha:1.0];
        CGContextSaveGState(context);
        [trackPath addClip];
        GHFillVerticalGradient(context, trackFrame, top, bottom);
        CGContextRestoreGState(context);
        [[UIColor colorWithWhite:(self.dark ? 0.07 : 0.42) alpha:1.0] setStroke];
        trackPath.lineWidth = 1.0;
        [trackPath stroke];
    } else {
        UIColor *fill = self.on ? [UIColor colorWithRed:0.17 green:0.58 blue:0.31 alpha:1.0] : GHSeparatorColor();
        [fill setFill];
        [trackPath fill];
    }

    UIBezierPath *thumbPath = [UIBezierPath bezierPathWithOvalInRect:thumbFrame];
    if (self.legacy) {
        CGContextSaveGState(context);
        [thumbPath addClip];
        GHFillVerticalGradient(context, thumbFrame, [UIColor whiteColor], [UIColor colorWithWhite:0.67 alpha:1.0]);
        CGContextRestoreGState(context);
        [[UIColor colorWithWhite:0.54 alpha:1.0] setStroke];
        thumbPath.lineWidth = 1.0;
        [thumbPath stroke];
    } else {
        [[UIColor whiteColor] setFill];
        [thumbPath fill];
    }

    CGContextRestoreGState(context);
}

@end

@interface GHStyledSwitch : UISwitch
@property (nonatomic, strong) UIView *face;
@property (nonatomic, strong) GHLegacySwitchFaceView *legacyFace;
@property (nonatomic, strong) UIView *track;
@property (nonatomic, strong) UIView *thumb;
@property (nonatomic, strong) CAGradientLayer *trackGradient;
@property (nonatomic, strong) CAGradientLayer *thumbGradient;
@property (nonatomic, assign) BOOL displayedOn;
- (void)updateFaceAnimated:(BOOL)animated;
@end

@implementation GHStyledSwitch

- (void)buildFace {
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        self.legacyFace = [[GHLegacySwitchFaceView alloc] initWithFrame:self.bounds];
        self.legacyFace.legacy = GHUsesLegacyLook();
        self.face = self.legacyFace;
        [self addSubview:self.face];
        [self addTarget:self action:@selector(switchValueChanged) forControlEvents:UIControlEventValueChanged];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(switchThemeChanged)
                                                     name:kGHThemeDidChangeNotification object:nil];
        return;
    }

    self.face = [[UIView alloc] initWithFrame:self.bounds];
    self.face.userInteractionEnabled = NO;
    self.face.opaque = YES;
    self.track = [[UIView alloc] init];
    self.track.clipsToBounds = YES;
    self.thumb = [[UIView alloc] init];
    [self.face addSubview:self.track];
    [self.track addSubview:self.thumb];
    [self addSubview:self.face];

    if (GHUsesLegacyLook()) {
        self.trackGradient = GHCreateGradientLayer();
        self.thumbGradient = GHCreateGradientLayer();
        [self.track.layer insertSublayer:self.trackGradient atIndex:0];
        [self.thumb.layer addSublayer:self.thumbGradient];
        self.thumb.layer.masksToBounds = YES;
        self.track.layer.borderWidth = 1;
        self.thumb.layer.borderWidth = 1;
        self.thumb.layer.borderColor = [UIColor colorWithWhite:0.54 alpha:1].CGColor;
        self.thumbGradient.colors = @[(__bridge id)[UIColor whiteColor].CGColor,
                                      (__bridge id)[UIColor colorWithWhite:0.67 alpha:1].CGColor];
    }

    [self addTarget:self action:@selector(switchValueChanged) forControlEvents:UIControlEventValueChanged];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(switchThemeChanged)
                                                 name:kGHThemeDidChangeNotification object:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL firstLayout = self.face == nil;
    if (firstLayout) [self buildFace];

    CGRect oldFrame = self.face.frame;
    self.face.frame = self.bounds;
    [self bringSubviewToFront:self.face];
    if (firstLayout || !CGRectEqualToRect(oldFrame, self.face.frame)) {
        [self updateFaceAnimated:NO];
    } else if (self.displayedOn != self.isOn) {
        [self updateFaceAnimated:self.window != nil];
    }
}

- (void)updateFaceAnimated:(BOOL)animated {
    if (!self.face) return;
    if (self.legacyFace) {
        self.legacyFace.on = self.isOn;
        self.legacyFace.dark = [GHThemeManager sharedManager].darkModeEnabled;
        self.legacyFace.enabled = self.enabled;
        self.legacyFace.backgroundColor = GHCellBackgroundColor();
        self.displayedOn = self.isOn;
        [self.legacyFace setNeedsDisplay];
        return;
    }
    BOOL legacy = self.trackGradient != nil;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    BOOL on = self.isOn;
    CGFloat height = MIN(legacy ? 26 : 28, CGRectGetHeight(self.bounds));
    CGFloat width = MIN(50, CGRectGetWidth(self.bounds));
    CGFloat inset = 2;
    CGFloat diameter = MAX(0, height - 2 * inset);
    CGRect trackFrame = CGRectMake(CGRectGetWidth(self.bounds) - width,
                                   floor((CGRectGetHeight(self.bounds) - height) / 2), width, height);
    CGRect thumbFrame = CGRectMake(on ? width - diameter - inset : inset, inset, diameter, diameter);
    UIColor *fill = on ? [UIColor colorWithRed:0.17 green:0.58 blue:0.31 alpha:1] : GHSeparatorColor();

    self.face.backgroundColor = GHCellBackgroundColor();
    self.track.layer.cornerRadius = height / 2;
    self.thumb.layer.cornerRadius = diameter / 2;
    self.thumb.backgroundColor = [UIColor whiteColor];
    self.displayedOn = on;

    if (legacy) {
        UIColor *top = on ? [UIColor colorWithRed:0.14 green:0.34 blue:0.59 alpha:1]
                          : [UIColor colorWithWhite:(dark ? 0.16 : 0.51) alpha:1];
        UIColor *bottom = on ? [UIColor colorWithRed:0.38 green:0.64 blue:0.88 alpha:1]
                             : [UIColor colorWithWhite:(dark ? 0.35 : 0.83) alpha:1];
        [CATransaction begin];
        [CATransaction setValue:[NSNumber numberWithBool:YES] forKey:kCATransactionDisableActions];
        self.trackGradient.frame = (CGRect){CGPointZero, trackFrame.size};
        self.thumbGradient.frame = (CGRect){CGPointZero, thumbFrame.size};
        self.trackGradient.colors = @[(__bridge id)top.CGColor, (__bridge id)bottom.CGColor];
        self.track.layer.borderColor = [UIColor colorWithWhite:(dark ? 0.07 : 0.42) alpha:1].CGColor;
        [CATransaction commit];
    }

    void (^update)(void) = ^{
        self.track.frame = trackFrame;
        self.track.backgroundColor = fill;
        self.track.alpha = self.enabled ? 1 : 0.6;
        self.thumb.frame = thumbFrame;
    };
    if (animated) {
        [UIView animateWithDuration:0.20 delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:update completion:nil];
    } else {
        update();
    }
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    [super setOn:on animated:animated];
    if (self.displayedOn != self.isOn) [self updateFaceAnimated:animated];
}

- (void)setOn:(BOOL)on {
    [super setOn:on];
    if (self.displayedOn != self.isOn) [self updateFaceAnimated:NO];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    [self updateFaceAnimated:NO];
}

- (void)switchValueChanged {
    if (self.displayedOn != self.isOn) [self updateFaceAnimated:YES];
}

- (void)switchThemeChanged {
    [self updateFaceAnimated:self.displayedOn != self.isOn];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

UISwitch *GHMakeSwitch(void) {
    BOOL modern = [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
    return GHUsesLegacyLook() == modern ? [[GHStyledSwitch alloc] init] : [[UISwitch alloc] init];
}

void GHStyleNavigationTextBarButton(UIBarButtonItem *item) {
    if (!GHUsesLegacyLook() || [[UIDevice currentDevice].systemVersion floatValue] < 5.0) return;
    UIColor *shadow = [UIColor colorWithWhite:0 alpha:0.55];
    [item setTitleTextAttributes:@{UITextAttributeTextColor: [UIColor whiteColor],
                                   UITextAttributeTextShadowColor: shadow} forState:UIControlStateNormal];
    [item setTitleTextAttributes:@{UITextAttributeTextColor: [UIColor whiteColor],
                                   UITextAttributeTextShadowColor: shadow} forState:UIControlStateHighlighted];
    [item setTitleTextAttributes:@{UITextAttributeTextColor: [UIColor colorWithWhite:1 alpha:0.6],
                                   UITextAttributeTextShadowColor: shadow} forState:UIControlStateDisabled];
}

UIBarButtonItem *GHMakeThemedTextBarButton(NSString *title, id target, SEL action) {
    if (!GHUsesLegacyLook()) {
        if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iOS_7_0) {
            UIButton *flatButton = [UIButton buttonWithType:UIButtonTypeCustom];
            flatButton.backgroundColor = [UIColor clearColor];
            flatButton.titleLabel.font = [UIFont systemFontOfSize:17];
            UIColor *tint = GHFlatAccentColor();
            [flatButton setTitle:title forState:UIControlStateNormal];
            [flatButton setTitleColor:tint forState:UIControlStateNormal];
            [flatButton setTitleColor:[tint colorWithAlphaComponent:0.45] forState:UIControlStateHighlighted];
            [flatButton addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
            [flatButton sizeToFit];
            CGRect frame = flatButton.frame;
            frame.size.height = 30;
            flatButton.frame = frame;
            return [[UIBarButtonItem alloc] initWithCustomView:flatButton];
        }
        return [[UIBarButtonItem alloc] initWithTitle:title style:UIBarButtonItemStylePlain target:target action:action];
    }
    GHButtonStyle style = [GHThemeManager sharedManager].darkModeEnabled ? GHButtonStyleSecondary : GHButtonStylePrimary;
    UIButton *button = GHMakeButton(style);
    button.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    CGFloat width = ceil([button sizeThatFits:CGSizeMake(200, 30)].width);
    button.frame = CGRectMake(0, 0, width, 30);
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithCustomView:button];
    return item;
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


BOOL GHUsesLegacyLook(void) {
    switch ([GHThemeManager sharedManager].interfaceStyle) {
        case GHInterfaceStyleSkeuomorphic: return YES;
        case GHInterfaceStyleMinimal: return NO;
        default: return ![UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
    }
}

NSString *GHInterfaceStyleTitle(GHInterfaceStyle style) {
    switch (style) {
        case GHInterfaceStyleSkeuomorphic: return GHL(@"Скевоморфизм");
        case GHInterfaceStyleMinimal: return GHL(@"Минимализм");
        default: return GHL(@"Автоматически");
    }
}

UIColor *GHLegacyAccentColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.56 green:0.68 blue:0.88 alpha:1.0]
        : [UIColor colorWithRed:0.22 green:0.33 blue:0.53 alpha:1.0];
}

static UIImage *GHNavigationBarGradient(BOOL dark) {
    static UIImage *images[2];
    UIImage *image = images[dark];
    if (!image) {
        CGSize size = CGSizeMake(1, 44);
        CGRect bounds = CGRectMake(0, 0, size.width, size.height);
        UIGraphicsBeginImageContextWithOptions(size, YES, 0);
        UIColor *top = dark ? [UIColor colorWithWhite:0.35 alpha:1] : [UIColor colorWithRed:0.49 green:0.57 blue:0.69 alpha:1];
        UIColor *bottom = dark ? [UIColor colorWithWhite:0.09 alpha:1] : [UIColor colorWithRed:0.25 green:0.34 blue:0.48 alpha:1];
        GHFillVerticalGradient(UIGraphicsGetCurrentContext(), bounds, top, bottom);
        [bottom setFill];
        UIRectFill(CGRectMake(0, size.height - 1, size.width, 1));
        image = UIGraphicsGetImageFromCurrentImageContext();
        images[dark] = image;
        UIGraphicsEndImageContext();
    }
    return image;
}

static UIImage *GHGlossyBackButtonImage(BOOL dark, BOOL pressed, UIBarMetrics metrics) {
    static UIImage *images[2][2][2];
    BOOL compact = metrics == UIBarMetricsLandscapePhone;
    if (images[dark][pressed][compact]) return images[dark][pressed][compact];
    CGFloat height = compact ? 24 : 30;
    CGSize size = CGSizeMake(32, height);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    UIBezierPath *path = [UIBezierPath bezierPath];
    CGFloat middle = floor(height / 2);
    [path moveToPoint:CGPointMake(1.5, middle)];
    [path addLineToPoint:CGPointMake(11.5, 3.5)];
    [path addQuadCurveToPoint:CGPointMake(15, 1.5) controlPoint:CGPointMake(13, 1.5)];
    [path addLineToPoint:CGPointMake(26, 1.5)];
    [path addQuadCurveToPoint:CGPointMake(30.5, 6) controlPoint:CGPointMake(30.5, 1.5)];
    [path addLineToPoint:CGPointMake(30.5, height - 6)];
    [path addQuadCurveToPoint:CGPointMake(26, height - 1.5) controlPoint:CGPointMake(30.5, height - 1.5)];
    [path addLineToPoint:CGPointMake(15, height - 1.5)];
    [path addQuadCurveToPoint:CGPointMake(11.5, height - 3.5) controlPoint:CGPointMake(13, height - 1.5)];
    [path closePath];

    UIColor *top = dark ? [UIColor colorWithWhite:pressed ? 0.29 : 0.48 alpha:1]
        : [UIColor colorWithRed:0.57 green:0.66 blue:0.79 alpha:1];
    UIColor *bottom = dark ? [UIColor colorWithWhite:pressed ? 0.10 : 0.18 alpha:1]
        : [UIColor colorWithRed:0.29 green:0.40 blue:pressed ? 0.55 : 0.62 alpha:1];
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 0, 1);
    [[UIColor colorWithWhite:1 alpha:dark ? 0.16 : 0.36] setStroke];
    [path stroke];
    CGContextRestoreGState(context);

    CGContextSaveGState(context);
    [path addClip];
    GHFillVerticalGradient(context, (CGRect){CGPointZero, size}, top, bottom);
    GHFillVerticalGradient(context, CGRectMake(0, 2, size.width, middle - 2),
        [UIColor colorWithWhite:1 alpha:pressed ? 0.15 : 0.29],
        [UIColor colorWithWhite:1 alpha:pressed ? 0.04 : 0.09]);
    CGContextTranslateCTM(context, 0, 1);
    [[UIColor colorWithWhite:1 alpha:0.24] setStroke];
    [path stroke];
    CGContextRestoreGState(context);
    [[UIColor colorWithRed:0.18 green:0.24 blue:0.33 alpha:0.9] setStroke];
    [path stroke];
    UIImage *image = [[UIGraphicsGetImageFromCurrentImageContext() stretchableImageWithLeftCapWidth:19 topCapHeight:0]
        imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    UIGraphicsEndImageContext();
    images[dark][pressed][compact] = image;
    return image;
}

static UIImage *GHFlatNavigationBarImage(BOOL dark) {
    static UIImage *images[2];
    if (!images[dark]) {
        CGSize size = CGSizeMake(1, 44);
        UIGraphicsBeginImageContextWithOptions(size, YES, 0);
        [[UIColor colorWithWhite:dark ? 0.11 : 0.97 alpha:1] setFill];
        UIRectFill(CGRectMake(0, 0, size.width, size.height));
        images[dark] = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    return images[dark];
}

static UIImage *GHBarButtonBackground(BOOL dark, BOOL pressed, BOOL silver) {
    static UIImage *images[6];
    int index = (dark ? 2 : (silver ? 4 : 0)) + (pressed ? 1 : 0);
    if (images[index] == nil) {
        UIImage *image;
        if (dark) {
            UIColor *border = [UIColor colorWithWhite:0.0 alpha:1.0];
            UIColor *emboss = [UIColor colorWithWhite:1.0 alpha:0.12];
            image = pressed
                ? GHDrawGlossyImage([UIColor colorWithWhite:0.14 alpha:1.0], [UIColor colorWithWhite:0.06 alpha:1.0], border, 0.03, 5, 31, emboss)
                : GHDrawGlossyImage([UIColor colorWithWhite:0.34 alpha:1.0], [UIColor colorWithWhite:0.10 alpha:1.0], border, 0.08, 5, 31, emboss);
        } else if (silver) {
            UIColor *border = [UIColor colorWithRed:0.29 green:0.31 blue:0.35 alpha:1];
            UIColor *emboss = [UIColor colorWithWhite:1 alpha:0.4];
            CGFloat top = pressed ? 0.50 : 0.68;
            CGFloat bottom = pressed ? 0.33 : 0.43;
            image = GHDrawGlossyImage([UIColor colorWithRed:top - 0.02 green:top blue:top + 0.03 alpha:1],
                                      [UIColor colorWithRed:bottom - 0.02 green:bottom blue:bottom + 0.03 alpha:1],
                                      border, pressed ? 0.04 : 0.10, 5, 31, emboss);
        } else {
            UIColor *border = [UIColor colorWithRed:0.19 green:0.28 blue:0.43 alpha:1.0];
            UIColor *emboss = [UIColor colorWithWhite:1.0 alpha:0.35];
            image = pressed
                ? GHDrawGlossyImage([UIColor colorWithRed:0.28 green:0.40 blue:0.58 alpha:1.0],
                                    [UIColor colorWithRed:0.16 green:0.27 blue:0.46 alpha:1.0], border, 0.04, 5, 31, emboss)
                : GHDrawGlossyImage([UIColor colorWithRed:0.46 green:0.59 blue:0.76 alpha:1.0],
                                    [UIColor colorWithRed:0.27 green:0.41 blue:0.62 alpha:1.0], border, 0.10, 5, 31, emboss);
        }
        images[index] = image;
    }
    return images[index];
}

static void GHStyleIconButton(UIButton *button, UIImage *icon, BOOL silver) {
    if (button == nil) return;
    [button setImage:icon forState:UIControlStateNormal];
    CGRect frame = button.frame;
    if (!GHUsesLegacyLook()) {
        [button setBackgroundImage:nil forState:UIControlStateNormal];
        [button setBackgroundImage:nil forState:UIControlStateHighlighted];
        button.showsTouchWhenHighlighted = NO;
        button.imageEdgeInsets = UIEdgeInsetsZero;
        button.adjustsImageWhenHighlighted = YES;
        frame.size = CGSizeMake(36, 34);
        button.frame = frame;
        return;
    }
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    [button setBackgroundImage:GHBarButtonBackground(dark, NO, silver) forState:UIControlStateNormal];
    [button setBackgroundImage:GHBarButtonBackground(dark, YES, silver) forState:UIControlStateHighlighted];
    button.adjustsImageWhenHighlighted = NO;
    button.imageEdgeInsets = UIEdgeInsetsMake(-1, 0, 0, 0);
    frame.size = CGSizeMake(36, 31);
    button.frame = frame;
}

void GHStyleBarIconButton(UIButton *button, UIImage *icon) {
    GHStyleIconButton(button, icon, NO);
}

void GHStyleSettingsButton(UIButton *button) {
    BOOL legacy = GHUsesLegacyLook();
    UIColor *color = legacy ? [UIColor whiteColor] : GHSettingsIconColor();
    UIImage *gear = [GHIconRenderer gearIconWithColor:color size:legacy ? 20 : 22];
    GHStyleIconButton(button, gear, legacy && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
}

void GHStyleShareButton(UIButton *button) {
    BOOL legacy = GHUsesLegacyLook();
    UIImage *icon = legacy
        ? [GHIconRenderer skeuomorphicShareIconWithSize:20]
        : [GHIconRenderer shareIconWithColor:GHSettingsIconColor() size:22];
    GHStyleIconButton(button, icon, legacy && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
}

@interface GHShareBarButton : UIButton
@end

@implementation GHShareBarButton

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        GHStyleShareButton(self);
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleThemeDidChange)
                                                     name:kGHThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)handleThemeDidChange {
    GHStyleShareButton(self);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

UIBarButtonItem *GHMakeShareBarButtonItem(id target, SEL action) {
    GHShareBarButton *button = [GHShareBarButton buttonWithType:UIButtonTypeCustom];
    GHStyleShareButton(button);
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithCustomView:button];
    return item;
}

static void GHStyleSearchBarButton(UIButton *button) {
    BOOL legacy = GHUsesLegacyLook();
    UIColor *color = legacy ? [UIColor whiteColor] : GHSettingsIconColor();
    UIImage *icon = [GHIconRenderer searchIconWithColor:color size:legacy ? 18 : 20];
    GHStyleIconButton(button, icon, legacy && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
}

@interface GHSearchBarButton : UIButton
@end

@implementation GHSearchBarButton

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        GHStyleSearchBarButton(self);
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleThemeDidChange)
                                                     name:kGHThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)handleThemeDidChange {
    GHStyleSearchBarButton(self);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

UIBarButtonItem *GHMakeSearchBarButtonItem(id target, SEL action) {
    GHSearchBarButton *button = [GHSearchBarButton buttonWithType:UIButtonTypeCustom];
    GHStyleSearchBarButton(button);
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return [[UIBarButtonItem alloc] initWithCustomView:button];
}

static UIImage *GHSolidColor1pxImage(UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0.0);
    [color setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static void GHStyleSearchTextFieldsInView(UIView *view, BOOL legacy, BOOL dark, UIColor *barBg) {
    static const NSInteger kGHFlatCancelOverlayTag = 175411;
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass([sub class]) rangeOfString:@"SearchBarBackground"].location != NSNotFound) {
            sub.hidden = !legacy;
        }
        if ([sub isKindOfClass:[UITextField class]]) {
            UITextField *field = (UITextField *)sub;
            if (!legacy && [[UIDevice currentDevice].systemVersion floatValue] < 7.0f) {
                field.borderStyle = UITextBorderStyleNone;
                if ([field respondsToSelector:@selector(setBackground:)]) {
                    field.background = nil;
                }
                field.textColor = GHPrimaryTextColor();
                UIColor *fill = dark ? [UIColor colorWithWhite:0.18 alpha:1.0]
                                     : [UIColor colorWithWhite:0.89 alpha:1.0];
                GHStyleLegacyRoundedView(field, 8.0, fill, nil);
            } else if ([field viewWithTag:175405]) {
                [[field viewWithTag:175405] removeFromSuperview];
                field.borderStyle = UITextBorderStyleRoundedRect;
                field.textColor = [UIColor blackColor];
                field.backgroundColor = [UIColor clearColor];
            }
        }
        if ([sub isKindOfClass:[UIButton class]]) {
            UIButton *button = (UIButton *)sub;
            if (!legacy && [[UIDevice currentDevice].systemVersion floatValue] < 7.0f) {
                UILabel *overlay = (UILabel *)[button viewWithTag:kGHFlatCancelOverlayTag];
                if (!overlay) {
                    overlay = [[UILabel alloc] initWithFrame:button.bounds];
                    overlay.tag = kGHFlatCancelOverlayTag;
                    overlay.userInteractionEnabled = NO;
                    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                    overlay.font = [UIFont systemFontOfSize:16];
                    overlay.textAlignment = NSTextAlignmentCenter;
                    [button addSubview:overlay];
                }
                overlay.frame = button.bounds;
                overlay.backgroundColor = barBg ?: GHBackgroundColor();
                overlay.textColor = GHFlatAccentColor();
                NSString *title = [button titleForState:UIControlStateNormal];
                overlay.text = title.length > 0 ? title : GHL(@"Отмена");
                [button bringSubviewToFront:overlay];
            } else {
                [[button viewWithTag:kGHFlatCancelOverlayTag] removeFromSuperview];
            }
        }
        if (sub.subviews.count > 0) {
            GHStyleSearchTextFieldsInView(sub, legacy, dark, barBg);
        }
    }
}

void GHStyleSearchBar(UISearchBar *searchBar, UIColor *backgroundColor) {
    if (!searchBar) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    BOOL legacy = GHUsesLegacyLook();
    UIColor *bg = backgroundColor ?: GHBackgroundColor();

    searchBar.barStyle = dark ? UIBarStyleBlack : UIBarStyleDefault;

    if ([[UIDevice currentDevice].systemVersion floatValue] >= 5.0f) {
        UIImage *bgImage = GHSolidColor1pxImage(bg);
        searchBar.backgroundImage = bgImage;
        if ([searchBar respondsToSelector:@selector(setScopeBarBackgroundImage:)]) {
            searchBar.scopeBarBackgroundImage = bgImage;
        }
    } else {
        searchBar.backgroundColor = legacy ? [UIColor clearColor] : bg;
        static const NSInteger kGHFlatSearchBgTag = 175409;
        UIView *flatBg = [searchBar viewWithTag:kGHFlatSearchBgTag];
        if (!legacy) {
            if (!flatBg) {
                flatBg = [[UIView alloc] initWithFrame:searchBar.bounds];
                flatBg.tag = kGHFlatSearchBgTag;
                flatBg.userInteractionEnabled = NO;
                flatBg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [searchBar insertSubview:flatBg atIndex:0];
            }
            flatBg.hidden = NO;
            flatBg.backgroundColor = bg;
            flatBg.frame = searchBar.bounds;
        } else if (flatBg) {
            flatBg.hidden = YES;
        }
        GHStyleSearchTextFieldsInView(searchBar, legacy, dark, bg);
    }

    if (legacy && [[UIDevice currentDevice].systemVersion floatValue] < 7.0f) {
        searchBar.tintColor = dark ? [UIColor colorWithWhite:0.20 alpha:1.0]
                                   : [UIColor colorWithRed:0.45 green:0.53 blue:0.65 alpha:1.0];
    } else {
        searchBar.tintColor = GHTintColor();
    }
}

UIImage *GHGlossyDiscImage(UIImage *icon, CGFloat diameter) {
    return GHGlossyDiscImageWithColors(icon, diameter, nil, nil, nil);
}

UIImage *GHGlossyDiscImageWithColors(UIImage *icon, CGFloat diameter, UIColor *topColor, UIColor *bottomColor, UIColor *borderColor) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    CGSize size = CGSizeMake(diameter, diameter + 1);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect disc = CGRectMake(0, 0, diameter, diameter);

    [[UIColor colorWithWhite:1.0 alpha:dark ? 0.10 : 0.6] setFill];
    CGContextFillEllipseInRect(context, CGRectOffset(disc, 0, 1));
    UIColor *border = borderColor ?: (dark ? [UIColor colorWithWhite:0.0 alpha:1.0] : [UIColor colorWithRed:0.20 green:0.27 blue:0.39 alpha:1.0]);
    [border setFill];
    CGContextFillEllipseInRect(context, disc);

    CGRect inner = CGRectInset(disc, 1.5, 1.5);
    CGContextSaveGState(context);
    CGContextAddEllipseInRect(context, inner);
    CGContextClip(context);
    if (topColor && bottomColor) {
        GHFillVerticalGradient(context, inner, topColor, bottomColor);
    } else if (dark) {
        GHFillVerticalGradient(context, inner, [UIColor colorWithWhite:0.38 alpha:1.0], [UIColor colorWithWhite:0.12 alpha:1.0]);
    } else {
        GHFillVerticalGradient(context, inner, [UIColor colorWithRed:0.58 green:0.67 blue:0.80 alpha:1.0],
                               [UIColor colorWithRed:0.26 green:0.36 blue:0.52 alpha:1.0]);
    }
    // The curved shine across the top half.
    CGRect shine = CGRectMake(inner.origin.x - inner.size.width * 0.25, inner.origin.y - inner.size.height * 0.55,
                              inner.size.width * 1.5, inner.size.height * 1.05);
    [[UIColor colorWithWhite:1.0 alpha:dark ? 0.10 : 0.20] setFill];
    CGContextFillEllipseInRect(context, shine);
    CGContextRestoreGState(context);

    if (icon) {
        CGSize iconSize = icon.size;
        CGRect iconRect = CGRectMake(floor((diameter - iconSize.width) / 2.0), floor((diameter - iconSize.height) / 2.0),
                                     iconSize.width, iconSize.height);
        CGContextSaveGState(context);
        CGContextSetShadowWithColor(context, CGSizeMake(0, -1), 0, [UIColor colorWithWhite:0.0 alpha:0.45].CGColor);
        [icon drawInRect:iconRect];
        CGContextRestoreGState(context);
    }

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

UIColor *GHLegacyGroupBackgroundColor(void) {
    static UIColor *pinstripes[2];
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        for (NSInteger dark = 0; dark <= 1; dark++) {
            UIColor *base = dark ? [UIColor colorWithWhite:0.075 alpha:1]
                                 : [UIColor colorWithRed:0.81 green:0.83 blue:0.87 alpha:1];
            UIColor *stripe = dark ? [UIColor colorWithWhite:0.105 alpha:1]
                                   : [UIColor colorWithRed:0.77 green:0.80 blue:0.84 alpha:1];
            UIGraphicsBeginImageContext(CGSizeMake(4, 1));
            [base setFill];
            UIRectFill(CGRectMake(0, 0, 4, 1));
            [stripe setFill];
            UIRectFill(CGRectMake(0, 0, 1, 1));
            UIImage *tile = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            pinstripes[dark] = tile ? [UIColor colorWithPatternImage:tile] : base;
        }
    });
    return pinstripes[[GHThemeManager sharedManager].darkModeEnabled];
}

void GHApplyEngravedText(UILabel *label, BOOL heading) {
    if (label == nil) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    label.shadowColor = dark ? [UIColor colorWithWhite:0.0 alpha:0.8] : [UIColor colorWithWhite:1.0 alpha:0.9];
    label.shadowOffset = dark ? CGSizeMake(0, -1) : CGSizeMake(0, 1);
    if (heading) {
        label.textColor = dark ? [UIColor colorWithWhite:0.92 alpha:1.0] : [UIColor colorWithRed:0.20 green:0.23 blue:0.29 alpha:1.0];
    } else {
        label.textColor = dark ? [UIColor colorWithWhite:0.62 alpha:1.0] : [UIColor colorWithRed:0.30 green:0.34 blue:0.42 alpha:1.0];
    }
}

static UIImage *GHLegacyListRowPlateImage(BOOL dark, CGFloat height) {
    NSInteger h = MAX(16, (NSInteger)ceil(height));
    NSString *key = [NSString stringWithFormat:@"legacy-row-plate|%d|%ld", dark ? 1 : 0, (long)h];
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        UIColor *top = dark ? [UIColor colorWithWhite:0.25 alpha:1] : [UIColor whiteColor];
        UIColor *bottom = dark ? [UIColor colorWithWhite:0.15 alpha:1]
            : [UIColor colorWithRed:0.91 green:0.93 blue:0.96 alpha:1];
        UIColor *border = dark ? [UIColor colorWithWhite:0.36 alpha:1]
            : [UIColor colorWithRed:0.64 green:0.68 blue:0.73 alpha:1];

        CGSize size = CGSizeMake(18.0, (CGFloat)h);
        UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGRect rect = CGRectMake(0.5, 0.5, size.width - 1.0, size.height - 1.0);
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:6.5];

        CGContextSaveGState(context);
        [path addClip];
        GHFillVerticalGradient(context, CGRectMake(0, 0, size.width, size.height), top, bottom);
        CGContextRestoreGState(context);

        path.lineWidth = 1.0;
        [border setStroke];
        [path stroke];

        UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return [image stretchableImageWithLeftCapWidth:8 topCapHeight:0];
    }];
}

@interface GHLegacyListRowBackground : UIView
@property (nonatomic, strong) UIImageView *plateView;
@property (nonatomic, assign) CGFloat verticalInset;
@property (nonatomic, assign) NSInteger appliedTheme;
@property (nonatomic, assign) NSInteger appliedHeight;
@end

@implementation GHLegacyListRowBackground

- (id)init {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.plateView = [[UIImageView alloc] init];
        self.plateView.userInteractionEnabled = NO;
        [self addSubview:self.plateView];
    }
    return self;
}

- (void)updatePlateImageIfNeeded {
    if (self.appliedTheme == 0) return;
    CGFloat height = self.plateView.frame.size.height;
    if (height <= 0) return;
    NSInteger quantized = MAX(16, (NSInteger)ceil(height));
    if (self.appliedHeight == quantized && self.plateView.image != nil) return;
    self.appliedHeight = quantized;
    self.plateView.image = GHLegacyListRowPlateImage(self.appliedTheme == 2, (CGFloat)quantized);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.plateView.frame = CGRectInset(self.bounds, 7, self.verticalInset);
    [self updatePlateImageIfNeeded];
}

@end

static void GHStyleLegacyListRowWithInset(UITableViewCell *cell, CGFloat verticalInset) {
    GHLegacyListRowBackground *background = [cell.backgroundView isKindOfClass:[GHLegacyListRowBackground class]]
        ? (GHLegacyListRowBackground *)cell.backgroundView : nil;
    if (!GHUsesLegacyLook()) {
        if (background) cell.backgroundView = nil;
        return;
    }
    if (!background) {
        background = [[GHLegacyListRowBackground alloc] init];
        cell.backgroundView = background;
    }
    if (background.verticalInset != verticalInset) {
        background.verticalInset = verticalInset;
        [background setNeedsLayout];
    }
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    NSInteger theme = dark ? 2 : 1;
    if (background.appliedTheme != theme) {
        background.appliedTheme = theme;
        background.appliedHeight = 0;
        background.plateView.image = nil;
        [background updatePlateImageIfNeeded];
    }
    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];
}

void GHStyleLegacyListRow(UITableViewCell *cell) {
    GHStyleLegacyListRowWithInset(cell, 1.5);
}

void GHStyleLegacyRepositoryRow(UITableViewCell *cell) {
    GHStyleLegacyListRowWithInset(cell, 4.5);
}

static const NSInteger kGHLegacyRoundedBackdropTag = 175405;

@interface GHLegacyRoundedCardBackdrop : UIView
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, strong) UIColor *fillColor;
@property (nonatomic, strong) UIColor *borderColor;
@property (nonatomic, strong) UIColor *plateTopColor;
@property (nonatomic, strong) UIColor *plateBottomColor;
@property (nonatomic, assign) CGFloat plateHeight;
@end

@implementation GHLegacyRoundedCardBackdrop

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = kGHLegacyRoundedBackdropTag;
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGRect bounds = self.bounds;
    if (bounds.size.width <= 0 || bounds.size.height <= 0) return;
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGFloat radius = MAX(0, MIN(self.cornerRadius, MIN(bounds.size.width, bounds.size.height) / 2.0));
    UIBezierPath *clipPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius];
    CGContextSaveGState(context);
    [clipPath addClip];
    if (self.fillColor) {
        [self.fillColor setFill];
        UIRectFill(bounds);
    }
    if (self.plateHeight > 0 && self.plateTopColor && self.plateBottomColor) {
        CGRect plateRect = CGRectMake(0, 0, bounds.size.width, self.plateHeight);
        GHFillVerticalGradient(context, plateRect, self.plateTopColor, self.plateBottomColor);
        if (self.borderColor) {
            [self.borderColor setFill];
            UIRectFill(CGRectMake(0, MAX(0, self.plateHeight - 1.0), bounds.size.width, 1.0));
        }
    }
    CGContextRestoreGState(context);
    if (self.borderColor) {
        [self.borderColor setStroke];
        CGRect strokeRect = CGRectInset(bounds, 0.5, 0.5);
        UIBezierPath *strokePath = [UIBezierPath bezierPathWithRoundedRect:strokeRect cornerRadius:MAX(0, radius - 0.5)];
        strokePath.lineWidth = 1.0;
        [strokePath stroke];
    }
}

@end

static GHLegacyRoundedCardBackdrop *GHEnsureLegacyRoundedBackdrop(UIView *view) {
    UIView *existing = [view viewWithTag:kGHLegacyRoundedBackdropTag];
    if ([existing isKindOfClass:[GHLegacyRoundedCardBackdrop class]]) {
        return (GHLegacyRoundedCardBackdrop *)existing;
    }
    GHLegacyRoundedCardBackdrop *backdrop = [[GHLegacyRoundedCardBackdrop alloc] initWithFrame:view.bounds];
    [view insertSubview:backdrop atIndex:0];
    return backdrop;
}

void GHStyleLegacyRoundedView(UIView *view, CGFloat cornerRadius, UIColor *fillColor, UIColor *borderColor) {
    if (view == nil) return;
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        view.backgroundColor = [UIColor clearColor];
        view.opaque = NO;
        GHLegacyRoundedCardBackdrop *backdrop = GHEnsureLegacyRoundedBackdrop(view);
        backdrop.frame = view.bounds;
        backdrop.cornerRadius = cornerRadius;
        backdrop.fillColor = fillColor;
        backdrop.borderColor = borderColor;
        backdrop.plateTopColor = nil;
        backdrop.plateBottomColor = nil;
        backdrop.plateHeight = 0;
        [view sendSubviewToBack:backdrop];
        [backdrop setNeedsDisplay];
        return;
    }
    [[view viewWithTag:kGHLegacyRoundedBackdropTag] removeFromSuperview];
    view.backgroundColor = fillColor;
    view.layer.cornerRadius = cornerRadius;
    view.layer.borderWidth = borderColor ? 1.0 : 0.0;
    view.layer.borderColor = borderColor.CGColor;
}

void GHStyleLegacyCard(UIView *card) {
    if (card == nil) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *border = dark ? [UIColor colorWithWhite:0.05 alpha:1.0] : [UIColor colorWithWhite:0.67 alpha:1.0];
    GHStyleLegacyRoundedView(card, 10, GHCellBackgroundColor(), border);
}

void GHStyleLegacyIdentityCard(UIView *card, CAGradientLayer *plate) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *top = dark ? [UIColor colorWithWhite:0.29 alpha:1] : [UIColor whiteColor];
    UIColor *bottom = dark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithRed:0.87 green:0.90 blue:0.93 alpha:1];
    UIColor *border = dark ? [UIColor colorWithWhite:0.34 alpha:1] : [UIColor colorWithRed:0.62 green:0.66 blue:0.72 alpha:1];
    UIColor *fill = dark ? GHCellBackgroundColor() : [UIColor colorWithWhite:0.98 alpha:1];
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        plate.hidden = YES;
        card.backgroundColor = [UIColor clearColor];
        card.opaque = NO;
        GHLegacyRoundedCardBackdrop *backdrop = GHEnsureLegacyRoundedBackdrop(card);
        backdrop.frame = card.bounds;
        backdrop.cornerRadius = 9;
        backdrop.fillColor = fill;
        backdrop.borderColor = border;
        backdrop.plateTopColor = top;
        backdrop.plateBottomColor = bottom;
        [card sendSubviewToBack:backdrop];
        [backdrop setNeedsDisplay];
        return;
    }
    [[card viewWithTag:kGHLegacyRoundedBackdropTag] removeFromSuperview];
    plate.hidden = NO;
    card.layer.cornerRadius = 9;
    card.layer.borderWidth = 1;
    card.layer.borderColor = border.CGColor;
    card.layer.masksToBounds = YES;
    card.backgroundColor = fill;
    plate.colors = @[(__bridge id)top.CGColor, (__bridge id)bottom.CGColor, (__bridge id)border.CGColor];
    plate.locations = @[@0, @0.988, @1];
}

void GHUpdateLegacyIdentityCardLayout(UIView *card, CAGradientLayer *plate, CGFloat plateHeight) {
    if (card == nil) return;
    plate.frame = CGRectMake(0, 0, card.bounds.size.width, plateHeight);
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        UIView *existing = [card viewWithTag:kGHLegacyRoundedBackdropTag];
        if ([existing isKindOfClass:[GHLegacyRoundedCardBackdrop class]]) {
            GHLegacyRoundedCardBackdrop *backdrop = (GHLegacyRoundedCardBackdrop *)existing;
            backdrop.frame = card.bounds;
            backdrop.plateHeight = plateHeight;
            [backdrop setNeedsDisplay];
        }
    }
}

CGFloat GHLegacyGroupedInset(CGFloat width) {
    if (!GHUsesLegacyLook() || UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad) return 8;
    return MIN(45, MAX(10, floor(width * 0.06)));
}

void GHApplyGroupedTableBackground(UITableView *tableView) {
    if (GHUsesLegacyLook()) {
        UIColor *color = GHLegacyGroupBackgroundColor();
        UIView *background = tableView.backgroundView;
        if (!background || background.tag != 175403) {
            background = [[UIView alloc] initWithFrame:tableView.bounds];
            background.tag = 175403;
            background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            tableView.backgroundView = background;
        }
        background.backgroundColor = color;
        tableView.backgroundColor = color; // UIKit on iOS 3.0 draws the table background itself.
    } else {
        tableView.backgroundView = nil;
        tableView.backgroundColor = GHBackgroundColor();
    }
}

UIView *GHGroupedSectionHeaderView(NSString *title) {
    if (!GHUsesLegacyLook()) return GHThemedSectionHeaderView(title);
    CGFloat height = GHGroupedSectionHeaderHeight(title);
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, height)];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    container.backgroundColor = [UIColor clearColor];
    if (title.length == 0) return container;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, height - 28, 280, 22)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont boldSystemFontOfSize:17];
    label.text = title;
    GHApplyEngravedText(label, NO);
    [container addSubview:label];
    return container;
}

CGFloat GHGroupedSectionHeaderHeight(NSString *title) {
    if (!GHUsesLegacyLook()) return GHThemedSectionHeaderHeight(title);
    return title.length > 0 ? 40 : 10;
}

static const NSInteger kGHEmptyStateContainerTag = 7701;
static const CGFloat kGHEmptyStateIconSize = 64;

static UIImage *GHEngravedEmptyIcon(UIImage *icon, BOOL dark) {
    if (!icon || icon.size.width <= 0 || icon.size.height <= 0) return icon;
    CGSize size = CGSizeMake(icon.size.width, icon.size.height + 1.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGRect shadowRect = CGRectMake(0, dark ? 0 : 1.0, icon.size.width, icon.size.height);
    CGRect iconRect = CGRectMake(0, dark ? 1.0 : 0, icon.size.width, icon.size.height);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [icon drawInRect:shadowRect];
    [(dark ? [UIColor colorWithWhite:0.0 alpha:0.65] : [UIColor colorWithWhite:1.0 alpha:0.85]) setFill];
    UIRectFillUsingBlendMode(shadowRect, kCGBlendModeSourceIn);
    CGContextRestoreGState(context);
    [icon drawInRect:iconRect];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result ?: icon;
}

UIColor *GHEmptyStateIconColor(void) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    if (GHUsesLegacyLook()) {
        return dark ? [UIColor colorWithWhite:0.50 alpha:1.0]
                    : [UIColor colorWithRed:0.43 green:0.48 blue:0.56 alpha:1.0];
    }
    return dark ? [UIColor colorWithWhite:0.38 alpha:1.0] : [UIColor colorWithWhite:0.72 alpha:1.0];
}

CGFloat GHEmptyStateRowHeight(UITableView *tableView) {
    UIEdgeInsets insets = tableView.contentInset;
    CGFloat visible = tableView.bounds.size.height - insets.top - insets.bottom - tableView.tableHeaderView.frame.size.height;
    return MAX(180, floor(visible) - 2);
}

void GHConfigureEmptyStateCell(UITableViewCell *cell, UIImage *icon, NSString *text) {
    cell.textLabel.text = nil;
    cell.detailTextLabel.text = nil;
    cell.imageView.image = nil;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    UIView *container = [cell.contentView viewWithTag:kGHEmptyStateContainerTag];
    UIImageView *iconView;
    UILabel *label;
    if (container == nil) {
        container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 200)];
        container.tag = kGHEmptyStateContainerTag;
        container.backgroundColor = [UIColor clearColor];
        container.userInteractionEnabled = NO;
        container.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                     UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        iconView = [[UIImageView alloc] init];
        iconView.tag = 1;
        iconView.contentMode = UIViewContentModeCenter;
        [container addSubview:iconView];
        label = [[UILabel alloc] init];
        label.tag = 2;
        label.backgroundColor = [UIColor clearColor];
        label.font = [UIFont boldSystemFontOfSize:17];
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
        [container addSubview:label];
        [cell.contentView addSubview:container];
    } else {
        iconView = (UIImageView *)[container viewWithTag:1];
        label = (UILabel *)[container viewWithTag:2];
    }

    BOOL legacy = GHUsesLegacyLook();
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    iconView.image = (icon && legacy) ? GHEngravedEmptyIcon(icon, dark) : icon;
    iconView.hidden = icon == nil;
    label.text = text;
    label.font = icon ? [UIFont boldSystemFontOfSize:17] : [UIFont systemFontOfSize:15];
    label.textColor = GHSecondaryTextColor();
    label.shadowColor = nil;
    if (legacy) {
        if (dark) {
            label.textColor = [UIColor colorWithWhite:0.74 alpha:1.0];
            label.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.8];
            label.shadowOffset = CGSizeMake(0, -1);
        } else {
            label.textColor = [UIColor colorWithRed:0.28 green:0.33 blue:0.41 alpha:1.0];
            label.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.9];
            label.shadowOffset = CGSizeMake(0, 1);
        }
    }

    CGFloat width = 280;
    CGSize textSize = [text ?: @"" sizeWithFont:label.font constrainedToSize:CGSizeMake(width, 200) lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat textHeight = ceil(textSize.height);
    CGFloat iconBlock = icon ? kGHEmptyStateIconSize + 14 : 0;
    CGFloat height = iconBlock + textHeight;
    container.bounds = CGRectMake(0, 0, width, height);
    iconView.frame = CGRectMake(floor((width - kGHEmptyStateIconSize) / 2.0), 0, kGHEmptyStateIconSize, kGHEmptyStateIconSize);
    label.frame = CGRectMake(0, iconBlock, width, textHeight);
    CGRect bounds = cell.contentView.bounds;
    container.center = CGPointMake(floor(bounds.size.width / 2.0), floor(bounds.size.height / 2.0) - (icon ? 10 : 0));
}

static void GHEngraveLabel(UILabel *label, BOOL dark, UIColor *shadow, CGSize offset) {
    label.shadowColor = shadow;
    label.shadowOffset = offset;
    if ([label.textColor isEqual:GHSecondaryTextColor()]) {
        label.textColor = dark ? [UIColor colorWithWhite:0.62 alpha:1.0] : [UIColor colorWithRed:0.30 green:0.34 blue:0.42 alpha:1.0];
    } else if ([label.textColor isEqual:GHPrimaryTextColor()]) {
        label.textColor = dark ? [UIColor colorWithWhite:0.92 alpha:1.0] : [UIColor colorWithRed:0.20 green:0.23 blue:0.29 alpha:1.0];
    }
}

@interface GHLinkActionSheetDelegate : NSObject <UIActionSheetDelegate>
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, assign) NSInteger copyIndex;
@property (nonatomic, assign) NSInteger safariIndex;
@property (nonatomic, strong) id selfRetain;
@end

@implementation GHLinkActionSheetDelegate

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == self.copyIndex && self.url.absoluteString.length > 0) {
        Class pasteboardClass = NSClassFromString(@"UIPasteboard");
        if (pasteboardClass && [pasteboardClass respondsToSelector:@selector(generalPasteboard)]) {
            id pasteboard = [pasteboardClass performSelector:@selector(generalPasteboard)];
            if ([pasteboard respondsToSelector:@selector(setString:)]) {
                [pasteboard performSelector:@selector(setString:) withObject:self.url.absoluteString];
            }
        }
    } else if (buttonIndex == self.safariIndex && self.url) {
        [[UIApplication sharedApplication] openURL:self.url];
    }
    self.selfRetain = nil;
}

- (void)actionSheetCancel:(UIActionSheet *)actionSheet {
    self.selfRetain = nil;
}

@end

void GHPresentLinkActionSheet(UIViewController *controller, NSURL *url, NSString *title) {
    if (!controller || !url) return;
    GHLinkActionSheetDelegate *delegate = [[GHLinkActionSheetDelegate alloc] init];
    delegate.url = url;
    delegate.copyIndex = -1;
    delegate.safariIndex = -1;
    delegate.selfRetain = delegate;

    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:(title.length > 0 ? title : url.absoluteString)
                                                       delegate:delegate
                                              cancelButtonTitle:nil
                                         destructiveButtonTitle:nil
                                              otherButtonTitles:nil];
    if (NSClassFromString(@"UIPasteboard")) {
        delegate.copyIndex = [sheet addButtonWithTitle:GHL(@"Скопировать ссылку")];
    }
    delegate.safariIndex = [sheet addButtonWithTitle:GHL(@"Открыть в Safari")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:GHL(@"Отмена")];
    if (controller.tabBarController.tabBar && !controller.tabBarController.tabBar.hidden) {
        [sheet showFromTabBar:controller.tabBarController.tabBar];
    } else {
        [sheet showInView:controller.view];
    }
}

@interface GHRetryAlertDelegate : NSObject <UIAlertViewDelegate>
@property (nonatomic, copy) void (^onRetry)(void);
@property (nonatomic, strong) id selfRetain;
@end

@implementation GHRetryAlertDelegate

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    void (^handler)(void) = self.onRetry;
    self.onRetry = nil;
    self.selfRetain = nil;
    if (buttonIndex != alertView.cancelButtonIndex && handler) {
        handler();
    }
}

@end

void GHPresentRetryAlert(NSString *title, NSString *message, void (^onRetry)(void)) {
    if (!onRetry) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:title
                                                        message:message
                                                       delegate:nil
                                              cancelButtonTitle:@"OK"
                                              otherButtonTitles:nil];
        [alert show];
        return;
    }
    GHRetryAlertDelegate *delegate = [[GHRetryAlertDelegate alloc] init];
    delegate.onRetry = onRetry;
    delegate.selfRetain = delegate;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:title
                                                    message:message
                                                   delegate:delegate
                                          cancelButtonTitle:GHL(@"Отмена")
                                          otherButtonTitles:GHL(@"Повторить"), nil];
    [alert show];
}

void GHEngraveTextInView(UIView *view) {
    if (view == nil || !GHUsesLegacyLook()) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *shadow = dark ? [UIColor colorWithWhite:0.0 alpha:0.8] : [UIColor colorWithWhite:1.0 alpha:0.9];
    CGSize offset = dark ? CGSizeMake(0, -1) : CGSizeMake(0, 1);
    for (UIView *subview in view.subviews) {
        if (subview.layer.borderWidth > 0) continue;
        if ([subview isKindOfClass:[UIButton class]]) {
            UIButton *button = (UIButton *)subview;
            if ([button backgroundImageForState:UIControlStateNormal] != nil) continue;
            [button setTitleShadowColor:shadow forState:UIControlStateNormal];
            button.titleLabel.shadowOffset = offset;
            UIColor *title = [button titleColorForState:UIControlStateNormal];
            if ([title isEqual:GHSecondaryTextColor()]) {
                [button setTitleColor:(dark ? [UIColor colorWithWhite:0.62 alpha:1.0] : [UIColor colorWithRed:0.30 green:0.34 blue:0.42 alpha:1.0])
                             forState:UIControlStateNormal];
            }
            continue;
        }
        if ([subview isKindOfClass:[UILabel class]]) {
            GHEngraveLabel((UILabel *)subview, dark, shadow, offset);
            continue;
        }
        GHEngraveTextInView(subview);
    }
}
