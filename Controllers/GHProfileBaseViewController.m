#import "GHProfileBaseViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHIconRenderer.h"
#import "GHURLRouter.h"
#import "GHProfileHeaderView.h"
#import "GHPinnedReposCell.h"
#import "GHContributionsCell.h"
#import "RepoOverviewViewController.h"
#import "ProfileRepoListViewController.h"
#import "GHUserListViewController.h"
#import "StarredReposViewController.h"
#import "GistViewControllers.h"
#import "GHMarkdownRenderer.h"
#import "GHLegacySVGURLProtocol.h"
#import "ReadmeViewController.h"
#import "AppDelegate.h"

static NSString * const kGHProfilePinnedCellID = @"GHProfilePinnedCell";
static NSString * const kGHProfileMenuCellID = @"GHProfileMenuCell";
static NSString * const kGHProfileGraphCellID = @"GHProfileGraphCell";
static NSString * const kGHProfileActivityCellID = @"GHProfileActivityCell";

typedef NS_ENUM(NSInteger, GHProfileSectionKind) {
    GHProfileSectionReadme = 0,
    GHProfileSectionPinned,
    GHProfileSectionMenu,
    GHProfileSectionGraph,
    GHProfileSectionActivity
};

static BOOL GHProfileRussian(void) {
    return [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
}

// "3 commits" / "3 коммита": English has two forms, Russian three.
static NSString *GHProfileCount(NSInteger count, NSString *enOne, NSString *enMany, NSString *ruOne, NSString *ruFew, NSString *ruMany) {
    NSString *word;
    if (GHProfileRussian()) {
        NSInteger tens = labs(count) % 100, ones = labs(count) % 10;
        if (tens >= 11 && tens <= 14) word = ruMany;
        else if (ones == 1) word = ruOne;
        else if (ones >= 2 && ones <= 4) word = ruFew;
        else word = ruMany;
    } else {
        word = labs(count) == 1 ? enOne : enMany;
    }
    return [NSString stringWithFormat:@"%ld %@", (long)count, word];
}

typedef NS_ENUM(NSInteger, GHProfileMenuRow) {
    GHProfileMenuRowRepositories = 0,
    GHProfileMenuRowOrganizations,
    GHProfileMenuRowStarred,
    GHProfileMenuRowGists,
    GHProfileMenuRowCount
};

@interface GHProfileBaseViewController () <UIWebViewDelegate>
@property (nonatomic, copy) NSString *extrasLogin;
@property (nonatomic, copy) NSString *readmeLogin;
@property (nonatomic, assign) NSUInteger readmeGeneration;
@property (nonatomic, copy) NSString *readmeBody;
@property (nonatomic, copy) NSString *readmePreviewBody;
@property (nonatomic, assign) BOOL readmePreviewSuspended;
@property (nonatomic, strong) NSURL *readmeBaseURL;
@property (nonatomic, strong) UIWebView *readmePreview;
@property (nonatomic, assign) CGFloat readmePreviewWidth;
@property (nonatomic, assign) CGFloat readmePreviewHeight;
@property (nonatomic, copy) NSArray *contributionWeeks;
@property (nonatomic, assign) NSInteger contributionTotal;
@property (nonatomic, copy) NSArray *activityItems;
@property (nonatomic, assign) NSInteger activityMonth;
@property (nonatomic, assign) NSInteger activityYear;
@property (nonatomic, assign) NSUInteger starredCountGeneration;
@end

@implementation GHProfileBaseViewController

- (id)init {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _repos = [NSMutableArray array];
        _pinnedRepos = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.hidesWhenStopped = YES;

    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(refreshProfile) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(refreshProfile) forControlEvents:UIControlEventValueChanged];
    }

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(unloadReadmePreview) name:kGHAppDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(resumeReadmePreview) name:kGHAppWillEnterForegroundNotification object:nil];

    self.headerView = [[GHProfileHeaderView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 10)];
    __weak typeof(self) weakSelf = self;
    self.headerView.onFollowersTapped = ^{
        [weakSelf pushUserListShowingFollowers:YES];
    };
    self.headerView.onFollowingTapped = ^{
        [weakSelf pushUserListShowingFollowers:NO];
    };
    self.headerView.onLinkTapped = ^(NSURL *url) {
        [weakSelf openLink:url];
    };

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleLanguageDidChange)
                                                  name:kGHLanguageDidChangeNotification
                                                object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.readmePreviewSuspended = NO;
    if (self.readmePreviewBody.length > 0 && !self.readmePreview) [self.tableView reloadData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.readmePreviewSuspended = YES;
    [self unloadReadmePreview];
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    [self unloadReadmePreview];
}

- (void)resumeReadmePreview {
    if (!self.isViewLoaded || !self.view.window || self.readmePreviewSuspended || !self.readmePreviewBody.length) return;
    [self.tableView reloadData];
}

- (void)dealloc {
    GHDisposeWebView(_readmePreview);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSString *)profileLogin {
    id login = [self.userInfo objectForKey:@"login"];
    return [login isKindOfClass:[NSString class]] ? login : nil;
}

- (NSString *)starredViewedLogin {
    return nil;
}

- (BOOL)showsProfileContent {
    return YES;
}

- (void)reload {
}

- (void)handleLanguageDidChange {
    [self refreshHeader];
    [self.tableView reloadData];
}

- (void)applyTheme {
    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self.headerView applyTheme];
    [self.readmePreview stringByEvaluatingJavaScriptFromString:[GHMarkdownRenderer themeToggleScriptForDarkModeEnabled:[GHThemeManager sharedManager].darkModeEnabled]];
    [self refreshHeader];
    [self.tableView reloadData];
}

- (void)refreshHeader {
    if (![self showsProfileContent]) return;

    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : 320;
    [self loadProfileExtrasIfNeeded];
    [self loadProfileReadmeIfNeeded];
    [self.headerView configureWithUserInfo:self.userInfo fallbackLogin:[self profileLogin] loading:self.headerLoading];
    GHEngraveTextInView(self.headerView);
    CGFloat height = [self.headerView heightForWidth:width];
    self.headerView.frame = CGRectMake(0, 0, width, height);
    [self.headerView setNeedsLayout];
    self.tableView.tableHeaderView = self.headerView;
}

