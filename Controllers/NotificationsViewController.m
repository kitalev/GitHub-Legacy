#import "NotificationsViewController.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "GHListPager.h"
#import "GHURLRouter.h"
#import "GHEmojiShortcodes.h"
#import "ReleaseDetailViewController.h"
#import "SettingsViewController.h"
#import "AppDelegate.h"

static NSString * const kNotificationCellID = @"NotificationCell";
static NSString * const kNotificationEmptyCellID = @"NotificationEmptyCell";

static const CGFloat kNoteMargin = 14;
static const CGFloat kNoteIconSize = 18;
static const CGFloat kNoteTextLeft = kNoteMargin + kNoteIconSize + 12;
static const CGFloat kNoteDotSize = 9;

static NSString *GHNoteString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSDictionary *GHNoteDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSString *GHNoteTitle(NSDictionary *note) {
    NSString *title = GHNoteString(GHNoteDict(note[@"subject"])[@"title"]);
    return GHTextByReplacingEmojiShortcodes(title.length > 0 ? title : GHL(@"(без заголовка)"));
}

static NSString *GHNoteReasonText(NSString *reason) {
    static NSDictionary *reasons = nil;
    if (reasons == nil) {
        reasons = @{@"assign": @"Назначено вам",
                    @"author": @"Вы автор",
                    @"comment": @"Комментарий",
                    @"mention": @"Упоминание",
                    @"team_mention": @"Упоминание команды",
                    @"review_requested": @"Запрошено ревью",
                    @"approval_requested": @"Запрошено одобрение",
                    @"subscribed": @"Подписка",
                    @"manual": @"Подписка",
                    @"state_change": @"Изменение статуса",
                    @"ci_activity": @"GitHub Actions",
                    @"security_alert": @"Уязвимость",
                    @"invitation": @"Приглашение",
                    @"member_feature_requested": @"Запрос функции"};
    }
    NSString *text = reasons[reason ?: @""];
    return text ? GHL(text) : (reason ?: @"");
}

static UIImage *GHNoteIcon(NSString *type, CGFloat size) {
    if ([type isEqualToString:@"Issue"]) {
        return [GHIconRenderer issueOpenIconWithColor:[UIColor colorWithRed:0.16 green:0.65 blue:0.27 alpha:1.0] size:size];
    }
    if ([type isEqualToString:@"PullRequest"]) {
        return [GHIconRenderer pullRequestIconWithColor:[UIColor colorWithRed:0.12 green:0.44 blue:0.95 alpha:1.0] size:size];
    }
    if ([type isEqualToString:@"Release"]) {
        return [GHIconRenderer tagIconWithColor:GHSecondaryTextColor() size:size];
    }
    if ([type isEqualToString:@"Commit"]) {
        return [GHIconRenderer commitIconWithColor:GHSecondaryTextColor() size:size];
    }
    if ([type isEqualToString:@"Discussion"]) {
        return [GHIconRenderer commentIconWithColor:GHSecondaryTextColor() size:size];
    }
    if ([type isEqualToString:@"CheckSuite"] || [type isEqualToString:@"WorkflowRun"]) {
        return [GHIconRenderer actionsIconWithColor:GHSecondaryTextColor() size:size];
    }
    return [GHIconRenderer infoIconWithColor:GHSecondaryTextColor() size:size];
}

@interface GHNotificationCell : UITableViewCell
@property (nonatomic, strong) UIImageView *typeIconView;
@property (nonatomic, strong) UILabel *repoLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIImageView *unreadDotView;
+ (CGFloat)heightForNotification:(NSDictionary *)note width:(CGFloat)width;
- (void)configureWithNotification:(NSDictionary *)note;
@end

@implementation GHNotificationCell

+ (UIFont *)titleFont {
    return [UIFont systemFontOfSize:15];
}

