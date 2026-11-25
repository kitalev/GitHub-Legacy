#import <UIKit/UIKit.h>

@interface NotificationsViewController : UITableViewController

@property (nonatomic, assign) BOOL pushedOntoStack;

- (void)refreshUnreadBadge;

@end