- (void)loadProfileExtrasIfNeeded {
    NSString *login = [self profileLogin];
    if (self.userInfo == nil || login.length == 0 || [login isEqualToString:self.extrasLogin]) return;
    self.extrasLogin = login;
    self.headerView.socialAccounts = nil;
    self.headerView.statusInfo = nil;
    self.contributionWeeks = nil;
    self.activityItems = nil;
    [self fetchContributionsForLogin:login];

    NSString *escaped = [[login stringByReplacingOccurrencesOfString:@"\\" withString:@""] stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *currentLogin = [GHAuthManager sharedManager].currentUserLogin;
    BOOL isSelf = currentLogin.length > 0 && [currentLogin caseInsensitiveCompare:login] == NSOrderedSame;
    NSString *owner = isSelf ? @"viewer" : [NSString stringWithFormat:@"user(login:\"%@\")", escaped];
    NSString *statusQuery = [NSString stringWithFormat:@"{u:%@{status{emojiHTML message indicatesLimitedAvailability}}}", owner];
    NSString *socialQuery = [NSString stringWithFormat:@"{u:user(login:\"%@\"){socialAccounts(first:10){nodes{provider displayName url}}}}", escaped];

    __weak typeof(self) weakSelf = self;
    __block BOOL retriedStatus = NO;
    __block BOOL retriedSocial = NO;
    __block void (^fetchExtra)(BOOL);
    void (^handle)(id, NSError *, BOOL) = ^(id jsonObject, NSError *error, BOOL status) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![login isEqualToString:[strongSelf profileLogin]]) return;
        if (error) {
            BOOL shouldRetry = status ? !retriedStatus : !retriedSocial;
            if (shouldRetry) {
                if (status) retriedStatus = YES; else retriedSocial = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) retrySelf = weakSelf;
                    if (!retrySelf || ![login isEqualToString:[retrySelf profileLogin]]) return;
                    fetchExtra(status);
                });
            } else if ([strongSelf.extrasLogin isEqualToString:login]) {
                strongSelf.extrasLogin = nil;
            }
            return;
        }
        NSDictionary *root = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject : nil;
        NSDictionary *data = [root[@"data"] isKindOfClass:[NSDictionary class]] ? root[@"data"] : root;
        NSDictionary *user = [data[@"u"] isKindOfClass:[NSDictionary class]] ? data[@"u"] : nil;
        if (user == nil) return;
        if (status) {
            strongSelf.headerView.statusInfo = [user[@"status"] isKindOfClass:[NSDictionary class]] ? user[@"status"] : nil;
        } else {
            NSDictionary *social = [user[@"socialAccounts"] isKindOfClass:[NSDictionary class]] ? user[@"socialAccounts"] : nil;
            strongSelf.headerView.socialAccounts = [social[@"nodes"] isKindOfClass:[NSArray class]] ? social[@"nodes"] : nil;
        }
        [strongSelf refreshHeader];
    };
    fetchExtra = ^(BOOL status) {
        [[GHAPIClient sharedClient] graphQLQuery:(status ? statusQuery : socialQuery) completion:^(id jsonObject, NSError *error) {
            handle(jsonObject, error, status);
        }];
    };
    fetchExtra(YES);
    fetchExtra(NO);
}

- (void)fetchContributionsForLogin:(NSString *)login {
    NSString *escaped = [[login stringByReplacingOccurrencesOfString:@"\\" withString:@""] stringByReplacingOccurrencesOfString:@"\"" withString:@""];

    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSGregorianCalendar];
    calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDateComponents *today = [calendar components:NSYearCalendarUnit | NSMonthCalendarUnit fromDate:[NSDate date]];
    NSInteger year = today.year, month = today.month;
    NSString *monthStart = [NSString stringWithFormat:@"%04ld-%02ld-01T00:00:00Z", (long)year, (long)month];

    NSString *query = [NSString stringWithFormat:
        @"{u:user(login:\"%@\"){"
         "y:contributionsCollection{contributionCalendar{totalContributions weeks{firstDay contributionDays{contributionLevel weekday}}}}"
         "m:contributionsCollection(from:\"%@\"){restrictedContributionsCount totalCommitContributions totalRepositoriesWithContributedCommits "
         "totalIssueContributions totalPullRequestContributions totalPullRequestReviewContributions totalRepositoryContributions "
         "commitContributionsByRepository(maxRepositories:10){repository{nameWithOwner} contributions{totalCount}}}"
         "}}", escaped, monthStart];

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] graphQLQuery:query completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![login isEqualToString:[strongSelf profileLogin]]) return;
        NSDictionary *data = [strongSelf dictionaryIn:jsonObject forKey:@"data"] ?: ([jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject : nil);
        NSDictionary *user = [strongSelf dictionaryIn:data forKey:@"u"];
        NSDictionary *calendarInfo = [strongSelf dictionaryIn:[strongSelf dictionaryIn:user forKey:@"y"] forKey:@"contributionCalendar"];
        id weeks = calendarInfo[@"weeks"];
        if (error || ![weeks isKindOfClass:[NSArray class]] || [weeks count] == 0) {
            // GraphQL needs a token; the public profile page has the same calendar.
            [strongSelf fetchPublicContributionsForLogin:login];
            return;
        }

        strongSelf.contributionWeeks = weeks;
        strongSelf.contributionTotal = [[strongSelf numberIn:calendarInfo forKey:@"totalContributions"] integerValue];
        strongSelf.activityYear = year;
        strongSelf.activityMonth = month;
        strongSelf.activityItems = [strongSelf activityItemsFromCollection:[strongSelf dictionaryIn:user forKey:@"m"]];
        [strongSelf.tableView reloadData];
    }];
}

- (void)fetchPublicContributionsForLogin:(NSString *)login {
    NSString *encoded = [login stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/users/%@/contributions", encoded]];
    if (url == nil) return;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 9_3_6 like Mac OS X) AppleWebKit/601.1" forHTTPHeaderField:@"User-Agent"];
    [request setTimeoutInterval:15.0];

    __weak typeof(self) weakSelf = self;
    [NSURLConnection sendAsynchronousRequest:request
                                       queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError || data.length == 0) return;
        if ([response isKindOfClass:[NSHTTPURLResponse class]] && [(NSHTTPURLResponse *)response statusCode] != 200) return;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            NSInteger total = 0;
            NSArray *weeks = [GHProfileBaseViewController contributionWeeksFromHTML:html total:&total];
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || weeks.count == 0 || ![login isEqualToString:[strongSelf profileLogin]]) return;
                strongSelf.contributionWeeks = weeks;
                strongSelf.contributionTotal = total;
                strongSelf.activityItems = nil;
                [strongSelf.tableView reloadData];
            });
        });
    }];
}

static NSString *GHProfileAttribute(NSString *tag, NSString *prefix) {
    NSRange start = [tag rangeOfString:prefix];
    if (start.location == NSNotFound) return nil;
    NSUInteger from = NSMaxRange(start);
    NSRange end = [tag rangeOfString:@"\"" options:0 range:NSMakeRange(from, tag.length - from)];
    if (end.location == NSNotFound) return nil;
    return [tag substringWithRange:NSMakeRange(from, end.location - from)];
}