+ (CGFloat)titleHeightForText:(NSString *)text width:(CGFloat)width {
    UIFont *font = [self titleFont];
    CGSize size = GHCachedTextSize(text, font, CGSizeMake(width, CGFLOAT_MAX), NSLineBreakByWordWrapping);
    return MIN(ceil(size.height), ceil(font.lineHeight) * 3);
}

+ (CGFloat)heightForNotification:(NSDictionary *)note width:(CGFloat)width {
    CGFloat textWidth = width - kNoteTextLeft - kNoteMargin - kNoteDotSize - 6;
    return 10 + 17 + 3 + [self titleHeightForText:GHNoteTitle(note) width:textWidth] + 4 + 16 + 10;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.typeIconView = [[UIImageView alloc] init];
        [self.contentView addSubview:self.typeIconView];

        self.repoLabel = [[UILabel alloc] init];
        self.repoLabel.font = [UIFont systemFontOfSize:13];
        self.repoLabel.backgroundColor = [UIColor clearColor];
        self.repoLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:self.repoLabel];

        self.titleLabel = [[UILabel alloc] init];
        self.titleLabel.font = [GHNotificationCell titleFont];
        self.titleLabel.backgroundColor = [UIColor clearColor];
        self.titleLabel.numberOfLines = 3;
        self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:self.titleLabel];

        self.metaLabel = [[UILabel alloc] init];
        self.metaLabel.font = [UIFont systemFontOfSize:12];
        self.metaLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.metaLabel];

        self.unreadDotView = [[UIImageView alloc] init];
        [self.contentView addSubview:self.unreadDotView];
    }
    return self;
}

- (void)configureWithNotification:(NSDictionary *)note {
    NSDictionary *subject = GHNoteDict(note[@"subject"]);
    NSDictionary *repository = GHNoteDict(note[@"repository"]);
    BOOL unread = [note[@"unread"] respondsToSelector:@selector(boolValue)] && [note[@"unread"] boolValue];

    self.typeIconView.image = GHNoteIcon(GHNoteString(subject[@"type"]), kNoteIconSize);
    self.repoLabel.text = GHNoteString(repository[@"full_name"]) ?: @"";
    self.repoLabel.textColor = GHSecondaryTextColor();
    self.titleLabel.text = GHNoteTitle(note);
    self.titleLabel.textColor = GHPrimaryTextColor();
    self.titleLabel.font = unread ? [UIFont boldSystemFontOfSize:15] : [GHNotificationCell titleFont];

    NSString *reason = GHNoteReasonText(GHNoteString(note[@"reason"]));
    NSString *when = GHRelativeTimeString(GHNoteString(note[@"updated_at"]));
    self.metaLabel.text = when.length > 0 ? [NSString stringWithFormat:@"%@ · %@", reason, when] : reason;
    self.metaLabel.textColor = GHSecondaryTextColor();

    self.unreadDotView.hidden = !unread;
    self.unreadDotView.image = unread ? [GHIconRenderer filledCircleWithColor:GHAccentColor() size:kNoteDotSize] : nil;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat textWidth = width - kNoteTextLeft - kNoteMargin - kNoteDotSize - 6;
    CGFloat y = 10;

    self.typeIconView.frame = CGRectMake(kNoteMargin, y + 1, kNoteIconSize, kNoteIconSize);
    self.repoLabel.frame = CGRectMake(kNoteTextLeft, y, textWidth, 17);
    y += 17 + 3;

    CGFloat titleHeight = [GHNotificationCell titleHeightForText:self.titleLabel.text width:textWidth];
    self.titleLabel.frame = CGRectMake(kNoteTextLeft, y, textWidth, titleHeight);
    y += titleHeight + 4;

    self.metaLabel.frame = CGRectMake(kNoteTextLeft, y, textWidth, 16);
    self.unreadDotView.frame = CGRectMake(width - kNoteMargin - kNoteDotSize, 14, kNoteDotSize, kNoteDotSize);
}

@end

