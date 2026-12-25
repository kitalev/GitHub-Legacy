#import "ExploreViewController.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "ReleaseDetailViewController.h"
#import "RepoOverviewViewController.h"
#import "GHTrendingClient.h"
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "SettingsViewController.h"
#import "GHExploreFeedCell.h"
#import "GHLocalization.h"
#import "PublicProfileViewController.h"
#import "NotificationsViewController.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const kExploreCellID = @"ExploreFeedCell";
static NSString * const kPlaceholderCellID = @"ExplorePlaceholderCell";
static NSString * const kTrendingCellID = @"ExploreTrendingCell";

static NSString * const kStableReleasesOnly = @"GHExploreStableReleasesOnly";

static const NSUInteger kMaxTrendingRepos = 3;

static const NSInteger kExploreSectionTrending = 0;
static const NSInteger kExploreSectionFeed = 1;

@interface GHLegacyNotificationsBadge : UILabel
@end

@implementation GHLegacyNotificationsBadge
- (void)drawRect:(CGRect)rect {
    CGRect bounds = self.bounds;
    CGFloat diameter = CGRectGetHeight(bounds);
    CGFloat span = MAX(0, CGRectGetWidth(bounds) - diameter);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextSetFillColorWithColor(context, [UIColor colorWithRed:0.86 green:0.22 blue:0.20 alpha:1.0].CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(0, 0, diameter, diameter));
    if (span > 0) {
        CGContextFillRect(context, CGRectMake(diameter / 2, 0, span, diameter));
        CGContextFillEllipseInRect(context, CGRectMake(span, 0, diameter, diameter));
    }
    CGContextRestoreGState(context);
    [super drawRect:rect];
}
@end

@interface ExploreViewController ()

@property (nonatomic, strong) NSMutableArray *feedEntries;
@property (nonatomic, strong) NSArray *trendingRepos;
@property (nonatomic, assign) BOOL trendingLoading;
@property (nonatomic, strong) NSDate *trendingSnapshotDate;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UIButton *notificationsButton;
@property (nonatomic, strong) UILabel *notificationsBadge;
@property (nonatomic, assign) BOOL observingBadge;
@property (nonatomic, assign) BOOL stableReleasesOnly;
@property (nonatomic, assign) BOOL loadAttempted;
@property (nonatomic, assign) BOOL feedTimeoutRetried;
@property (nonatomic, strong) NSMutableArray *releaseRequestQueue;
@property (nonatomic, strong) NSMutableArray *inFlightPushDates;
@property (nonatomic, strong) NSMutableArray *releaseRequestResults;
@property (nonatomic, assign) NSUInteger feedTargetCount;
@property (nonatomic, assign) BOOL feedLoadingMore;
@property (nonatomic, assign) NSUInteger feedLoadGeneration;
@property (nonatomic, assign) NSTimeInterval lastReloadTime;
@property (nonatomic, copy) NSString *lastLoadedAuthKey;
@end

static const NSUInteger kMaxConcurrentReleaseRequests = 4;
static const NSUInteger kFeedPageSize = 10;