// Each day is a <td data-ix="week" data-date="YYYY-MM-DD" id="contribution-day-component-weekday-week" data-level="0..4">.
+ (NSArray *)contributionWeeksFromHTML:(NSString *)html total:(NSInteger *)total {
    if (html.length == 0) return nil;

    NSRange heading = [html rangeOfString:@"js-contribution-activity-description"];
    if (heading.location != NSNotFound && total != NULL) {
        NSScanner *scanner = [NSScanner scannerWithString:html];
        scanner.scanLocation = NSMaxRange(heading);
        [scanner scanUpToString:@">" intoString:NULL];
        [scanner scanString:@">" intoString:NULL];
        NSString *digits = nil;
        if ([scanner scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789,"] intoString:&digits]) {
            *total = [[digits stringByReplacingOccurrencesOfString:@"," withString:@""] integerValue];
        }
    }

    NSMutableDictionary *byWeek = [NSMutableDictionary dictionary];
    NSArray *pieces = [html componentsSeparatedByString:@"<td "];
    for (NSUInteger i = 1; i < pieces.count; i++) {
        NSString *piece = pieces[i];
        NSRange close = [piece rangeOfString:@">"];
        if (close.location == NSNotFound) continue;
        NSString *tag = [piece substringToIndex:close.location];
        NSString *date = GHProfileAttribute(tag, @"data-date=\"");
        NSString *week = GHProfileAttribute(tag, @"data-ix=\"");
        NSString *level = GHProfileAttribute(tag, @"data-level=\"");
        NSString *component = GHProfileAttribute(tag, @"contribution-day-component-");
        if (date.length != 10 || week.length == 0 || component.length == 0) continue;

        NSNumber *key = @([week integerValue]);
        NSMutableDictionary *entry = byWeek[key];
        if (entry == nil) {
            entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:date, @"firstDay", [NSMutableArray array], @"contributionDays", nil];
            byWeek[key] = entry;
        }
        if ([date compare:entry[@"firstDay"]] == NSOrderedAscending) entry[@"firstDay"] = date;
        [entry[@"contributionDays"] addObject:@{@"contributionLevel": @([level integerValue]), @"weekday": @([component integerValue])}];
    }

    NSMutableArray *weeks = [NSMutableArray array];
    for (NSNumber *key in [[byWeek allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        [weeks addObject:byWeek[key]];
    }
    return weeks;
}

- (NSArray *)activityItemsFromCollection:(NSDictionary *)collection {
    NSMutableArray *items = [NSMutableArray array];
    BOOL russian = GHProfileRussian();

    NSInteger commits = [[self numberIn:collection forKey:@"totalCommitContributions"] integerValue];
    NSInteger commitRepos = [[self numberIn:collection forKey:@"totalRepositoriesWithContributedCommits"] integerValue];
    if (commits > 0) {
        NSString *commitText = GHProfileCount(commits, @"commit", @"commits", @"коммит", @"коммита", @"коммитов");
        NSString *repoText = GHProfileCount(commitRepos, @"repository", @"repositories", @"репозитории", @"репозиториях", @"репозиториях");
        [items addObject:@{@"icon": @"commit",
                           @"text": [NSString stringWithFormat:(russian ? @"%@ в %@" : @"Created %@ in %@"), commitText, repoText]}];
        id byRepo = collection[@"commitContributionsByRepository"];
        if ([byRepo isKindOfClass:[NSArray class]]) {
            for (id entry in byRepo) {
                NSString *name = [self stringIn:[self dictionaryIn:entry forKey:@"repository"] forKey:@"nameWithOwner"];
                NSInteger count = [[self numberIn:[self dictionaryIn:entry forKey:@"contributions"] forKey:@"totalCount"] integerValue];
                if (name.length == 0) continue;
                [items addObject:@{@"icon": @"repo", @"text": name, @"repo": name,
                                   @"detail": GHProfileCount(count, @"commit", @"commits", @"коммит", @"коммита", @"коммитов")}];
            }
        }
    }

    NSInteger created = [[self numberIn:collection forKey:@"totalRepositoryContributions"] integerValue];
    if (created > 0) {
        NSString *text = GHProfileCount(created, @"repository", @"repositories", @"репозиторий", @"репозитория", @"репозиториев");
        [items addObject:@{@"icon": @"repo", @"text": [NSString stringWithFormat:(russian ? @"Создано: %@" : @"Created %@"), text]}];
    }
    NSInteger pulls = [[self numberIn:collection forKey:@"totalPullRequestContributions"] integerValue];
    if (pulls > 0) {
        NSString *text = GHProfileCount(pulls, @"pull request", @"pull requests", @"pull request", @"pull request'а", @"pull request'ов");
        [items addObject:@{@"icon": @"pull", @"text": [NSString stringWithFormat:(russian ? @"Открыто: %@" : @"Opened %@"), text]}];
    }
    NSInteger issues = [[self numberIn:collection forKey:@"totalIssueContributions"] integerValue];
    if (issues > 0) {
        NSString *text = GHProfileCount(issues, @"issue", @"issues", @"issue", @"issue", @"issue");
        [items addObject:@{@"icon": @"issue", @"text": [NSString stringWithFormat:(russian ? @"Открыто: %@" : @"Opened %@"), text]}];
    }
    NSInteger reviews = [[self numberIn:collection forKey:@"totalPullRequestReviewContributions"] integerValue];
    if (reviews > 0) {
        NSString *text = GHProfileCount(reviews, @"pull request", @"pull requests", @"pull request", @"pull request'а", @"pull request'ов");
        [items addObject:@{@"icon": @"review", @"text": [NSString stringWithFormat:(russian ? @"Проверено: %@" : @"Reviewed %@"), text]}];
    }
    NSInteger restricted = [[self numberIn:collection forKey:@"restrictedContributionsCount"] integerValue];
    if (restricted > 0) {
        NSString *text = GHProfileCount(restricted, @"contribution", @"contributions", @"вклад", @"вклада", @"вкладов");
        [items addObject:@{@"icon": @"private",
                           @"text": [NSString stringWithFormat:(russian ? @"%@ в приватных репозиториях" : @"%@ in private repositories"), text]}];
    }
    if (items.count == 0) {
        [items addObject:@{@"icon": @"none", @"text": russian ? @"В этом месяце активности нет" : @"No activity this month"}];
    }
    return items;
}

- (NSString *)activityMonthTitle {
    NSArray *names = GHProfileRussian()
        ? @[@"Январь", @"Февраль", @"Март", @"Апрель", @"Май", @"Июнь", @"Июль", @"Август", @"Сентябрь", @"Октябрь", @"Ноябрь", @"Декабрь"]
        : @[@"January", @"February", @"March", @"April", @"May", @"June", @"July", @"August", @"September", @"October", @"November", @"December"];
    if (self.activityMonth < 1 || self.activityMonth > 12) return @"";
    return [NSString stringWithFormat:@"%@ %ld", names[self.activityMonth - 1], (long)self.activityYear];
}

- (UIImage *)activityIconForKind:(NSString *)kind {
    BOOL legacy = GHUsesLegacyLook();
    NSString *key = legacy ? [@"profile-activity-" stringByAppendingString:kind ?: @"none"] : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        UIColor *color = legacy ? [UIColor whiteColor] : GHSecondaryTextColor();
        CGFloat size = legacy ? 16 : 20;
        UIImage *glyph;
        NSString *tileColor;
        if ([kind isEqualToString:@"commit"]) {
            glyph = [GHIconRenderer commitIconWithColor:color size:size];
            tileColor = @"5B6874";
        } else if ([kind isEqualToString:@"repo"]) {
            glyph = [GHIconRenderer repoIconWithColor:color size:size];
            tileColor = @"545C66";
        } else if ([kind isEqualToString:@"pull"]) {
            glyph = [GHIconRenderer pullRequestIconWithColor:color size:size];
            tileColor = @"69518D";
        } else if ([kind isEqualToString:@"issue"]) {
            glyph = [GHIconRenderer issueOpenIconWithColor:color size:size];
            tileColor = @"8F602F";
        } else if ([kind isEqualToString:@"review"]) {
            glyph = [GHIconRenderer commentIconWithColor:color size:size];
            tileColor = @"447680";
        } else if ([kind isEqualToString:@"private"]) {
            glyph = [GHIconRenderer keyIconWithColor:color size:size];
            tileColor = @"806238";
        } else {
            glyph = [GHIconRenderer calendarIconWithColor:color size:size];
            tileColor = @"74777B";
        }
        return legacy ? [GHIconRenderer tileWithIcon:glyph backgroundColor:[GHIconRenderer colorFromHexString:tileColor] size:26]
                      : glyph;
    }];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (![self showsProfileContent] || self.tableView.tableHeaderView != self.headerView) return;
    CGFloat width = self.tableView.bounds.size.width;
    CGFloat previousWidth = self.headerView.frame.size.width;
    if (fabs(previousWidth - width) > 0.5) {
        [self refreshHeader];
        if (GHLegacyGroupedInset(previousWidth) != GHLegacyGroupedInset(width)) [self.tableView reloadData];
        UIView *content = self.readmePreview.superview;
        if (content.window) {
            for (UITableViewCell *cell in self.tableView.visibleCells) {
                if (cell.contentView == content) [self attachReadmePreviewToCell:cell];
            }
        }
    }
}

