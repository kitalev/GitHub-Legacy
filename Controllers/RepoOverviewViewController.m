#import "RepoOverviewViewController.h"
#import "ActionsRunsViewController.h"
#import "GHJSONSerialization.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "RepoDetailViewController.h"
#import "CommitHistoryViewController.h"
#import "CommitDetailViewController.h"
#import "ReadmeViewController.h"
#import "IssueListViewController.h"
#import "IssueDetailViewController.h"
#import "PullRequestListViewController.h"
#import "PullRequestDetailViewController.h"
#import "ForkListViewController.h"
#import "RepoFilesViewController.h"
#import "AppDelegate.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "GHDiskCache.h"
#import "GHMarkdownRenderer.h"
#import "GHThemeManager.h"
#import "PublicProfileViewController.h"
#import "GHAvatarLoader.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "GHRepoHeaderView.h"
#import "ReleaseDetailViewController.h"
#import "GHURLRouter.h"
#import "GHRecentRepos.h"
#import <QuartzCore/QuartzCore.h>
#import <string.h>

static const NSInteger kSectionActions = 0;
static const NSInteger kSectionCode = 1;
static const NSInteger kSectionReadme = 2;
static const NSInteger kSectionCount = 3;

typedef NS_ENUM(NSInteger, GHRepoRowKind) {
    GHRepoRowKindIssues,
    GHRepoRowKindPullRequests,
    GHRepoRowKindReleases,
    GHRepoRowKindLatestRelease,
    GHRepoRowKindMore,
    GHRepoRowKindForks,
    GHRepoRowKindLicense,
    GHRepoRowKindBranch,
    GHRepoRowKindFiles,
    GHRepoRowKindCommits,
    GHRepoRowKindActions
};

static NSString *GHRepoRelativeDate(NSString *isoString) {
    if (isoString.length == 0) return @"";
    NSDate *date = GHDateFromISO8601String(isoString);
    if (!date) return @"";

    NSTimeInterval seconds = MAX(0, -[date timeIntervalSinceNow]);
    NSInteger minutes = (NSInteger)(seconds / 60);
    NSInteger hours = minutes / 60;
    NSInteger days = hours / 24;
    BOOL russian = [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
    if (minutes < 1) return russian ? @"сейчас" : @"now";
    if (minutes < 60) return [NSString stringWithFormat:russian ? @"%ld мин" : @"%ldm", (long)minutes];
    if (hours < 24) return [NSString stringWithFormat:russian ? @"%ld ч" : @"%ldh", (long)hours];
    if (days < 30) return [NSString stringWithFormat:russian ? @"%ld д" : @"%ldd", (long)days];
    if (days < 365) return [NSString stringWithFormat:russian ? @"%ld мес" : @"%ldmo", (long)(days / 30)];
    return [NSString stringWithFormat:russian ? @"%ld г" : @"%ldy", (long)(days / 365)];
}

@interface RepoOverviewViewController () <UIActionSheetDelegate>
@property (nonatomic, assign) BOOL readmeLoading;
@property (nonatomic, assign) BOOL readmeLoadAttempted;

@property (nonatomic, assign) BOOL isStarred;
@property (nonatomic, assign) BOOL starStatusKnown;
@property (nonatomic, assign) BOOL starActionInProgress;
@property (nonatomic, copy) NSString *starCheckErrorMessage;

@property (nonatomic, assign) BOOL sectionsExpanded;

@property (nonatomic, strong) UIWebView *readmeWebView;
@property (nonatomic, assign) BOOL readmeHTMLReady;
@property (nonatomic, assign) CGFloat readmeWebViewHeight;
@property (nonatomic, copy) NSString *readmeFullHTML;
@property (nonatomic, assign) NSUInteger readmeRenderGeneration;
@property (nonatomic, assign) BOOL readmeFullHTMLPending;

@property (nonatomic, copy) void (^readmeFullHTMLReadyHandler)(NSString *html);

@property (nonatomic, copy) NSString *readmeInlineBodyHTML;
@property (nonatomic, assign) CGFloat readmeViewportWidth;

@property (nonatomic, assign) BOOL readmeWebViewUnloadedForBackground;

@property (nonatomic, strong) GHRepoHeaderView *headerView;
@property (nonatomic, strong) NSDictionary *latestRelease;
@property (nonatomic, assign) BOOL repoHasNoPullRequests;
@property (nonatomic, assign) BOOL repoHasActions;
@property (nonatomic, copy) NSString *readmeFileName;
@property (nonatomic, copy) NSString *selectedBranch;
@property (nonatomic, strong) NSArray *branchNames;
@end

@implementation RepoOverviewViewController

+ (BOOL)repoOverviewInfoFromURL:(NSURL *)url
                      ownerLogin:(NSString **)ownerLogin
                        repoName:(NSString **)repoName {
    if (url == nil) return NO;
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:
            @"^https?://(?:www\\.)?github\\.com/([^/]+)/([^/]+?)/?(?:[?#].*)?$"
                                                            options:NSRegularExpressionCaseInsensitive
                                                              error:nil];
    });
    NSString *urlString = url.absoluteString;
    NSTextCheckingResult *match = [regex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
    if (match == nil) return NO;

    NSString *owner = [urlString substringWithRange:[match rangeAtIndex:1]];
    NSString *repo = [urlString substringWithRange:[match rangeAtIndex:2]];

    static NSSet *reservedFirstSegments = nil;
    static dispatch_once_t reservedToken;
    dispatch_once(&reservedToken, ^{
        reservedFirstSegments = [NSSet setWithObjects:@"settings", @"notifications", @"marketplace",
                                  @"sponsors", @"topics", @"collections", @"trending", @"search",
                                  @"about", @"pricing", @"features", @"explore", @"apps", @"issues",
                                  @"pulls", @"orgs", @"login", @"join", @"new", @"organizations", nil];
    });
    if ([reservedFirstSegments containsObject:owner.lowercaseString]) return NO;

    if (owner.length == 0 || repo.length == 0) return NO;
    if (ownerLogin != NULL) *ownerLogin = owner;
    if (repoName != NULL) *repoName = repo;
    return YES;
}

+ (void)pushRepoOverviewForOwnerLogin:(NSString *)ownerLogin
                              repoName:(NSString *)repoName
                    fromViewController:(UIViewController *)fromViewController {
    NSMutableDictionary *repoStub = [NSMutableDictionary dictionary];
    repoStub[@"name"] = repoName ?: @"";
    repoStub[@"owner"] = @{@"login": ownerLogin ?: @""};
    repoStub[@"full_name"] = [NSString stringWithFormat:@"%@/%@", ownerLogin ?: @"", repoName ?: @""];

    RepoOverviewViewController *overviewVC = [[RepoOverviewViewController alloc] init];
    overviewVC.repo = repoStub;
    overviewVC.title = repoName;
    [fromViewController.navigationController pushViewController:overviewVC animated:YES];
}

- (id)init {
    self = [super initWithStyle:UITableViewStyleGrouped];
    return self;
}

- (NSString *)safeStringForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

- (NSDictionary *)safeDictForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

- (NSNumber *)safeNumberForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSNumber class]] ? value : @0;
}

- (NSString *)ownerLogin {
    NSDictionary *owner = [self safeDictForKey:@"owner" inDict:self.repo];
    return [self safeStringForKey:@"login" inDict:owner];
}

- (NSString *)repoName {
    return [self safeStringForKey:@"name" inDict:self.repo];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView gh_registerCellClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

    [self.tableView gh_registerCellClass:[UITableViewCell class] forCellReuseIdentifier:@"ReadmeCell"];

    self.headerView = [[GHRepoHeaderView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 10)];
    __weak typeof(self) weakHeaderSelf = self;
    self.headerView.onOwnerTapped = ^{
        [weakHeaderSelf openOwnerProfile];
    };
    self.headerView.onHomepageTapped = ^(NSURL *url) {
        [weakHeaderSelf openExternalURL:url];
    };
    self.headerView.onForksTapped = ^{
        [weakHeaderSelf openForks];
    };
    self.headerView.onParentTapped = ^(NSString *ownerLogin, NSString *repoName) {
        [RepoOverviewViewController pushRepoOverviewForOwnerLogin:ownerLogin repoName:repoName fromViewController:weakHeaderSelf];
    };
    self.headerView.onStarButtonTapped = ^{
        [weakHeaderSelf toggleStar];
    };

    [self fetchReadme];
    [self fetchRepoDetailIfNeeded];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakHeaderSelf) strongSelf = weakHeaderSelf;
        if (!strongSelf) return;
        [strongSelf fetchStarStatusIfNeeded];
        [strongSelf fetchLatestRelease];
        [strongSelf fetchPullRequestPresence];
        [strongSelf fetchActionsPresence];
    });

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

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleAppDidEnterBackground)
                                                  name:kGHAppDidEnterBackgroundNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleAppWillEnterForeground)
                                                  name:kGHAppWillEnterForegroundNotification
                                                object:nil];

    self.navigationItem.rightBarButtonItem = GHMakeShareBarButtonItem(self, @selector(shareRepoLink));

    [self applyTheme];
}