@implementation ExploreViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = GHL(@"Обзор");
        _feedEntries = [NSMutableArray array];
        _stableReleasesOnly = [[NSUserDefaults standardUserDefaults] boolForKey:kStableReleasesOnly];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView gh_registerCellClass:[UITableViewCell class] forCellReuseIdentifier:kPlaceholderCellID];
    [self.tableView gh_registerCellClass:[GHExploreFeedCell class] forCellReuseIdentifier:kExploreCellID];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.hidesWhenStopped = YES;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    self.settingsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.settingsButton.frame = CGRectMake(0, 0, 30, 30);
    [self.settingsButton addTarget:self action:@selector(settingsButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    if (self.notificationsViewController) {
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 70, 30)];
        container.backgroundColor = [UIColor clearColor];

        self.notificationsButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.notificationsButton.frame = CGRectMake(0, 0, 30, 30);
        [self.notificationsButton addTarget:self action:@selector(notificationsButtonTapped) forControlEvents:UIControlEventTouchUpInside];
        [container addSubview:self.notificationsButton];

        BOOL drawBadge = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
        self.notificationsBadge = drawBadge ? [[GHLegacyNotificationsBadge alloc] init] : [[UILabel alloc] init];
        self.notificationsBadge.font = [UIFont boldSystemFontOfSize:10];
        self.notificationsBadge.textColor = [UIColor whiteColor];
        self.notificationsBadge.textAlignment = NSTextAlignmentCenter;
        if (drawBadge) {
            self.notificationsBadge.opaque = NO;
            self.notificationsBadge.backgroundColor = [UIColor clearColor];
            self.notificationsBadge.contentMode = UIViewContentModeRedraw;
        } else {
            self.notificationsBadge.backgroundColor = [UIColor colorWithRed:0.86 green:0.22 blue:0.20 alpha:1.0];
            self.notificationsBadge.layer.cornerRadius = 8;
        }
        self.notificationsBadge.clipsToBounds = YES;
        self.notificationsBadge.userInteractionEnabled = NO;
        self.notificationsBadge.hidden = YES;
        [container addSubview:self.notificationsBadge];

        self.settingsButton.frame = CGRectMake(40, 0, 30, 30);
        [container addSubview:self.settingsButton];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:container];

        [self.notificationsViewController.tabBarItem addObserver:self forKeyPath:@"badgeValue" options:0 context:NULL];
        self.observingBadge = YES;
        [self updateNotificationsBadge];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.settingsButton];
    }

    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleLanguageDidChange)
                                                  name:kGHLanguageDidChangeNotification
                                                object:nil];
    [self applyTheme];
}

- (void)handleLanguageDidChange {
    self.title = GHL(@"Обзор");
    [self.tableView reloadData];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if ([NSThread isMainThread]) {
        [self updateNotificationsBadge];
    } else {
        [self performSelectorOnMainThread:@selector(updateNotificationsBadge) withObject:nil waitUntilDone:NO];
    }
}

- (void)updateNotificationsBadge {
    NSString *value = self.notificationsViewController.tabBarItem.badgeValue;
    self.notificationsBadge.hidden = value.length == 0;
    if (value.length == 0) return;
    self.notificationsBadge.text = value;
    CGSize size = GHCachedTextSize(value, self.notificationsBadge.font, CGSizeMake(CGFLOAT_MAX, 16), NSLineBreakByClipping);
    CGFloat width = MAX(16, ceil(size.width) + 8);
    CGFloat right = CGRectGetMaxX(self.notificationsButton.frame);
    self.notificationsBadge.frame = CGRectMake(MIN(right - width / 2.0 + 2, right + 10 - width), -3, width, 16);
}

- (void)notificationsButtonTapped {
    NotificationsViewController *notificationsVC = self.notificationsViewController;
    if (notificationsVC == nil || notificationsVC.navigationController != nil) return;
    notificationsVC.pushedOntoStack = YES;
    [self.navigationController pushViewController:notificationsVC animated:YES];
}

- (void)settingsButtonTapped {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    [self.navigationController pushViewController:settingsVC animated:YES];
}

