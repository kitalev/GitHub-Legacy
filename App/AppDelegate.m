#import "AppDelegate.h"
#import "RepoSearchViewController.h"
#import "StarredReposViewController.h"
#import "ProfileViewController.h"
#import "ExploreViewController.h"
#import "RepoOverviewViewController.h"
#import "ReadmeViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHCompat.h"
#import "GHLegacyRuntime.h"
#import "GHLocalization.h"
#import "GHURLRouter.h"
#import "GHAuthManager.h"
#import "NewIssueViewController.h"
#import "GHTwemojiURLProtocol.h"
#import "GHLegacySVGURLProtocol.h"
#import "GHMarkdownRenderer.h"
#import "NotificationsViewController.h"
#import "GHEmojiShortcodes.h"
#import "GHSidebarViewController.h"
#import "SettingsViewController.h"
#import "GHAppUpdater.h"

NSString * const kGHAppDidEnterBackgroundNotification = @"GHAppDidEnterBackgroundNotification";
NSString * const kGHAppWillEnterForegroundNotification = @"GHAppWillEnterForegroundNotification";
NSString * const kGHOpenReadmeStateKey = @"GHOpenReadmeState";

static BOOL GHShouldDeferExternalNavigation(void) {
    return [[[UIDevice currentDevice] systemVersion] integerValue] == 8;
}

@interface AppDelegate () <UITabBarControllerDelegate>

@property (nonatomic, strong) UITabBarItem *exploreTabItem;
@property (nonatomic, strong) UITabBarItem *searchTabItem;
@property (nonatomic, strong) UITabBarItem *starredTabItem;
@property (nonatomic, strong) UITabBarItem *profileTabItem;
@property (nonatomic, strong) UITabBarItem *notificationsTabItem;
@property (nonatomic, strong) NotificationsViewController *notificationsViewController;
@property (nonatomic, strong) GHSidebarViewController *sidebarViewController;
@property (nonatomic, strong) UINavigationController *exploreNavigationController;
@property (nonatomic, strong) UINavigationController *profileNavigationController;
@property (nonatomic, strong) NSMutableArray *pendingGitHubURLs;
@property (nonatomic, assign) BOOL pendingGitHubURLScheduled;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(UIApplication *)application {
    [self application:application didFinishLaunchingWithOptions:nil];
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    unsigned long long memoryMB = GHPhysicalMemoryMB();
    if ((memoryMB > 0 && memoryMB <= 256) || GHLegacyRuntimeIsActive()) {
        NSURLCache *urlCache = [NSURLCache sharedURLCache];
        [urlCache setMemoryCapacity:512 * 1024];
        [urlCache setDiskCapacity:4 * 1024 * 1024];
    } else if (GHIsLowMemoryDevice()) {
        NSURLCache *urlCache = [NSURLCache sharedURLCache];
        [urlCache setMemoryCapacity:1024 * 1024];
        [urlCache setDiskCapacity:8 * 1024 * 1024];
    }

    [GHTwemojiURLProtocol registerIfNeeded];
    [GHLegacySVGURLProtocol registerIfNeeded];
    [GHMarkdownRenderer registerInlineImageProtocolIfNeeded];

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    [self buildRootInterfaceSelectingSection:0];
    [self.window makeKeyAndVisible];
    [[GHThemeManager sharedManager] applyToWindow:self.window];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.notificationsViewController refreshUnreadBadge];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        GHEmojiShortcodesRefresh();
    });

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(languageDidChange)
                                                  name:kGHLanguageDidChangeNotification
                                                object:nil];

    self.pendingRestoreState = [self savedRestoreState];

    NSURL *launchURL = [launchOptions objectForKey:@"UIApplicationLaunchOptionsURLKey"];
    if (!launchURL.isFileURL) [self removeReceivedFiles];
    if (launchURL && !launchURL.isFileURL && GHShouldDeferExternalNavigation()) {
        [self routeAppURL:launchURL];
    } else if (launchURL) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf routeAppURL:launchURL];
        });
    }
    return YES;
}

