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

// iOS 5-7: UISplitViewController there cannot reliably hide and re-show its master in
// landscape, so those systems get a plain container that lays the two panes out itself.
static BOOL GHSidebarUsesContainer(void) {
    return !GHSidebarModernSplit() && [UIViewController instancesRespondToSelector:@selector(addChildViewController:)];
}

static BOOL GHSidebarFlatBars(void) {
    return [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)];
}

static void GHSidebarStyleSegmentControl(UISegmentedControl *control) {
    if (GHSidebarFlatBars()) {
        if (!GHUsesLegacyLook()) control.tintColor = GHSettingsIconColor();
        return;
    }
    if (!GHUsesLegacyLook()) {
        control.segmentedControlStyle = UISegmentedControlStylePlain;
        GHStyleSegmentedControl(control);
        return;
    }
    control.segmentedControlStyle = UISegmentedControlStyleBar;
    control.tintColor = [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.21 alpha:1]
        : nil;
}

@interface GHSidebarContainerController : UIViewController
@property (nonatomic, weak) GHSidebarViewController *sidebar;
@property (nonatomic, strong) UIViewController *masterController;
@property (nonatomic, strong) UIViewController *detailController;
@property (nonatomic, strong) UIControl *dimView;
@property (nonatomic, strong) UIView *dividerView;
@property (nonatomic, assign) BOOL overlayVisible;
@property (nonatomic, assign) BOOL knowsOrientation;
- (id)initWithMaster:(UIViewController *)master detail:(UIViewController *)detail;
- (void)setDetailController:(UIViewController *)detail;
- (void)layoutPanesAnimated:(BOOL)animated;
- (void)setOverlayVisible:(BOOL)visible animated:(BOOL)animated;
@end

@interface GHSidebarViewController () <UINavigationControllerDelegate>
@property (nonatomic, assign, readwrite) NSUInteger selectedIndex;
@property (nonatomic, strong) GHSplitViewController *systemSplit;
@property (nonatomic, strong) GHSidebarContainerController *container;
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

static const CGFloat kGHSidebarWidth = 320;

@implementation GHSidebarContainerController

- (id)initWithMaster:(UIViewController *)master detail:(UIViewController *)detail {
    self = [super init];
    if (self) {
        _masterController = master;
        _detailController = detail;
    }
    return self;
}

- (NSArray *)gh_themedNavigationControllers {
    NSMutableArray *controllers = [NSMutableArray array];
    if (self.masterController) [controllers addObject:self.masterController];
    if (self.sidebar.sectionControllers) [controllers addObjectsFromArray:self.sidebar.sectionControllers];
    return controllers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    [self addChildViewController:self.detailController];
    self.detailController.view.autoresizingMask = UIViewAutoresizingNone;
    [self.view addSubview:self.detailController.view];
    [self.detailController didMoveToParentViewController:self];

    self.dimView = [[UIControl alloc] initWithFrame:self.view.bounds];
    self.dimView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35];
    self.dimView.alpha = 0;
    [self.dimView addTarget:self action:@selector(dimTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.dimView];

    [self addChildViewController:self.masterController];
    self.masterController.view.autoresizingMask = UIViewAutoresizingNone;
    [self.view addSubview:self.masterController.view];
    [self.masterController didMoveToParentViewController:self];

    self.dividerView = [[UIView alloc] initWithFrame:CGRectZero];
    self.dividerView.backgroundColor = [UIColor blackColor];
    [self.view addSubview:self.dividerView];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)interfaceOrientation {
    return YES;
}

- (void)dimTapped {
    [self setOverlayVisible:NO animated:YES];
}

- (void)setDetailController:(UIViewController *)detail {
    if (detail == nil || detail == _detailController) return;
    UIViewController *previous = _detailController;
    _detailController = detail;
    if (![self isViewLoaded]) return;

    [previous willMoveToParentViewController:nil];
    [previous.view removeFromSuperview];
    [previous removeFromParentViewController];

    [self addChildViewController:detail];
    detail.view.autoresizingMask = UIViewAutoresizingNone;
    [self.view insertSubview:detail.view belowSubview:self.dimView];
    [detail didMoveToParentViewController:self];
    [self layoutPanes];
}