- (void)dealloc {
    if (_observingBadge) [_notificationsViewController.tabBarItem removeObserver:self forKeyPath:@"badgeValue"];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadTrendingReposIfNeeded {
    if (self.trendingLoading) return;
    [self loadTrendingRepos];
}

- (void)loadTrendingRepos {
    self.trendingLoading = YES;
    if (self.trendingRepos.count == 0) {
        NSDate *date = nil;
        self.trendingRepos = [[GHTrendingClient sharedClient] savedWeeklyRepositoriesWithDate:&date];
        self.trendingSnapshotDate = date;
        [self.tableView reloadData];
    }
    __weak typeof(self) weakSelf = self;
    [[GHTrendingClient sharedClient] trendingRepositoriesSince:@"weekly" completion:^(NSArray *repos, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.trendingLoading = NO;

        if (!error && repos.count > 0) {
            strongSelf.trendingSnapshotDate = nil;
            NSRange range = NSMakeRange(0, MIN(repos.count, kMaxTrendingRepos));
            strongSelf.trendingRepos = [repos subarrayWithRange:range];
        }
        [strongSelf.tableView reloadData];
    }];
}

- (void)applyTheme {
    GHStyleSettingsButton(self.settingsButton);
    if (self.notificationsButton) {
        GHStyleBarIconButton(self.notificationsButton, [GHIconRenderer bellIconWithColor:GHSettingsIconColor() size:GHUsesLegacyLook() ? 20 : 22]);
        CGRect bell = self.notificationsButton.frame;
        CGRect gear = self.settingsButton.frame;
        CGFloat gap = GHUsesLegacyLook() ? 6 : 10;
        bell.origin = CGPointZero;
        gear.origin = CGPointMake(CGRectGetMaxX(bell) + gap, 0);
        self.notificationsButton.frame = bell;
        self.settingsButton.frame = gear;
        UIView *container = self.settingsButton.superview;
        container.bounds = CGRectMake(0, 0, CGRectGetMaxX(gear), MAX(bell.size.height, gear.size.height));
        [self updateNotificationsBadge];
    }
    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();
    self.tableView.separatorStyle = GHUsesLegacyLook() ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self.tableView reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    if (![GHAuthManager sharedManager].isAuthenticated &&
        self.tableView.tableHeaderView != nil &&
        fabs(self.tableView.tableHeaderView.frame.size.width - self.tableView.bounds.size.width) > 0.5) {
        [self updateSignInHeader];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    NSString *authKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    BOOL needsReload = !self.loadAttempted
        || ![authKey isEqualToString:self.lastLoadedAuthKey]
        || ([NSDate timeIntervalSinceReferenceDate] - self.lastReloadTime) > 180.0;
    if (needsReload) {
        [self reload];
    }

    self.title = GHL(@"Обзор");
}

- (void)handlePullToRefresh {
    [[GHAPIClient sharedClient] clearMemoryCache];
    [[GHTrendingClient sharedClient] invalidateCache];
    [self reload];
}

- (NSDictionary *)safeDictForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

- (NSString *)safeStringForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

- (void)reload {
    self.feedTimeoutRetried = NO;
    [self performReload];
}

- (void)performReload {
    self.lastReloadTime = [NSDate timeIntervalSinceReferenceDate];
    self.lastLoadedAuthKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    [self updateSignInHeader];

    [self loadTrendingReposIfNeeded];

    self.feedLoadGeneration++;
    self.feedLoadingMore = NO;
    NSUInteger generation = self.feedLoadGeneration;

    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self.feedEntries removeAllObjects];
        self.loadAttempted = YES;
        if (GHPullToRefreshAvailable()) { [self.refreshControl endRefreshing]; } else { [self.gh_legacyRefreshControl endRefreshing]; }
        [self.tableView reloadData];
        return;
    }

    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] starredRepositoriesByRecentPushWithCompletion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.feedLoadGeneration != generation) return;

        if (error) {
            if (error.code == NSURLErrorTimedOut && !strongSelf.feedTimeoutRetried) {
                strongSelf.feedTimeoutRetried = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (strongSelf.feedLoadGeneration == generation) [strongSelf performReload];
                });
                return;
            }
            [strongSelf.spinner stopAnimating];
            if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }
            strongSelf.loadAttempted = YES;
            GHPresentRetryAlert(GHL(@"Ошибка"), error.localizedDescription, ^{
                [strongSelf reload];
            });
            [strongSelf.tableView reloadData];
            return;
        }

        NSArray *starredRepos = [jsonObject isKindOfClass:[NSArray class]] ? jsonObject : @[];
        if (starredRepos.count == 0) {
            [strongSelf.spinner stopAnimating];
            if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }
            strongSelf.loadAttempted = YES;
            [strongSelf.feedEntries removeAllObjects];
            [strongSelf.tableView reloadData];
            return;
        }

        [strongSelf fetchLatestReleasesForRepos:starredRepos generation:generation];
    }];
}

- (NSString *)pushDateOfRepo:(NSDictionary *)repo {
    return [self safeStringForKey:@"pushed_at" inDict:repo] ?: @"";
}