- (void)buildRootInterfaceSelectingSection:(NSUInteger)section {
    CGFloat iconSize = 30;
    UIColor *iconColor = [UIColor blackColor];

    ExploreViewController *exploreVC = [[ExploreViewController alloc] init];
    UIImage *exploreIcon = [GHIconRenderer compassIconWithColor:iconColor size:iconSize];
    self.exploreTabItem = [[UITabBarItem alloc] initWithTitle:GHL(@"Обзор") image:exploreIcon tag:0];
    exploreVC.tabBarItem = self.exploreTabItem;
    UINavigationController *exploreNav = GHMakeNavigationController(exploreVC);

    RepoSearchViewController *searchVC = [[RepoSearchViewController alloc] init];
    UIImage *searchIcon = [GHIconRenderer searchIconWithColor:iconColor size:iconSize];
    self.searchTabItem = [[UITabBarItem alloc] initWithTitle:GHL(@"Поиск") image:searchIcon tag:1];
    searchVC.tabBarItem = self.searchTabItem;
    UINavigationController *searchNav = GHMakeNavigationController(searchVC);

    StarredReposViewController *starredVC = [[StarredReposViewController alloc] init];
    UIImage *starredIcon = [GHIconRenderer starIconWithColor:iconColor size:iconSize filled:YES];
    self.starredTabItem = [[UITabBarItem alloc] initWithTitle:GHL(@"Избранное") image:starredIcon tag:2];
    starredVC.tabBarItem = self.starredTabItem;
    UINavigationController *starredNav = GHMakeNavigationController(starredVC);

    NotificationsViewController *notificationsVC = [[NotificationsViewController alloc] init];
    UIImage *notificationsIcon = [GHIconRenderer bellIconWithColor:iconColor size:iconSize];
    self.notificationsTabItem = [[UITabBarItem alloc] initWithTitle:GHL(@"Уведомления") image:notificationsIcon tag:4];
    notificationsVC.tabBarItem = self.notificationsTabItem;
    BOOL pad = [[UIDevice currentDevice] respondsToSelector:@selector(userInterfaceIdiom)]
        && [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad
        && NSClassFromString(@"UISplitViewController") != Nil;
    UINavigationController *notificationsNav = pad ? GHMakeNavigationController(notificationsVC) : nil;
    self.notificationsViewController = notificationsVC;

    ProfileViewController *profileVC = [[ProfileViewController alloc] init];
    UIImage *profileIcon = [GHIconRenderer personIconWithColor:iconColor size:iconSize];
    self.profileTabItem = [[UITabBarItem alloc] initWithTitle:GHL(@"Профиль") image:profileIcon tag:3];
    profileVC.tabBarItem = self.profileTabItem;
    UINavigationController *profileNav = GHMakeNavigationController(profileVC);

    self.exploreNavigationController = exploreNav;
    self.profileNavigationController = profileNav;

    if (pad) {
        self.sidebarViewController = [[GHSidebarViewController alloc] initWithSectionControllers:@[exploreNav, searchNav, starredNav, notificationsNav, profileNav]];
        self.window.rootViewController = self.sidebarViewController.splitController;
        if (section > 0) [self.sidebarViewController selectIndex:section];
    } else {
        self.tabBarController = [[UITabBarController alloc] init];
        self.tabBarController.delegate = self;
        exploreVC.notificationsViewController = notificationsVC;
        self.tabBarController.viewControllers = @[exploreNav, searchNav, starredNav, profileNav];
        self.window.rootViewController = self.tabBarController;
        if (section < self.tabBarController.viewControllers.count) self.tabBarController.selectedIndex = section;
    }
}

- (void)application:(UIApplication *)application didChangeStatusBarFrame:(CGRect)oldStatusBarFrame {
    [[GHThemeManager sharedManager] updateStatusBarBackgroundForWindow:self.window];
}

- (void)rebuildInterfaceAfterStyleChange {
    NSUInteger section = self.sidebarViewController ? self.sidebarViewController.selectedIndex : self.tabBarController.selectedIndex;
    GHSidebarViewController *previousSidebar = self.sidebarViewController;
    [self buildRootInterfaceSelectingSection:section];
    [previousSidebar detachFromSplitController];
    [[GHThemeManager sharedManager] applyToWindow:self.window];
    [[self currentNavigationController] pushViewController:[[SettingsViewController alloc] init] animated:NO];
    [self.notificationsViewController refreshUnreadBadge];
}

- (void)removeReceivedFiles {
    NSArray *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *inbox = [documents.firstObject stringByAppendingPathComponent:@"Inbox"];
    NSFileManager *fileManager = [NSFileManager defaultManager];
    for (NSString *name in [fileManager contentsOfDirectoryAtPath:inbox error:nil]) {
        [fileManager removeItemAtPath:[inbox stringByAppendingPathComponent:name] error:nil];
    }
}

- (BOOL)application:(UIApplication *)application
             openURL:(NSURL *)url
   sourceApplication:(NSString *)sourceApplication
          annotation:(id)annotation {
    [self routeAppURL:url];
    return YES;
}

- (BOOL)application:(UIApplication *)application handleOpenURL:(NSURL *)url {
    [self routeAppURL:url];
    return YES;
}

- (void)routeAppURL:(NSURL *)url {
    if (url.isFileURL) {
        [NewIssueViewController receiveIncomingFileAtPath:url.path];
        return;
    }

    NSURL *githubURL = [GHURLRouter gitHubURLFromAppURL:url];
    if (githubURL == nil) return;

    if (GHShouldDeferExternalNavigation()) {
        if (!self.pendingGitHubURLs) self.pendingGitHubURLs = [NSMutableArray array];
        if (![self.pendingGitHubURLs containsObject:githubURL]) [self.pendingGitHubURLs addObject:githubURL];
        [self schedulePendingGitHubURL];
    } else {
        [self routeGitHubURL:githubURL selectTabFirst:NO];
    }
}

- (void)schedulePendingGitHubURL {
    if (self.pendingGitHubURLScheduled || self.pendingGitHubURLs.count == 0) return;
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;

    self.pendingGitHubURLScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.pendingGitHubURLScheduled = NO;
        [self openPendingGitHubURL];
    });
}

