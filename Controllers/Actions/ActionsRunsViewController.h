#import <UIKit/UIKit.h>

@interface ActionsRunsViewController : UITableViewController

@property (nonatomic, copy) NSString *ownerLogin;
@property (nonatomic, copy) NSString *repoName;

+ (BOOL)actionsInfoFromURL:(NSURL *)url
                ownerLogin:(NSString **)ownerLogin
                  repoName:(NSString **)repoName
                     runID:(long long *)runID;

+ (void)openActionsURL:(NSURL *)url fromViewController:(UIViewController *)viewController;

@end

NSString *GHActionsStateOfItem(NSDictionary *item);
NSString *GHActionsStateText(NSString *state);
NSString *GHActionsDurationText(NSString *startISO, NSString *endISO);
NSString *GHActionsRunDurationText(NSDictionary *run);
NSString *GHActionsRunSubtitle(NSDictionary *run);
UIColor *GHActionsChipBackgroundColor(void);

@interface GHActionsChipView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *textLabel;
- (void)setText:(NSString *)text icon:(UIImage *)icon;
- (CGFloat)preferredWidth;
@end