- (void)endRefreshing {
    if (GHPullToRefreshAvailable()) {
        [self.refreshControl endRefreshing];
    } else {
        [self.gh_legacyRefreshControl endRefreshing];
    }
}

- (void)resetProfileData {
    self.userInfo = nil;
    [self clearProfileReadme];
    [self.repos removeAllObjects];
    [self.pinnedRepos removeAllObjects];
    self.starredCount = 0;
    self.starredCountLoaded = NO;
    self.starredCountGeneration++;
    self.organizationsCount = 0;
    self.organizationsCountLoaded = NO;
    self.reposLoaded = NO;
}

- (NSDictionary *)dictionaryIn:(id)container forKey:(NSString *)key {
    id value = [container isKindOfClass:[NSDictionary class]] ? [container objectForKey:key] : nil;
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

- (NSString *)stringIn:(id)container forKey:(NSString *)key {
    id value = [container isKindOfClass:[NSDictionary class]] ? [container objectForKey:key] : nil;
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

- (NSNumber *)numberIn:(id)container forKey:(NSString *)key {
    id value = [container isKindOfClass:[NSDictionary class]] ? [container objectForKey:key] : nil;
    return [value isKindOfClass:[NSNumber class]] ? value : @0;
}

- (NSString *)pinnedItemsSelection {
    return @"pinnedItems(first: 6, types: REPOSITORY) { nodes { "
            "... on Repository { name nameWithOwner description url homepageUrl "
            "stargazerCount forkCount watchers { totalCount } issues(states: OPEN) { totalCount } "
            "hasIssuesEnabled defaultBranchRef { name } updatedAt "
            "primaryLanguage { name } licenseInfo { name } owner { login avatarUrl } } } }";
}

- (void)fetchPinnedReposWithQuery:(NSString *)query rootKey:(NSString *)rootKey {
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] graphQLQuery:query completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        [strongSelf.pinnedRepos removeAllObjects];
        if (!error) {
            NSDictionary *data = [strongSelf dictionaryIn:jsonObject forKey:@"data"];
            NSDictionary *root = [strongSelf dictionaryIn:data forKey:rootKey];
            NSDictionary *pinnedItems = [strongSelf dictionaryIn:root forKey:@"pinnedItems"];
            id nodes = [pinnedItems objectForKey:@"nodes"];
            if ([nodes isKindOfClass:[NSArray class]]) {
                for (id node in nodes) {
                    if ([node isKindOfClass:[NSDictionary class]]) {
                        [strongSelf.pinnedRepos addObject:[strongSelf normalizedRepoFromGraphQLNode:node]];
                    }
                }
            }
        }
        [strongSelf.tableView reloadData];
    }];
}

- (NSDictionary *)normalizedRepoFromGraphQLNode:(NSDictionary *)node {
    NSString *name = [self stringIn:node forKey:@"name"] ?: @"";
    NSString *fullName = [self stringIn:node forKey:@"nameWithOwner"];
    NSDictionary *ownerNode = [self dictionaryIn:node forKey:@"owner"];
    NSString *ownerLogin = [self stringIn:ownerNode forKey:@"login"] ?: @"";
    NSString *ownerAvatar = [self stringIn:ownerNode forKey:@"avatarUrl"];
    NSString *description = [self stringIn:node forKey:@"description"];
    NSString *homepage = [self stringIn:node forKey:@"homepageUrl"];
    NSString *htmlURL = [self stringIn:node forKey:@"url"];
    NSString *defaultBranch = [self stringIn:[self dictionaryIn:node forKey:@"defaultBranchRef"] forKey:@"name"];
    NSString *updatedAt = [self stringIn:node forKey:@"updatedAt"];
    NSString *language = [self stringIn:[self dictionaryIn:node forKey:@"primaryLanguage"] forKey:@"name"];
    NSString *licenseName = [self stringIn:[self dictionaryIn:node forKey:@"licenseInfo"] forKey:@"name"];
    id hasIssuesValue = [node objectForKey:@"hasIssuesEnabled"];

    NSMutableDictionary *owner = [NSMutableDictionary dictionaryWithObject:ownerLogin forKey:@"login"];
    if (ownerAvatar.length > 0) [owner setObject:ownerAvatar forKey:@"avatar_url"];

    NSMutableDictionary *repo = [NSMutableDictionary dictionary];
    [repo setObject:name forKey:@"name"];
    [repo setObject:(fullName.length > 0 ? fullName : [NSString stringWithFormat:@"%@/%@", ownerLogin, name]) forKey:@"full_name"];
    [repo setObject:owner forKey:@"owner"];
    [repo setObject:(description ?: (id)[NSNull null]) forKey:@"description"];
    [repo setObject:(homepage ?: (id)[NSNull null]) forKey:@"homepage"];
    [repo setObject:(htmlURL ?: @"") forKey:@"html_url"];
    [repo setObject:(defaultBranch.length > 0 ? defaultBranch : @"main") forKey:@"default_branch"];
    [repo setObject:(updatedAt ?: @"") forKey:@"updated_at"];
    [repo setObject:(language ?: (id)[NSNull null]) forKey:@"language"];
    [repo setObject:(licenseName.length > 0 ? [NSDictionary dictionaryWithObject:licenseName forKey:@"name"] : (id)[NSNull null]) forKey:@"license"];
    [repo setObject:[self numberIn:node forKey:@"stargazerCount"] forKey:@"stargazers_count"];
    [repo setObject:[self numberIn:node forKey:@"forkCount"] forKey:@"forks_count"];
    [repo setObject:[self numberIn:[self dictionaryIn:node forKey:@"watchers"] forKey:@"totalCount"] forKey:@"watchers_count"];
    [repo setObject:[self numberIn:[self dictionaryIn:node forKey:@"issues"] forKey:@"totalCount"] forKey:@"open_issues_count"];
    [repo setObject:@([hasIssuesValue isKindOfClass:[NSNumber class]] ? [hasIssuesValue boolValue] : YES) forKey:@"has_issues"];
    return repo;
}