- (void)openPendingGitHubURL {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    NSURL *url = self.pendingGitHubURLs.firstObject;
    if (!url) return;

    // UIKit 8 can still be completing a push or an interactive back gesture when a link arrives.
    id<UIViewControllerTransitionCoordinator> transition = [self currentNavigationController].transitionCoordinator
        ?: self.exploreNavigationController.transitionCoordinator ?: self.profileNavigationController.transitionCoordinator;
    if (transition) {
        self.pendingGitHubURLScheduled = YES;
        __block BOOL resumed = NO;
        void (^resume)(void) = ^{
            if (resumed) return;
            resumed = YES;
            self.pendingGitHubURLScheduled = NO;
            [self schedulePendingGitHubURL];
        };
        if (![transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            resume();
        }]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), resume);
        }
        return;
    }

    [self.pendingGitHubURLs removeObjectAtIndex:0];
    [self routeGitHubURL:url selectTabFirst:YES];
    [self schedulePendingGitHubURL];
}

- (void)routeGitHubURL:(NSURL *)githubURL selectTabFirst:(BOOL)selectTabFirst {
    NSString *login = nil;
    if ([GHURLRouter userProfileInfoFromURL:githubURL login:&login]) {
        NSString *currentLogin = [GHAuthManager sharedManager].currentUserLogin;
        if (currentLogin.length > 0 && [login caseInsensitiveCompare:currentLogin] == NSOrderedSame) {
            UINavigationController *profileNav = self.profileNavigationController;
            [profileNav popToRootViewControllerAnimated:NO];
            [self selectNavigationController:profileNav];
            return;
        }
    }

    UINavigationController *exploreNav = self.exploreNavigationController;
    UIViewController *target = exploreNav.viewControllers.firstObject ?: exploreNav;

    UINavigationController *previous = [self currentNavigationController];
    if (selectTabFirst) [self selectNavigationController:exploreNav];
    if ([GHURLRouter routeGitHubURL:githubURL fromViewController:target]) {
        if (!selectTabFirst) [self selectNavigationController:exploreNav];
    } else if (selectTabFirst) {
        [self selectNavigationController:previous];
    }
}

- (void)selectNavigationController:(UINavigationController *)navigationController {
    if (navigationController == nil) return;
    if (self.sidebarViewController) {
        NSUInteger index = [self.sidebarViewController.sectionControllers indexOfObject:navigationController];
        if (index != NSNotFound && index != self.sidebarViewController.selectedIndex) [self.sidebarViewController selectIndex:index];
        return;
    }
    if ([self.tabBarController.viewControllers containsObject:navigationController]) {
        self.tabBarController.selectedViewController = navigationController;
        GHRefreshFlatTabBar(self.tabBarController.tabBar);
    }
}

- (void)tabBarController:(UITabBarController *)tabBarController didSelectViewController:(UIViewController *)viewController {
    GHRefreshFlatTabBar(tabBarController.tabBar);
}

- (UINavigationController *)currentNavigationController {
    if (self.sidebarViewController) return [self.sidebarViewController selectedNavigationController];
    UIViewController *selected = self.tabBarController.selectedViewController;
    return [selected isKindOfClass:[UINavigationController class]] ? (UINavigationController *)selected : nil;
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[GHAppUpdater sharedUpdater] checkAutomatically];
    });

    if (self.pendingGitHubURLs.count > 0) {
        self.pendingRestoreState = nil;
        [self schedulePendingGitHubURL];
        return;
    }
    if (self.pendingRestoreState == nil) return;

    NSDictionary *state = self.pendingRestoreState;
    self.pendingRestoreState = nil;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self restoreState:state];
    });
}

