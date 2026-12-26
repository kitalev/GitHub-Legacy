#import <Foundation/Foundation.h>

@interface GHAppUpdater : NSObject

+ (instancetype)sharedUpdater;
@property (nonatomic, assign) BOOL automaticChecksEnabled;

- (void)checkAutomatically;
- (void)checkManuallyWithCompletion:(void (^)(void))completion;

@end