- (void)layoutPanes {
    CGRect bounds = self.view.bounds;
    BOOL portrait = bounds.size.width < bounds.size.height;
    BOOL docked = !portrait && !self.sidebar.hiddenInLandscape;
    BOOL overlay = portrait && self.overlayVisible;

    CGFloat masterX = (docked || overlay) ? 0 : -(kGHSidebarWidth + 1);
    self.masterController.view.frame = CGRectMake(masterX, 0, kGHSidebarWidth, bounds.size.height);
    self.dividerView.frame = CGRectMake(masterX + kGHSidebarWidth, 0, 1, bounds.size.height);
    self.detailController.view.frame = docked
        ? CGRectMake(kGHSidebarWidth + 1, 0, bounds.size.width - kGHSidebarWidth - 1, bounds.size.height)
        : bounds;
    self.dimView.frame = bounds;
    self.dimView.alpha = overlay ? 1 : 0;
}

- (void)layoutPanesAnimated:(BOOL)animated {
    if (![self isViewLoaded]) return;
    if (!animated) {
        [self layoutPanes];
        return;
    }
    [UIView animateWithDuration:0.25 animations:^{
        [self layoutPanes];
    }];
}

- (void)setOverlayVisible:(BOOL)visible animated:(BOOL)animated {
    if (_overlayVisible == visible) return;
    _overlayVisible = visible;
    [self layoutPanesAnimated:animated];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGRect bounds = self.view.bounds;
    BOOL portrait = bounds.size.width < bounds.size.height;
    if (!self.knowsOrientation || portrait != self.sidebar.portrait) {
        self.knowsOrientation = YES;
        _overlayVisible = NO;
        [self.sidebar updateForSize:bounds.size];
    }
    [self layoutPanes];
}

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
    self = [super initWithStyle:!GHSidebarFlatBars() && GHUsesLegacyLook() ? UITableViewStyleGrouped : UITableViewStylePlain];
    if (self) {
        _sectionControllers = [sectionControllers copy];
        _segmentControls = [NSMutableDictionary dictionary];
        _toggleItems = [NSMutableArray array];
        self.title = @"GitHub";

        _sidebarNavigationController = GHMakeNavigationController(self);
        UIViewController *initial = _sectionControllers.count > 0 ? _sectionControllers[0] : [[UIViewController alloc] init];
        if (GHSidebarUsesContainer()) {
            _container = [[GHSidebarContainerController alloc] initWithMaster:_sidebarNavigationController detail:initial];
            _container.sidebar = self;
        } else {
            _systemSplit = [[GHSplitViewController alloc] init];
            _systemSplit.sidebar = self;
            _systemSplit.delegate = self;
            _systemSplit.viewControllers = @[_sidebarNavigationController, initial];
            if ([_systemSplit respondsToSelector:@selector(setPresentsWithGesture:)]) {
                _systemSplit.presentsWithGesture = NO;
            }
        }

        for (NSUInteger i = 0; i < _sectionControllers.count; i++) {
            UINavigationController *nav = _sectionControllers[i];
            nav.delegate = self;
            UIViewController *root = [self rootOfSection:nav];
            [root.tabBarItem addObserver:self forKeyPath:@"badgeValue" options:0 context:kSidebarBadgeContext];
            UIBarButtonItem *toggle;
            if (GHUsesLegacyLook()) {
                toggle = [[UIBarButtonItem alloc] initWithImage:[self toggleIcon]
                    style:UIBarButtonItemStylePlain target:self action:@selector(toggleSidebar)];
            } else {
                UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
                [button addTarget:self action:@selector(toggleSidebar) forControlEvents:UIControlEventTouchUpInside];
                GHStyleBarIconButton(button, [self toggleIcon]);
                toggle = [[UIBarButtonItem alloc] initWithCustomView:button];
            }
            [_toggleItems addObject:toggle];
            [root.navigationItem addObserver:self forKeyPath:@"leftBarButtonItem" options:0 context:kSidebarLeftItemContext];
            [self installToggleForSectionAtIndex:i];
        }

        _portrait = UIInterfaceOrientationIsPortrait([UIApplication sharedApplication].statusBarOrientation);
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                  selector:@selector(applyTheme)
                                                      name:kGHThemeDidChangeNotification
                                                    object:nil];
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

