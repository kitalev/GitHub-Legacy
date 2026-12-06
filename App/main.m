#import <UIKit/UIKit.h>
#import "AppDelegate.h"

extern void GHInstallFoundationSubscripting(void);

int main(int argc, char *argv[]) {
    @autoreleasepool {
        GHInstallFoundationSubscripting();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
