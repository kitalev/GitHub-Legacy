#import <UIKit/UIKit.h>

@interface ActionsRunDetailViewController : UITableViewController

@property (nonatomic, copy) NSString *ownerLogin;
@property (nonatomic, copy) NSString *repoName;
@property (nonatomic, strong) NSDictionary *run;

@end