- (void)fetchLatestReleasesForRepos:(NSArray *)starredRepos generation:(NSUInteger)generation {
    self.releaseRequestQueue = [[starredRepos sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [[self pushDateOfRepo:b] compare:[self pushDateOfRepo:a]];
    }] mutableCopy];
    self.inFlightPushDates = [NSMutableArray array];
    self.releaseRequestResults = [NSMutableArray array];
    self.feedTargetCount = MAX(kFeedPageSize, self.feedEntries.count);
    self.feedLoadingMore = NO;
    [self gh_pumpReleaseRequestsForGeneration:generation];
}

- (NSString *)gh_feedFrontier {
    NSString *frontier = nil;
    if (self.releaseRequestQueue.count > 0) frontier = [self pushDateOfRepo:[self.releaseRequestQueue objectAtIndex:0]];
    for (NSString *date in self.inFlightPushDates) {
        if (frontier == nil || [date compare:frontier] == NSOrderedDescending) frontier = date;
    }
    return frontier;
}

- (NSMutableArray *)gh_settledFeedEntries {
    NSString *frontier = [self gh_feedFrontier];
    NSMutableArray *settled = [NSMutableArray array];
    for (NSDictionary *entry in self.releaseRequestResults) {
        NSString *published = [self safeStringForKey:@"published_at" inDict:entry[@"release"]];
        if (frontier == nil || [published compare:frontier] != NSOrderedAscending) [settled addObject:entry];
    }
    [settled sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSString *dateA = [self safeStringForKey:@"published_at" inDict:a[@"release"]];
        NSString *dateB = [self safeStringForKey:@"published_at" inDict:b[@"release"]];
        return [dateB compare:dateA ?: @""];
    }];
    return settled;
}

- (BOOL)gh_feedHasMore {
    return self.releaseRequestQueue.count > 0 || self.inFlightPushDates.count > 0;
}

- (void)gh_pumpReleaseRequestsForGeneration:(NSUInteger)generation {
    if (self.feedLoadGeneration != generation) return;

    NSMutableArray *settled = [self gh_settledFeedEntries];
    BOOL pageReady = settled.count >= self.feedTargetCount;
    if (pageReady || ![self gh_feedHasMore]) {
        [self publishFeedEntries:settled];
    }
    if (pageReady) return;

    while (self.inFlightPushDates.count < kMaxConcurrentReleaseRequests && self.releaseRequestQueue.count > 0) {
        [self gh_startNextReleaseRequestForGeneration:generation];
    }
}

- (void)gh_startNextReleaseRequestForGeneration:(NSUInteger)generation {
    NSDictionary *repo = [self.releaseRequestQueue objectAtIndex:0];
    [self.releaseRequestQueue removeObjectAtIndex:0];
    NSString *pushDate = [self pushDateOfRepo:repo];
    [self.inFlightPushDates addObject:pushDate];

    NSDictionary *owner = [self safeDictForKey:@"owner" inDict:repo];
    NSString *ownerLogin = [self safeStringForKey:@"login" inDict:owner];
    NSString *repoName = [self safeStringForKey:@"name" inDict:repo];

    __weak typeof(self) weakSelf = self;
    void (^finished)(id) = ^(id release) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.feedLoadGeneration != generation) return;
        NSUInteger index = [strongSelf.inFlightPushDates indexOfObject:pushDate];
        if (index != NSNotFound) [strongSelf.inFlightPushDates removeObjectAtIndex:index];
        if ([release isKindOfClass:[NSDictionary class]] &&
            [strongSelf safeStringForKey:@"published_at" inDict:release].length > 0 &&
            (!strongSelf.stableReleasesOnly || ![release[@"prerelease"] isEqual:@YES])) {
            [strongSelf.releaseRequestResults addObject:@{@"repo": repo, @"release": release}];
        }
        [strongSelf gh_pumpReleaseRequestsForGeneration:generation];
    };

    if (ownerLogin.length == 0 || repoName.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ finished(nil); });
        return;
    }

    GHAPIClient *client = [GHAPIClient sharedClient];
    if (self.stableReleasesOnly) {
        [client latestReleaseForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
            finished(error ? nil : jsonObject);
        }];
        return;
    }

    [client newestReleaseForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
        BOOL hasRelease = !error && [jsonObject isKindOfClass:[NSArray class]] && [jsonObject count] > 0;
        finished(hasRelease ? [jsonObject objectAtIndex:0] : nil);
    }];
}

