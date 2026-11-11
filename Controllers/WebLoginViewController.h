#import <UIKit/UIKit.h>

@interface WebLoginViewController : UIViewController

@property (nonatomic, strong) NSURL *startURL;
@property (nonatomic, assign) BOOL finishesOnSignIn;
@property (nonatomic, copy) NSString *deviceUserCode;
@property (nonatomic, assign) BOOL prefersGoogle;
@property (nonatomic, copy) void (^onSignedIn)(void);
// Device flow: github.com has shown its "device connected" page; the token can be collected now.
@property (nonatomic, copy) void (^onDeviceApproved)(void);

@end
