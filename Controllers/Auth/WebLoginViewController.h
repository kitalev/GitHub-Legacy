#import <UIKit/UIKit.h>

@interface WebLoginViewController : UIViewController

@property (nonatomic, strong) NSURL *startURL;
@property (nonatomic, assign) BOOL finishesOnSignIn;
@property (nonatomic, copy) NSString *deviceUserCode;
@property (nonatomic, assign) BOOL prefersGoogle;
@property (nonatomic, copy) void (^onSignedIn)(void);
@property (nonatomic, copy) void (^onDeviceApproved)(void);

@end
