#import <UIKit/UIKit.h>
#import "RepoFilesViewController.h"

@interface GistListViewController : UITableViewController
@property (nonatomic, copy) NSString *login;
@end

@interface GistFilesViewController : RepoFilesViewController
@property (nonatomic, copy) NSString *gistID;
@property (nonatomic, copy) NSString *gistHTMLURL;
@end