- (void)publishFeedEntries:(NSMutableArray *)entries {
    self.feedEntries = entries;
    self.feedTargetCount = MAX(self.feedTargetCount, entries.count);
    self.feedLoadingMore = NO;
    self.loadAttempted = YES;
    [self.spinner stopAnimating];
    if (GHPullToRefreshAvailable()) { [self.refreshControl endRefreshing]; } else { [self.gh_legacyRefreshControl endRefreshing]; }
    [self.tableView reloadData];
}

- (void)loadMoreFeedIfNeeded {
    if (self.feedLoadingMore || ![self gh_feedHasMore] || self.spinner.isAnimating) return;
    self.feedLoadingMore = YES;
    self.feedTargetCount = self.feedEntries.count + kFeedPageSize;
    [self.tableView reloadData];
    [self gh_pumpReleaseRequestsForGeneration:self.feedLoadGeneration];
}

- (NSString *)relativeDateStringFromISOString:(NSString *)isoString {
    if (isoString.length == 0) return @"";

    NSDate *date = GHDateFromISO8601String(isoString);
    if (!date) return @"";

    NSTimeInterval seconds = -[date timeIntervalSinceNow];
    if (seconds < 0) seconds = 0;

    NSInteger minutes = (NSInteger)(seconds / 60);
    NSInteger hours = minutes / 60;
    NSInteger days = hours / 24;
    NSInteger months = days / 30;
    NSInteger years = days / 365;

    if (minutes < 1) return GHL(@"сейчас");
    if (minutes < 60) return [NSString stringWithFormat:GHL(@"%ldмин"), (long)minutes];
    if (hours < 24) return [NSString stringWithFormat:GHL(@"%ldч"), (long)hours];
    if (days < 30) return [NSString stringWithFormat:GHL(@"%ldдн"), (long)days];
    if (months < 12) return [NSString stringWithFormat:GHL(@"%ldмес"), (long)months];
    return [NSString stringWithFormat:GHL(@"%ldг"), (long)years];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == kExploreSectionTrending) return MAX(self.trendingRepos.count, (NSUInteger)1);

    if (![GHAuthManager sharedManager].isAuthenticated) return 0;
    return MAX(self.feedEntries.count, (NSUInteger)1);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == kExploreSectionTrending) {
        NSString *title = GHL(@"Популярные репозитории");
        if (!self.trendingSnapshotDate) return title;
        static NSDateFormatter *format = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            format = [[NSDateFormatter alloc] init];
            format.dateStyle = NSDateFormatterShortStyle;
        });
        return [NSString stringWithFormat:@"%@ · %@", title, [format stringFromDate:self.trendingSnapshotDate]];
    }
    return [GHAuthManager sharedManager].isAuthenticated ? GHL(@"Новые релизы") : nil;
}