- (void)shareRepoLink {
    NSString *owner = [self ownerLogin];
    NSString *repo = [self repoName];
    if (owner.length == 0 || repo.length == 0) return;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/%@", owner, repo]];
    GHPresentLinkActionSheet(self, url, [NSString stringWithFormat:@"%@/%@", owner, repo]);
}

- (void)handleAppDidEnterBackground {
    if (!self.readmeWebView || !self.readmeHTMLReady) return;

    self.readmeWebViewUnloadedForBackground = YES;

    GHDisposeWebView(self.readmeWebView);
    self.readmeWebView = nil;
}

- (void)handleAppWillEnterForeground {
    if (!self.readmeWebViewUnloadedForBackground) return;

    if (!self.isViewLoaded || !self.view.window) return;

    [self reloadReadmeWebViewAfterBackgroundUnload];
}

- (void)reloadReadmeWebViewAfterBackgroundUnload {
    self.readmeWebViewUnloadedForBackground = NO;
    if (self.readmeInlineBodyHTML.length == 0) return;

    [self loadInlineReadme];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    if (self.readmeWebViewUnloadedForBackground ||
        (self.readmeHTMLReady && self.readmeInlineBodyHTML.length > 0 && !self.readmeWebView)) {
        [self reloadReadmeWebViewAfterBackgroundUnload];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0 &&
        self.readmeWebView && self.readmeHTMLReady) {
        self.readmeWebViewUnloadedForBackground = YES;
        GHDisposeWebView(self.readmeWebView);
        self.readmeWebView = nil;
    }
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    if (!self.view.window && self.readmeWebView && self.readmeHTMLReady) {
        self.readmeWebViewUnloadedForBackground = YES;
        GHDisposeWebView(self.readmeWebView);
        self.readmeWebView = nil;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    GHDisposeWebView(_readmeWebView);
}

- (void)handleLanguageDidChange {
    NSString *label = GHL(@"Открыть README полностью");
    if (self.readmeInlineBodyHTML.length > 0) {
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"(class=\"show-more\">)[^<]*(<span)" options:0 error:nil];
        NSString *escaped = [NSRegularExpression escapedTemplateForString:label];
        self.readmeInlineBodyHTML = [regex stringByReplacingMatchesInString:self.readmeInlineBodyHTML
                                                                    options:0
                                                                      range:NSMakeRange(0, self.readmeInlineBodyHTML.length)
                                                               withTemplate:[NSString stringWithFormat:@"$1%@$2", escaped]];
    }
    if (self.readmeWebView) {
        NSString *json = [[NSString alloc] initWithData:[GHJSONSerialization dataWithJSONObject:@[label] options:0 error:nil]
                                               encoding:NSUTF8StringEncoding];
        [self.readmeWebView stringByEvaluatingJavaScriptFromString:
            [NSString stringWithFormat:@"(function(t){var a=null,as=document.getElementsByTagName('a');for(var i=as.length-1;i>=0;i--){if((' '+(as[i].className||'')+' ').indexOf(' show-more ')>=0){a=as[i];break;}}if(a&&a.firstChild)a.firstChild.nodeValue=t;})(%@[0])", json]];
    }
    [self refreshHeader];
    [self.tableView reloadData];
}

- (void)applyTheme {
    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();

    if (self.readmeHTMLReady && self.readmeWebView) {
        BOOL isDark = [GHThemeManager sharedManager].darkModeEnabled;
        NSString *js = [GHMarkdownRenderer themeToggleScriptForDarkModeEnabled:isDark];
        [self.readmeWebView stringByEvaluatingJavaScriptFromString:js];
    }

    [self.headerView applyTheme];
    [self refreshHeader];
    [self.tableView reloadData];
}

- (void)fetchRepoDetailIfNeeded {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] repoDetailForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || error || ![jsonObject isKindOfClass:[NSDictionary class]]) return;

        strongSelf.repo = jsonObject;
        [GHRecentRepos recordRepo:jsonObject];
        [strongSelf refreshHeader];
        [strongSelf.tableView reloadData];
    }];
}

- (void)handlePullToRefresh {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];

    if (ownerLogin.length == 0 || repoName.length == 0) {
        if (GHPullToRefreshAvailable()) { [self.refreshControl endRefreshing]; } else { [self.gh_legacyRefreshControl endRefreshing]; }
        return;
    }

    [[GHAPIClient sharedClient] clearMemoryCache];

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] repoDetailForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }

        if (!error && [jsonObject isKindOfClass:[NSDictionary class]]) {
            strongSelf.repo = jsonObject;
            [strongSelf refreshHeader];
            [strongSelf.tableView reloadData];
        }

        [strongSelf fetchReadme];
        [strongSelf fetchStarStatusIfNeeded];
        [strongSelf fetchLatestRelease];
        [strongSelf fetchPullRequestPresence];
        [strongSelf fetchActionsPresence];
    }];
}

