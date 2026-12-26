#import <UIKit/UIKit.h>

@interface GHSplitViewController : UISplitViewController
- (NSArray *)gh_themedNavigationControllers;
@end

@interface GHSidebarViewController : UITableViewController <UISplitViewControllerDelegate>

@property (nonatomic, copy) NSArray *sectionControllers;
@property (nonatomic, assign, readonly) NSUInteger selectedIndex;
@property (nonatomic, strong, readonly) UIViewController *splitController;
@property (nonatomic, strong, readonly) UINavigationController *sidebarNavigationController;

- (id)initWithSectionControllers:(NSArray *)sectionControllers;
- (void)selectIndex:(NSUInteger)index;
- (UINavigationController *)selectedNavigationController;
- (void)reloadTitles;
- (void)detachFromSplitController;

@end
