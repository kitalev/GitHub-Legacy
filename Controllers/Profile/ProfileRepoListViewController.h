#import <UIKit/UIKit.h>
#import "GHListPager.h"

@interface ProfileRepoListViewController : UITableViewController

@property (nonatomic, strong) NSArray *repos;

@property (nonatomic, copy) GHListPageLoader pageLoader;

@end