- (void)detachFromSplitController {
    self.systemSplit.delegate = nil;
    self.systemSplit = nil;
    self.container = nil;
    self.sidebarNavigationController = nil;
}

- (UIImage *)toggleIcon {
    UIColor *color = GHSettingsIconColor();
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
    [self applyTheme];
}

- (void)applyTheme {
    UIImage *icon = [self toggleIcon];
    for (UIBarButtonItem *toggle in self.toggleItems) {
        if (toggle.customView) {
            UIButton *button = (UIButton *)toggle.customView;
            GHStyleBarIconButton(button, icon);
            button.accessibilityLabel = GHL(@"Боковая панель");
        } else {
            toggle.image = icon;
            toggle.accessibilityLabel = GHL(@"Боковая панель");
        }
    }
    for (UISegmentedControl *control in [self.segmentControls allValues]) GHSidebarStyleSegmentControl(control);
    if (![self isViewLoaded]) return;
    if (self.tableView.style == UITableViewStyleGrouped) {
        GHApplyGroupedTableBackground(self.tableView);
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
        self.tableView.separatorColor = GHSeparatorColor();
    } else {
        self.tableView.backgroundView = nil;
        self.tableView.backgroundColor = GHCellBackgroundColor();
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    }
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

- (UIViewController *)splitController {
    return self.container ?: self.systemSplit;
}

- (BOOL)sidebarCollapsed {
    if (self.container || GHSidebarModernSplit()) return self.portrait || self.hiddenInLandscape;
    return self.systemMenuItem != nil;
}

- (void)applyState {
    if (self.systemSplit && GHSidebarModernSplit()) {
        self.systemSplit.preferredDisplayMode = [self sidebarCollapsed]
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

- (void)toggleSidebar {
    if (self.container) {
        if (self.portrait) {
            [self.container setOverlayVisible:!self.container.overlayVisible animated:YES];
        } else {
            self.hiddenInLandscape = !self.hiddenInLandscape;
            for (NSUInteger i = 0; i < self.sectionControllers.count; i++) {
                [self updateTitleViewForSectionAtIndex:i];
            }
            [self.container layoutPanesAnimated:YES];
        }
        return;
    }
    if (GHSidebarModernSplit()) {
        GHSplitViewController *split = self.systemSplit;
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

    // iOS 3.2-4: the system split view docks the sidebar in landscape and offers it as a popover in portrait.
    if (self.systemMenuItem == nil) return;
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
    if (self.container) {
        [self.container setOverlayVisible:NO animated:YES];
        return;
    }
    if (GHSidebarModernSplit()) {
        if (self.systemSplit.displayMode == UISplitViewControllerDisplayModePrimaryOverlay) {
            GHSplitViewController *split = self.systemSplit;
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
        GHSidebarStyleSegmentControl(control);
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
    if (self.container) {
        [self.container setDetailController:next];
    } else {
        self.systemSplit.viewControllers = @[self.sidebarNavigationController, next];
    }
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
    if (tableView.style == UITableViewStyleGrouped) {
        BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
        UIColor *tile = selected ? [UIColor colorWithRed:0.24 green:0.41 blue:0.66 alpha:1]
                                 : [UIColor colorWithRed:0.37 green:0.43 blue:0.51 alpha:1];
        cell.backgroundColor = selected ? (dark ? [UIColor colorWithWhite:0.28 alpha:1] :
            [UIColor colorWithRed:0.80 green:0.86 blue:0.94 alpha:1]) : GHCellBackgroundColor();
        cell.imageView.image = [GHIconRenderer tileWithIcon:GHSidebarTintedImage(root.tabBarItem.image, [UIColor whiteColor], 18)
                                           backgroundColor:tile size:30];
        GHApplyEngravedText(cell.textLabel, YES);
    }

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
    return UIInterfaceOrientationIsPortrait(orientation);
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