- (void)fetchReadme {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];

    if (ownerLogin.length == 0 || repoName.length == 0) {
        self.readmeLoadAttempted = YES;
        [self notifyReadmeFullHTMLReady:nil];
        return;
    }

    self.readmeLoading = YES;
    NSUInteger generation = ++self.readmeRenderGeneration;
    self.readmeFullHTML = nil;
    self.readmeFullHTMLPending = NO;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] readmeForOwner:ownerLogin repo:repoName ref:self.selectedBranch completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.readmeRenderGeneration != generation) return;

        NSDictionary *readmeDict = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject : nil;
        NSString *base64Content = [strongSelf safeStringForKey:@"content" inDict:readmeDict];
        NSString *readmeName = [strongSelf safeStringForKey:@"name" inDict:readmeDict];
        if (readmeName.length > 0) strongSelf.readmeFileName = readmeName;

        if (!error && base64Content.length > 0) {
            strongSelf.readmeFullHTMLPending = YES;
            NSString *readmeSHA = [strongSelf safeStringForKey:@"sha" inDict:readmeDict];
            NSString *branch = [strongSelf repoDefaultBranch] ?: @"HEAD";
            BOOL preIOS3 = (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0);
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                __strong typeof(weakSelf) bgSelf = weakSelf;
                if (!bgSelf || bgSelf.readmeRenderGeneration != generation) return;

                NSString *contentID = readmeSHA.length > 0 ? readmeSHA : GHDiskCacheKey(base64Content);
                NSString *renderCacheKey = [NSString stringWithFormat:@"v1|%@|%@|%@|%@|%d",
                                            ownerLogin, repoName, branch, contentID, preIOS3 ? 1 : 0];
                NSDictionary *cached = [GHMarkdownRenderer cachedRenderedReadmeForKey:renderCacheKey];
                NSString *cachedPreview = [cached[@"preview"] isKindOfClass:[NSString class]] ? cached[@"preview"] : nil;
                NSString *cachedFullBody = [cached[@"fullBody"] isKindOfClass:[NSString class]] ? cached[@"fullBody"] : nil;
                if (cachedPreview.length > 0 && cachedFullBody.length > 0) {
                    NSString *cachedFullHTML = [GHMarkdownRenderer htmlDocumentWrappingBody:cachedFullBody];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) strongSelf2 = weakSelf;
                        if (!strongSelf2 || strongSelf2.readmeRenderGeneration != generation) return;
                        strongSelf2.readmeLoading = NO;
                        strongSelf2.readmeLoadAttempted = YES;
                        strongSelf2.readmeInlineBodyHTML = cachedPreview;
                        [strongSelf2 loadInlineReadme];
                        strongSelf2.readmeFullHTML = cachedFullHTML;
                        strongSelf2.readmeFullHTMLPending = NO;
                        [strongSelf2 notifyReadmeFullHTMLReady:cachedFullHTML];
                        [strongSelf2 openFullReadmeForRestoreIfNeeded];
                    });
                    return;
                }

                NSString *markdownText = [GHMarkdownRenderer markdownFromBase64Content:base64Content];
                markdownText = [bgSelf flattenDetailsSummaryTags:markdownText];
                NSArray *chunks = [bgSelf splitMarkdownIntoChunks:markdownText];

                if (chunks.count == 0) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) strongSelf2 = weakSelf;
                        if (!strongSelf2 || strongSelf2.readmeRenderGeneration != generation) return;
                        strongSelf2.readmeLoading = NO;
                        strongSelf2.readmeLoadAttempted = YES;
                        strongSelf2.readmeFullHTMLPending = NO;
                        strongSelf2.readmeFullHTML = [GHMarkdownRenderer htmlDocumentWrappingBody:@""];
                        [strongSelf2 notifyReadmeFullHTMLReady:strongSelf2.readmeFullHTML];
                        [strongSelf2.tableView reloadSections:[NSIndexSet indexSetWithIndex:kSectionReadme]
                                              withRowAnimation:UITableViewRowAnimationNone];
                    });
                    return;
                }

                NSString *firstChunkHTML = [bgSelf bodyHTMLForChunk:chunks[0]] ?: @"";
                firstChunkHTML = [GHMarkdownRenderer inlineUserAttachmentImagesInHTML:firstChunkHTML
                                                                           ownerLogin:ownerLogin
                                                                             repoName:repoName];
                static const NSUInteger kPreviewClipThreshold = 600;
                BOOL clipPreview = (markdownText.length > kPreviewClipThreshold);
                NSString *previewBody = clipPreview
                    ? [GHMarkdownRenderer readmePreviewBodyWithFullLink:[GHMarkdownRenderer autoCloseUnclosedTagsInHTML:firstChunkHTML]]
                    : firstChunkHTML;

                BOOL singleChunk = (chunks.count == 1);
                NSString *singleFullHTML = singleChunk ? [GHMarkdownRenderer htmlDocumentWrappingBody:firstChunkHTML] : nil;

                if (singleChunk && previewBody.length > 0) {
                    [GHMarkdownRenderer cacheRenderedReadme:@{@"preview": previewBody, @"fullBody": firstChunkHTML}
                                                     forKey:renderCacheKey];
                }

                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) strongSelf2 = weakSelf;
                    if (!strongSelf2 || strongSelf2.readmeRenderGeneration != generation) return;
                    strongSelf2.readmeLoading = NO;
                    strongSelf2.readmeLoadAttempted = YES;
                    strongSelf2.readmeInlineBodyHTML = previewBody;
                    [strongSelf2 loadInlineReadme];

                    if (singleChunk) {
                        strongSelf2.readmeFullHTML = singleFullHTML;
                        strongSelf2.readmeFullHTMLPending = NO;
                        [strongSelf2 notifyReadmeFullHTMLReady:singleFullHTML];
                        [strongSelf2 openFullReadmeForRestoreIfNeeded];
                    }
                });

                if (singleChunk) return;

                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                    NSMutableArray *chunkBodies = [NSMutableArray arrayWithObject:firstChunkHTML];
                    for (NSUInteger i = 1; i < chunks.count; i++) {
                        __strong typeof(weakSelf) workerSelf = weakSelf;
                        if (!workerSelf || workerSelf.readmeRenderGeneration != generation) return;
                        NSString *chunkHTML = [workerSelf bodyHTMLForChunk:chunks[i]] ?: @"";
                        chunkHTML = [GHMarkdownRenderer inlineUserAttachmentImagesInHTML:chunkHTML
                                                                              ownerLogin:ownerLogin
                                                                                repoName:repoName];
                        [chunkBodies addObject:chunkHTML];
                    }

                    NSString *fullBody = [chunkBodies componentsJoinedByString:@""];
                    NSString *fullHTML = [GHMarkdownRenderer htmlDocumentWrappingBody:fullBody];

                    if (previewBody.length > 0 && fullBody.length > 0) {
                        [GHMarkdownRenderer cacheRenderedReadme:@{@"preview": previewBody, @"fullBody": fullBody}
                                                         forKey:renderCacheKey];
                    }

                    dispatch_async(dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) strongSelf3 = weakSelf;
                        if (!strongSelf3 || strongSelf3.readmeRenderGeneration != generation) return;
                        strongSelf3.readmeFullHTML = fullHTML;
                        strongSelf3.readmeFullHTMLPending = NO;
                        [strongSelf3 notifyReadmeFullHTMLReady:fullHTML];
                        [strongSelf3 openFullReadmeForRestoreIfNeeded];
                    });
                });
            });
            return;
        }

        strongSelf.readmeLoading = NO;
        strongSelf.readmeLoadAttempted = YES;
        strongSelf.readmeFullHTMLPending = NO;

        [strongSelf notifyReadmeFullHTMLReady:nil];
        [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:kSectionReadme]
                             withRowAnimation:UITableViewRowAnimationNone];
    }];
}

- (void)notifyReadmeFullHTMLReady:(NSString *)html {
    if (self.readmeFullHTMLReadyHandler == nil) return;
    void (^handler)(NSString *) = self.readmeFullHTMLReadyHandler;
    self.readmeFullHTMLReadyHandler = nil;
    handler(html);
}

- (NSString *)flattenDetailsSummaryTags:(NSString *)markdown {
    if (markdown.length == 0) return @"";
    if ([markdown rangeOfString:@"<details" options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [markdown rangeOfString:@"<summary" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        return markdown;
    }

    static NSRegularExpression *detailsOpen = nil;
    static NSRegularExpression *detailsClose = nil;
    static NSRegularExpression *summaryOpen = nil;
    static NSRegularExpression *summaryClose = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        detailsOpen = [NSRegularExpression regularExpressionWithPattern:@"<details[^>]*>"
                                                              options:NSRegularExpressionCaseInsensitive
                                                                error:nil];
        detailsClose = [NSRegularExpression regularExpressionWithPattern:@"</details\\s*>"
                                                               options:NSRegularExpressionCaseInsensitive
                                                                 error:nil];
        summaryOpen = [NSRegularExpression regularExpressionWithPattern:@"<summary[^>]*>"
                                                              options:NSRegularExpressionCaseInsensitive
                                                                error:nil];
        summaryClose = [NSRegularExpression regularExpressionWithPattern:@"</summary\\s*>"
                                                               options:NSRegularExpressionCaseInsensitive
                                                                 error:nil];
    });

    NSMutableString *text = [markdown mutableCopy];
    [detailsOpen replaceMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@""];
    [detailsClose replaceMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@""];
    [summaryOpen replaceMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"**"];
    [summaryClose replaceMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"**\n"];
    return text;
}

- (NSArray *)splitMarkdownIntoChunks:(NSString *)markdown {
    if (markdown.length == 0) return @[];

    static const NSUInteger kChunkCharBudget = 4000;
    NSArray *blocks = [markdown componentsSeparatedByString:@"\n\n"];

    NSMutableArray *chunks = [NSMutableArray array];
    NSMutableArray *currentBlocks = [NSMutableArray array];
    NSUInteger currentLength = 0;

    for (NSString *block in blocks) {

        if (block.length > kChunkCharBudget * 2) {
            if (currentBlocks.count > 0) {
                [chunks addObject:[currentBlocks componentsJoinedByString:@"\n\n"]];
                [currentBlocks removeAllObjects];
                currentLength = 0;
            }

            NSArray *sublines = [block componentsSeparatedByString:@"\n"];
            NSMutableArray *currentLines = [NSMutableArray array];
            NSUInteger subLength = 0;
            for (NSString *line in sublines) {
                [currentLines addObject:line];
                subLength += line.length + 1;
                if (subLength >= kChunkCharBudget) {
                    [chunks addObject:[currentLines componentsJoinedByString:@"\n"]];
                    [currentLines removeAllObjects];
                    subLength = 0;
                }
            }
            if (currentLines.count > 0) {
                [chunks addObject:[currentLines componentsJoinedByString:@"\n"]];
            }
            continue;
        }

        [currentBlocks addObject:block];
        currentLength += block.length + 2;

        if (currentLength >= kChunkCharBudget) {
            [chunks addObject:[currentBlocks componentsJoinedByString:@"\n\n"]];
            [currentBlocks removeAllObjects];
            currentLength = 0;
        }
    }
    if (currentBlocks.count > 0) {
        [chunks addObject:[currentBlocks componentsJoinedByString:@"\n\n"]];
    }

    return chunks;
}

