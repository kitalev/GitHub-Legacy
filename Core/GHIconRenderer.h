#import <UIKit/UIKit.h>

@interface GHIconRenderer : NSObject

+ (UIImage *)gearIconWithColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)disclosureChevronWithColor:(UIColor *)color size:(CGSize)size;

+ (UIImage *)personIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)busyStatusIconWithSize:(CGFloat)size;
+ (UIImage *)filterIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)messageStatusIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)starIconWithColor:(UIColor *)color size:(CGFloat)size filled:(BOOL)filled;
+ (UIImage *)compassIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)searchIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)chevronUpIconWithColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)filledCircleWithColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)dotIconWithColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)smileyIconWithColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)successBadgeWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)failureBadgeWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)pendingBadgeWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)skippedBadgeWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)checkStatusIconForState:(NSString *)state size:(CGFloat)size;
+ (UIImage *)bellIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)actionsIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)sidebarIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)stopwatchIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)clockIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)calendarIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)devicesIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)keyIconWithColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)linkIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)externalLinkIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)shareIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)skeuomorphicShareIconWithSize:(CGFloat)size;
+ (UIImage *)locationIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)organizationIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)repoIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)pinIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)mailIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)personOutlineIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)issueOpenIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)issueClosedIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)issueNotPlannedIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)commentIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)pullRequestIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)pullRequestMergedIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)pullRequestClosedIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)pullRequestDraftIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)tagIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)moreIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)codeIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)commitIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)forkIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)branchIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)lawIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)infoIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)fileZipIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)folderIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)checkmarkIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)fileIconWithColor:(UIColor *)color size:(CGFloat)size;
+ (UIImage *)tileWithIcon:(UIImage *)icon backgroundColor:(UIColor *)color size:(CGFloat)size;

+ (UIImage *)issueLabelBadgeWithText:(NSString *)text
                       backgroundColor:(UIColor *)backgroundColor
                             textColor:(UIColor *)textColor
                             pointSize:(CGFloat)pointSize;

+ (UIColor *)colorFromHexString:(NSString *)hex;

+ (UIColor *)readableTextColorOverColor:(UIColor *)backgroundColor;

// Label colours as github.com draws them: a solid pill with black or white text in the light
// theme; in the dark theme a dim tint of the label colour, the colour itself lightened for the
// text, and a rim. `base` is what the pill sits on (only used in the dark theme).
+ (void)labelColorsForColor:(UIColor *)color dark:(BOOL)dark base:(UIColor *)base
                 background:(UIColor **)background text:(UIColor **)text rim:(UIColor **)rim;

+ (NSString *)cacheKeyForColor:(UIColor *)color;
+ (UIImage *)cachedImageForKey:(NSString *)key drawing:(UIImage *(^)(void))drawing;
+ (void)clearCache;

@end
