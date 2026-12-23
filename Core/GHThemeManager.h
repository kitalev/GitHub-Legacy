#import <UIKit/UIKit.h>

@class CAGradientLayer;
CAGradientLayer *GHCreateGradientLayer(void);
NSString *GHVerticalGradientDataURI(UIColor *top, UIColor *bottom, CGFloat height);
NSString *GHGlossyButtonDataURI(BOOL dark, CGFloat height);

extern NSString * const kGHThemeDidChangeNotification;

typedef NS_ENUM(NSInteger, GHInterfaceStyle) {
    GHInterfaceStyleAutomatic,
    GHInterfaceStyleSkeuomorphic,
    GHInterfaceStyleMinimal
};

@interface GHThemeManager : NSObject

+ (instancetype)sharedManager;

@property (nonatomic, assign) BOOL darkModeEnabled;
@property (nonatomic, assign) GHInterfaceStyle interfaceStyle;

- (void)updateStatusBarBackgroundForWindow:(UIWindow *)window;
- (void)applyToWindow:(UIWindow *)window;

@end

UIColor *GHBackgroundColor(void);
UIColor *GHCellBackgroundColor(void);

UIColor *GHWebViewBackgroundColor(void);
UIColor *GHPrimaryTextColor(void);
UIColor *GHSecondaryTextColor(void);
UIColor *GHProfileHeaderSecondaryTextColor(void);
UIColor *GHSeparatorColor(void);
UIColor *GHTintColor(void);
UIColor *GHFlatAccentColor(void);
UIColor *GHAccentColor(void);
UIColor *GHReactionAccentColor(void);
UIColor *GHReactionPillBackgroundColor(void);
UIColor *GHReactionPillBorderColor(void);
UIColor *GHReactionSelectedBackgroundColor(void);
UIActivityIndicatorViewStyle GHSpinnerStyle(void);
UIColor *GHSettingsIconColor(void);

typedef NS_ENUM(NSInteger, GHButtonStyle) {
    GHButtonStylePrimary,
    GHButtonStyleSecondary
};

UIButton *GHMakeButton(GHButtonStyle style);
void GHStyleButton(UIButton *button, GHButtonStyle style);
void GHPresentLinkActionSheet(UIViewController *controller, NSURL *url, NSString *title);
void GHPresentRetryAlert(NSString *title, NSString *message, void (^onRetry)(void));

// Automatic follows the OS. An explicit style overrides the app's appearance.
BOOL GHUsesLegacyLook(void);
NSString *GHInterfaceStyleTitle(GHInterfaceStyle style);
void GHRefreshFlatTabBar(UITabBar *tabBar);
// Link and accent colour for iOS 3-6, the slate blue of grouped table values.
UIColor *GHLegacyAccentColor(void);
// A navigation bar icon button: on iOS 3-6 drawn like a bordered bar button of the current bar.
void GHStyleBarIconButton(UIButton *button, UIImage *icon);
void GHStyleSettingsButton(UIButton *button);
void GHStyleShareButton(UIButton *button);
UIBarButtonItem *GHMakeShareBarButtonItem(id target, SEL action);
UIBarButtonItem *GHMakeSearchBarButtonItem(id target, SEL action);
// A round glossy badge with the icon on it, for screen headers on iOS 3-6.
UIImage *GHGlossyDiscImage(UIImage *icon, CGFloat diameter);
// iOS 3-6 grouped-screen pieces: background, text engraved into it, and a bordered card.
UIColor *GHLegacyGroupBackgroundColor(void);
void GHApplyEngravedText(UILabel *label, BOOL heading);
void GHStyleLegacyCard(UIView *card);
void GHStyleLegacyRoundedView(UIView *view, CGFloat cornerRadius, UIColor *fillColor, UIColor *borderColor);
void GHStyleLegacyListRow(UITableViewCell *cell);
void GHStyleLegacyRepositoryRow(UITableViewCell *cell);
void GHStyleLegacyIdentityCard(UIView *card, CAGradientLayer *plate);
void GHUpdateLegacyIdentityCardLayout(UIView *card, CAGradientLayer *plate, CGFloat plateHeight);
CGFloat GHLegacyGroupedInset(CGFloat width);
// Engraves every label and button title inside `view` (skipping bordered cards), darkening
// the pale secondary grey so it stays readable on the pinstripe background.
void GHEngraveTextInView(UIView *view);
// Grouped tables: pinstripes and engraved section titles on iOS 3-6, the usual look elsewhere.
void GHApplyGroupedTableBackground(UITableView *tableView);
// An empty list: one tall row with a large pale icon and a caption, centred in the table.
// Pass a nil icon for transient states such as "Loading…".
void GHConfigureEmptyStateCell(UITableViewCell *cell, UIImage *icon, NSString *text);
CGFloat GHEmptyStateRowHeight(UITableView *tableView);
UIColor *GHEmptyStateIconColor(void);
UIView *GHGroupedSectionHeaderView(NSString *title);
CGFloat GHGroupedSectionHeaderHeight(NSString *title);
UIImage *GHGlossyDiscImageWithColors(UIImage *icon, CGFloat diameter, UIColor *top, UIColor *bottom, UIColor *border);
void GHStyleSegmentedControl(UISegmentedControl *control);
void GHStyleSearchBar(UISearchBar *searchBar, UIColor *backgroundColor);
UIFont *GHFlatSegmentFont(void);
UIColor *GHFlatSegmentTintColor(void);
UIColor *GHFlatSegmentSelectionColor(void);
UINavigationController *GHMakeNavigationController(UIViewController *root);
UISwitch *GHMakeSwitch(void);
void GHStyleNavigationTextBarButton(UIBarButtonItem *item);
UIBarButtonItem *GHMakeThemedTextBarButton(NSString *title, id target, SEL action);

void GHApplyDisclosureIndicator(UITableViewCell *cell);

UIView *GHThemedSectionHeaderView(NSString *title);

CGFloat GHThemedSectionHeaderHeight(NSString *title);

UIView *GHSignInPlaceholderView(NSString *message, CGFloat width, id target, SEL action);