- (NSString *)bodyHTMLForChunk:(NSString *)chunk {
    static const NSUInteger kMaxSingleChunkParseLength = 15000;
    if (chunk.length > kMaxSingleChunkParseLength) {
        NSString *escaped = chunk;
        escaped = [escaped stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
        escaped = [escaped stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
        escaped = [escaped stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
        return [NSString stringWithFormat:@"<pre style=\"white-space:pre-wrap;\">%@</pre>", escaped];
    }
    return [GHMarkdownRenderer bodyHTMLFromMarkdown:chunk
                                            repoOwner:[self ownerLogin]
                                             repoName:[self repoName]
                                    repoDefaultBranch:[self repoDefaultBranch]
                                             progress:nil];
}

- (UITableViewCell *)visibleReadmeCell {
    NSIndexPath *path = [NSIndexPath indexPathForRow:0 inSection:kSectionReadme];
    return [self.tableView cellForRowAtIndexPath:path];
}

- (void)loadInlineReadme {
    if (self.readmeWebView) {
        GHDisposeWebView(self.readmeWebView);
        self.readmeWebView = nil;
    }

    UITableViewCell *cell = [self visibleReadmeCell];
    BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
    CGFloat xInset = preIOS3 ? 2.0 : 0.0;
    CGFloat yInset = preIOS3 ? 6.0 : 0.0;
    CGFloat width = cell ? floor(cell.contentView.bounds.size.width - xInset * 2.0) : 0;
    if (width <= 0) width = floor(self.tableView.bounds.size.width - 20.0 - xInset * 2.0);
    if (width <= 0) width = 300;
    CGFloat initialHeight = self.readmeWebViewHeight > yInset * 2.0 ? MAX(1.0, self.readmeWebViewHeight - yInset * 2.0) : 1.0;
    self.readmeWebView = [[UIWebView alloc] initWithFrame:CGRectMake(xInset, yInset, width, initialHeight)];
    self.readmeWebView.delegate = self;
    self.readmeWebView.opaque = NO;
    self.readmeWebView.clipsToBounds = YES;
    self.readmeWebView.backgroundColor = [UIColor clearColor];
    self.readmeWebView.scrollView.scrollEnabled = NO;
    self.readmeWebView.scrollView.bounces = NO;
    self.readmeWebView.dataDetectorTypes = UIDataDetectorTypeNone;
    self.readmeViewportWidth = 0;

    NSString *html = [GHMarkdownRenderer htmlDocumentWrappingBody:self.readmeInlineBodyHTML pixelWidth:width];
    [self.readmeWebView loadHTMLString:html baseURL:[self readmeBaseURL]];

    [self.tableView beginUpdates];
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:kSectionReadme]]
                           withRowAnimation:UITableViewRowAnimationNone];
    [self.tableView endUpdates];
}

- (void)updateInlineReadmeViewport {
    CGFloat width = floor(self.readmeWebView.bounds.size.width);
    if (width <= 0 || self.readmeViewportWidth == width) return;
    self.readmeViewportWidth = width;
    GHSetWebViewViewportWidth(self.readmeWebView, width);
}

- (void)layoutInlineReadmeInCell:(UITableViewCell *)cell {
    if (!self.readmeWebView || !cell) return;
    BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
    CGFloat xInset = preIOS3 ? 2.0 : 0.0;
    CGFloat yInset = preIOS3 ? 6.0 : 0.0;
    CGFloat width = floor(cell.contentView.bounds.size.width - xInset * 2.0);
    if (cell.contentView.frame.origin.x <= 0 && self.tableView.bounds.size.width > 0) {
        CGFloat clamped = floor(self.tableView.bounds.size.width - 20.0 - xInset * 2.0);
        if (clamped > 0 && width > clamped) width = clamped;
    }
    CGRect frame = self.readmeWebView.frame;
    if (width <= 0) return;
    if (frame.origin.x != xInset || frame.origin.y != yInset) {
        frame.origin.x = xInset;
        frame.origin.y = yInset;
        self.readmeWebView.frame = frame;
    }
    if (width == frame.size.width) return;
    frame.size.width = width;
    self.readmeWebView.frame = frame;
    [self updateInlineReadmeViewport];
    if (self.readmeViewportWidth > 0) {
        [self recomputeReadmeWebViewHeight];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kSectionReadme) [self layoutInlineReadmeInCell:cell];
}

- (NSURL *)readmeBaseURL {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    NSString *defaultBranch = [self repoDefaultBranch];

    if (ownerLogin.length == 0 || repoName.length == 0) {
        return [NSURL URLWithString:@"https://raw.githubusercontent.com"];
    }

    NSString *urlString = [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/%@/",
                            ownerLogin, repoName, defaultBranch];
    return [NSURL URLWithString:urlString];
}

- (NSString *)repoDefaultBranch {
    if (self.selectedBranch.length > 0) return self.selectedBranch;
    NSString *defaultBranch = [self safeStringForKey:@"default_branch" inDict:self.repo];
    return defaultBranch.length > 0 ? defaultBranch : @"main";
}

- (void)webViewDidFinishLoad:(UIWebView *)webView {
    if (webView != self.readmeWebView || self.readmeWebViewUnloadedForBackground) return;
    [self layoutInlineReadmeInCell:[self visibleReadmeCell]];
    [self updateInlineReadmeViewport];
    [self recomputeReadmeWebViewHeight];
}

- (void)recomputeReadmeWebViewHeight {
    NSString *heightString = [self.readmeWebView stringByEvaluatingJavaScriptFromString:@"document.body.scrollHeight"];
    CGFloat contentHeight = [heightString floatValue];
    if (contentHeight <= 0) contentHeight = 44;

    static const CGFloat kMaxInlineReadmeHeight = 2600.0;
    if (contentHeight > kMaxInlineReadmeHeight) contentHeight = kMaxInlineReadmeHeight;

    BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
    CGFloat height = contentHeight + (preIOS3 ? 12.0 : 0.0);

    CGRect frame = self.readmeWebView.frame;
    frame.origin.x = preIOS3 ? 2.0 : 0.0;
    frame.origin.y = preIOS3 ? 6.0 : 0.0;
    frame.size.height = contentHeight;
    self.readmeWebView.frame = frame;

    BOOL needsAttachment = !self.readmeWebView.superview;
    if (self.readmeHTMLReady && !needsAttachment && fabs(height - self.readmeWebViewHeight) < 1) return;
    self.readmeWebViewHeight = height;
    self.readmeHTMLReady = YES;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        BOOL animationsEnabled = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        if (preIOS3) {
            [strongSelf.tableView reloadData];
        } else if (needsAttachment) {
            [strongSelf.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:kSectionReadme]]
                                         withRowAnimation:UITableViewRowAnimationNone];
        } else {
            [strongSelf.tableView beginUpdates];
            [strongSelf.tableView endUpdates];
        }
        [UIView setAnimationsEnabled:animationsEnabled];
    });
}

- (void)pushFullReadmeWithScrollOffset:(CGPoint)scrollOffset {
    if (self.readmeFullHTML.length == 0) {
        if (self.readmeFullHTMLPending) {
            __weak typeof(self) weakSelf = self;
            self.readmeFullHTMLReadyHandler = ^(NSString *html) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf && html.length > 0) {
                    [strongSelf pushFullReadmeWithScrollOffset:scrollOffset];
                }
            };
        }
        return;
    }

    ReadmeViewController *readmeVC = [[ReadmeViewController alloc] init];
    readmeVC.html = self.readmeFullHTML;
    readmeVC.baseURL = [self readmeBaseURL];

    readmeVC.ownerLogin = [self ownerLogin];
    readmeVC.repoName = [self repoName];
    if (readmeVC.ownerLogin.length > 0 && readmeVC.repoName.length > 0) {
        readmeVC.shareURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/%@#readme", readmeVC.ownerLogin, readmeVC.repoName]];
    }
    readmeVC.initialScrollOffset = scrollOffset;

    __weak typeof(self) weakSelf = self;
    readmeVC.refreshHandler = ^(void (^completion)(NSString *html)) {
        [weakSelf refreshReadmeWithCompletion:completion];
    };
    [self.navigationController pushViewController:readmeVC animated:YES];
}

- (void)refreshReadmeWithCompletion:(void (^)(NSString *html))completion {
    if (completion == nil) return;

    self.readmeFullHTMLReadyHandler = ^(NSString *html) {
        completion(html);
    };

    self.readmeLoadAttempted = NO;
    self.readmeLoading = NO;
    [self fetchReadme];
}

- (void)openFullReadmeForRestoreIfNeeded {
    if (!self.autoOpenFullReadme) return;
    self.autoOpenFullReadme = NO;

    CGPoint offset = self.autoOpenReadmeScrollOffset;

    [self pushFullReadmeWithScrollOffset:offset];
}