- (void)fetchOrganizationsForLogin:(NSString *)login {
    if (login.length == 0) return;
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] organizationsForUser:login completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!error && [jsonObject isKindOfClass:[NSArray class]]) {
            strongSelf.organizationsCount = [(NSArray *)jsonObject count];
            strongSelf.organizationsCountLoaded = YES;
            [strongSelf.tableView reloadData];
        }
    }];
}

- (void)fetchStarredCountForLogin:(NSString *)login {
    NSUInteger generation = ++self.starredCountGeneration;
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] starredCountForUser:login completion:^(id count, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.starredCountGeneration != generation || ![strongSelf showsProfileContent]) return;
        if (error || ![count isKindOfClass:[NSNumber class]]) return;
        strongSelf.starredCount = [count integerValue];
        strongSelf.starredCountLoaded = YES;
        [strongSelf.tableView reloadData];
    }];
}

- (void)handleReposResponse:(id)jsonObject error:(NSError *)error {
    [self.spinner stopAnimating];
    [self endRefreshing];

    if (error) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка")
                                                         message:error.localizedDescription
                                                        delegate:nil
                                               cancelButtonTitle:@"OK"
                                               otherButtonTitles:nil];
        [alert show];
        return;
    }

    [self.repos removeAllObjects];
    if ([jsonObject isKindOfClass:[NSArray class]]) {
        [self.repos addObjectsFromArray:jsonObject];
    }
    self.reposLoaded = YES;
    [self.tableView reloadData];
}

- (GHListPageLoader)repositoriesPageLoader {
    return nil;
}

- (NSString *)repositoriesCountText {
    NSInteger loaded = (NSInteger)self.repos.count;
    if (loaded < GHAPIListPageSize) return [NSString stringWithFormat:@"%ld", (long)loaded];

    id publicRepos = self.userInfo[@"public_repos"];
    id privateRepos = self.userInfo[@"total_private_repos"];
    NSInteger total = 0;
    if ([publicRepos respondsToSelector:@selector(integerValue)]) total += [publicRepos integerValue];
    if ([privateRepos respondsToSelector:@selector(integerValue)]) total += [privateRepos integerValue];
    if (total > loaded) return [NSString stringWithFormat:@"%ld", (long)total];
    return [NSString stringWithFormat:@"%ld+", (long)loaded];
}

- (void)pushUserListShowingFollowers:(BOOL)showingFollowers {
    NSString *login = [self profileLogin];
    if (login.length == 0) return;
    GHUserListViewController *listVC = [[GHUserListViewController alloc] init];
    listVC.login = login;
    listVC.showingFollowers = showingFollowers;
    listVC.title = showingFollowers ? GHL(@"Подписчики") : GHL(@"Подписки");
    [self.navigationController pushViewController:listVC animated:YES];
}

- (void)openLink:(NSURL *)url {
    if (!url) return;
    NSString *host = url.host.lowercaseString;
    if (([host isEqualToString:@"github.com"] || [host isEqualToString:@"www.github.com"]) &&
        [GHURLRouter routeGitHubURL:url fromViewController:self]) {
        return;
    }
    [[UIApplication sharedApplication] openURL:url];
}

- (void)openRepo:(NSDictionary *)repo {
    RepoOverviewViewController *overviewVC = [[RepoOverviewViewController alloc] init];
    overviewVC.repo = repo;
    overviewVC.title = [repo objectForKey:@"name"];
    [self.navigationController pushViewController:overviewVC animated:YES];
}

- (void)refreshProfile {
    [[GHAPIClient sharedClient] clearMemoryCache];
    self.extrasLogin = nil;
    [self clearProfileReadme];
    [self.tableView reloadData];
    [self reload];
}

- (void)clearProfileReadme {
    self.readmeGeneration++;
    self.readmeLogin = nil;
    self.readmeBody = nil;
    self.readmePreviewBody = nil;
    self.readmeBaseURL = nil;
    self.readmePreviewHeight = 0;
    [self unloadReadmePreview];
}

- (void)unloadReadmePreview {
    GHDisposeWebView(self.readmePreview);
    self.readmePreview = nil;
    self.readmePreviewWidth = 0;
}

+ (NSString *)previewBodyForReadme:(NSString *)body {
    // Clip HTML before WebKit sees it, so images below the preview do not start downloading.
    const NSUInteger maxCharacters = 6000;
    const NSUInteger maxImages = 6;
    NSUInteger length = MIN(body.length, maxCharacters);
    NSRegularExpression *images = [NSRegularExpression regularExpressionWithPattern:@"<img\\b"
        options:NSRegularExpressionCaseInsensitive error:NULL];
    NSArray *matches = [images matchesInString:body options:0 range:NSMakeRange(0, length)];
    if (matches.count > maxImages) length = [matches[maxImages] range].location;
    if (length == body.length) return body;

    NSRange prefix = NSMakeRange(0, length);
    NSRange opening = [body rangeOfString:@"<" options:NSBackwardsSearch range:prefix];
    NSRange closing = [body rangeOfString:@">" options:NSBackwardsSearch range:prefix];
    if (opening.location != NSNotFound && (closing.location == NSNotFound || opening.location > closing.location)) {
        length = opening.location;
    }
    if (length > 0) {
        NSRange character = [body rangeOfComposedCharacterSequenceAtIndex:length - 1];
        if (NSMaxRange(character) > length) length = character.location;
    }
    return [GHMarkdownRenderer autoCloseUnclosedTagsInHTML:[body substringToIndex:length]];
}