@interface NotificationsViewController ()
@property (nonatomic, strong) NSMutableArray *notifications;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@property (nonatomic, strong) GHListPager *pager;
@property (nonatomic, assign) BOOL showingAll;
@property (nonatomic, assign) BOOL loadAttempted;
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, assign) NSUInteger loadGeneration;
@property (nonatomic, assign) BOOL applicationActive;
@property (nonatomic, assign) BOOL notificationsVisible;
@property (nonatomic, assign) NSUInteger notificationPollGeneration;
@property (nonatomic, assign) BOOL hasLoadedOnce;
@property (nonatomic, assign) NSTimeInterval lastReloadTime;
@property (nonatomic, copy) NSString *lastLoadedAuthKey;
@end

@implementation NotificationsViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = GHL(@"Уведомления");
        _notifications = [NSMutableArray array];
        UIApplication *app = [UIApplication sharedApplication];
        _applicationActive = ![app respondsToSelector:@selector(applicationState)] || app.applicationState == UIApplicationStateActive;
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(handleAppWillEnterForeground)
                      name:kGHAppWillEnterForegroundNotification object:nil];
        [center addObserver:self selector:@selector(handleAppDidBecomeActive)
                      name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:self selector:@selector(handleAppWillResignActive)
                      name:UIApplicationWillResignActiveNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView gh_registerCellClass:[GHNotificationCell class] forCellReuseIdentifier:kNotificationCellID];
    [self.tableView gh_registerCellClass:[UITableViewCell class] forCellReuseIdentifier:kNotificationEmptyCellID];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    self.spinner.hidesWhenStopped = YES;
    if (!self.pushedOntoStack) self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    }

    __weak typeof(self) weakSelf = self;
    self.pager = [[GHListPager alloc] initWithTableView:self.tableView
                                                 loader:^(NSInteger page, GHJSONCompletionBlock completion) {
        [[GHAPIClient sharedClient] notificationsShowingAll:weakSelf.showingAll page:page completion:completion];
    } appender:^(NSArray *items) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.notifications addObjectsFromArray:items];
        [strongSelf.tableView reloadData];
    }];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleLanguageDidChange)
                                                  name:kGHLanguageDidChangeNotification
                                                object:nil];
    [self applyTheme];
    [self updateHeader];
}

- (void)handlePullToRefresh {
    [[GHAPIClient sharedClient] clearMemoryCache];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.notificationsVisible = YES;
    [self updateHeader];
    NSString *authKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    BOOL shouldReload = !self.hasLoadedOnce
        || ![authKey isEqualToString:self.lastLoadedAuthKey]
        || ([NSDate timeIntervalSinceReferenceDate] - self.lastReloadTime) > 30.0;
    if (shouldReload) {
        [self reload];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.notificationsVisible = NO;
}

- (void)updateMarkAllReadButton {
    UIBarButtonItem *button = GHMakeThemedTextBarButton(GHL(@"Прочитать все"), self, @selector(markAllRead));
    self.navigationItem.rightBarButtonItem = button;
    [self setMarkAllReadEnabled:[GHAuthManager sharedManager].isAuthenticated];
}

- (void)setMarkAllReadEnabled:(BOOL)enabled {
    UIBarButtonItem *item = self.navigationItem.rightBarButtonItem;
    item.enabled = enabled;
    [(UIButton *)item.customView setEnabled:enabled];
}

- (void)applyTheme {
    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();
    self.tableView.separatorStyle = GHUsesLegacyLook() ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self updateMarkAllReadButton];
    if (self.filterControl) GHStyleSegmentedControl(self.filterControl);
    [self.tableView reloadData];
}

- (void)handleLanguageDidChange {
    self.title = GHL(@"Уведомления");
    [self updateMarkAllReadButton];
    self.filterControl = nil;
    [self updateHeader];
    [self.tableView reloadData];
}

