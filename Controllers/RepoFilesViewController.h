#import <UIKit/UIKit.h>

@class ReadmeViewController;

@interface RepoFilesViewController : UITableViewController

@property (nonatomic, copy) NSString *ownerLogin;
@property (nonatomic, copy) NSString *repoName;

@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *branch;

// For subclasses that list files from another source (gists).
@property (nonatomic, strong, readonly) UIActivityIndicatorView *spinner;
- (void)loadContents;
- (void)showEntries:(NSArray *)entries;
- (void)endRefreshing;
- (void)openFileEntry:(NSDictionary *)entry;
- (void)openCodeViewerForText:(NSString *)text baseURL:(NSURL *)baseURL title:(NSString *)title;
- (void)openCodeViewerForText:(NSString *)text baseURL:(NSURL *)baseURL title:(NSString *)title shareURL:(NSURL *)shareURL;
- (ReadmeViewController *)pushViewerWithHTML:(NSString *)html baseURL:(NSURL *)baseURL title:(NSString *)title rawText:(NSString *)rawText;

@end