- (NSDictionary *)savedRestoreState {
    NSDictionary *state = [[NSUserDefaults standardUserDefaults] objectForKey:kGHOpenReadmeStateKey];
    if (![state isKindOfClass:[NSDictionary class]]) return nil;

    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kGHOpenReadmeStateKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    NSString *ownerLogin = [state[@"ownerLogin"] isKindOfClass:[NSString class]] ? state[@"ownerLogin"] : nil;
    NSString *repoName = [state[@"repoName"] isKindOfClass:[NSString class]] ? state[@"repoName"] : nil;
    if (ownerLogin.length == 0 || repoName.length == 0) return nil;

    NSTimeInterval savedAt = [state[@"savedAt"] isKindOfClass:[NSNumber class]] ? [state[@"savedAt"] doubleValue] : 0;
    NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - savedAt;
    static const NSTimeInterval kMaxRestoreAge = 30 * 60;
    if (savedAt <= 0 || age < 0 || age > kMaxRestoreAge) return nil;

    return state;
}

- (void)restoreState:(NSDictionary *)state {
    NSString *ownerLogin = state[@"ownerLogin"];
    NSString *repoName = state[@"repoName"];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    CGFloat scrollY = [state[@"scrollY"] isKindOfClass:[NSNumber class]] ? (CGFloat)[state[@"scrollY"] doubleValue] : 0;

    UINavigationController *nav = [self currentNavigationController];
    if (nav == nil) return;
    if (nav.viewControllers.count > 1) return;

    RepoOverviewViewController *overviewVC = [[RepoOverviewViewController alloc] init];
    overviewVC.repo = @{@"name": repoName,
                        @"owner": @{@"login": ownerLogin},
                        @"full_name": [NSString stringWithFormat:@"%@/%@", ownerLogin, repoName]};
    overviewVC.title = repoName;

    NSString *htmlPath = [state[@"htmlPath"] isKindOfClass:[NSString class]] ? state[@"htmlPath"] : nil;
    NSString *cachedHTML = htmlPath.length > 0
        ? [NSString stringWithContentsOfFile:htmlPath encoding:NSUTF8StringEncoding error:NULL]
        : nil;

    if (cachedHTML.length > 0) {
        ReadmeViewController *readmeVC = [[ReadmeViewController alloc] init];
        readmeVC.html = cachedHTML;
        readmeVC.ownerLogin = ownerLogin;
        readmeVC.repoName = repoName;
        readmeVC.initialScrollOffset = CGPointMake(0, scrollY);

        __weak RepoOverviewViewController *weakOverview = overviewVC;
        readmeVC.refreshHandler = ^(void (^completion)(NSString *html)) {
            [weakOverview refreshReadmeWithCompletion:completion];
        };
        NSString *baseURLString = [state[@"baseURL"] isKindOfClass:[NSString class]] ? state[@"baseURL"] : nil;
        if (baseURLString.length > 0) {
            readmeVC.baseURL = [NSURL URLWithString:baseURLString];
        }
        [nav setViewControllers:[nav.viewControllers arrayByAddingObjectsFromArray:@[overviewVC, readmeVC]]
                       animated:NO];
        return;
    }

    overviewVC.autoOpenFullReadme = YES;
    overviewVC.autoOpenReadmeScrollOffset = CGPointMake(0, scrollY);
    [nav pushViewController:overviewVC animated:NO];
}

- (void)applicationDidEnterBackground:(UIApplication *)application {

    UIApplication *strongApplication = application;
    __block UIBackgroundTaskIdentifier bgTask = UIBackgroundTaskInvalid;
    bgTask = [strongApplication beginBackgroundTaskWithExpirationHandler:^{
        [strongApplication endBackgroundTask:bgTask];
        bgTask = UIBackgroundTaskInvalid;
    }];

    [[NSNotificationCenter defaultCenter] postNotificationName:kGHAppDidEnterBackgroundNotification object:nil];

    [CATransaction flush];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (bgTask != UIBackgroundTaskInvalid) {
            [strongApplication endBackgroundTask:bgTask];
            bgTask = UIBackgroundTaskInvalid;
        }
    });
}

- (void)applicationWillEnterForeground:(UIApplication *)application {

    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kGHOpenReadmeStateKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    [[NSNotificationCenter defaultCenter] postNotificationName:kGHAppWillEnterForegroundNotification object:nil];
}

- (void)languageDidChange {
    self.exploreTabItem.title = GHL(@"Обзор");
    self.searchTabItem.title = GHL(@"Поиск");
    self.starredTabItem.title = GHL(@"Избранное");
    self.profileTabItem.title = GHL(@"Профиль");
    self.notificationsTabItem.title = GHL(@"Уведомления");
    [self.sidebarViewController reloadTitles];
    GHRefreshFlatTabBar(self.tabBarController.tabBar);
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application {
    GHClearTransientMemoryCaches();
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