- (void)handleAppWillEnterForeground {
    if (self.notificationsVisible) {
        [self reload];
    } else {
        [self refreshUnreadBadge];
    }
}

- (void)handleAppDidBecomeActive {
    self.applicationActive = YES;
    [self scheduleNotificationPoll];
}

- (void)handleAppWillResignActive {
    self.applicationActive = NO;
    self.notificationPollGeneration++;
}

- (void)scheduleNotificationPoll {
    if (!self.applicationActive || ![GHAuthManager sharedManager].isAuthenticated) return;
    NSUInteger generation = ++self.notificationPollGeneration;
    NSTimeInterval interval = [GHAPIClient sharedClient].notificationPollInterval;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf.applicationActive || strongSelf.notificationPollGeneration != generation) return;
        if (strongSelf.notificationsVisible && strongSelf.notifications.count < GHAPIListPageSize && !strongSelf.spinner.isAnimating) {
            [strongSelf reload];
        } else {
            [strongSelf refreshUnreadBadge];
        }
    });
}

- (void)updateHeader {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : 320;
    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self setMarkAllReadEnabled:NO];
        self.tableView.tableHeaderView = GHSignInPlaceholderView(GHL(@"Войдите в аккаунт, чтобы видеть уведомления"),
                                                                 width, self, @selector(openSettings));
        return;
    }
    [self setMarkAllReadEnabled:YES];

    if (self.filterControl == nil) {
        self.filterControl = [[UISegmentedControl alloc] initWithItems:@[GHL(@"Непрочитанные"), GHL(@"Все")]];
        self.filterControl.selectedSegmentIndex = self.showingAll ? 1 : 0;
        [self.filterControl addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
        GHStyleSegmentedControl(self.filterControl);
    }
    if (self.filterControl.superview == self.tableView.tableHeaderView && self.filterControl.superview.bounds.size.width == width) return;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 46)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.filterControl.frame = CGRectMake(10, 8, width - 20, 30);
    self.filterControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:self.filterControl];
    self.tableView.tableHeaderView = header;
}

- (void)openSettings {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    [self.navigationController pushViewController:settingsVC animated:YES];
}

- (void)filterChanged {
    self.showingAll = self.filterControl.selectedSegmentIndex == 1;
    [self.notifications removeAllObjects];
    self.loadAttempted = NO;
    [self.tableView reloadData];
    [self reload];
}

- (void)endRefreshing {
    if (GHPullToRefreshAvailable()) {
        [self.refreshControl endRefreshing];
    } else {
        [self.gh_legacyRefreshControl endRefreshing];
    }
}

- (void)reload {
    self.hasLoadedOnce = YES;
    self.lastReloadTime = [NSDate timeIntervalSinceReferenceDate];
    self.lastLoadedAuthKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self.notifications removeAllObjects];
        [self.pager resetWithFirstPage:@[]];
        [self.tableView reloadData];
        [self endRefreshing];
        [self setBadgeCount:0 more:NO];
        return;
    }

    [self.spinner startAnimating];
    NSUInteger generation = ++self.loadGeneration;
    BOOL showingAll = self.showingAll;
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] notificationsShowingAll:showingAll page:1 completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.loadGeneration != generation) return;
        [strongSelf.spinner stopAnimating];
        [strongSelf endRefreshing];
        strongSelf.loadAttempted = YES;
        [strongSelf scheduleNotificationPoll];

        if (error || ![jsonObject isKindOfClass:[NSArray class]]) {
            strongSelf.errorMessage = [strongSelf messageForError:error];
            [strongSelf.notifications removeAllObjects];
            [strongSelf.pager resetWithFirstPage:@[]];
            [strongSelf.tableView reloadData];
            return;
        }
        strongSelf.errorMessage = nil;
        [strongSelf.notifications removeAllObjects];
        [strongSelf.notifications addObjectsFromArray:jsonObject];
        [strongSelf.pager resetWithFirstPage:jsonObject];
        [strongSelf.tableView reloadData];
        if (!showingAll) {
            [strongSelf setBadgeCount:[(NSArray *)jsonObject count] more:strongSelf.pager.hasMore];
        }
    }];
}