- (void)toggleReleaseFilter {
    self.stableReleasesOnly = !self.stableReleasesOnly;
    [[NSUserDefaults standardUserDefaults] setBool:self.stableReleasesOnly forKey:kStableReleasesOnly];
    self.loadAttempted = NO;
    [self.feedEntries removeAllObjects];
    [self reload];
    [self.tableView reloadData];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self tableView:tableView titleForHeaderInSection:section];
    UIView *header = GHThemedSectionHeaderView(title);
    if (![self isFeedSection:section] || title.length == 0) return header;

    UIButton *filter = GHMakeButton(GHButtonStyleSecondary);
    filter.titleLabel.font = [UIFont boldSystemFontOfSize:12];
    filter.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
    [filter setTitle:(self.stableReleasesOnly ? GHL(@"Стабильные") : GHL(@"Все релизы")) forState:UIControlStateNormal];
    filter.accessibilityLabel = GHL(@"Фильтр релизов");
    filter.accessibilityValue = [filter titleForState:UIControlStateNormal];
    [filter addTarget:self action:@selector(toggleReleaseFilter) forControlEvents:UIControlEventTouchUpInside];
    CGFloat width = ceil([filter sizeThatFits:CGSizeMake(200, 26)].width);
    filter.frame = CGRectMake(CGRectGetWidth(header.bounds) - width - 10, 2, width, 26);
    filter.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    UIView *label = header.subviews.firstObject;
    label.frame = CGRectIntersection(label.frame, CGRectMake(0, 0, CGRectGetMinX(filter.frame) - 6, 30));
    [header addSubview:filter];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return GHThemedSectionHeaderHeight([self tableView:tableView titleForHeaderInSection:section]);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kExploreSectionTrending && self.trendingRepos.count > 0) {
        return [self trendingCellForRowAtIndexPath:indexPath inTableView:tableView];
    }

    BOOL inTrending = indexPath.section == kExploreSectionTrending;
    BOOL hasRealEntry = !inTrending && self.feedEntries.count > 0;

    if (!hasRealEntry) {
        UITableViewCell *cell = [tableView gh_dequeueCellWithIdentifier:kPlaceholderCellID forIndexPath:indexPath];
        cell.backgroundColor = GHCellBackgroundColor();
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.text = nil;
        cell.imageView.image = nil;

        BOOL retryTrending = inTrending && !self.trendingLoading;
        cell.textLabel.text = inTrending
            ? (retryTrending ? GHL(@"Не удалось загрузить подборку. Нажмите, чтобы повторить.") : GHL(@"Загрузка…"))
            : (self.loadAttempted ? GHL(@"Пока нет новых релизов в избранных репозиториях") : GHL(@"Загрузка…"));
        cell.textLabel.textColor = GHSecondaryTextColor();
        cell.selectionStyle = retryTrending ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        return cell;
    }

    GHExploreFeedCell *cell = [tableView gh_dequeueCellWithIdentifier:kExploreCellID forIndexPath:indexPath];
    cell.backgroundColor = GHCellBackgroundColor();

    NSDictionary *entry = self.feedEntries[indexPath.row];
    NSDictionary *repo = entry[@"repo"];
    NSDictionary *release = entry[@"release"];
    NSString *publishedAt = [self safeStringForKey:@"published_at" inDict:release];

    [cell configureWithRepo:repo release:release relativeDate:[self relativeDateStringFromISOString:publishedAt]];
    NSDictionary *owner = [repo[@"owner"] isKindOfClass:[NSDictionary class]] ? repo[@"owner"] : nil;
    NSString *login = [self safeStringForKey:@"login" inDict:owner];
    __weak typeof(self) weakSelf = self;
    cell.onProfileTapped = ^{
        if (login.length == 0) return;
        PublicProfileViewController *profile = [[PublicProfileViewController alloc] init];
        profile.login = login;
        [weakSelf.navigationController pushViewController:profile animated:YES];
    };
    cell.onRepoTapped = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || login.length == 0) return;
        RepoOverviewViewController *overview = [[RepoOverviewViewController alloc] init];
        overview.repo = repo;
        overview.title = [strongSelf safeStringForKey:@"name" inDict:repo];
        [strongSelf.navigationController pushViewController:overview animated:YES];
    };

    return cell;
}