- (BOOL)webView:(UIWebView *)webView
    shouldStartLoadWithRequest:(NSURLRequest *)request
                navigationType:(UIWebViewNavigationType)navigationType {

    if ([request.URL.scheme isEqualToString:@"app"] && [request.URL.host isEqualToString:@"readme-full"]) {
        [self pushFullReadmeWithScrollOffset:CGPointZero];
        return NO;
    }

    if ([request.URL.scheme isEqualToString:@"app"] && [request.URL.host isEqualToString:@"readme-img-loaded"]) {
        [self recomputeReadmeWebViewHeight];
        return NO;
    }

    if (navigationType == UIWebViewNavigationTypeLinkClicked) {

        NSString *fileOwner, *fileRepo, *filePath;
        if ([ReadmeViewController repoTextFileInfoFromURL:request.URL
                                                  ownerLogin:&fileOwner
                                                    repoName:&fileRepo
                                                        path:&filePath]) {
            [ReadmeViewController openRepoFileAtPath:filePath
                                            ownerLogin:fileOwner
                                              repoName:fileRepo
                                    fromViewController:self
                                           fallbackURL:request.URL];
            return NO;
        }

        NSString *commitOwner, *commitRepo, *commitSha;
        if ([CommitDetailViewController commitInfoFromURL:request.URL ownerLogin:&commitOwner repoName:&commitRepo sha:&commitSha]) {
            CommitDetailViewController *commitVC = [[CommitDetailViewController alloc] init];
            commitVC.ownerLogin = commitOwner;
            commitVC.repoName = commitRepo;
            commitVC.sha = commitSha;
            [self.navigationController pushViewController:commitVC animated:YES];
            return NO;
        }

        NSString *issueOwner, *issueRepo;
        NSInteger issueNumber = 0;
        if ([IssueListViewController issueNumberFromURL:request.URL ownerLogin:&issueOwner repoName:&issueRepo number:&issueNumber]) {
            [IssueDetailViewController pushIssueNumber:issueNumber ownerLogin:issueOwner repoName:issueRepo fromViewController:self];
            return NO;
        }

        NSString *issueListOwner, *issueListRepo;
        if ([IssueListViewController issueListInfoFromURL:request.URL ownerLogin:&issueListOwner repoName:&issueListRepo]) {
            IssueListViewController *issueListVC = [[IssueListViewController alloc] init];
            issueListVC.ownerLogin = issueListOwner;
            issueListVC.repoName = issueListRepo;
            [self.navigationController pushViewController:issueListVC animated:YES];
            return NO;
        }

        NSString *latestOwner, *latestRepo;
        if ([RepoDetailViewController latestReleaseInfoFromURL:request.URL ownerLogin:&latestOwner repoName:&latestRepo]) {
            [RepoDetailViewController pushLatestReleaseForOwnerLogin:latestOwner repoName:latestRepo fromViewController:self];
            return NO;
        }

        NSString *tagOwner, *tagRepo, *tagName;
        if ([RepoDetailViewController releaseByTagInfoFromURL:request.URL ownerLogin:&tagOwner repoName:&tagRepo tag:&tagName]) {
            [RepoDetailViewController pushReleaseForOwnerLogin:tagOwner repoName:tagRepo tag:tagName fromViewController:self];
            return NO;
        }

        NSString *releaseOwner, *releaseRepo;
        if ([RepoDetailViewController releaseListInfoFromURL:request.URL ownerLogin:&releaseOwner repoName:&releaseRepo]) {
            RepoDetailViewController *releasesVC = [[RepoDetailViewController alloc] init];
            releasesVC.ownerLogin = releaseOwner;
            releasesVC.repoName = releaseRepo;

            releasesVC.title = GHL(@"Релизы");
            [self.navigationController pushViewController:releasesVC animated:YES];
            return NO;
        }

        NSString *pullOwner, *pullRepo;
        NSInteger pullNumber = 0;
        if ([PullRequestDetailViewController pullRequestNumberFromURL:request.URL ownerLogin:&pullOwner repoName:&pullRepo number:&pullNumber]) {
            [PullRequestDetailViewController pushPullRequestNumber:pullNumber ownerLogin:pullOwner repoName:pullRepo fromViewController:self];
            return NO;
        }

        NSString *pullListOwner, *pullListRepo;
        if ([PullRequestListViewController pullRequestListInfoFromURL:request.URL ownerLogin:&pullListOwner repoName:&pullListRepo]) {
            PullRequestListViewController *pullListVC = [[PullRequestListViewController alloc] init];
            pullListVC.ownerLogin = pullListOwner;
            pullListVC.repoName = pullListRepo;
            [self.navigationController pushViewController:pullListVC animated:YES];
            return NO;
        }

        NSString *commitsOwner, *commitsRepo;
        if ([CommitHistoryViewController commitHistoryInfoFromURL:request.URL ownerLogin:&commitsOwner repoName:&commitsRepo]) {
            CommitHistoryViewController *historyVC = [[CommitHistoryViewController alloc] init];
            historyVC.ownerLogin = commitsOwner;
            historyVC.repoName = commitsRepo;
            [self.navigationController pushViewController:historyVC animated:YES];
            return NO;
        }

        NSString *forksOwner, *forksRepo;
        if ([ForkListViewController forkListInfoFromURL:request.URL ownerLogin:&forksOwner repoName:&forksRepo]) {
            ForkListViewController *forksVC = [[ForkListViewController alloc] init];
            forksVC.ownerLogin = forksOwner;
            forksVC.repoName = forksRepo;
            [self.navigationController pushViewController:forksVC animated:YES];
            return NO;
        }

        NSString *rootRelativeFileName;
        NSString *ownerLogin = [self ownerLogin];
        NSString *repoName = [self repoName];
        if (ownerLogin.length > 0 && repoName.length > 0 &&
            [ReadmeViewController rootRelativeRawFileNameFromURL:request.URL
                                                          fileName:&rootRelativeFileName]) {
            NSString *rawURLString = [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/HEAD/%@",
                                       ownerLogin, repoName, rootRelativeFileName];
            [ReadmeViewController openRepoFileAtPath:rootRelativeFileName
                                            ownerLogin:ownerLogin
                                              repoName:repoName
                                    fromViewController:self
                                           fallbackURL:[NSURL URLWithString:rawURLString]];
            return NO;
        }

        NSString *linkedOwner, *linkedRepo;
        if ([RepoOverviewViewController repoOverviewInfoFromURL:request.URL
                                                        ownerLogin:&linkedOwner
                                                          repoName:&linkedRepo]) {
            [RepoOverviewViewController pushRepoOverviewForOwnerLogin:linkedOwner
                                                               repoName:linkedRepo
                                                     fromViewController:self];
            return NO;
        }

        [[UIApplication sharedApplication] openURL:request.URL];
        return NO;
    }

    return YES;
}

- (void)fetchStarStatusIfNeeded {
    if (![GHAuthManager sharedManager].isAuthenticated) return;

    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] checkStarredForOwner:ownerLogin repo:repoName completion:^(NSInteger statusCode, NSString *message, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;

        if (error) return;

        if (statusCode == 204 || statusCode == 404) {
            strongSelf.isStarred = (statusCode == 204);
            strongSelf.starStatusKnown = YES;
        } else {

            strongSelf.starCheckErrorMessage = [NSString stringWithFormat:@"HTTP %ld: %@",
                (long)statusCode, message.length > 0 ? message : GHL(@"неизвестная ошибка")];
        }

        [strongSelf reloadStarRow];
    }];
}

- (void)reloadStarRow {
    [self refreshHeader];
}

- (void)toggleStar {
    if (self.starActionInProgress) return;
    if (self.starCheckErrorMessage.length > 0) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка")
                                                         message:[NSString stringWithFormat:GHL(@"Не удалось проверить, добавлен ли репозиторий в избранное: %@"), self.starCheckErrorMessage]
                                                        delegate:nil
                                               cancelButtonTitle:@"OK"
                                               otherButtonTitles:nil];
        [alert show];
        return;
    }
    if (!self.starStatusKnown) return;

    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    self.starActionInProgress = YES;
    BOOL wasStarred = self.isStarred;

    __weak typeof(self) weakSelf = self;
    GHStatusCompletionBlock completion = ^(NSInteger statusCode, NSString *message, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf.starActionInProgress = NO;

        if (!error && statusCode == 204) {
            strongSelf.isStarred = !wasStarred;
        } else {
            NSString *detail = message.length > 0 ? message : (error.localizedDescription ?: GHL(@"неизвестная ошибка"));

            if (!error && statusCode == 404) {
                detail = [detail stringByAppendingFormat:@"\n\n%@",
                    GHL(@"Возможно, у вашего токена нет прав на звёздочки. Для classic-токена нужен scope «public_repo», для fine-grained — разрешение «Starring».")];
            }

            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:[NSString stringWithFormat:GHL(@"Ошибка (HTTP %ld)"), (long)statusCode]
                                                             message:detail
                                                            delegate:nil
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:nil];
            [alert show];
        }

        [strongSelf reloadStarRow];
    };

    [self reloadStarRow];

    if (wasStarred) {
        [[GHAPIClient sharedClient] unstarRepoForOwner:ownerLogin repo:repoName completion:completion];
    } else {
        [[GHAPIClient sharedClient] starRepoForOwner:ownerLogin repo:repoName completion:completion];
    }
}

