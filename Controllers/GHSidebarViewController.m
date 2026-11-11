#import "GHSidebarViewController.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHIconRenderer.h"
#import "GHCompat.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const kSidebarCellID = @"SidebarCell";
static void *kSidebarBadgeContext = &kSidebarBadgeContext;
static void *kSidebarLeftItemContext = &kSidebarLeftItemContext;

static UIImage *GHSidebarTintedImage(UIImage *image, UIColor *color, CGFloat side) {
    if (image == nil) return nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    CGRect rect = CGRectMake(0, 0, side, side);
    [image drawInRect:rect];
    [color setFill];
    UIRectFillUsingBlendMode(rect, kCGBlendModeSourceIn);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

static BOOL GHSidebarModernSplit(void) {
    return [UISplitViewController instancesRespondToSelector:@selector(displayModeButtonItem)];
}

static BOOL GHSidebarFlatBars(void) {
    return [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
}

@interface GHSidebarViewController () <UINavigationControllerDelegate>
@property (nonatomic, assign, readwrite) NSUInteger selectedIndex;
@property (nonatomic, strong, readwrite) GHSplitViewController *splitController;
@property (nonatomic, strong, readwrite) UINavigationController *sidebarNavigationController;
@property (nonatomic, strong) NSMutableDictionary *segmentControls;
@property (nonatomic, strong) NSMutableArray *toggleItems;
@property (nonatomic, assign) BOOL portrait;
@property (nonatomic, assign) BOOL hiddenInLandscape;
@property (nonatomic, assign) BOOL installingToggle;
@property (nonatomic, strong) UIBarButtonItem *systemMenuItem;
@property (nonatomic, strong) id masterPopover;
- (void)updateForSize:(CGSize)size;
@end

@interface GHSplitViewController ()
@property (nonatomic, weak) GHSidebarViewController *sidebar;
@end

@implementation GHSplitViewController

- (NSArray *)gh_themedNavigationControllers {
    NSMutableArray *controllers = [NSMutableArray array];
    GHSidebarViewController *sidebar = self.sidebar;
    if (sidebar.sidebarNavigationController) [controllers addObject:sidebar.sidebarNavigationController];
    if (sidebar.sectionControllers) [controllers addObjectsFromArray:sidebar.sectionControllers];
    return controllers;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)interfaceOrientation {
    return YES;
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [self.sidebar updateForSize:size];
}

@end

@implementation GHSidebarViewController

- (id)initWithSectionControllers:(NSArray *)sectionControllers {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _sectionControllers = [sectionControllers copy];
        _segmentControls = [NSMutableDictionary dictionary];
        _toggleItems = [NSMutableArray array];
        self.title = @"GitHub";

        _sidebarNavigationController = [[UINavigationController alloc] initWithRootViewController:self];
        _splitController = [[GHSplitViewController alloc] init];
        _splitController.sidebar = self;
        _splitController.delegate = self;
        UIViewController *initial = _sectionControllers.count > 0 ? _sectionControllers[0] : [[UIViewController alloc] init];
        _splitController.viewControllers = @[_sidebarNavigationController, initial];
        if ([_splitController respondsToSelector:@selector(setPresentsWithGesture:)]) {
            _splitController.presentsWithGesture = NO;
        }

        for (NSUInteger i = 0; i < _sectionControllers.count; i++) {
            UINavigationController *nav = _sectionControllers[i];
            nav.delegate = self;
            UIViewController *root = [self rootOfSection:nav];
            [root.tabBarItem addObserver:self forKeyPath:@"badgeValue" options:0 context:kSidebarBadgeContext];
            UIBarButtonItem *toggle = [[UIBarButtonItem alloc] initWithImage:[self toggleIcon]
                                                                       style:UIBarButtonItemStylePlain
                                                                      target:self
                                                                      action:@selector(toggleSidebar)];
            [_toggleItems addObject:toggle];
            [root.navigationItem addObserver:self forKeyPath:@"leftBarButtonItem" options:0 context:kSidebarLeftItemContext];
            [self installToggleForSectionAtIndex:i];
        }

        _portrait = UIInterfaceOrientationIsPortrait([UIApplication sharedApplication].statusBarOrientation);
        [self applyState];
    }
    return self;
}

- (void)dealloc {
    for (UINavigationController *nav in _sectionControllers) {
        UIViewController *root = [self rootOfSection:nav];
        [root.tabBarItem removeObserver:self forKeyPath:@"badgeValue" context:kSidebarBadgeContext];
        [root.navigationItem removeObserver:self forKeyPath:@"leftBarButtonItem" context:kSidebarLeftItemContext];
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIImage *)toggleIcon {
    UIColor *color = GHSidebarFlatBars() ? GHTintColor() : [UIColor whiteColor];
    return [GHIconRenderer sidebarIconWithColor:color size:24];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context == kSidebarBadgeContext) {
        if (![NSThread isMainThread]) {
            [self performSelectorOnMainThread:@selector(reloadTitles) withObject:nil waitUntilDone:NO];
            return;
        }
        [self reloadTitles];
        return;
    }
    if (context == kSidebarLeftItemContext) {
        if (self.installingToggle) return;
        for (NSUInteger i = 0; i < self.sectionControllers.count; i++) {
            if ([self rootOfSection:self.sectionControllers[i]].navigationItem == object) {
                [self installToggleForSectionAtIndex:i];
                break;
            }
        }
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (UIViewController *)rootOfSection:(UINavigationController *)nav {
    UIViewController *root = nav.viewControllers.count > 0 ? nav.viewControllers[0] : nil;
    return root ?: nav;
}

- (void)installToggleForSectionAtIndex:(NSUInteger)index {
    if (index >= self.toggleItems.count) return;
    UIBarButtonItem *toggle = self.toggleItems[index];
    UINavigationItem *item = [self rootOfSection:self.sectionControllers[index]].navigationItem;

    NSArray *current = nil;
    if ([UINavigationItem instancesRespondToSelector:@selector(leftItemsSupplementBackButton)]) {
        current = item.leftBarButtonItems;
    } else {
        current = item.leftBarButtonItem ? @[item.leftBarButtonItem] : nil;
    }
    if (current.count > 0 && current[0] == toggle) return;

    NSMutableArray *items = [NSMutableArray arrayWithObject:toggle];
    for (UIBarButtonItem *existing in current) {
        if (existing != toggle) [items addObject:existing];
    }
    self.installingToggle = YES;
    item.leftBarButtonItems = items;
    self.installingToggle = NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 50;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [self applyTheme];
}

- (void)applyTheme {
    self.tableView.backgroundColor = GHCellBackgroundColor();
    self.tableView.backgroundView = nil;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    UIImage *icon = [self toggleIcon];
    for (UIBarButtonItem *toggle in self.toggleItems) toggle.image = icon;
    [self.tableView reloadData];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)interfaceOrientation {
    return YES;
}

- (UINavigationController *)selectedNavigationController {
    if (self.selectedIndex >= self.sectionControllers.count) return nil;
    return self.sectionControllers[self.selectedIndex];
}

#pragma mark - Sidebar visibility

- (BOOL)sidebarCollapsed {
    if (GHSidebarModernSplit()) return self.portrait || self.hiddenInLandscape;
    return self.systemMenuItem != nil;
}

- (void)applyState {
    if (GHSidebarModernSplit()) {
        self.splitController.preferredDisplayMode = [self sidebarCollapsed]
            ? UISplitViewControllerDisplayModePrimaryHidden
            : UISplitViewControllerDisplayModeAllVisible;
    }
    for (NSUInteger i = 0; i < self.sectionControllers.count; i++) {
        [self updateTitleViewForSectionAtIndex:i];
    }
}

- (void)updateForSize:(CGSize)size {
    self.portrait = size.width < size.height;
    [self applyState];
}

- (BOOL)legacySplitCanHideInLandscape {
    return [[[UIDevice currentDevice] systemVersion] floatValue] >= 5.0f;
}

- (void)reevaluateLegacySplit {
    GHSplitViewController *split = self.splitController;
    if ([self.masterPopover respondsToSelector:@selector(isPopoverVisible)] && [self.masterPopover isPopoverVisible]) {
        [self.masterPopover dismissPopoverAnimated:NO];
    }
    // Pre-iOS 8 split views only re-ask the delegate whether to hide the master when a
    // rotation starts, so a rotation to the current orientation is announced. It is not
    // closed with didRotate: with that call the sidebar could be hidden but not shown again.
    split.delegate = nil;
    split.delegate = self;
    [split.view setNeedsLayout];
    [split willRotateToInterfaceOrientation:[UIApplication sharedApplication].statusBarOrientation duration:0];
    [split.view layoutIfNeeded];
}

- (void)toggleSidebar {
    if (GHSidebarModernSplit()) {
        GHSplitViewController *split = self.splitController;
        UISplitViewControllerDisplayMode mode;
        if (self.portrait) {
            mode = split.displayMode == UISplitViewControllerDisplayModePrimaryOverlay
                ? UISplitViewControllerDisplayModePrimaryHidden
                : UISplitViewControllerDisplayModePrimaryOverlay;
        } else {
            self.hiddenInLandscape = !self.hiddenInLandscape;
            mode = self.hiddenInLandscape ? UISplitViewControllerDisplayModePrimaryHidden : UISplitViewControllerDisplayModeAllVisible;
            for (NSUInteger i = 0; i < self.sectionControllers.count; i++) {
                [self updateTitleViewForSectionAtIndex:i];
            }
        }
        [UIView animateWithDuration:0.25 animations:^{
            split.preferredDisplayMode = mode;
        }];
        return;
    }

    BOOL landscape = UIInterfaceOrientationIsLandscape([UIApplication sharedApplication].statusBarOrientation);
    if (self.systemMenuItem == nil) {
        if (!landscape || ![self legacySplitCanHideInLandscape]) return;
        self.hiddenInLandscape = YES;
        [self reevaluateLegacySplit];
        return;
    }
    if (landscape && self.hiddenInLandscape) {
        self.hiddenInLandscape = NO;
        [self reevaluateLegacySplit];
        return;
    }
    if ([self.masterPopover respondsToSelector:@selector(isPopoverVisible)] && [self.masterPopover isPopoverVisible]) {
        [self.masterPopover dismissPopoverAnimated:YES];
        return;
    }
    UIBarButtonItem *item = self.systemMenuItem;
    if (item.target && item.action) {
        [[UIApplication sharedApplication] sendAction:item.action to:item.target from:item forEvent:nil];
    }
}

- (void)hideOverlaySidebar {
    if (GHSidebarModernSplit()) {
        if (self.splitController.displayMode == UISplitViewControllerDisplayModePrimaryOverlay) {
            GHSplitViewController *split = self.splitController;
            [UIView animateWithDuration:0.25 animations:^{
                split.preferredDisplayMode = UISplitViewControllerDisplayModePrimaryHidden;
            }];
        }
        return;
    }
    if ([self.masterPopover respondsToSelector:@selector(isPopoverVisible)] && [self.masterPopover isPopoverVisible]) {
        [self.masterPopover dismissPopoverAnimated:YES];
    }
}

#pragma mark - Section switcher

- (NSString *)segmentTitleForIndex:(NSUInteger)index {
    UIViewController *root = [self rootOfSection:self.sectionControllers[index]];
    NSString *title = root.tabBarItem.title ?: root.title ?: @"";
    NSString *badge = root.tabBarItem.badgeValue;
    return badge.length > 0 ? [NSString stringWithFormat:@"%@ (%@)", title, badge] : title;
}

- (void)sizeSegmentControl:(UISegmentedControl *)control {
    [control sizeToFit];
    CGRect frame = control.frame;
    frame.size.width = MAX(frame.size.width, 90.0 * self.sectionControllers.count);
    control.frame = frame;
}

- (UISegmentedControl *)segmentControlForIndex:(NSUInteger)index {
    NSNumber *key = @(index);
    UISegmentedControl *control = self.segmentControls[key];
    if (control == nil) {
        NSMutableArray *titles = [NSMutableArray array];
        for (NSUInteger i = 0; i < self.sectionControllers.count; i++) {
            [titles addObject:[self segmentTitleForIndex:i]];
        }
        control = [[UISegmentedControl alloc] initWithItems:titles];
        if (!GHSidebarFlatBars()) control.segmentedControlStyle = UISegmentedControlStyleBar;
        control.tag = (NSInteger)index;
        [control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
        self.segmentControls[key] = control;
    }
    control.selectedSegmentIndex = (NSInteger)index;
    [self sizeSegmentControl:control];
    return control;
}

- (void)segmentChanged:(UISegmentedControl *)control {
    NSInteger target = control.selectedSegmentIndex;
    control.selectedSegmentIndex = control.tag;
    if (target < 0) return;
    [self selectIndex:(NSUInteger)target];
}

- (void)updateTitleViewForSectionAtIndex:(NSUInteger)index {
    if (index >= self.sectionControllers.count) return;
    UIViewController *root = [self rootOfSection:self.sectionControllers[index]];
    root.navigationItem.titleView = [self sidebarCollapsed] ? [self segmentControlForIndex:index] : nil;
}

- (void)reloadTitles {
    if ([self isViewLoaded]) [self.tableView reloadData];
    for (NSNumber *key in self.segmentControls) {
        UISegmentedControl *control = self.segmentControls[key];
        for (NSUInteger i = 0; i < self.sectionControllers.count && i < control.numberOfSegments; i++) {
            [control setTitle:[self segmentTitleForIndex:i] forSegmentAtIndex:i];
        }
        [self sizeSegmentControl:control];
    }
}

- (void)selectIndex:(NSUInteger)index {
    if (index >= self.sectionControllers.count) return;
    UINavigationController *previous = [self selectedNavigationController];
    UINavigationController *next = self.sectionControllers[index];
    self.selectedIndex = index;
    if ([self isViewLoaded]) [self.tableView reloadData];
    [self hideOverlaySidebar];
    if (previous == next) {
        [next popToRootViewControllerAnimated:YES];
        return;
    }
    [self updateTitleViewForSectionAtIndex:index];
    self.splitController.viewControllers = @[self.sidebarNavigationController, next];
}

#pragma mark - UINavigationControllerDelegate

- (void)navigationController:(UINavigationController *)navigationController
      willShowViewController:(UIViewController *)viewController
                    animated:(BOOL)animated {
    NSUInteger index = [self.sectionControllers indexOfObject:navigationController];
    if (index == NSNotFound || viewController != [self rootOfSection:navigationController]) return;
    [self installToggleForSectionAtIndex:index];
    [self updateTitleViewForSectionAtIndex:index];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.sectionControllers.count;
}

- (UILabel *)badgeLabelWithText:(NSString *)text {
    UILabel *badge = [[UILabel alloc] init];
    badge.text = text;
    badge.font = [UIFont boldSystemFontOfSize:13];
    badge.textColor = [UIColor whiteColor];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.backgroundColor = [UIColor colorWithRed:0.86 green:0.22 blue:0.20 alpha:1.0];
    badge.layer.cornerRadius = 11;
    badge.clipsToBounds = YES;
    CGSize size = GHCachedTextSize(text, badge.font, CGSizeMake(CGFLOAT_MAX, 22), NSLineBreakByClipping);
    badge.frame = CGRectMake(0, 0, MAX(22, ceil(size.width) + 14), 22);
    return badge;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kSidebarCellID];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kSidebarCellID];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    UIViewController *root = [self rootOfSection:self.sectionControllers[indexPath.row]];
    BOOL selected = (NSUInteger)indexPath.row == self.selectedIndex;
    UIColor *color = selected ? GHAccentColor() : GHPrimaryTextColor();

    cell.backgroundColor = selected
        ? ([GHThemeManager sharedManager].darkModeEnabled ? [UIColor colorWithWhite:1.0 alpha:0.08] : [UIColor colorWithWhite:0.0 alpha:0.05])
        : GHCellBackgroundColor();
    cell.textLabel.text = root.tabBarItem.title ?: root.title;
    cell.textLabel.font = selected ? [UIFont boldSystemFontOfSize:18] : [UIFont systemFontOfSize:18];
    cell.textLabel.textColor = color;
    cell.imageView.image = GHSidebarTintedImage(root.tabBarItem.image, color, 26);

    NSString *badge = root.tabBarItem.badgeValue;
    cell.accessoryView = badge.length > 0 ? [self badgeLabelWithText:badge] : nil;
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [self selectIndex:indexPath.row];
}

#pragma mark - UISplitViewControllerDelegate

- (BOOL)splitViewController:(UISplitViewController *)svc
   shouldHideViewController:(UIViewController *)vc
              inOrientation:(UIInterfaceOrientation)orientation {
    return UIInterfaceOrientationIsPortrait(orientation) || self.hiddenInLandscape;
}

- (void)splitViewController:(UISplitViewController *)svc
     willHideViewController:(UIViewController *)aViewController
          withBarButtonItem:(UIBarButtonItem *)barButtonItem
       forPopoverController:(id)pc {
    self.systemMenuItem = barButtonItem;
    self.masterPopover = pc;
    [self applyState];
}

- (void)splitViewController:(UISplitViewController *)svc
     willShowViewController:(UIViewController *)aViewController
  invalidatingBarButtonItem:(UIBarButtonItem *)barButtonItem {
    self.systemMenuItem = nil;
    self.masterPopover = nil;
    [self applyState];
}

- (UIViewController *)primaryViewControllerForCollapsingSplitViewController:(UISplitViewController *)splitViewController {
    return [self selectedNavigationController];
}

- (BOOL)splitViewController:(UISplitViewController *)splitViewController
collapseSecondaryViewController:(UIViewController *)secondaryViewController
  ontoPrimaryViewController:(UIViewController *)primaryViewController {
    return YES;
}

- (UIViewController *)primaryViewControllerForExpandingSplitViewController:(UISplitViewController *)splitViewController {
    return self.sidebarNavigationController;
}

- (UIViewController *)splitViewController:(UISplitViewController *)splitViewController
separateSecondaryViewControllerFromPrimaryViewController:(UIViewController *)primaryViewController {
    return [self selectedNavigationController];
}

@end