- (NSString *)messageForError:(NSError *)error {
    if ([error.userInfo[@"GHRateLimited"] boolValue]) return error.localizedDescription;
    if (error.code == 401 || error.code == 403 || error.code == 404) {
        return GHL(@"Нет доступа к уведомлениям. Выйдите и войдите снова или добавьте токену право «notifications».");
    }
    return error.localizedDescription ?: GHL(@"Не удалось загрузить уведомления.");
}

- (void)refreshUnreadBadge {
    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self setBadgeCount:0 more:NO];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] notificationsShowingAll:NO page:1 completion:^(id jsonObject, NSError *error) {
        [weakSelf scheduleNotificationPoll];
        if (error || ![jsonObject isKindOfClass:[NSArray class]]) return;
        NSUInteger count = [(NSArray *)jsonObject count];
        [weakSelf setBadgeCount:count more:(NSInteger)count >= GHAPIListPageSize];
    }];
}

- (void)setBadgeCount:(NSUInteger)count more:(BOOL)more {
    UITabBarItem *item = self.tabBarItem;
    item.badgeValue = count == 0 ? nil
        : [NSString stringWithFormat:(more ? @"%lu+" : @"%lu"), (unsigned long)count];
}

- (void)decrementBadge {
    UITabBarItem *item = self.tabBarItem;
    NSString *value = item.badgeValue;
    if (value.length == 0 || [value hasSuffix:@"+"]) return;
    NSInteger count = value.integerValue - 1;
    item.badgeValue = count > 0 ? [NSString stringWithFormat:@"%ld", (long)count] : nil;
}

- (void)markAllRead {
    if (![GHAuthManager sharedManager].isAuthenticated) return;
    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] markAllNotificationsReadWithCompletion:^(NSInteger statusCode, NSString *message, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.spinner stopAnimating];
        if (error || statusCode >= 400) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка")
                                                             message:message ?: error.localizedDescription ?: [strongSelf messageForError:error]
                                                            delegate:nil
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:nil];
            [alert show];
            return;
        }
        [strongSelf setBadgeCount:0 more:NO];
        [strongSelf reload];
    }];
}

- (void)markNotificationRead:(NSDictionary *)note atIndex:(NSUInteger)index {
    BOOL unread = [note[@"unread"] respondsToSelector:@selector(boolValue)] && [note[@"unread"] boolValue];
    NSString *threadID = [note[@"id"] description];
    if (!unread || threadID.length == 0) return;

    NSMutableDictionary *updated = [note mutableCopy];
    updated[@"unread"] = @NO;
    if (index < self.notifications.count) self.notifications[index] = updated;
    [self decrementBadge];
    [[GHAPIClient sharedClient] markNotificationThreadRead:threadID completion:nil];
}

- (NSURL *)webURLForNotification:(NSDictionary *)note {
    NSDictionary *subject = GHNoteDict(note[@"subject"]);
    NSDictionary *repository = GHNoteDict(note[@"repository"]);
    NSString *repoURL = GHNoteString(repository[@"html_url"]);
    NSString *apiURL = GHNoteString(subject[@"url"]);
    NSString *type = GHNoteString(subject[@"type"]);

    if (apiURL.length > 0) {
        NSString *path = [NSURL URLWithString:apiURL].path;
        if ([path hasPrefix:@"/repos/"]) {
            path = [path substringFromIndex:[@"/repos" length]];
            path = [path stringByReplacingOccurrencesOfString:@"/pulls/" withString:@"/pull/"];
            path = [path stringByReplacingOccurrencesOfString:@"/commits/" withString:@"/commit/"];
            return [NSURL URLWithString:[@"https://github.com" stringByAppendingString:path]];
        }
    }
    if (repoURL.length == 0) return nil;
    if ([type isEqualToString:@"CheckSuite"] || [type isEqualToString:@"WorkflowRun"]) {
        return [NSURL URLWithString:[repoURL stringByAppendingString:@"/actions"]];
    }
    if ([type isEqualToString:@"Discussion"]) {
        return [NSURL URLWithString:[repoURL stringByAppendingString:@"/discussions"]];
    }
    return [NSURL URLWithString:repoURL];
}