- (NSString *)displayDateFromISOString:(NSString *)isoString {
    if (isoString.length == 0) return nil;

    NSDate *date = GHDateFromISO8601String(isoString);
    if (!date) return nil;

    NSDateFormatter *displayFormatter = GHMediumDateFormatter();
    return [displayFormatter stringFromDate:date];
}

- (NSString *)readmePlaceholderText {
    if (self.readmeLoading) return GHL(@"Загрузка README…");
    if (self.readmeLoadAttempted) return GHL(@"README не найден");
    return GHL(@"Загрузка README…");
}

- (BOOL)shouldShowStarButton {
    return [GHAuthManager sharedManager].isAuthenticated;
}

- (BOOL)repoHasIssues {
    id value = self.repo[@"has_issues"];
    if (![value isKindOfClass:[NSNumber class]]) return YES;
    return [value boolValue];
}

- (NSString *)licenseName {
    NSDictionary *license = [self safeDictForKey:@"license" inDict:self.repo];
    NSString *spdx = [self safeStringForKey:@"spdx_id" inDict:license];
    if (spdx.length > 0 && ![spdx isEqualToString:@"NOASSERTION"]) return spdx;
    NSString *name = [self safeStringForKey:@"name" inDict:license];
    return name.length > 0 ? name : nil;
}

- (GHRepoStarState)currentStarState {
    if (![self shouldShowStarButton]) return GHRepoStarStateHidden;
    if (self.starActionInProgress) return GHRepoStarStateBusy;
    if (self.starCheckErrorMessage.length > 0) return GHRepoStarStateError;
    if (!self.starStatusKnown) return GHRepoStarStateChecking;
    return self.isStarred ? GHRepoStarStateStarred : GHRepoStarStateNotStarred;
}

- (void)refreshHeader {
    if (!self.headerView) return;
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : 320;
    [self.headerView configureWithRepo:self.repo];
    [self.headerView setStarState:[self currentStarState]];
    CGFloat height = [self.headerView heightForWidth:width];
    self.headerView.frame = CGRectMake(0, 0, width, height);
    [self.headerView setNeedsLayout];
    self.tableView.tableHeaderView = self.headerView;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.readmeWebView) [self layoutInlineReadmeInCell:[self visibleReadmeCell]];
    if (!self.headerView) return;
    if (self.tableView.tableHeaderView != self.headerView ||
        fabs(self.headerView.frame.size.width - self.tableView.bounds.size.width) > 0.5) {
        [self refreshHeader];
    }
}

- (void)fetchLatestRelease {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] latestReleaseForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSDictionary *release = (!error && [jsonObject isKindOfClass:[NSDictionary class]]) ? jsonObject : nil;
        if (release && [strongSelf safeStringForKey:@"tag_name" inDict:release].length == 0) release = nil;
        if (release == strongSelf.latestRelease) return;
        strongSelf.latestRelease = release;
        [strongSelf.tableView reloadData];
    }];
}

- (void)fetchPullRequestPresence {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] latestPullRequestForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        BOOL pullRequestsDisabled = [error.domain isEqualToString:@"GHAPIClient"] && error.code == 404;
        if (!pullRequestsDisabled && (error || ![jsonObject isKindOfClass:[NSArray class]])) return;
        BOOL hasNone = pullRequestsDisabled || [(NSArray *)jsonObject count] == 0;
        if (hasNone == strongSelf.repoHasNoPullRequests) return;
        strongSelf.repoHasNoPullRequests = hasNone;
        [strongSelf.tableView reloadData];
    }];
}

- (void)fetchActionsPresence {
    NSString *ownerLogin = [self ownerLogin];
    NSString *repoName = [self repoName];
    if (ownerLogin.length == 0 || repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] workflowsForOwner:ownerLogin repo:repoName completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (![jsonObject isKindOfClass:[NSDictionary class]]) {
            BOOL missing = [error.domain isEqualToString:@"GHAPIClient"] && error.code == 404;
            if (!missing || !strongSelf.repoHasActions) return;
            strongSelf.repoHasActions = NO;
            [strongSelf.tableView reloadData];
            return;
        }
        id total = jsonObject[@"total_count"];
        BOOL hasActions = [total respondsToSelector:@selector(integerValue)] && [total integerValue] > 0;
        if (hasActions == strongSelf.repoHasActions) return;
        strongSelf.repoHasActions = hasActions;
        [strongSelf.tableView reloadData];
    }];
}

- (NSArray *)actionRowKinds {
    NSMutableArray *rows = [NSMutableArray array];
    if ([self repoHasIssues]) [rows addObject:@(GHRepoRowKindIssues)];
    if (!self.repoHasNoPullRequests) [rows addObject:@(GHRepoRowKindPullRequests)];
    if (self.repoHasActions) [rows addObject:@(GHRepoRowKindActions)];
    [rows addObject:@(GHRepoRowKindReleases)];
    if (self.latestRelease) [rows addObject:@(GHRepoRowKindLatestRelease)];
    NSArray *expandedRows = [self expandedRowKinds];
    if (expandedRows.count > 0) {
        [rows addObject:@(GHRepoRowKindMore)];
        if (self.sectionsExpanded) [rows addObjectsFromArray:expandedRows];
    }
    return rows;
}

- (NSArray *)expandedRowKinds {
    NSMutableArray *rows = [NSMutableArray array];
    if ([[self safeNumberForKey:@"forks_count" inDict:self.repo] integerValue] > 0) [rows addObject:@(GHRepoRowKindForks)];
    if ([self licenseName]) [rows addObject:@(GHRepoRowKindLicense)];
    return rows;
}

- (NSArray *)codeRowKinds {
    NSMutableArray *rows = [NSMutableArray array];
    if ([self safeStringForKey:@"default_branch" inDict:self.repo].length > 0) [rows addObject:@(GHRepoRowKindBranch)];
    [rows addObject:@(GHRepoRowKindFiles)];
    [rows addObject:@(GHRepoRowKindCommits)];
    return rows;
}

- (NSArray *)rowKindsForSection:(NSInteger)section {
    if (section == kSectionActions) return [self actionRowKinds];
    if (section == kSectionCode) return [self codeRowKinds];
    return @[];
}

- (GHRepoRowKind)rowKindAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *rows = [self rowKindsForSection:indexPath.section];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)rows.count) return GHRepoRowKindMore;
    return (GHRepoRowKind)[[rows objectAtIndex:indexPath.row] integerValue];
}

- (void)toggleSectionsExpanded {
    NSArray *rowsBefore = [self actionRowKinds];
    NSInteger moreIndex = [rowsBefore indexOfObject:@(GHRepoRowKindMore)];
    if (moreIndex == NSNotFound) return;

    NSInteger extraCount = [self expandedRowKinds].count;
    NSMutableArray *extraIndexPaths = [NSMutableArray array];
    for (NSInteger i = 0; i < extraCount; i++) {
        [extraIndexPaths addObject:[NSIndexPath indexPathForRow:moreIndex + 1 + i inSection:kSectionActions]];
    }
    NSIndexPath *moreIndexPath = [NSIndexPath indexPathForRow:moreIndex inSection:kSectionActions];

    self.sectionsExpanded = !self.sectionsExpanded;

    [self.tableView beginUpdates];
    if (self.sectionsExpanded) {
        [self.tableView insertRowsAtIndexPaths:extraIndexPaths withRowAnimation:UITableViewRowAnimationFade];
    } else {
        [self.tableView deleteRowsAtIndexPaths:extraIndexPaths withRowAnimation:UITableViewRowAnimationFade];
    }
    [self.tableView endUpdates];

    BOOL expandedNow = self.sectionsExpanded;
    dispatch_async(dispatch_get_main_queue(), ^{
        UITableViewCell *moreCell = [self.tableView cellForRowAtIndexPath:moreIndexPath];
        UIView *chevronView = [moreCell.accessoryView viewWithTag:101] ?: moreCell.accessoryView;
        CGAffineTransform targetTransform = expandedNow ? CGAffineTransformMakeRotation((CGFloat)M_PI_2) : CGAffineTransformIdentity;
        [UIView animateWithDuration:0.25 animations:^{
            chevronView.transform = targetTransform;
        }];
    });
}