- (void)loadProfileReadmeIfNeeded {
    NSString *login = [self profileLogin];
    if (self.userInfo == nil || login.length == 0 || [login isEqualToString:self.readmeLogin]) return;
    [self clearProfileReadme];
    self.readmeLogin = login;
    NSUInteger generation = self.readmeGeneration;
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] publicProfileReadmeForLogin:login completion:^(id contents, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.readmeGeneration != generation) return;
        if (error) {
            if (error.code != 404) self.readmeLogin = nil;
            return;
        }
        NSString *base64 = [self stringIn:contents forKey:@"content"];
        if (!base64.length) return;
        NSURL *downloadURL = [NSURL URLWithString:[self stringIn:contents forKey:@"download_url"] ?: @""];
        NSURL *baseURL = [[NSURL URLWithString:@"./" relativeToURL:downloadURL] absoluteURL];
        if (!baseURL.host.length) {
            baseURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/HEAD/", login, login]];
        }
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @autoreleasepool {
                NSString *markdown = [GHMarkdownRenderer markdownFromBase64Content:base64];
                if (!markdown.length) return;
                NSString *body = [GHMarkdownRenderer bodyHTMLFromMarkdown:markdown repoOwner:login repoName:login repoDefaultBranch:@"HEAD" progress:nil];
                body = [GHMarkdownRenderer profileBodyByResolvingStatsImages:body login:login];
                NSString *preview = [GHProfileBaseViewController previewBodyForReadme:body];
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) self = weakSelf;
                    if (!self || self.readmeGeneration != generation || !body.length) return;
                    self.readmeBody = body;
                    self.readmePreviewBody = preview;
                    self.readmeBaseURL = baseURL;
                    self.readmePreviewHeight = 96;
                    [self.tableView reloadData];
                });
            }
        });
    }];
}

- (void)showFullProfileReadme {
    if (self.readmeBody.length == 0) return;
    ReadmeViewController *viewer = [[ReadmeViewController alloc] init];
    viewer.openedFromProfile = YES;
    viewer.ownerLogin = self.readmeLogin;
    viewer.repoName = self.readmeLogin;
    viewer.baseURL = self.readmeBaseURL;
    viewer.html = [GHMarkdownRenderer htmlDocumentForProfileReadmeBody:self.readmeBody pixelWidth:0];
    [self unloadReadmePreview];
    [self.navigationController pushViewController:viewer animated:YES];
}

- (void)attachReadmePreviewToCell:(UITableViewCell *)cell {
    if (self.readmePreviewSuspended) return;
    BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
    CGRect targetFrame = preIOS3 ? CGRectInset(cell.contentView.bounds, 2.0, 6.0) : cell.contentView.bounds;
    if (!self.readmePreview) {
        self.readmePreview = [[UIWebView alloc] initWithFrame:targetFrame];
        self.readmePreview.delegate = self;
        self.readmePreview.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.readmePreview.scrollView.scrollEnabled = NO;
        self.readmePreview.opaque = NO;
        self.readmePreview.backgroundColor = [UIColor clearColor];
        self.readmePreview.dataDetectorTypes = UIDataDetectorTypeNone;
    }
    if (self.readmePreview.superview != cell.contentView) [cell.contentView addSubview:self.readmePreview];
    CGFloat maxWidth = (cell.contentView.frame.origin.x <= 0 && self.tableView.bounds.size.width > 0)
        ? floor(self.tableView.bounds.size.width - (preIOS3 ? 24.0 : 0.0))
        : CGRectGetWidth(targetFrame);
    if (maxWidth > 0 && CGRectGetWidth(targetFrame) > maxWidth) {
        targetFrame.size.width = maxWidth;
    }
    self.readmePreview.frame = targetFrame;
    CGFloat width = CGRectGetWidth(targetFrame);
    if (width <= 0 || fabs(width - self.readmePreviewWidth) < 1) return;
    self.readmePreviewWidth = width;
    NSString *preview = [GHMarkdownRenderer readmePreviewBodyWithFullLink:self.readmePreviewBody];
    [self.readmePreview loadHTMLString:[GHMarkdownRenderer htmlDocumentForProfileReadmeBody:preview pixelWidth:width]
                              baseURL:self.readmeBaseURL];
}

- (void)updateReadmePreviewHeight {
    UIWebView *preview = self.readmePreview;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || preview != self.readmePreview || ![self showsProfileContent]) return;
        [GHLegacySVGURLProtocol updateBitmapOverlaysInWebView:preview];
        CGFloat height = [[preview stringByEvaluatingJavaScriptFromString:@"(function(){var r=document.getElementById('readme-root');if(!r)return 0;var a=null,as=r.getElementsByTagName('a');for(var i=as.length-1;i>=0;i--){if((' '+(as[i].className||'')+' ').indexOf(' show-more ')>=0){a=as[i];break;}}return Math.max(r.scrollHeight,r.offsetHeight,a?a.offsetTop+a.offsetHeight:0)+28;})()"] floatValue];
        height = ceil(height);
        if (height <= 0) return;
        BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
        UITableViewCell *cell = (UITableViewCell *)preview.superview.superview;
        NSIndexPath *indexPath = [cell isKindOfClass:[UITableViewCell class]] ? [self.tableView indexPathForCell:cell] : nil;
        CGFloat inset = indexPath ? MAX(0, cell.bounds.size.height - cell.contentView.bounds.size.height) : 0;
        height += inset + (preIOS3 ? 12.0 : 0.0) + 2;
        if (fabs(height - self.readmePreviewHeight) < 1) return;
        self.readmePreviewHeight = height;
        BOOL animationsEnabled = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        if (preIOS3) {
            [self.tableView reloadData];
        } else {
            [self.tableView beginUpdates];
            [self.tableView endUpdates];
        }
        [UIView setAnimationsEnabled:animationsEnabled];
        if ([cell isKindOfClass:[UITableViewCell class]]) {
            CGRect nextFrame = preIOS3 ? CGRectInset(cell.contentView.bounds, 2.0, 6.0) : cell.contentView.bounds;
            preview.frame = nextFrame;
            GHSetWebViewViewportWidth(preview, floor(nextFrame.size.width));
        }
    });
}

- (void)webViewDidFinishLoad:(UIWebView *)webView {
    if (webView == self.readmePreview) {
        [self updateReadmePreviewHeight];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateReadmePreviewHeight) object:nil];
        [self performSelector:@selector(updateReadmePreviewHeight) withObject:nil afterDelay:0.3];
    }
}

- (BOOL)webView:(UIWebView *)webView shouldStartLoadWithRequest:(NSURLRequest *)request
 navigationType:(UIWebViewNavigationType)navigationType {
    NSURL *url = request.URL;
    if ([url.scheme isEqualToString:@"app"]) {
        if ([url.host isEqualToString:@"readme-img-loaded"]) [self updateReadmePreviewHeight];
        if ([url.host isEqualToString:@"readme-full"]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (webView == self.readmePreview) [self showFullProfileReadme];
            });
        }
        return NO;
    }
    if (navigationType != UIWebViewNavigationTypeLinkClicked) return YES;
    if ([@[@"https", @"http", @"mailto"] containsObject:url.scheme.lowercaseString ?: @""]) [self openLink:url];
    return NO;
}