- (UITableViewCell *)trendingCellForRowAtIndexPath:(NSIndexPath *)indexPath inTableView:(UITableView *)tableView {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kTrendingCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:kTrendingCellID];
    }
    cell.backgroundColor = GHCellBackgroundColor();
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.numberOfLines = 1;

    GHTrendingRepo *repo = self.trendingRepos[indexPath.row];
    cell.textLabel.text = [NSString stringWithFormat:@"%@/%@", repo.ownerLogin, repo.repoName];
    cell.textLabel.textColor = GHPrimaryTextColor();
    cell.textLabel.font = [UIFont boldSystemFontOfSize:15];

    NSMutableString *subtitle = [NSMutableString string];
    if (repo.totalStarsText.length > 0) [subtitle appendFormat:@"★ %@", repo.totalStarsText];
    if (repo.language.length > 0) {
        if (subtitle.length > 0) [subtitle appendString:@" · "];
        [subtitle appendString:repo.language];
    }
    if (repo.starsThisWeekText.length > 0) {
        if (subtitle.length > 0) [subtitle appendString:@" · "];
        [subtitle appendString:[NSString stringWithFormat:GHL(@"+%@ за неделю"), repo.starsThisWeekText]];
    }
    cell.detailTextLabel.text = subtitle;
    cell.detailTextLabel.textColor = GHSecondaryTextColor();
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.detailTextLabel.numberOfLines = 1;

    GHApplyDisclosureIndicator(cell);

    cell.imageView.image = [GHIconRenderer dotIconWithColor:[UIColor colorWithWhite:0.6 alpha:1.0] size:10];

    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kExploreSectionTrending) return self.trendingRepos.count > 0 ? 50 : 60;

    BOOL hasRealEntry = self.feedEntries.count > 0;
    if (!hasRealEntry) return 60;

    NSDictionary *entry = self.feedEntries[indexPath.row];
    return [GHExploreFeedCell heightForEntryWithRepo:entry[@"repo"] release:entry[@"release"] width:tableView.bounds.size.width];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    GHStyleLegacyRepositoryRow(cell);
    if (![self isFeedSection:indexPath.section]) return;
    if (self.feedEntries.count == 0 || indexPath.row != (NSInteger)self.feedEntries.count - 1) return;
    [self loadMoreFeedIfNeeded];
}

- (BOOL)isFeedSection:(NSInteger)section {
    return section == kExploreSectionFeed;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    if (![self isFeedSection:section] || !self.feedLoadingMore) return nil;
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 44)];
    UIActivityIndicatorView *footerSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    footerSpinner.center = CGPointMake(CGRectGetMidX(footer.bounds), CGRectGetMidY(footer.bounds));
    footerSpinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [footerSpinner startAnimating];
    [footer addSubview:footerSpinner];
    return footer;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return ([self isFeedSection:section] && self.feedLoadingMore) ? 44.0 : 0.0;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == kExploreSectionTrending) {
        if (self.trendingRepos.count == 0) {
            [self loadTrendingReposIfNeeded];
            return;
        }
        GHTrendingRepo *trendingRepo = self.trendingRepos[indexPath.row];

        NSMutableDictionary *repoStub = [NSMutableDictionary dictionary];
        repoStub[@"name"] = trendingRepo.repoName ?: @"";
        repoStub[@"owner"] = @{@"login": trendingRepo.ownerLogin ?: @""};
        repoStub[@"full_name"] = [NSString stringWithFormat:@"%@/%@", trendingRepo.ownerLogin, trendingRepo.repoName];
        if (trendingRepo.repoDescription.length > 0) repoStub[@"description"] = trendingRepo.repoDescription;
        if (trendingRepo.language.length > 0) repoStub[@"language"] = trendingRepo.language;

        RepoOverviewViewController *overviewVC = [[RepoOverviewViewController alloc] init];
        overviewVC.repo = repoStub;
        overviewVC.title = trendingRepo.repoName;
        [self.navigationController pushViewController:overviewVC animated:YES];
        return;
    }

    if (self.feedEntries.count == 0) return;

    NSDictionary *entry = self.feedEntries[indexPath.row];
    ReleaseDetailViewController *detailVC = [[ReleaseDetailViewController alloc] init];
    detailVC.releaseInfo = entry[@"release"];
    NSString *fullName = [self safeStringForKey:@"full_name" inDict:entry[@"repo"]];
    NSArray *fullNameParts = [fullName componentsSeparatedByString:@"/"];
    if (fullNameParts.count == 2) {
        detailVC.ownerLogin = fullNameParts[0];
        detailVC.repoName = fullNameParts[1];
    }
    [self.navigationController pushViewController:detailVC animated:YES];
}

- (void)openSettingsFromPlaceholder {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    [self.navigationController pushViewController:settingsVC animated:YES];
}

- (void)updateSignInHeader {
    if ([GHAuthManager sharedManager].isAuthenticated) {
        self.tableView.tableHeaderView = nil;
        return;
    }
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : 320;
    self.tableView.tableHeaderView = GHSignInPlaceholderView(
        GHL(@"Войдите в аккаунт, чтобы видеть новости о релизах репозиториев в избранном"),
        width, self, @selector(openSettingsFromPlaceholder));
}

@end