- (CGFloat)heightForText:(NSString *)text width:(CGFloat)width {
    CGSize size = [text sizeWithFont:[UIFont systemFontOfSize:15]
                    constrainedToSize:CGSizeMake(width, CGFLOAT_MAX)
                        lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(size.height, 20);
}

- (UIImage *)tileForIcon:(UIImage *)icon color:(UIColor *)color {
    return [GHIconRenderer tileWithIcon:icon backgroundColor:color size:30];
}

- (UIColor *)neutralTileColor {
    return [UIColor colorWithRed:0.33 green:0.36 blue:0.40 alpha:1.0];
}

- (UIImage *)tileImageForRowKind:(GHRepoRowKind)kind {
    UIColor *white = [UIColor whiteColor];
    switch (kind) {
        case GHRepoRowKindIssues:
            return [self tileForIcon:[GHIconRenderer issueOpenIconWithColor:white size:18]
                               color:[UIColor colorWithRed:0.18 green:0.64 blue:0.31 alpha:1.0]];
        case GHRepoRowKindPullRequests:
            return [self tileForIcon:[GHIconRenderer pullRequestIconWithColor:white size:18]
                               color:[UIColor colorWithRed:0.12 green:0.44 blue:0.95 alpha:1.0]];
        case GHRepoRowKindReleases:
            return [self tileForIcon:[GHIconRenderer tagIconWithColor:white size:18] color:[self neutralTileColor]];
        case GHRepoRowKindMore:
            return [self tileForIcon:[GHIconRenderer moreIconWithColor:white size:18] color:[self neutralTileColor]];
        case GHRepoRowKindForks:
            return [self tileForIcon:[GHIconRenderer forkIconWithColor:white size:18]
                               color:[UIColor colorWithRed:0.94 green:0.51 blue:0.24 alpha:1.0]];
        case GHRepoRowKindLicense:
            return [self tileForIcon:[GHIconRenderer lawIconWithColor:white size:18]
                               color:[UIColor colorWithRed:0.85 green:0.24 blue:0.28 alpha:1.0]];
        case GHRepoRowKindBranch:
            return [GHIconRenderer tileWithIcon:[GHIconRenderer branchIconWithColor:GHSecondaryTextColor() size:20]
                                backgroundColor:[UIColor clearColor]
                                           size:30];
        case GHRepoRowKindFiles:
            return [self tileForIcon:[GHIconRenderer codeIconWithColor:white size:18] color:[self neutralTileColor]];
        case GHRepoRowKindCommits:
            return [self tileForIcon:[GHIconRenderer commitIconWithColor:white size:18] color:[self neutralTileColor]];
        case GHRepoRowKindActions:
            return [self tileForIcon:[GHIconRenderer actionsIconWithColor:white size:18]
                               color:[UIColor colorWithRed:0.89 green:0.70 blue:0.13 alpha:1.0]];
        default:
            return nil;
    }
}

- (UIView *)moreChevronAccessory {
    static UIImage *chevronImage = nil;
    static dispatch_once_t chevronOnceToken;
    dispatch_once(&chevronOnceToken, ^{
        chevronImage = [GHIconRenderer disclosureChevronWithColor:[UIColor colorWithWhite:0.62 alpha:1.0]
                                                               size:CGSizeMake(12, 20)];
    });
    CGFloat chevronSide = MAX(chevronImage.size.width, chevronImage.size.height);
    UIView *chevronContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, chevronSide, chevronSide)];
    chevronContainer.backgroundColor = [UIColor clearColor];
    UIImageView *chevronImageView = [[UIImageView alloc] initWithImage:chevronImage];
    chevronImageView.tag = 101;
    chevronImageView.center = CGPointMake(chevronSide / 2.0, chevronSide / 2.0);
    [chevronContainer addSubview:chevronImageView];
    return chevronContainer;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return kSectionCount;
}

- (UIView *)readmeSectionHeaderView {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 44)];
    container.backgroundColor = [UIColor clearColor];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UIImageView *icon = [[UIImageView alloc] initWithImage:[GHIconRenderer infoIconWithColor:GHSecondaryTextColor() size:18]];
    icon.frame = CGRectMake(16, 16, 18, 18);
    [container addSubview:icon];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16 + 18 + 10, 12, container.bounds.size.width - 60, 26)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont fontWithName:@"Menlo-Regular" size:15] ?: [UIFont fontWithName:@"Courier" size:16] ?: [UIFont systemFontOfSize:15];
    label.textColor = GHSecondaryTextColor();
    label.text = self.readmeFileName.length > 0 ? self.readmeFileName : @"README";
    [container addSubview:label];
    return container;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (section == kSectionReadme) return [self readmeSectionHeaderView];
    return GHGroupedSectionHeaderView(nil);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (section == kSectionReadme) return 44;
    return GHGroupedSectionHeaderHeight(nil);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == kSectionReadme) return 1;
    return [self rowKindsForSection:section].count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kSectionReadme) {
        if (self.readmeHTMLReady) {
            return self.readmeWebViewHeight;
        }
        CGFloat width = tableView.bounds.size.width - 40;
        return [self heightForText:[self readmePlaceholderText] width:width] + 24;
    }

    GHRepoRowKind kind = [self rowKindAtIndexPath:indexPath];
    if (kind == GHRepoRowKindLatestRelease || kind == GHRepoRowKindBranch) return 58;
    return 50;
}

- (UITableViewCell *)menuCellForTableView:(UITableView *)tableView style:(UITableViewCellStyle)style identifier:(NSString *)identifier {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:identifier];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    }
    cell.backgroundColor = GHCellBackgroundColor();
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
    cell.indentationLevel = 0;
    cell.textLabel.textColor = GHPrimaryTextColor();
    cell.detailTextLabel.textColor = GHSecondaryTextColor();
    return cell;
}

- (UITableViewCell *)readmeCellForTableView:(UITableView *)tableView indexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView gh_dequeueCellWithIdentifier:@"ReadmeCell" forIndexPath:indexPath];
    cell.backgroundColor = GHCellBackgroundColor();
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.imageView.image = nil;

    if (self.readmeHTMLReady && self.readmeWebView) {
        cell.textLabel.text = nil;

        if (self.readmeWebView.superview != cell.contentView) {
            [self.readmeWebView removeFromSuperview];
            BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
            CGRect frame = self.readmeWebView.frame;
            frame.origin = preIOS3 ? CGPointMake(2.0, 6.0) : CGPointZero;
            self.readmeWebView.frame = frame;
            [cell.contentView addSubview:self.readmeWebView];
        }
        return cell;
    }

    cell.textLabel.text = [self readmePlaceholderText];
    cell.textLabel.textColor = GHSecondaryTextColor();
    cell.textLabel.numberOfLines = 0;
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kSectionReadme) {
        return [self readmeCellForTableView:tableView indexPath:indexPath];
    }

    GHRepoRowKind kind = [self rowKindAtIndexPath:indexPath];

    if (kind == GHRepoRowKindLatestRelease) {
        UITableViewCell *cell = [self menuCellForTableView:tableView style:UITableViewCellStyleSubtitle identifier:@"RepoReleaseCell"];
        cell.indentationWidth = 46;
        cell.indentationLevel = 1;
        NSString *name = [self safeStringForKey:@"name" inDict:self.latestRelease];
        NSString *tag = [self safeStringForKey:@"tag_name" inDict:self.latestRelease];
        cell.textLabel.text = name.length > 0 ? name : tag;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];

        NSString *when = GHRepoRelativeDate([self safeStringForKey:@"published_at" inDict:self.latestRelease]);
        NSString *latest = GHL(@"Последний");
        NSString *detail = when.length > 0 ? [NSString stringWithFormat:@"%@ · %@", when, latest] : latest;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:14];
        cell.detailTextLabel.text = detail;
        if ([cell.detailTextLabel respondsToSelector:@selector(setAttributedText:)]) {
            NSMutableAttributedString *attributed = [[NSMutableAttributedString alloc] initWithString:detail];
            [attributed addAttribute:GHForegroundColorAttributeName() value:GHSecondaryTextColor() range:NSMakeRange(0, detail.length)];
            [attributed addAttribute:GHForegroundColorAttributeName()
                               value:[UIColor colorWithRed:0.18 green:0.64 blue:0.31 alpha:1.0]
                               range:NSMakeRange(detail.length - latest.length, latest.length)];
            cell.detailTextLabel.attributedText = attributed;
        }
        cell.imageView.image = nil;
        GHApplyDisclosureIndicator(cell);
        return cell;
    }

    if (kind == GHRepoRowKindBranch) {
        UITableViewCell *cell = [self menuCellForTableView:tableView style:UITableViewCellStyleSubtitle identifier:@"RepoBranchCell"];
        cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        cell.textLabel.text = GHL(@"Текущая ветка");
        cell.textLabel.font = [UIFont systemFontOfSize:13];
        cell.textLabel.textColor = GHSecondaryTextColor();
        cell.detailTextLabel.text = [self repoDefaultBranch];
        cell.detailTextLabel.font = [UIFont fontWithName:@"Menlo-Regular" size:16] ?: [UIFont fontWithName:@"Courier" size:17] ?: [UIFont systemFontOfSize:16];
        cell.detailTextLabel.textColor = GHPrimaryTextColor();
        cell.imageView.image = [self tileImageForRowKind:kind];
        GHApplyDisclosureIndicator(cell);
        return cell;
    }

    UITableViewCell *cell = [self menuCellForTableView:tableView style:UITableViewCellStyleValue1 identifier:@"RepoMenuCell"];
    cell.textLabel.font = [UIFont systemFontOfSize:17];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:17];
    cell.detailTextLabel.text = nil;
    cell.imageView.image = [self tileImageForRowKind:kind];

    switch (kind) {
        case GHRepoRowKindIssues: {
            cell.textLabel.text = GHL(@"Задачи");
            NSNumber *openIssuesCount = [self safeNumberForKey:@"open_issues_count" inDict:self.repo];
            cell.detailTextLabel.text = [openIssuesCount stringValue];
            GHApplyDisclosureIndicator(cell);
            break;
        }
        case GHRepoRowKindPullRequests:
            cell.textLabel.text = GHL(@"Пул-реквесты");
            GHApplyDisclosureIndicator(cell);
            break;
        case GHRepoRowKindReleases:
            cell.textLabel.text = GHL(@"Релизы");
            GHApplyDisclosureIndicator(cell);
            break;
        case GHRepoRowKindMore: {
            cell.textLabel.text = GHL(@"Ещё");
            UIView *chevron = [self moreChevronAccessory];
            cell.accessoryView = chevron;
            BOOL expandedNow = self.sectionsExpanded;
            UIView *chevronView = [chevron viewWithTag:101] ?: chevron;
            chevronView.transform = expandedNow ? CGAffineTransformMakeRotation((CGFloat)M_PI_2) : CGAffineTransformIdentity;
            break;
        }
        case GHRepoRowKindForks: {
            cell.textLabel.text = GHL(@"Форки");
            cell.detailTextLabel.text = [[self safeNumberForKey:@"forks_count" inDict:self.repo] stringValue];
            GHApplyDisclosureIndicator(cell);
            break;
        }
        case GHRepoRowKindLicense:
            cell.textLabel.text = GHL(@"Лицензия");
            cell.detailTextLabel.text = [self licenseName];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        case GHRepoRowKindFiles:
            cell.textLabel.text = GHL(@"Код");
            GHApplyDisclosureIndicator(cell);
            break;
        case GHRepoRowKindCommits:
            cell.textLabel.text = GHL(@"Коммиты");
            GHApplyDisclosureIndicator(cell);
            break;
        case GHRepoRowKindActions:
            cell.textLabel.text = @"Actions";
            GHApplyDisclosureIndicator(cell);
            break;
        default:
            break;
    }
    return cell;
}

