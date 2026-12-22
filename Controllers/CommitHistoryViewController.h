#import <UIKit/UIKit.h>

@interface CommitHistoryViewController : UITableViewController

@property (nonatomic, copy) NSString *ownerLogin;
@property (nonatomic, copy) NSString *repoName;
@property (nonatomic, copy) NSString *branch;
- (instancetype)initWithBaseReleaseTag:(NSString *)baseTag headReleaseTag:(NSString *)headTag;

+ (BOOL)commitHistoryInfoFromURL:(NSURL *)url
                       ownerLogin:(NSString **)ownerLogin
                         repoName:(NSString **)repoName;

@end
