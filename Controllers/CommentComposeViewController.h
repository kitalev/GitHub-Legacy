#import <UIKit/UIKit.h>

@interface CommentComposeViewController : UIViewController <UITextViewDelegate>

@property (nonatomic, copy) NSString *ownerLogin;
@property (nonatomic, copy) NSString *repoName;
@property (nonatomic, assign) NSInteger number;
@property (nonatomic, copy) void (^postedHandler)(NSDictionary *comment);

@end