- (void)openOwnerProfile {
    NSString *ownerLogin = [self ownerLogin];
    if (ownerLogin.length == 0) return;
    PublicProfileViewController *profileVC = [[PublicProfileViewController alloc] init];
    profileVC.login = ownerLogin;
    [self.navigationController pushViewController:profileVC animated:YES];
}

- (void)openExternalURL:(NSURL *)url {
    if (!url) return;
    NSString *host = url.host.lowercaseString;
    if (([host isEqualToString:@"github.com"] || [host isEqualToString:@"www.github.com"]) &&
        [GHURLRouter routeGitHubURL:url fromViewController:self]) {
        return;
    }
    [[UIApplication sharedApplication] openURL:url];
}

- (void)openForks {
    ForkListViewController *forksVC = [[ForkListViewController alloc] init];
    forksVC.ownerLogin = [self ownerLogin];
    forksVC.repoName = [self repoName];
    [self.navigationController pushViewController:forksVC animated:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == kSectionReadme) return;

    switch ([self rowKindAtIndexPath:indexPath]) {
        case GHRepoRowKindIssues: {
            IssueListViewController *issuesVC = [[IssueListViewController alloc] init];
            issuesVC.ownerLogin = [self ownerLogin];
            issuesVC.repoName = [self repoName];
            [self.navigationController pushViewController:issuesVC animated:YES];
            return;
        }
        case GHRepoRowKindPullRequests: {
            PullRequestListViewController *pullRequestsVC = [[PullRequestListViewController alloc] init];
            pullRequestsVC.ownerLogin = [self ownerLogin];
            pullRequestsVC.repoName = [self repoName];
            [self.navigationController pushViewController:pullRequestsVC animated:YES];
            return;
        }
        case GHRepoRowKindReleases: {
            RepoDetailViewController *releasesVC = [[RepoDetailViewController alloc] init];
            releasesVC.ownerLogin = [self ownerLogin];
            releasesVC.repoName = [self repoName];
            releasesVC.title = GHL(@"Релизы");
            [self.navigationController pushViewController:releasesVC animated:YES];
            return;
        }
        case GHRepoRowKindLatestRelease: {
            if (!self.latestRelease) return;
            ReleaseDetailViewController *releaseVC = [[ReleaseDetailViewController alloc] init];
            releaseVC.releaseInfo = self.latestRelease;
            releaseVC.ownerLogin = [self ownerLogin];
            releaseVC.repoName = [self repoName];
            [self.navigationController pushViewController:releaseVC animated:YES];
            return;
        }
        case GHRepoRowKindMore:
            [self toggleSectionsExpanded];
            return;
        case GHRepoRowKindForks:
            [self openForks];
            return;
        case GHRepoRowKindBranch:
            [self openBranchPicker];
            return;
        case GHRepoRowKindFiles: {
            RepoFilesViewController *filesVC = [[RepoFilesViewController alloc] init];
            filesVC.ownerLogin = [self ownerLogin];
            filesVC.repoName = [self repoName];
            filesVC.path = nil;
            filesVC.branch = self.selectedBranch;
            filesVC.title = GHL(@"Файлы");
            [self.navigationController pushViewController:filesVC animated:YES];
            return;
        }
        case GHRepoRowKindCommits: {
            CommitHistoryViewController *commitsVC = [[CommitHistoryViewController alloc] init];
            commitsVC.ownerLogin = [self ownerLogin];
            commitsVC.repoName = [self repoName];
            commitsVC.branch = self.selectedBranch;
            [self.navigationController pushViewController:commitsVC animated:YES];
            return;
        }
        case GHRepoRowKindActions: {
            ActionsRunsViewController *actionsVC = [[ActionsRunsViewController alloc] init];
            actionsVC.ownerLogin = [self ownerLogin];
            actionsVC.repoName = [self repoName];
            [self.navigationController pushViewController:actionsVC animated:YES];
            return;
        }
        default:
            return;
    }
}

- (void)openBranchPicker {
    if (self.branchNames.count > 0) {
        [self presentBranchActionSheet];
        return;
    }
    NSString *owner = [self ownerLogin];
    NSString *repo = [self repoName];
    if (owner.length == 0 || repo.length == 0) return;
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] branchesForOwner:owner repo:repo completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error || ![jsonObject isKindOfClass:[NSArray class]]) {
            GHPresentRetryAlert(GHL(@"Ошибка"), error.localizedDescription, ^{
                [strongSelf openBranchPicker];
            });
            return;
        }
        NSMutableArray *names = [NSMutableArray array];
        for (NSDictionary *branch in jsonObject) {
            NSString *name = [branch isKindOfClass:[NSDictionary class]] ? branch[@"name"] : nil;
            if ([name isKindOfClass:[NSString class]] && name.length > 0) [names addObject:name];
        }
        if (names.count == 0) return;
        strongSelf.branchNames = names;
        [strongSelf presentBranchActionSheet];
    }];
}

- (void)presentBranchActionSheet {
    NSString *current = [self repoDefaultBranch];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:GHL(@"Выбор ветки")
                                                       delegate:self
                                              cancelButtonTitle:nil
                                         destructiveButtonTitle:nil
                                              otherButtonTitles:nil];
    for (NSString *name in self.branchNames) {
        NSString *title = [name isEqualToString:current] ? [@"✓ " stringByAppendingString:name] : name;
        [sheet addButtonWithTitle:title];
    }
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:GHL(@"Отмена")];
    if (self.tabBarController.tabBar && !self.tabBarController.tabBar.hidden) {
        [sheet showFromTabBar:self.tabBarController.tabBar];
    } else {
        [sheet showInView:self.view];
    }
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == actionSheet.cancelButtonIndex || buttonIndex < 0 || buttonIndex >= (NSInteger)self.branchNames.count) return;
    NSString *branch = self.branchNames[buttonIndex];
    if ([branch isEqualToString:[self repoDefaultBranch]]) return;
    self.selectedBranch = branch;
    [self.tableView reloadData];
    [self fetchReadme];
}

@end