- (void)openReleaseForNotification:(NSDictionary *)note {
    NSDictionary *repository = GHNoteDict(note[@"repository"]);
    NSString *owner = GHNoteString(GHNoteDict(repository[@"owner"])[@"login"]);
    NSString *repo = GHNoteString(repository[@"name"]);
    NSString *apiURL = GHNoteString(GHNoteDict(note[@"subject"])[@"url"]);
    long long releaseID = [[apiURL lastPathComponent] longLongValue];
    if (owner.length == 0 || repo.length == 0 || releaseID <= 0) {
        [self openURL:[self webURLForNotification:note]];
        return;
    }

    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] releaseForOwner:owner repo:repo releaseID:releaseID completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.spinner stopAnimating];
        if (strongSelf == nil) return;
        if (![jsonObject isKindOfClass:[NSDictionary class]]) {
            [strongSelf openURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/%@/releases", owner, repo]]];
            return;
        }
        ReleaseDetailViewController *releaseVC = [[ReleaseDetailViewController alloc] init];
        releaseVC.releaseInfo = jsonObject;
        releaseVC.ownerLogin = owner;
        releaseVC.repoName = repo;
        [strongSelf.navigationController pushViewController:releaseVC animated:YES];
    }];
}

- (void)openURL:(NSURL *)url {
    if (url == nil) return;
    if ([GHURLRouter routeGitHubURL:url fromViewController:self]) return;
    [[UIApplication sharedApplication] openURL:url];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (![GHAuthManager sharedManager].isAuthenticated) return 0;
    return MAX(self.notifications.count, 1);
}

- (NSString *)emptyText {
    if (!self.loadAttempted) return GHL(@"Загрузка…");
    if (self.errorMessage.length > 0) return self.errorMessage;
    return self.showingAll ? GHL(@"Уведомлений нет") : GHL(@"Всё прочитано");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.notifications.count == 0) {
        UITableViewCell *cell = [tableView gh_dequeueCellWithIdentifier:kNotificationEmptyCellID forIndexPath:indexPath];
        cell.backgroundColor = GHCellBackgroundColor();
        BOOL done = self.loadAttempted && self.errorMessage.length == 0;
        GHConfigureEmptyStateCell(cell, done ? [GHIconRenderer bellIconWithColor:GHSecondaryTextColor() size:64] : nil, [self emptyText]);
        return cell;
    }
    GHNotificationCell *cell = [tableView gh_dequeueCellWithIdentifier:kNotificationCellID forIndexPath:indexPath];
    cell.backgroundColor = GHCellBackgroundColor();
    [cell configureWithNotification:self.notifications[indexPath.row]];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.notifications.count == 0) return GHEmptyStateRowHeight(tableView);
    return [GHNotificationCell heightForNotification:self.notifications[indexPath.row] width:tableView.bounds.size.width];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.notifications.count > 0) GHStyleLegacyListRow(cell);
    [self.pager loadMoreIfNeededForRow:indexPath.row ofCount:self.notifications.count];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.notifications.count) return;

    NSDictionary *note = self.notifications[indexPath.row];
    [self markNotificationRead:note atIndex:indexPath.row];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];

    if ([GHNoteString(GHNoteDict(note[@"subject"])[@"type"]) isEqualToString:@"Release"]) {
        [self openReleaseForNotification:note];
        return;
    }
    [self openURL:[self webURLForNotification:note]];
}

@end