- (BOOL)hasPinnedSection {
    return self.pinnedRepos.count > 0;
}

- (BOOL)hasContributionSections {
    return self.contributionWeeks.count > 0;
}

- (GHProfileSectionKind)kindOfSection:(NSInteger)section {
    if (!self.readmeBody.length) section += 1;
    if (![self hasPinnedSection] && section >= GHProfileSectionPinned) section += 1;
    return (GHProfileSectionKind)section;
}

- (BOOL)isPinnedSection:(NSInteger)section {
    return [self kindOfSection:section] == GHProfileSectionPinned;
}

- (UIView *)titledSectionHeaderWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(UIImage *)icon {
    CGFloat height = subtitle.length > 0 ? 58 : 40;
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, height)];
    container.backgroundColor = [UIColor clearColor];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    CGFloat inset = MAX(16, GHLegacyGroupedInset(container.bounds.size.width));
    CGFloat textX = inset;
    if (icon) {
        UIImageView *imageView = [[UIImageView alloc] initWithImage:icon];
        imageView.frame = CGRectMake(inset, floor((height - icon.size.height) / 2.0), icon.size.width, icon.size.height);
        [container addSubview:imageView];
        textX += icon.size.width + 8;
    }
    CGFloat textWidth = MAX(0, container.bounds.size.width - textX - inset);
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(textX, 10, textWidth, 24)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont boldSystemFontOfSize:18];
    label.adjustsFontSizeToFitWidth = YES;
    label.textColor = GHPrimaryTextColor();
    label.text = title;
    if (icon) GHApplyEngravedText(label, YES);
    [container addSubview:label];

    if (subtitle.length > 0) {
        UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(textX, 34, textWidth, 18)];
        sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        sub.backgroundColor = [UIColor clearColor];
        sub.font = [UIFont systemFontOfSize:14];
        sub.textColor = GHSecondaryTextColor();
        sub.text = subtitle;
        if (icon) {
            GHApplyEngravedText(sub, NO);
            sub.font = [UIFont boldSystemFontOfSize:13];
        }
        [container addSubview:sub];
    }
    return container;
}

- (UIView *)pinnedSectionHeaderView {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 40)];
    container.backgroundColor = [UIColor clearColor];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    BOOL legacy = GHUsesLegacyLook();
    UIImage *glyph = [GHIconRenderer pinIconWithColor:legacy ? [UIColor whiteColor] : GHSecondaryTextColor() size:legacy ? 15 : 18];
    UIImage *image = legacy ? [GHIconRenderer tileWithIcon:glyph backgroundColor:[GHIconRenderer colorFromHexString:@"777D86"] size:24] : glyph;
    UIImageView *icon = [[UIImageView alloc] initWithImage:image];
    icon.frame = CGRectMake(MAX(16, GHLegacyGroupedInset(container.bounds.size.width)), legacy ? 8 : 13, image.size.width, image.size.height);
    [container addSubview:icon];

    CGFloat left = CGRectGetMaxX(icon.frame) + 10;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(left, 10, MAX(0, container.bounds.size.width - left - 16), 24)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont boldSystemFontOfSize:18];
    label.textColor = GHPrimaryTextColor();
    label.text = GHL(@"Закреплённые");
    if (legacy) GHApplyEngravedText(label, YES);
    [container addSubview:label];
    return container;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    // Keep an empty section for the signed-out header on iPhone OS 2.
    if (![self showsProfileContent]) return kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0 ? 1 : 0;
    NSInteger count = [self hasPinnedSection] ? 2 : 1;
    if (self.readmeBody.length > 0) count += 1;
    if ([self hasContributionSections]) count += self.activityItems.count > 0 ? 2 : 1;
    return count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (![self showsProfileContent]) return 0;
    switch ([self kindOfSection:section]) {
        case GHProfileSectionPinned: return 1;
        case GHProfileSectionReadme: return 1;
        case GHProfileSectionGraph: return 1;
        case GHProfileSectionActivity: return (NSInteger)self.activityItems.count;
        default: return GHProfileMenuRowCount;
    }
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (![self showsProfileContent]) return nil;
    switch ([self kindOfSection:section]) {
        case GHProfileSectionPinned:
            return [self pinnedSectionHeaderView];
        case GHProfileSectionReadme:
            return [self titledSectionHeaderWithTitle:@"README" subtitle:nil icon:nil];
        case GHProfileSectionGraph: {
            NSString *count = GHProfileCount(self.contributionTotal, @"contribution", @"contributions", @"вклад", @"вклада", @"вкладов");
            NSString *title = [NSString stringWithFormat:(GHProfileRussian() ? @"%@ за последний год" : @"%@ in the last year"), count];
            return [self titledSectionHeaderWithTitle:title subtitle:nil
                                                icon:GHUsesLegacyLook() ? [self activityIconForKind:@"calendar"] : nil];
        }
        case GHProfileSectionActivity:
            return [self titledSectionHeaderWithTitle:(GHProfileRussian() ? @"Активность" : @"Contribution activity")
                                             subtitle:[self activityMonthTitle]
                                                 icon:GHUsesLegacyLook() ? [self activityIconForKind:@"commit"] : nil];
        default:
            return GHGroupedSectionHeaderView(nil);
    }
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (![self showsProfileContent]) return 0;
    switch ([self kindOfSection:section]) {
        case GHProfileSectionPinned:
        case GHProfileSectionReadme:
        case GHProfileSectionGraph:
            return 40;
        case GHProfileSectionActivity:
            return 58;
        default:
            return GHGroupedSectionHeaderHeight(nil);
    }
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    switch ([self kindOfSection:indexPath.section]) {
        case GHProfileSectionPinned: return [GHPinnedReposCell cellHeight];
        case GHProfileSectionReadme: return self.readmePreviewHeight;
        case GHProfileSectionGraph: return [GHContributionsCell cellHeight];
        case GHProfileSectionActivity: return 44;
        default: return 50;
    }
}

