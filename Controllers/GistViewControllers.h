#import <UIKit/UIKit.h>
#import "RepoFilesViewController.h"

// A user's gists. With `login` equal to the signed-in user, secret gists are listed too.
@interface GistListViewController : UITableViewController
@property (nonatomic, copy) NSString *login;
@end

// The files of one gist, opened in the same viewer as repository files.
@interface GistFilesViewController : RepoFilesViewController
@property (nonatomic, copy) NSString *gistID;
@property (nonatomic, copy) NSString *gistHTMLURL;
@end
