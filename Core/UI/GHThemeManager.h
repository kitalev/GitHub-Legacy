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

BOOL GHUsesLegacyLook(void);
NSString *GHInterfaceStyleTitle(GHInterfaceStyle style);
void GHRefreshFlatTabBar(UITabBar *tabBar);
UIColor *GHLegacyAccentColor(void);
void GHStyleBarIconButton(UIButton *button, UIImage *icon);
void GHStyleSettingsButton(UIButton *button);
void GHStyleShareButton(UIButton *button);
UIBarButtonItem *GHMakeShareBarButtonItem(id target, SEL action);
UIBarButtonItem *GHMakeSearchBarButtonItem(id target, SEL action);
UIImage *GHGlossyDiscImage(UIImage *icon, CGFloat diameter);
UIColor *GHLegacyGroupBackgroundColor(void);
void GHApplyEngravedText(UILabel *label, BOOL heading);
void GHStyleLegacyCard(UIView *card);
void GHStyleLegacyRoundedView(UIView *view, CGFloat cornerRadius, UIColor *fillColor, UIColor *borderColor);
void GHStyleLegacyListRow(UITableViewCell *cell);
void GHStyleLegacyRepositoryRow(UITableViewCell *cell);
void GHStyleLegacyIdentityCard(UIView *card, CAGradientLayer *plate);
void GHUpdateLegacyIdentityCardLayout(UIView *card, CAGradientLayer *plate, CGFloat plateHeight);
CGFloat GHLegacyGroupedInset(CGFloat width);
void GHEngraveTextInView(UIView *view);
void GHApplyGroupedTableBackground(UITableView *tableView);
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