- (UIImage *)menuIconForRow:(GHProfileMenuRow)row {
    UIColor *white = [UIColor whiteColor];
    switch (row) {
        case GHProfileMenuRowRepositories:
            return [GHIconRenderer tileWithIcon:[GHIconRenderer repoIconWithColor:white size:18]
                                backgroundColor:[UIColor colorWithRed:0.33 green:0.36 blue:0.40 alpha:1.0]
                                           size:30];
        case GHProfileMenuRowOrganizations:
            return [GHIconRenderer tileWithIcon:[GHIconRenderer organizationIconWithColor:white size:18]
                                backgroundColor:[UIColor colorWithRed:0.94 green:0.51 blue:0.24 alpha:1.0]
                                           size:30];
        case GHProfileMenuRowGists:
            return [GHIconRenderer tileWithIcon:[GHIconRenderer codeIconWithColor:white size:18]
                                backgroundColor:[UIColor colorWithRed:0.35 green:0.45 blue:0.85 alpha:1.0]
                                           size:30];
        default:
            return [GHIconRenderer tileWithIcon:[GHIconRenderer starIconWithColor:white size:18 filled:NO]
                                backgroundColor:[UIColor colorWithRed:0.89 green:0.70 blue:0.16 alpha:1.0]
                                           size:30];
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isPinnedSection:indexPath.section]) {
        GHPinnedReposCell *cell = [tableView dequeueReusableCellWithIdentifier:kGHProfilePinnedCellID];
        if (!cell) {
            cell = [[GHPinnedReposCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kGHProfilePinnedCellID];
        }
        __weak typeof(self) weakSelf = self;
        cell.onRepoSelected = ^(NSDictionary *repo) {
            [weakSelf openRepo:repo];
        };
        [cell configureWithRepos:self.pinnedRepos];
        return cell;
    }

    GHProfileSectionKind kind = [self kindOfSection:indexPath.section];
    if (kind == GHProfileSectionReadme) {
        NSString *identifier = @"ProfileReadmePreview";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
        cell.backgroundColor = GHWebViewBackgroundColor();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (kind == GHProfileSectionGraph) {
        GHContributionsCell *cell = [tableView dequeueReusableCellWithIdentifier:kGHProfileGraphCellID];
        if (!cell) {
            cell = [[GHContributionsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kGHProfileGraphCellID];
        }
        [cell configureWithWeeks:self.contributionWeeks];
        return cell;
    }
    if (kind == GHProfileSectionActivity) {
        BOOL legacy = GHUsesLegacyLook();
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kGHProfileActivityCellID];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:kGHProfileActivityCellID];
            cell.textLabel.backgroundColor = [UIColor clearColor];
            cell.detailTextLabel.backgroundColor = [UIColor clearColor];
            cell.textLabel.adjustsFontSizeToFitWidth = YES;
            cell.textLabel.minimumFontSize = 11;
        }
        NSDictionary *item = (NSUInteger)indexPath.row < self.activityItems.count ? self.activityItems[indexPath.row] : nil;
        BOOL isRepo = item[@"repo"] != nil;
        cell.backgroundColor = GHCellBackgroundColor();
        cell.textLabel.font = isRepo ? [UIFont systemFontOfSize:15] : [UIFont boldSystemFontOfSize:15];
        cell.textLabel.textColor = isRepo ? (legacy ? GHLegacyAccentColor() : GHAccentColor()) : GHPrimaryTextColor();
        cell.textLabel.text = item[@"text"];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:14];
        cell.detailTextLabel.textColor = GHSecondaryTextColor();
        cell.detailTextLabel.text = item[@"detail"];
        cell.imageView.image = [self activityIconForKind:item[@"icon"]];
        cell.indentationLevel = isRepo ? 1 : 0;
        cell.selectionStyle = isRepo ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        if (isRepo) {
            GHApplyDisclosureIndicator(cell);
        } else {
            cell.accessoryView = nil;
            cell.accessoryType = UITableViewCellAccessoryNone;
        }
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kGHProfileMenuCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:kGHProfileMenuCellID];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    }

    GHProfileMenuRow row = indexPath.row;
    cell.backgroundColor = GHCellBackgroundColor();
    cell.textLabel.font = [UIFont systemFontOfSize:17];
    cell.textLabel.textColor = GHPrimaryTextColor();
    cell.detailTextLabel.font = [UIFont systemFontOfSize:17];
    cell.detailTextLabel.textColor = GHSecondaryTextColor();
    cell.imageView.image = [self menuIconForRow:row];
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;

    switch (row) {
        case GHProfileMenuRowRepositories:
            cell.textLabel.text = GHL(@"Репозитории");
            cell.detailTextLabel.text = self.reposLoaded ? [self repositoriesCountText] : @"";
            break;
        case GHProfileMenuRowOrganizations:
            cell.textLabel.text = GHL(@"Организации");
            cell.detailTextLabel.text = self.organizationsCountLoaded ? [NSString stringWithFormat:@"%ld", (long)self.organizationsCount] : @"";
            break;
        case GHProfileMenuRowGists:
            cell.textLabel.text = @"Gists";
            cell.detailTextLabel.text = @"";
            break;
        default:
            cell.textLabel.text = GHL(@"Избранное");
            cell.detailTextLabel.text = self.starredCountLoaded
                ? [NSString stringWithFormat:@"%ld", (long)self.starredCount]
                : @"";
            break;
    }
    GHApplyDisclosureIndicator(cell);
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row == 0 && [self kindOfSection:indexPath.section] == GHProfileSectionReadme) [self attachReadmePreviewToCell:cell];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    GHProfileSectionKind kind = [self kindOfSection:indexPath.section];
    if (kind == GHProfileSectionPinned || kind == GHProfileSectionGraph) return;
    if (kind == GHProfileSectionReadme) {
        return;
    }
    if (kind == GHProfileSectionActivity) {
        NSDictionary *item = (NSUInteger)indexPath.row < self.activityItems.count ? self.activityItems[indexPath.row] : nil;
        NSString *repo = item[@"repo"];
        if (repo.length == 0) return;
        NSURL *url = [NSURL URLWithString:[@"https://github.com/" stringByAppendingString:repo]];
        if (url) [GHURLRouter routeGitHubURL:url fromViewController:self];
        return;
    }

    switch (indexPath.row) {
        case GHProfileMenuRowRepositories: {
            ProfileRepoListViewController *listVC = [[ProfileRepoListViewController alloc] init];
            listVC.repos = self.repos;
            listVC.pageLoader = [self repositoriesPageLoader];
            [self.navigationController pushViewController:listVC animated:YES];
            break;
        }
        case GHProfileMenuRowOrganizations: {
            NSString *login = [self profileLogin];
            if (login.length == 0) return;
            GHUserListViewController *listVC = [[GHUserListViewController alloc] init];
            listVC.login = login;
            listVC.showingOrganizations = YES;
            listVC.title = GHL(@"Организации");
            [self.navigationController pushViewController:listVC animated:YES];
            break;
        }
        case GHProfileMenuRowGists: {
            NSString *login = [self profileLogin];
            if (login.length == 0) return;
            GistListViewController *gistsVC = [[GistListViewController alloc] init];
            gistsVC.login = login;
            [self.navigationController pushViewController:gistsVC animated:YES];
            break;
        }
        default: {
            StarredReposViewController *starredVC = [[StarredReposViewController alloc] init];
            starredVC.viewedLogin = [self starredViewedLogin];
            starredVC.title = GHL(@"Избранное");
            [self.navigationController pushViewController:starredVC animated:YES];
            break;
        }
    }
}

@end
