#import "ReleaseDetailViewController.h"
#import "GHCompat.h"
#import "GHEmojiShortcodes.h"
#import "GHLegacyRefreshControl.h"
#import "DownloadManager.h"
#import "GHThemeManager.h"
#import "GHMarkdownRenderer.h"
#import "GHLocalization.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "SettingsViewController.h"
#import "GHIconRenderer.h"
#import "ReadmeViewController.h"
#import "AppDelegate.h"
#import "GHAvatarLoader.h"
#import "PublicProfileViewController.h"
#import "CommitDetailViewController.h"
#import "RepoDetailViewController.h"
#import "RepoOverviewViewController.h"
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, GHReleaseSectionKind) {
    GHReleaseSectionKindHeader = 0,
    GHReleaseSectionKindNotes,
    GHReleaseSectionKindContributors,
    GHReleaseSectionKindInfo,
    GHReleaseSectionKindAssets
};

typedef NS_ENUM(NSInteger, GHReleaseInfoRow) {
    GHReleaseInfoRowCommit = 0,
    GHReleaseInfoRowTag
};

typedef NS_ENUM(NSInteger, GHReleaseIconKind) {
    GHReleaseIconCommit,
    GHReleaseIconBranch,
    GHReleaseIconTag,
    GHReleaseIconAsset,
    GHReleaseIconSource
};

typedef NS_ENUM(NSInteger, GHDownloadState) {
    GHDownloadStateIdle = 0,
    GHDownloadStateDownloading,
    GHDownloadStateSaved,
    GHDownloadStateFailed
};

static const NSInteger kDownloadCompleteAlertTag = 1;
static const NSInteger kLoginRequiredAlertTag = 2;

static NSArray *GHReactionContents(void) {
    return @[@"+1", @"laugh", @"hooray", @"heart", @"rocket", @"eyes"];
}

static NSString *GHReactionEmoji(NSString *content) {
    if ([content isEqualToString:@"+1"]) return GHEmojiForDisplay(@"👍");
    if ([content isEqualToString:@"laugh"]) return GHEmojiForDisplay(@"😄");
    if ([content isEqualToString:@"hooray"]) return GHEmojiForDisplay(@"🎉");
    if ([content isEqualToString:@"heart"]) return GHEmojiForDisplay(@"❤️");
    if ([content isEqualToString:@"rocket"]) return GHEmojiForDisplay(@"🚀");
    if ([content isEqualToString:@"eyes"]) return GHEmojiForDisplay(@"👀");
    return @"";
}

static BOOL GHUsesTwemojiReactions(void) {
    return [[[UIDevice currentDevice] systemVersion] floatValue] < 5.0f;
}

static NSString *GHReactionTwemojiHex(NSString *content) {
    if ([content isEqualToString:@"+1"]) return @"1f44d";
    if ([content isEqualToString:@"laugh"]) return @"1f604";
    if ([content isEqualToString:@"hooray"]) return @"1f389";
    if ([content isEqualToString:@"heart"]) return @"2764";
    if ([content isEqualToString:@"rocket"]) return @"1f680";
    if ([content isEqualToString:@"eyes"]) return @"1f440";
    return nil;
}

static NSCache *GHReactionTwemojiCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 24;
    });
    return cache;
}

static UIImage *GHReactionResizeImage(UIImage *source, CGFloat size) {
    if (!source || size <= 0) return source;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [source drawInRect:CGRectMake(0, 0, size, size)];
    UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return resized ?: source;
}

static UIImage *GHReactionPlaceholderImage(CGFloat size) {
    static NSCache *placeholders = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        placeholders = [[NSCache alloc] init];
    });
    NSNumber *key = @(size);
    UIImage *image = [placeholders objectForKey:key];
    if (!image) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
        image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (image) [placeholders setObject:image forKey:key];
    }
    return image;
}

static void GHLoadReactionTwemoji(NSString *content, CGFloat size, void (^completion)(UIImage *image)) {
    NSString *hex = GHReactionTwemojiHex(content);
    if (!hex.length) {
        if (completion) completion(nil);
        return;
    }
    NSString *key = [NSString stringWithFormat:@"%@-%ld", hex, (long)lround(size)];
    UIImage *cached = [GHReactionTwemojiCache() objectForKey:key];
    if (cached) {
        if (completion) completion(cached);
        return;
    }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://cdn.jsdelivr.net/gh/jdecked/twemoji@15.1.0/assets/72x72/%@.png", hex]];
    if (!url) {
        if (completion) completion(nil);
        return;
    }
    [NSURLConnection sendAsynchronousRequest:[NSURLRequest requestWithURL:url]
                                       queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 200;
        if (error || status >= 400 || data.length == 0) {
            if (completion) completion(nil);
            return;
        }
        UIImage *raw = [UIImage imageWithData:data];
        UIImage *resized = raw ? GHReactionResizeImage(raw, size) : nil;
        if (resized) [GHReactionTwemojiCache() setObject:resized forKey:key];
        if (completion) completion(resized);
    }];
}

static const CGFloat kNotesVerticalPadding = 10.0;
static const CGFloat kReleaseCardInset = 10.0;
static const CGFloat kReleaseSidePadding = 16.0;

static CGFloat GHReleaseContentWidth(CGFloat tableWidth) {
    CGFloat width = tableWidth > 0 ? tableWidth : 320;
    return width - (GHUsesLegacyLook() ? kReleaseCardInset * 2 : 0);
}

@interface GHReleaseCardBackground : UIView
@property (nonatomic, assign) UIRectCorner corners;
@property (nonatomic, assign) BOOL selected;
@end

@implementation GHReleaseCardBackground

- (void)drawRect:(CGRect)rect {
    BOOL first = (self.corners & UIRectCornerTopLeft) != 0;
    BOOL last = (self.corners & UIRectCornerBottomLeft) != 0;
    CGRect bounds = CGRectInset(self.bounds, kReleaseCardInset + 0.5, 0);
    bounds.origin.y += first ? 0.5 : -1;
    bounds.size.height = CGRectGetHeight(self.bounds) + (first ? -0.5 : 1) + (last ? -0.5 : 1);
    UIBezierPath *card = [UIBezierPath bezierPathWithRoundedRect:bounds
                                             byRoundingCorners:self.corners
                                                   cornerRadii:CGSizeMake(9, 9)];
    UIColor *fill = self.selected ? [UIColor colorWithRed:0.18 green:0.36 blue:0.64 alpha:1] : GHCellBackgroundColor();
    UIColor *border = [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:0.23 alpha:1] : [UIColor colorWithWhite:0.66 alpha:1];
    [fill setFill];
    [border setStroke];
    [card fill];
    [card stroke];
    if (!last) {
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSetFillColorWithColor(context, GHSeparatorColor().CGColor);
        CGContextFillRect(context, CGRectMake(CGRectGetMinX(bounds) + 0.5, CGRectGetHeight(self.bounds) - 1,
                                              CGRectGetWidth(bounds) - 1, 1));
    }
}

@end

@interface GHReleaseCardCell : UITableViewCell
- (void)setCardCorners:(UIRectCorner)corners;
@end

@implementation GHReleaseCardCell

- (void)setCardCorners:(UIRectCorner)corners {
    if (!self.backgroundView) {
        GHReleaseCardBackground *background = [[GHReleaseCardBackground alloc] init];
        background.backgroundColor = [UIColor clearColor];
        background.opaque = NO;
        background.contentMode = UIViewContentModeRedraw;
        self.backgroundView = background;

        GHReleaseCardBackground *selectedBackground = [[GHReleaseCardBackground alloc] init];
        selectedBackground.backgroundColor = [UIColor clearColor];
        selectedBackground.opaque = NO;
        selectedBackground.contentMode = UIViewContentModeRedraw;
        selectedBackground.selected = YES;
        self.selectedBackgroundView = selectedBackground;
    }
    GHReleaseCardBackground *background = (GHReleaseCardBackground *)self.backgroundView;
    GHReleaseCardBackground *selectedBackground = (GHReleaseCardBackground *)self.selectedBackgroundView;
    background.corners = corners;
    selectedBackground.corners = corners;
    [background setNeedsDisplay];
    [selectedBackground setNeedsDisplay];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect frame = self.contentView.frame;
    frame.origin.x = kReleaseCardInset;
    frame.size.width = GHReleaseContentWidth(CGRectGetWidth(self.bounds));
    self.contentView.frame = frame;
}

@end

@interface GHDownloadItem : NSObject
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) NSString *downloadURLString;
@property (nonatomic, assign) long long sizeBytes;
@property (nonatomic, assign) float downloadProgress;
@property (nonatomic, assign) GHDownloadState state;
@property (nonatomic, assign) BOOL isSourceArchive;
@end

@implementation GHDownloadItem
@end

@interface GHReleaseReactionOverlay : UIControl
@property (nonatomic, weak) UIButton *anchor;
@property (nonatomic, weak) UITableView *tableView;
@property (nonatomic, weak) UINavigationBar *navigationBar;
@property (nonatomic, weak) UITabBar *tabBar;
@property (nonatomic, strong) UIView *card;
@end

@implementation GHReleaseReactionOverlay

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.card) return;

    CGRect viewport = self.bounds;
    if (self.tableView.window) {
        CGRect tableBounds = [self.tableView convertRect:self.tableView.bounds toView:self];
        CGRect intersection = CGRectIntersection(viewport, tableBounds);
        if (!CGRectIsEmpty(intersection)) viewport = intersection;
    }
    if (self.navigationBar.window && !self.navigationBar.hidden) {
        CGRect navBounds = [self.navigationBar convertRect:self.navigationBar.bounds toView:self];
        CGFloat top = MAX(CGRectGetMinY(viewport), CGRectGetMaxY(navBounds));
        viewport.size.height = CGRectGetMaxY(viewport) - top;
        viewport.origin.y = top;
    }
    if (self.tabBar.window && !self.tabBar.hidden) {
        CGRect tabBounds = [self.tabBar convertRect:self.tabBar.bounds toView:self];
        viewport.size.height = MIN(CGRectGetMaxY(viewport), CGRectGetMinY(tabBounds)) - CGRectGetMinY(viewport);
    }
    if (CGRectIsEmpty(viewport)) viewport = self.bounds;

    const CGFloat margin = 8;
    const CGFloat preferredCellSize = 60;
    UIView *backdrop = nil;
    NSMutableArray *tiles = [NSMutableArray array];
    for (UIView *subview in self.card.subviews) {
        if (subview.tag == 175405) {
            backdrop = subview;
        } else {
            [tiles addObject:subview];
        }
    }
    NSUInteger count = tiles.count;
    NSUInteger columns = MIN(count, CGRectGetHeight(viewport) < 220 ? 4 : 3);
    if (columns == 0) return;
    NSUInteger rows = (count + columns - 1) / columns;
    CGFloat cellSize = floor(MIN(preferredCellSize, MIN((CGRectGetWidth(viewport) - 4 * margin) / columns,
                                                       (CGRectGetHeight(viewport) - 4 * margin) / rows)));
    if (cellSize <= 0) return;
    CGSize size = CGSizeMake(columns * cellSize + 2 * margin, rows * cellSize + 2 * margin);
    self.card.bounds = (CGRect){CGPointZero, size};
    if (backdrop) {
        backdrop.frame = self.card.bounds;
        [self.card sendSubviewToBack:backdrop];
        [backdrop setNeedsDisplay];
    }
    [tiles enumerateObjectsUsingBlock:^(UIView *tile, NSUInteger index, BOOL *stop) {
        tile.frame = CGRectMake(margin + index % columns * cellSize, margin + index / columns * cellSize, cellSize, cellSize);
    }];

    CGRect anchor = self.anchor.window ? [self.anchor convertRect:self.anchor.bounds toView:self] : CGRectNull;
    if (!CGRectIntersectsRect(viewport, anchor)) {
        self.card.center = CGPointMake(CGRectGetMidX(viewport), CGRectGetMidY(viewport));
        return;
    }

    CGRect usable = CGRectInset(viewport, margin, margin);
    CGFloat x = CGRectGetMidX(anchor) - size.width / 2;
    CGFloat y = CGRectGetMaxY(anchor) + margin;
    if (y + size.height > CGRectGetMaxY(usable)) y = CGRectGetMinY(anchor) - size.height - margin;
    if (y < CGRectGetMinY(usable) && CGRectGetMaxX(anchor) + margin + size.width <= CGRectGetMaxX(usable)) {
        x = CGRectGetMaxX(anchor) + margin;
        y = CGRectGetMidY(anchor) - size.height / 2;
    }
    x = MIN(MAX(CGRectGetMinX(usable), x), CGRectGetMaxX(usable) - size.width);
    y = MIN(MAX(CGRectGetMinY(usable), y), CGRectGetMaxY(usable) - size.height);
    self.card.center = CGPointMake(x + size.width / 2, y + size.height / 2);
}

@end

@interface ReleaseDetailViewController () <UIActionSheetDelegate>
@property (nonatomic, strong) GHReleaseReactionOverlay *reactionOverlay;
@property (nonatomic, strong) NSArray *downloadItems;
@property (nonatomic, strong) NSArray *sectionKinds;
@property (nonatomic, strong) NSArray *contributors;
@property (nonatomic, assign) BOOL contributorsExpanded;
@property (nonatomic, assign) BOOL isLatestRelease;
@property (nonatomic, assign) NSInteger actionSheetItemIndex;
@property (nonatomic, strong) NSIndexPath *downloadingIndexPath;
@property (nonatomic, copy) NSString *lastDownloadedFilePath;
@property (nonatomic, strong) UIDocumentInteractionController *documentInteractionController;

@property (nonatomic, strong) UIWebView *notesWebView;
@property (nonatomic, assign) CGFloat notesWebViewHeight;
@property (nonatomic, assign) BOOL notesHTMLReady;

@property (nonatomic, copy) NSString *notesFullHTML;
@property (nonatomic, strong) NSURL *notesBaseURL;

@property (nonatomic, assign) BOOL notesIsClipped;

@property (nonatomic, copy) NSString *notesPreviewBodyHTML;
@property (nonatomic, assign) CGFloat legacyTableWidth;

@property (nonatomic, assign) BOOL notesWebViewUnloadedForBackground;

@property (nonatomic, strong) NSMutableDictionary *reactionCounts;

@property (nonatomic, strong) NSMutableDictionary *myReactionIDs;
@property (nonatomic, copy) NSString *currentUsername;
@property (nonatomic, assign) BOOL reactionsActionInProgress;
@end

@implementation ReleaseDetailViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _notesWebViewHeight = 44;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.reactionCounts = [NSMutableDictionary dictionary];
    self.myReactionIDs = [NSMutableDictionary dictionary];
    self.actionSheetItemIndex = -1;
    [self buildDownloadItems];
    [self buildContributors];
    [self rebuildSections];
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 24)];
    [self loadReleaseNotesHTML];
    if (GHUsesTwemojiReactions()) {
        for (NSString *content in GHReactionContents()) {
            GHLoadReactionTwemoji(content, 16.0, nil);
            GHLoadReactionTwemoji(content, 28.0, nil);
        }
    }
    [self loadReactions];
    [self checkLatestRelease];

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

    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:GHL(@"Назад")
                                                                                style:UIBarButtonItemStylePlain
                                                                               target:nil
                                                                               action:nil];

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
    [self applyTheme];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self dismissReactionPicker];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self.reactionOverlay setNeedsLayout];
    if (!GHUsesLegacyLook()) return;

    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0 || width == self.legacyTableWidth) return;
    self.legacyTableWidth = width;
    if (self.notesWebView && CGRectGetWidth(self.notesWebView.frame) != [self notesPreviewWidth]) {
        [self renderNotesPreview];
    }
    [self.tableView reloadData];
}

- (void)handleAppDidEnterBackground {
    if (!self.notesWebView || self.notesPreviewBodyHTML.length == 0) return;
    self.notesWebViewUnloadedForBackground = YES;

    GHDisposeWebView(self.notesWebView);
    self.notesWebView = nil;
}

- (void)handleAppWillEnterForeground {
    if (!self.notesWebViewUnloadedForBackground) return;

    if (!self.isViewLoaded || !self.view.window) return;
    [self reloadNotesWebViewAfterBackgroundUnload];
}

- (void)reloadNotesWebViewAfterBackgroundUnload {
    self.notesWebViewUnloadedForBackground = NO;
    [self renderNotesPreview];
}

- (CGFloat)notesPreviewWidth {
    return GHReleaseContentWidth(CGRectGetWidth(self.tableView.bounds)) - 20;
}

- (void)renderNotesPreview {
    if (self.notesPreviewBodyHTML.length == 0 || self.notesWebViewUnloadedForBackground) return;

    CGFloat width = [self notesPreviewWidth];
    if (self.notesWebView == nil) {
        self.notesWebView = [[UIWebView alloc] initWithFrame:CGRectMake(0, 0, width, 1)];
        self.notesWebView.delegate = self;
        self.notesWebView.opaque = NO;
        self.notesWebView.backgroundColor = [UIColor clearColor];
        self.notesWebView.scrollView.scrollEnabled = NO;
        self.notesWebView.scrollView.bounces = NO;
        self.notesWebView.dataDetectorTypes = UIDataDetectorTypeNone;
        if (GHUsesLegacyLook()) {
            self.notesWebView.layer.cornerRadius = 6;
            self.notesWebView.layer.masksToBounds = YES;
            self.notesWebView.layer.borderWidth = 1;
            self.notesWebView.layer.borderColor = GHSeparatorColor().CGColor;
        }
    }
    CGRect frame = self.notesWebView.frame;
    frame.size.width = width;
    self.notesWebView.frame = frame;
    NSString *html = [GHMarkdownRenderer htmlDocumentWrappingBody:self.notesPreviewBodyHTML pixelWidth:width];
    [self.notesWebView loadHTMLString:html baseURL:self.notesBaseURL];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.notesWebViewUnloadedForBackground) {
        [self reloadNotesWebViewAfterBackgroundUnload];
    }
}

- (void)handleLanguageDidChange {
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:GHL(@"Назад")
                                                                                style:UIBarButtonItemStylePlain
                                                                               target:nil
                                                                               action:nil];
    GHDisposeWebView(self.notesWebView);
    self.notesWebView = nil;
    self.notesHTMLReady = NO;
    self.notesFullHTML = nil;
    [self buildDownloadItems];
    [self buildContributors];
    [self rebuildSections];
    [self loadReleaseNotesHTML];
    [self updateComparisonButton];
    [self.tableView reloadData];
}

- (void)handlePullToRefresh {
    long long releaseID = [self releaseID];
    if (releaseID == 0 || self.ownerLogin.length == 0 || self.repoName.length == 0) {
        if (GHPullToRefreshAvailable()) { [self.refreshControl endRefreshing]; } else { [self.gh_legacyRefreshControl endRefreshing]; }
        return;
    }

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] releaseForOwner:self.ownerLogin
                                            repo:self.repoName
                                       releaseID:releaseID
                                      completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }

        if (error || ![jsonObject isKindOfClass:[NSDictionary class]]) {

            return;
        }

        strongSelf.releaseInfo = jsonObject;
        GHDisposeWebView(strongSelf.notesWebView);
        strongSelf.notesWebView = nil;
        strongSelf.notesHTMLReady = NO;
        strongSelf.notesFullHTML = nil;
        [strongSelf buildDownloadItems];
        [strongSelf buildContributors];
        [strongSelf rebuildSections];
        [strongSelf loadReleaseNotesHTML];
        [strongSelf loadReactions];
        [strongSelf checkLatestRelease];
        [strongSelf updateComparisonButton];
        [strongSelf.tableView reloadData];
    }];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    GHDisposeWebView(_notesWebView);
}

- (void)applyTheme {
    if (GHUsesLegacyLook()) {
        GHApplyGroupedTableBackground(self.tableView);
    } else {
        self.tableView.backgroundView = nil;
        self.tableView.backgroundColor = GHCellBackgroundColor();
    }
    self.tableView.separatorColor = GHSeparatorColor();
    [self updateComparisonButton];

    if (self.notesWebView != nil) {
        if (GHUsesLegacyLook()) self.notesWebView.layer.borderColor = GHSeparatorColor().CGColor;
        BOOL isDark = [GHThemeManager sharedManager].darkModeEnabled;
        NSString *js = [GHMarkdownRenderer themeToggleScriptForDarkModeEnabled:isDark];
        [self.notesWebView stringByEvaluatingJavaScriptFromString:js];
    }

    [self.tableView reloadData];
}

- (void)updateComparisonButton {
    id tag = self.releaseInfo[@"tag_name"];
    id draft = self.releaseInfo[@"draft"];
    BOOL available = [tag isKindOfClass:[NSString class]] && [tag length] > 0 &&
        self.ownerLogin.length > 0 && self.repoName.length > 0 &&
        !([draft respondsToSelector:@selector(boolValue)] && [draft boolValue]);
    UIBarButtonItem *shareItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                                                                               target:self
                                                                               action:@selector(shareReleaseLink)];
    if (available) {
        self.navigationItem.rightBarButtonItems = @[GHMakeThemedTextBarButton(GHL(@"Сравнить"), self, @selector(compareRelease)), shareItem];
    } else {
        self.navigationItem.rightBarButtonItems = @[shareItem];
    }
}

- (void)shareReleaseLink {
    NSString *htmlURL = [self.releaseInfo[@"html_url"] isKindOfClass:[NSString class]] ? self.releaseInfo[@"html_url"] : nil;
    NSString *tag = [self.releaseInfo[@"tag_name"] isKindOfClass:[NSString class]] ? self.releaseInfo[@"tag_name"] : nil;
    NSURL *url = htmlURL.length > 0 ? [NSURL URLWithString:htmlURL] : nil;
    if (!url && self.ownerLogin.length > 0 && self.repoName.length > 0 && tag.length > 0) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/%@/releases/tag/%@", self.ownerLogin, self.repoName, tag]];
    }
    if (!url) return;
    NSString *title = [self.releaseInfo[@"name"] isKindOfClass:[NSString class]] && [self.releaseInfo[@"name"] length] > 0
        ? self.releaseInfo[@"name"] : tag;
    GHPresentLinkActionSheet(self, url, title);
}

- (void)compareRelease {
    RepoDetailViewController *picker = [[RepoDetailViewController alloc] init];
    picker.ownerLogin = self.ownerLogin;
    picker.repoName = self.repoName;
    picker.comparisonHeadRelease = self.releaseInfo;
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)buildDownloadItems {
    NSMutableArray *items = [NSMutableArray array];

    NSArray *assets = [self.releaseInfo[@"assets"] isKindOfClass:[NSArray class]] ? self.releaseInfo[@"assets"] : @[];
    for (NSDictionary *asset in assets) {
        if (![asset isKindOfClass:[NSDictionary class]]) continue;
        GHDownloadItem *item = [[GHDownloadItem alloc] init];
        item.displayName = asset[@"name"];
        item.fileName = asset[@"name"];
        item.downloadURLString = asset[@"browser_download_url"];
        NSNumber *size = asset[@"size"];
        item.sizeBytes = size.longLongValue;
        [items addObject:item];
    }

    id tagValue = self.releaseInfo[@"tag_name"];
    NSString *tagName = [tagValue isKindOfClass:[NSString class]] ? tagValue : @"release";
    NSString *zipURL = self.releaseInfo[@"zipball_url"];
    NSString *tarURL = self.releaseInfo[@"tarball_url"];

    if (zipURL.length > 0) {
        GHDownloadItem *item = [[GHDownloadItem alloc] init];
        item.displayName = GHL(@"Исходный код (zip)");
        item.isSourceArchive = YES;
        item.fileName = [NSString stringWithFormat:@"source-%@.zip", tagName];
        item.downloadURLString = zipURL;
        item.sizeBytes = 0;
        [items addObject:item];
    }
    if (tarURL.length > 0) {
        GHDownloadItem *item = [[GHDownloadItem alloc] init];
        item.displayName = GHL(@"Исходный код (tar.gz)");
        item.isSourceArchive = YES;
        item.fileName = [NSString stringWithFormat:@"source-%@.tar.gz", tagName];
        item.downloadURLString = tarURL;
        item.sizeBytes = 0;
        [items addObject:item];
    }

    self.downloadItems = items;
}

- (void)loadReleaseNotesHTML {
    self.notesPreviewBodyHTML = nil;
    id bodyValue = self.releaseInfo[@"body"];
    NSString *body = [bodyValue isKindOfClass:[NSString class]] ? bodyValue : @"";

    if (body.length == 0) {
        self.notesHTMLReady = NO;
        return;
    }

    NSString *ownerLogin = [self ownerLoginFromReleaseURL];
    NSURL *baseURL = ownerLogin.length > 0
        ? [NSURL URLWithString:[NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/", ownerLogin]]
        : nil;
    self.notesBaseURL = baseURL;

    static const NSUInteger kNotesPreviewClipThreshold = 1000;
    BOOL needsClip = body.length > kNotesPreviewClipThreshold;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{

        NSString *previewMarkdown = needsClip
            ? [self safeMarkdownPrefixOfString:body maxLength:kNotesPreviewClipThreshold]
            : body;
        NSString *previewBodyHTML = [GHMarkdownRenderer downscaleRemoteImagesInHTML:[GHMarkdownRenderer bodyHTMLFromMarkdown:previewMarkdown]];
        if (needsClip) {
            previewBodyHTML = [NSString stringWithFormat:
                @"<div class=\"readme-clip\">%@</div><a href=\"app://release-notes-full\" class=\"show-more\">%@<span class=\"show-more-chev\"></span></a>",
                [GHMarkdownRenderer autoCloseUnclosedTagsInHTML:previewBodyHTML], GHL(@"Читать полностью")];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;

            if (![strongSelf.releaseInfo[@"body"] isEqual:body]) return;

            strongSelf.notesIsClipped = needsClip;
            strongSelf.notesPreviewBodyHTML = previewBodyHTML;
            [strongSelf renderNotesPreview];
        });

        if (!needsClip) return;

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            NSString *fullBodyHTML = [GHMarkdownRenderer downscaleRemoteImagesInHTML:[GHMarkdownRenderer bodyHTMLFromMarkdown:body]];
            NSString *fullHTML = [GHMarkdownRenderer htmlDocumentWrappingBody:fullBodyHTML];

            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                if (![strongSelf.releaseInfo[@"body"] isEqual:body]) return;
                strongSelf.notesFullHTML = fullHTML;
            });
        });
    });
}

- (NSString *)safeMarkdownPrefixOfString:(NSString *)markdown maxLength:(NSUInteger)maxLength {
    NSUInteger length = MIN(markdown.length, maxLength);
    NSString *candidate = [markdown substringToIndex:length];

    NSRange lastParagraphBreak = [candidate rangeOfString:@"\n\n" options:NSBackwardsSearch];
    if (lastParagraphBreak.location != NSNotFound && lastParagraphBreak.location > 0) {
        return [candidate substringToIndex:lastParagraphBreak.location];
    }

    NSRange lastClosingParen = [candidate rangeOfString:@")" options:NSBackwardsSearch];
    if (lastClosingParen.location != NSNotFound) {
        return [candidate substringToIndex:lastClosingParen.location + 1];
    }

    return candidate;
}

- (NSString *)ownerLoginFromReleaseURL {
    NSString *htmlURL = self.releaseInfo[@"html_url"];
    if (![htmlURL isKindOfClass:[NSString class]]) return nil;
    NSArray *parts = [htmlURL componentsSeparatedByString:@"/"];

    NSUInteger idx = [parts indexOfObject:@"github.com"];
    if (idx != NSNotFound && idx + 2 < parts.count) {
        return [NSString stringWithFormat:@"%@/%@", parts[idx + 1], parts[idx + 2]];
    }
    return nil;
}

- (long long)releaseID {
    id releaseIDValue = self.releaseInfo[@"id"];
    if ([releaseIDValue respondsToSelector:@selector(longLongValue)]) {
        return [(NSNumber *)releaseIDValue longLongValue];
    }
    return 0;
}

- (void)loadReactions {
    long long releaseID = [self releaseID];
    if (releaseID == 0 || self.ownerLogin.length == 0 || self.repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] reactionsForOwner:self.ownerLogin
                                              repo:self.repoName
                                         releaseID:releaseID
                                        completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        if (error || ![jsonObject isKindOfClass:[NSArray class]]) return;
        [strongSelf applyReactionsList:jsonObject];
    }];
}

- (void)applyReactionsList:(NSArray *)reactions {
    __weak typeof(self) weakSelf = self;
    void (^finish)(void) = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        NSMutableDictionary *counts = [NSMutableDictionary dictionary];
        NSMutableDictionary *mine = [NSMutableDictionary dictionary];
        for (NSDictionary *reaction in reactions) {
            if (![reaction isKindOfClass:[NSDictionary class]]) continue;
            NSString *content = reaction[@"content"];
            if (![content isKindOfClass:[NSString class]]) continue;

            counts[content] = @([counts[content] integerValue] + 1);

            id reactionID = reaction[@"id"];
            NSDictionary *user = [reaction[@"user"] isKindOfClass:[NSDictionary class]] ? reaction[@"user"] : nil;
            NSString *login = [user[@"login"] isKindOfClass:[NSString class]] ? user[@"login"] : nil;
            if (strongSelf.currentUsername.length > 0 && [login isEqualToString:strongSelf.currentUsername] &&
                [reactionID respondsToSelector:@selector(longLongValue)]) {
                mine[content] = reactionID;
            }
        }
        strongSelf.reactionCounts = counts;
        strongSelf.myReactionIDs = mine;

        [strongSelf.tableView reloadData];
    };

    if (self.currentUsername.length > 0 || ![GHAuthManager sharedManager].isAuthenticated) {
        finish();
        return;
    }

    [[GHAPIClient sharedClient] currentUserWithCompletion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *login = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject[@"login"] : nil;
        if ([login isKindOfClass:[NSString class]]) strongSelf.currentUsername = login;
        finish();
    }];
}

static const NSInteger kReactionButtonTagBase = 9000;
static const NSInteger kReactionAddButtonTag = 9099;
static const NSInteger kReactionsScrollViewTag = 9600;

static const NSInteger kReactionPillBackgroundTagOffset = 100;
static const CGFloat kReactionButtonHeight = 30.0;
static const CGFloat kReactionsRowHeight = 46.0;

- (void)layoutReactionButtonsInCell:(UITableViewCell *)cell topY:(CGFloat)topY {
    [[cell.contentView viewWithTag:kReactionsScrollViewTag] removeFromSuperview];

    CGFloat width = GHReleaseContentWidth(CGRectGetWidth(self.tableView.bounds));
    CGFloat scrollY = topY + (kReactionsRowHeight - kReactionButtonHeight) / 2.0;

    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectMake(0, scrollY, width, kReactionButtonHeight)];
    scrollView.tag = kReactionsScrollViewTag;
    if (!GHUsesLegacyLook()) scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    scrollView.showsHorizontalScrollIndicator = NO;
    scrollView.showsVerticalScrollIndicator = NO;
    scrollView.backgroundColor = [UIColor clearColor];

    scrollView.scrollEnabled = YES;
    scrollView.userInteractionEnabled = YES;

    CGFloat x = 15;
    CGFloat spacing = 8;

    UIButton *addButton = [self reactionAddButton];
    addButton.tag = kReactionAddButtonTag;
    addButton.frame = CGRectMake(x, 0, kReactionButtonHeight, kReactionButtonHeight);
    [scrollView addSubview:addButton];
    x += kReactionButtonHeight + spacing;

    BOOL useTwemoji = GHUsesTwemojiReactions();
    NSArray *contents = GHReactionContents();
    for (NSInteger i = 0; i < (NSInteger)contents.count; i++) {
        NSString *content = contents[i];
        NSInteger count = [self.reactionCounts[content] integerValue];
        if (count <= 0) continue;

        BOOL isMine = self.myReactionIDs[content] != nil;
        NSString *title = useTwemoji
            ? [NSString stringWithFormat:@" %ld", (long)count]
            : [NSString stringWithFormat:@"%@ %ld", GHReactionEmoji(content), (long)count];

        UIButton *button = [self reactionPillButtonWithTitle:title height:kReactionButtonHeight];
        button.tag = kReactionButtonTagBase + i;
        [button setTitleColor:isMine ? GHReactionAccentColor() : GHPrimaryTextColor() forState:UIControlStateNormal];
        if (useTwemoji) {
            NSString *hex = GHReactionTwemojiHex(content);
            UIImage *cached = hex.length ? [GHReactionTwemojiCache() objectForKey:[NSString stringWithFormat:@"%@-16", hex]] : nil;
            [button setImage:(cached ?: GHReactionPlaceholderImage(16.0)) forState:UIControlStateNormal];
            if (!cached) {
                __weak UIButton *weakButton = button;
                GHLoadReactionTwemoji(content, 16.0, ^(UIImage *image) {
                    UIButton *strongButton = weakButton;
                    if (strongButton && image) [strongButton setImage:image forState:UIControlStateNormal];
                });
            }
        }
        [button addTarget:self action:@selector(reactionPillTapped:) forControlEvents:UIControlEventTouchUpInside];

        CGSize fitSize = [button sizeThatFits:CGSizeMake(CGFLOAT_MAX, kReactionButtonHeight)];
        CGFloat itemWidth = MAX(fitSize.width, kReactionButtonHeight);
        if (useTwemoji) itemWidth = MAX(itemWidth, 44.0);
        CGRect pillFrame = CGRectMake(x, 0, itemWidth, kReactionButtonHeight);

        UIView *pillBackground = [[UIView alloc] initWithFrame:pillFrame];
        GHStyleLegacyRoundedView(pillBackground, kReactionButtonHeight / 2.0,
                                 isMine ? GHReactionSelectedBackgroundColor() : GHReactionPillBackgroundColor(),
                                 GHReactionPillBorderColor());
        if (kCFCoreFoundationVersionNumber >= kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
            pillBackground.layer.masksToBounds = YES;
            pillBackground.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
        }
        pillBackground.userInteractionEnabled = NO;

        pillBackground.tag = kReactionButtonTagBase + kReactionPillBackgroundTagOffset + i;
        [scrollView addSubview:pillBackground];

        button.backgroundColor = [UIColor clearColor];
        button.frame = pillFrame;
        [scrollView addSubview:button];
        x += itemWidth + spacing;
    }

    scrollView.contentSize = CGSizeMake(x + 15 - spacing, kReactionButtonHeight);
    [cell.contentView addSubview:scrollView];
    self.reactionOverlay.anchor = addButton;
    [self.reactionOverlay setNeedsLayout];
}

- (UIButton *)reactionAddButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    UIImage *smileyIcon = [GHIconRenderer smileyIconWithColor:GHSecondaryTextColor() size:kReactionButtonHeight * 0.6];
    [button setImage:smileyIcon forState:UIControlStateNormal];
    GHStyleLegacyRoundedView(button, kReactionButtonHeight / 2.0, GHReactionPillBackgroundColor(), GHReactionPillBorderColor());
    if (kCFCoreFoundationVersionNumber >= kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        button.layer.masksToBounds = YES;
        button.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    } else if (button.imageView) {
        [button bringSubviewToFront:button.imageView];
    }
    [button addTarget:self action:@selector(reactionAddButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIButton *)reactionPillButtonWithTitle:(NSString *)title height:(CGFloat)height {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.titleLabel.font = [UIFont systemFontOfSize:15];
    [button setTitle:title forState:UIControlStateNormal];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    return button;
}

- (void)bounceView:(UIView *)view {
    view.transform = CGAffineTransformMakeScale(0.85, 0.85);
    [UIView animateWithDuration:0.1
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        view.transform = CGAffineTransformMakeScale(1.08, 1.08);
    }
                     completion:^(BOOL finished) {
        [UIView animateWithDuration:0.1
                              delay:0
                            options:UIViewAnimationOptionCurveEaseIn
                         animations:^{
            view.transform = CGAffineTransformIdentity;
        }
                         completion:nil];
    }];
}

- (void)reactionPillTapped:(UIButton *)sender {
    NSInteger index = sender.tag - kReactionButtonTagBase;
    NSArray *contents = GHReactionContents();
    if (index < 0 || index >= (NSInteger)contents.count) return;
    [self bounceView:sender];

    UIView *background = [sender.superview viewWithTag:sender.tag + kReactionPillBackgroundTagOffset];
    if (background != nil) {
        [self bounceView:background];
    }
    [self requestReactionForContent:contents[index]];
}

- (void)reactionAddButtonTapped:(UIButton *)sender {
    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self presentLoginRequiredAlert];
        return;
    }
    [self bounceView:sender];
    [self presentReactionPickerFromButton:sender];
}

- (void)presentLoginRequiredAlert {
    UIAlertView *loginAlert = [[UIAlertView alloc] initWithTitle:GHL(@"Нужен вход")
                                                          message:GHL(@"Чтобы оставить реакцию, войдите в аккаунт в настройках.")
                                                         delegate:self
                                                cancelButtonTitle:GHL(@"Отмена")
                                                otherButtonTitles:GHL(@"Войти"), nil];
    loginAlert.tag = kLoginRequiredAlertTag;
    [loginAlert show];
}

- (void)presentReactionPickerFromButton:(UIButton *)button {
    UIView *host = self.navigationController.view ?: self.view;
    [self.reactionOverlay removeFromSuperview];

    NSArray *contents = GHReactionContents();

    GHReleaseReactionOverlay *dimmer = [[GHReleaseReactionOverlay alloc] initWithFrame:host.bounds];
    dimmer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dimmer.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    dimmer.anchor = button;
    dimmer.tableView = self.tableView;
    dimmer.navigationBar = self.navigationController.navigationBar;
    dimmer.tabBar = self.tabBarController.tabBar;
    [dimmer addTarget:self action:@selector(dismissReactionPicker) forControlEvents:UIControlEventTouchUpInside];
    self.reactionOverlay = dimmer;
    [host addSubview:dimmer];

    UIView *card = [[UIView alloc] init];
    GHStyleLegacyRoundedView(card, 14.0, GHCellBackgroundColor(),
                             kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0 ? GHSeparatorColor() : nil);
    card.layer.masksToBounds = NO;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.3;
    card.layer.shadowRadius = 10;
    card.layer.shadowOffset = CGSizeMake(0, 3);
    card.alpha = 0;
    dimmer.card = card;
    [dimmer addSubview:card];
    BOOL useTwemoji = GHUsesTwemojiReactions();
    for (NSInteger i = 0; i < contents.count; i++) {
        UIView *tile = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 60, 60)];
        [card addSubview:tile];
        BOOL isMine = self.myReactionIDs[contents[i]] != nil;

        if (isMine) {
            static const CGFloat kHighlightInset = 8;
            UIView *highlight = [[UIView alloc] initWithFrame:CGRectInset(tile.bounds, kHighlightInset, kHighlightInset)];
            highlight.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            GHStyleLegacyRoundedView(highlight, CGRectGetWidth(highlight.bounds) / 2.0, GHReactionSelectedBackgroundColor(), nil);
            highlight.layer.masksToBounds = YES;
            highlight.userInteractionEnabled = NO;
            [tile addSubview:highlight];
        }

        UIButton *emojiButton = [UIButton buttonWithType:UIButtonTypeCustom];
        emojiButton.frame = tile.bounds;
        emojiButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        emojiButton.tag = kReactionButtonTagBase + i;
        if (useTwemoji) {
            [emojiButton setTitle:nil forState:UIControlStateNormal];
            __weak UIButton *weakEmojiButton = emojiButton;
            GHLoadReactionTwemoji(contents[i], 28.0, ^(UIImage *image) {
                UIButton *strongEmojiButton = weakEmojiButton;
                if (strongEmojiButton && image) [strongEmojiButton setImage:image forState:UIControlStateNormal];
            });
        } else {
            emojiButton.titleLabel.font = [UIFont systemFontOfSize:28];
            [emojiButton setTitle:GHReactionEmoji(contents[i]) forState:UIControlStateNormal];
        }
        emojiButton.backgroundColor = [UIColor clearColor];
        [emojiButton addTarget:self action:@selector(reactionPickerEmojiTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tile addSubview:emojiButton];
    }
    [dimmer setNeedsLayout];
    [dimmer layoutIfNeeded];
    card.transform = CGAffineTransformMakeScale(0.85, 0.85);

    [UIView animateWithDuration:0.18 animations:^{
        dimmer.alpha = 1;
        card.alpha = 1;
        card.transform = CGAffineTransformIdentity;
    }];
}

- (void)dismissReactionPicker {
    GHReleaseReactionOverlay *overlay = self.reactionOverlay;
    self.reactionOverlay = nil;
    if (!overlay) return;
    overlay.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.15 animations:^{
        overlay.alpha = 0;
        overlay.card.transform = CGAffineTransformMakeScale(0.85, 0.85);
    } completion:^(BOOL finished) {
        [overlay removeFromSuperview];
    }];
}

- (void)reactionPickerEmojiTapped:(UIButton *)sender {
    NSInteger index = sender.tag - kReactionButtonTagBase;
    NSArray *contents = GHReactionContents();
    [self dismissReactionPicker];
    if (index < 0 || index >= (NSInteger)contents.count) return;
    [self requestReactionForContent:contents[index]];
}

- (void)requestReactionForContent:(NSString *)content {
    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self presentLoginRequiredAlert];
        return;
    }
    if (self.reactionsActionInProgress) return;
    [self toggleReactionForContent:content];
}

- (void)toggleReactionForContent:(NSString *)content {
    long long releaseID = [self releaseID];
    if (releaseID == 0 || self.ownerLogin.length == 0 || self.repoName.length == 0) return;

    id existingReactionID = self.myReactionIDs[content];
    BOOL wasMine = existingReactionID != nil;
    if (wasMine && [existingReactionID longLongValue] <= 0) return;
    self.reactionsActionInProgress = YES;

    NSMutableDictionary *counts = [self.reactionCounts mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *mine = [self.myReactionIDs mutableCopy] ?: [NSMutableDictionary dictionary];
    NSInteger currentCount = [counts[content] integerValue];
    if (wasMine) {
        counts[content] = @(MAX(0, currentCount - 1));
        [mine removeObjectForKey:content];
    } else {
        counts[content] = @(currentCount + 1);
        mine[content] = @(-1);
    }
    self.reactionCounts = counts;
    self.myReactionIDs = mine;
    [self reloadReactionsRowAnimated];

    __weak typeof(self) weakSelf = self;
    void (^revertWithError)(NSString *) = ^(NSString *message) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.reactionsActionInProgress = NO;

        [strongSelf loadReactions];
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Не удалось отправить реакцию")
                                                         message:message
                                                        delegate:nil
                                               cancelButtonTitle:@"OK"
                                               otherButtonTitles:nil];
        [alert show];
    };

    if (wasMine) {
        [[GHAPIClient sharedClient] deleteReactionForOwner:self.ownerLogin
                                                        repo:self.repoName
                                                   releaseID:releaseID
                                                  reactionID:[existingReactionID longLongValue]
                                                  completion:^(NSInteger statusCode, NSString *message, NSError *error) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (error || statusCode != 204) {
                revertWithError(message.length > 0 ? message : (error.localizedDescription ?: GHL(@"неизвестная ошибка")));
                return;
            }
            strongSelf.reactionsActionInProgress = NO;

        }];
    } else {
        [[GHAPIClient sharedClient] addReactionForOwner:self.ownerLogin
                                                     repo:self.repoName
                                                releaseID:releaseID
                                                  content:content
                                               completion:^(id jsonObject, NSError *error) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (error) {
                revertWithError(error.localizedDescription ?: GHL(@"неизвестная ошибка"));
                return;
            }
            strongSelf.reactionsActionInProgress = NO;

            id realID = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject[@"id"] : nil;
            if ([realID respondsToSelector:@selector(longLongValue)]) {
                NSMutableDictionary *updatedMine = [strongSelf.myReactionIDs mutableCopy];
                updatedMine[content] = realID;
                strongSelf.myReactionIDs = updatedMine;
            }
            [strongSelf reloadReactionsRowAnimated];
        }];
    }
}

- (void)reloadReactionsRowAnimated {
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        [self.tableView reloadData];
        return;
    }
    [UIView transitionWithView:self.tableView
                       duration:0.2
                        options:UIViewAnimationOptionTransitionCrossDissolve
                     animations:^{
        [self.tableView reloadData];
    }
                     completion:nil];
}

- (BOOL)webView:(UIWebView *)webView
    shouldStartLoadWithRequest:(NSURLRequest *)request
                navigationType:(UIWebViewNavigationType)navigationType {
    if ([request.URL.scheme isEqualToString:@"app"] && [request.URL.host isEqualToString:@"release-notes-full"]) {
        if (self.notesFullHTML.length > 0) {
            ReadmeViewController *fullVC = [[ReadmeViewController alloc] init];
            fullVC.html = self.notesFullHTML;
            fullVC.baseURL = self.notesBaseURL;
            fullVC.title = GHL(@"Описание");

            fullVC.titleTranslationKey = @"Описание";
            [self.navigationController pushViewController:fullVC animated:YES];
        }
        return NO;
    }
    return YES;
}

- (void)webViewDidFinishLoad:(UIWebView *)webView {

    if (webView != self.notesWebView || self.notesWebViewUnloadedForBackground) return;
    NSString *heightString = [self.notesWebView stringByEvaluatingJavaScriptFromString:@"document.body.scrollHeight"];
    CGFloat height = [heightString floatValue];
    if (height <= 0) height = 44;

    if (self.notesIsClipped) {

        static const CGFloat kClippedPreviewMaxHeight = 900.0;
        if (height > kClippedPreviewMaxHeight) height = kClippedPreviewMaxHeight;
    }

    static const CGFloat kMaxInlineHeight = 2600.0;
    if (height > kMaxInlineHeight) height = kMaxInlineHeight;

    self.notesWebViewHeight = height;
    self.notesHTMLReady = YES;

    CGRect frame = self.notesWebView.frame;
    frame.size.height = height;
    self.notesWebView.frame = frame;

    [self.tableView reloadData];
}

static const CGFloat kReleaseSectionHeaderHeight = 56.0;
static const CGFloat kReleaseContributorRowHeight = 64.0;
static const CGFloat kReleaseViewAllRowHeight = 72.0;
static const CGFloat kReleaseInfoRowHeight = 56.0;
static const CGFloat kReleaseAssetRowHeight = 84.0;
static const CGFloat kReleaseAssetCompactRowHeight = 60.0;
static const NSInteger kReleaseContributorsPreviewCount = 5;

static const NSInteger kHeaderOwnerAvatarTag = 7101;
static const NSInteger kHeaderRepoLabelTag = 7102;
static const NSInteger kHeaderTitleLabelTag = 7103;
static const NSInteger kHeaderBadgeLabelTag = 7104;
static const NSInteger kHeaderAuthorAvatarTag = 7105;
static const NSInteger kHeaderAuthorLoginTag = 7106;
static const NSInteger kHeaderReleasedLabelTag = 7107;
static const NSInteger kNotesPlaceholderTag = 7110;

static const NSInteger kContributorAvatarTag = 7201;
static const NSInteger kContributorLoginTag = 7202;
static const NSInteger kViewAllTitleTag = 7211;
static const NSInteger kViewAllSubtitleTag = 7212;
static const NSInteger kViewAllHairlineTag = 7213;

static const NSInteger kInfoIconTag = 7301;
static const NSInteger kInfoLabelTag = 7302;

static const NSInteger kAssetIconTag = 7401;
static const NSInteger kAssetNameTag = 7402;
static const NSInteger kAssetPillTag = 7403;
static const NSInteger kAssetPillIconTag = 7404;
static const NSInteger kAssetPillLabelTag = 7405;
static const NSInteger kAssetMoreButtonTag = 7406;
static const CGFloat kLegacyReleaseIconSize = 28;

static UIImage *GHReleaseIcon(GHReleaseIconKind kind) {
    BOOL legacy = GHUsesLegacyLook();
    if (!legacy) {
        UIColor *color = GHSecondaryTextColor();
        switch (kind) {
            case GHReleaseIconCommit: return [GHIconRenderer commitIconWithColor:color size:22];
            case GHReleaseIconBranch: return [GHIconRenderer branchIconWithColor:color size:22];
            case GHReleaseIconTag: return [GHIconRenderer tagIconWithColor:color size:22];
            case GHReleaseIconAsset: return [GHIconRenderer fileZipIconWithColor:color size:24];
            case GHReleaseIconSource: return [GHIconRenderer codeIconWithColor:color size:22];
        }
    }

    NSString *key = [NSString stringWithFormat:@"release-icon-%ld", (long)kind];
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        UIColor *white = [UIColor whiteColor];
        CGFloat size = 17;
        UIImage *glyph = nil;
        NSString *color = nil;
        switch (kind) {
            case GHReleaseIconCommit:
                glyph = [GHIconRenderer commitIconWithColor:white size:size];
                color = @"626D79";
                break;
            case GHReleaseIconBranch:
                glyph = [GHIconRenderer branchIconWithColor:white size:size];
                color = @"626D79";
                break;
            case GHReleaseIconTag:
                glyph = [GHIconRenderer tagIconWithColor:white size:size];
                color = @"787269";
                break;
            case GHReleaseIconAsset:
                glyph = [GHIconRenderer fileZipIconWithColor:white size:size];
                color = @"6B7178";
                break;
            case GHReleaseIconSource:
                glyph = [GHIconRenderer codeIconWithColor:white size:size];
                color = @"626E7C";
                break;
        }
        return [GHIconRenderer tileWithIcon:glyph backgroundColor:[GHIconRenderer colorFromHexString:color]
                                      size:kLegacyReleaseIconSize];
    }];
}

static NSString *GHReleaseString(NSDictionary *dict, NSString *key) {
    id value = [dict isKindOfClass:[NSDictionary class]] ? dict[key] : nil;
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static BOOL GHReleaseFlag(NSDictionary *dict, NSString *key) {
    id value = [dict isKindOfClass:[NSDictionary class]] ? dict[key] : nil;
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

static UIColor *GHReleaseBadgeLatestColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.25 green:0.73 blue:0.31 alpha:1.0]
        : [UIColor colorWithRed:0.10 green:0.50 blue:0.22 alpha:1.0];
}

static UIColor *GHReleaseBadgePreReleaseColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithRed:0.86 green:0.48 blue:0.15 alpha:1.0]
        : [UIColor colorWithRed:0.74 green:0.34 blue:0.00 alpha:1.0];
}

static NSString *GHReleaseDateString(NSString *isoString) {
    if (isoString.length == 0) return @"";

    NSDate *date = GHDateFromISO8601String(isoString);
    if (!date) return @"";

    BOOL russian = [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSInteger year = [[calendar components:NSYearCalendarUnit fromDate:date] year];
    NSInteger currentYear = [[calendar components:NSYearCalendarUnit fromDate:[NSDate date]] year];
    BOOL sameYear = (year == currentYear);

    NSString *dateFormat = russian
        ? (sameYear ? @"d MMMM" : @"d MMMM yyyy")
        : (sameYear ? @"MMM d" : @"MMM d, yyyy");

    static NSMutableDictionary *formatters = nil;
    if (formatters == nil) formatters = [NSMutableDictionary dictionary];
    NSDateFormatter *formatter = formatters[dateFormat];
    if (formatter == nil) {
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:russian ? @"ru_RU" : @"en_US"];
        formatter.dateFormat = dateFormat;
        formatters[dateFormat] = formatter;
    }
    return [formatter stringFromDate:date];
}

static NSString *GHReleaseAvatarURLForLogin(NSString *login) {
    if (login.length == 0) return nil;
    NSString *escaped = [login stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: login;
    return [NSString stringWithFormat:@"https://avatars.githubusercontent.com/%@?s=96", escaped];
}

static UILabel *GHReleaseLabel(UIView *container, NSInteger tag) {
    UILabel *label = (UILabel *)[container viewWithTag:tag];
    if (![label isKindOfClass:[UILabel class]]) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = tag;
        label.backgroundColor = [UIColor clearColor];
        if (GHUsesLegacyLook()) label.highlightedTextColor = [UIColor whiteColor];
        [container addSubview:label];
    }
    return label;
}

static UIImageView *GHReleaseImageView(UIView *container, NSInteger tag, CGFloat cornerRadius) {
    UIImageView *imageView = (UIImageView *)[container viewWithTag:tag];
    if (![imageView isKindOfClass:[UIImageView class]]) {
        imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        imageView.tag = tag;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.layer.cornerRadius = cornerRadius;
        imageView.layer.masksToBounds = cornerRadius > 0;
        [container addSubview:imageView];
    }
    return imageView;
}

static void GHReleaseLoadAvatar(UIImageView *imageView, NSString *urlString) {
    if (urlString.length == 0) {
        imageView.image = nil;
        imageView.accessibilityLabel = nil;
        return;
    }
    if ([imageView.accessibilityLabel isEqualToString:urlString] && imageView.image != nil) return;
    imageView.accessibilityLabel = urlString;
    imageView.image = nil;
    [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:urlString intoImageView:imageView];
    // Загрузчик ставит contentMode = Center под 30-pt картинку; растягиваем под наш размер.
    imageView.contentMode = UIViewContentModeScaleAspectFill;
}

- (void)rebuildSections {
    NSMutableArray *kinds = [NSMutableArray arrayWithObjects:@(GHReleaseSectionKindHeader), @(GHReleaseSectionKindNotes), nil];
    if (self.contributors.count > 0) [kinds addObject:@(GHReleaseSectionKindContributors)];
    if ([self infoRows].count > 0) [kinds addObject:@(GHReleaseSectionKindInfo)];
    if (self.downloadItems.count > 0) [kinds addObject:@(GHReleaseSectionKindAssets)];
    self.sectionKinds = kinds;
}

- (GHReleaseSectionKind)kindForSection:(NSInteger)section {
    if (section < 0 || section >= (NSInteger)self.sectionKinds.count) return GHReleaseSectionKindHeader;
    return (GHReleaseSectionKind)[self.sectionKinds[section] integerValue];
}

- (NSInteger)sectionForKind:(GHReleaseSectionKind)kind {
    NSUInteger index = [self.sectionKinds indexOfObject:@(kind)];
    return index == NSNotFound ? -1 : (NSInteger)index;
}

- (void)buildContributors {
    NSString *body = GHReleaseString(self.releaseInfo, @"body");
    if (body.length == 0) {
        self.contributors = @[];
        return;
    }

    static NSRegularExpression *mentionRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mentionRegex = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9_./@`-])@([A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38})(?![A-Za-z0-9_/-])"
                                                                  options:0
                                                                    error:nil];
    });

    NSMutableArray *logins = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSArray *matches = [mentionRegex matchesInString:body options:0 range:NSMakeRange(0, body.length)];
    for (NSTextCheckingResult *match in matches) {
        if (match.numberOfRanges < 2) continue;
        NSString *login = [body substringWithRange:[match rangeAtIndex:1]];
        NSString *key = login.lowercaseString;
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        [logins addObject:login];
    }
    self.contributors = logins;
}

- (NSArray *)infoRows {
    NSMutableArray *rows = [NSMutableArray array];
    if (GHReleaseString(self.releaseInfo, @"target_commitish").length > 0) [rows addObject:@(GHReleaseInfoRowCommit)];
    if (GHReleaseString(self.releaseInfo, @"tag_name").length > 0) [rows addObject:@(GHReleaseInfoRowTag)];
    return rows;
}

- (BOOL)targetIsCommitSHA {
    NSString *target = GHReleaseString(self.releaseInfo, @"target_commitish");
    if (target.length < 7 || target.length > 40) return NO;
    NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    return [target rangeOfCharacterFromSet:nonHex].location == NSNotFound;
}

- (NSInteger)visibleContributorCount {
    if (self.contributorsExpanded) return self.contributors.count;
    return MIN((NSInteger)self.contributors.count, kReleaseContributorsPreviewCount);
}

- (BOOL)showsViewAllContributorsRow {
    return !self.contributorsExpanded && (NSInteger)self.contributors.count > kReleaseContributorsPreviewCount;
}

- (void)checkLatestRelease {
    self.isLatestRelease = NO;
    if (GHReleaseFlag(self.releaseInfo, @"draft") || GHReleaseFlag(self.releaseInfo, @"prerelease")) return;
    long long releaseID = [self releaseID];
    if (releaseID == 0 || self.ownerLogin.length == 0 || self.repoName.length == 0) return;

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] latestReleaseForOwner:self.ownerLogin repo:self.repoName completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || error || ![jsonObject isKindOfClass:[NSDictionary class]]) return;
        id latestID = jsonObject[@"id"];
        BOOL isLatest = [latestID respondsToSelector:@selector(longLongValue)] && [latestID longLongValue] == [strongSelf releaseID];
        if (isLatest == strongSelf.isLatestRelease) return;
        strongSelf.isLatestRelease = isLatest;
        [strongSelf.tableView reloadData];
    }];
}

- (NSString *)badgeText {
    if (GHReleaseFlag(self.releaseInfo, @"draft")) return GHL(@"Черновик");
    if (GHReleaseFlag(self.releaseInfo, @"prerelease")) return GHL(@"Пре-релиз");
    if (self.isLatestRelease) return GHL(@"Последний релиз");
    return nil;
}

- (UIColor *)badgeColor {
    if (GHReleaseFlag(self.releaseInfo, @"draft")) return GHSecondaryTextColor();
    if (GHReleaseFlag(self.releaseInfo, @"prerelease")) return GHReleaseBadgePreReleaseColor();
    return GHReleaseBadgeLatestColor();
}

- (void)openReleaseRepository {
    [RepoOverviewViewController pushRepoOverviewForOwnerLogin:self.ownerLogin
                                                     repoName:self.repoName
                                           fromViewController:self];
}

- (void)openReleaseAuthor {
    NSString *login = GHReleaseString(self.releaseInfo[@"author"], @"login");
    if (login.length == 0) return;
    PublicProfileViewController *profile = [[PublicProfileViewController alloc] init];
    profile.login = login;
    [self.navigationController pushViewController:profile animated:YES];
}

- (UIButton *)headerLinkInView:(UIView *)view tag:(NSInteger)tag action:(SEL)action {
    if (!view) return nil;
    UIButton *button = (UIButton *)[view viewWithTag:tag];
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = tag;
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        [view addSubview:button];
    }
    return button;
}

// Один и тот же код и меряет высоту (container == nil), и раскладывает вьюхи.
- (CGFloat)layoutHeaderInView:(UIView *)container width:(CGFloat)width {
    BOOL legacy = GHUsesLegacyLook();
    CGFloat textWidth = width - kReleaseSidePadding * 2;
    CGFloat y = 18;

    NSString *repoText = (self.ownerLogin.length > 0 && self.repoName.length > 0)
        ? [NSString stringWithFormat:@"%@ / %@", self.ownerLogin, self.repoName]
        : @"";
    UIButton *repoLink = [self headerLinkInView:container tag:7108 action:@selector(openReleaseRepository)];
    repoLink.hidden = repoText.length == 0;
    if (repoText.length > 0) {
        if (container) {
            UIImageView *ownerAvatar = GHReleaseImageView(container, kHeaderOwnerAvatarTag, 12);
            ownerAvatar.frame = CGRectMake(kReleaseSidePadding, y, 24, 24);
            ownerAvatar.backgroundColor = GHReactionPillBackgroundColor();
            GHReleaseLoadAvatar(ownerAvatar, GHReleaseAvatarURLForLogin(self.ownerLogin));

            UILabel *repoLabel = GHReleaseLabel(container, kHeaderRepoLabelTag);
            repoLabel.font = [UIFont systemFontOfSize:16];
            repoLabel.textColor = legacy ? GHLegacyAccentColor() : GHAccentColor();
            repoLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            repoLabel.text = repoText;
            repoLabel.frame = CGRectMake(kReleaseSidePadding + 34, y + 2, textWidth - 34, 20);
            repoLink.frame = CGRectMake(kReleaseSidePadding, y - 4, textWidth, 32);
            repoLink.accessibilityLabel = repoText;
        }
        y += 24 + 14;
    }

    NSString *name = GHReleaseString(self.releaseInfo, @"name");
    NSString *tag = GHReleaseString(self.releaseInfo, @"tag_name");
    NSString *titleText = GHTextByReplacingEmojiShortcodes(name.length > 0 ? name : (tag.length > 0 ? tag : GHL(@"Релиз")));
    UIFont *titleFont = [UIFont boldSystemFontOfSize:legacy ? 23 : 30];
    CGSize titleSize = [titleText sizeWithFont:titleFont
                             constrainedToSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                                 lineBreakMode:NSLineBreakByWordWrapping];
    if (container) {
        UILabel *titleLabel = GHReleaseLabel(container, kHeaderTitleLabelTag);
        titleLabel.font = titleFont;
        titleLabel.textColor = GHPrimaryTextColor();
        titleLabel.numberOfLines = 0;
        titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
        titleLabel.text = titleText;
        titleLabel.frame = CGRectMake(kReleaseSidePadding, y, textWidth, ceil(titleSize.height));
    }
    y += ceil(titleSize.height) + 12;

    NSString *badge = [self badgeText];
    UILabel *badgeLabel = container ? GHReleaseLabel(container, kHeaderBadgeLabelTag) : nil;
    if (badge.length > 0) {
        UIFont *badgeFont = legacy ? [UIFont boldSystemFontOfSize:13] : [UIFont systemFontOfSize:16];
        CGFloat badgeHeight = legacy ? 25 : 32;
        CGSize badgeSize = [badge sizeWithFont:badgeFont];
        if (badgeLabel) {
            UIColor *color = [self badgeColor];
            badgeLabel.hidden = NO;
            badgeLabel.font = badgeFont;
            badgeLabel.textAlignment = NSTextAlignmentCenter;
            badgeLabel.text = badge;
            badgeLabel.textColor = color;
            badgeLabel.backgroundColor = [color colorWithAlphaComponent:0.14];
            badgeLabel.layer.cornerRadius = 8;
            badgeLabel.layer.masksToBounds = YES;
            badgeLabel.layer.borderWidth = 1.0;
            badgeLabel.layer.borderColor = [color colorWithAlphaComponent:0.45].CGColor;
            badgeLabel.frame = CGRectMake(kReleaseSidePadding, y, MIN(ceil(badgeSize.width) + 24, textWidth), badgeHeight);
        }
        y += badgeHeight + 16;
    } else {
        badgeLabel.hidden = YES;
    }

    NSDictionary *author = [self.releaseInfo[@"author"] isKindOfClass:[NSDictionary class]] ? self.releaseInfo[@"author"] : nil;
    NSString *authorLogin = GHReleaseString(author, @"login");
    NSString *dateText = GHReleaseDateString(GHReleaseString(self.releaseInfo, @"published_at"));
    if (dateText.length == 0) dateText = GHReleaseDateString(GHReleaseString(self.releaseInfo, @"created_at"));

    UIImageView *authorAvatar = container ? GHReleaseImageView(container, kHeaderAuthorAvatarTag, 14) : nil;
    UILabel *loginLabel = container ? GHReleaseLabel(container, kHeaderAuthorLoginTag) : nil;
    UILabel *releasedLabel = container ? GHReleaseLabel(container, kHeaderReleasedLabelTag) : nil;

    UIButton *authorLink = [self headerLinkInView:container tag:7109 action:@selector(openReleaseAuthor)];
    authorLink.hidden = authorLogin.length == 0;
    if (authorLogin.length > 0 || dateText.length > 0) {
        BOOL stackAuthorAndDate = legacy && authorLogin.length > 0 && dateText.length > 0;
        if (container) {
            CGFloat x = kReleaseSidePadding;
            authorAvatar.hidden = authorLogin.length == 0;
            loginLabel.hidden = authorLogin.length == 0;
            if (authorLogin.length > 0) {
                authorAvatar.frame = CGRectMake(x, y + (stackAuthorAndDate ? 3 : 0), 28, 28);
                authorAvatar.backgroundColor = GHReactionPillBackgroundColor();
                NSString *avatarURL = GHReleaseString(author, @"avatar_url");
                GHReleaseLoadAvatar(authorAvatar, avatarURL.length > 0 ? avatarURL : GHReleaseAvatarURLForLogin(authorLogin));
                x += 28 + 10;

                loginLabel.font = [UIFont boldSystemFontOfSize:16];
                loginLabel.textColor = legacy ? GHLegacyAccentColor() : GHAccentColor();
                loginLabel.text = authorLogin;
                CGSize loginSize = [authorLogin sizeWithFont:loginLabel.font];
                CGFloat loginWidth = MIN(ceil(loginSize.width), width - kReleaseSidePadding - x);
                loginLabel.frame = CGRectMake(x, y + (stackAuthorAndDate ? 0 : 4), loginWidth, 20);
                authorLink.frame = CGRectMake(kReleaseSidePadding, y, x - kReleaseSidePadding + loginWidth, stackAuthorAndDate ? 34 : 28);
                authorLink.accessibilityLabel = authorLogin;
                if (!stackAuthorAndDate) x += loginWidth + 5;
            }

            releasedLabel.hidden = dateText.length == 0;
            releasedLabel.font = [UIFont systemFontOfSize:legacy ? 14 : 16];
            releasedLabel.textColor = GHSecondaryTextColor();
            releasedLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            releasedLabel.text = [NSString stringWithFormat:GHL(@"опубликовал(а) %@"), dateText];
            releasedLabel.frame = CGRectMake(x, y + (stackAuthorAndDate ? 19 : 4), MAX(0, width - kReleaseSidePadding - x), 20);
        }
        y += stackAuthorAndDate ? 52 : 46;
    } else if (container) {
        authorAvatar.hidden = YES;
        loginLabel.hidden = YES;
        releasedLabel.hidden = YES;
    }

    return y;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sectionKinds.count;
}

- (NSString *)titleForSectionKind:(GHReleaseSectionKind)kind {
    switch (kind) {
        case GHReleaseSectionKindContributors: return GHL(@"Участники");
        case GHReleaseSectionKindInfo: return GHL(@"Информация");
        case GHReleaseSectionKindAssets: return GHL(@"Файлы релиза");
        default: return nil;
    }
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self titleForSectionKind:[self kindForSection:section]];
    if (GHUsesLegacyLook()) {
        UIView *header = GHGroupedSectionHeaderView(title);
        header.backgroundColor = GHLegacyGroupBackgroundColor();
        return header;
    }
    if (title.length == 0) return nil;

    CGFloat width = tableView.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, kReleaseSectionHeaderHeight)];
    header.backgroundColor = GHCellBackgroundColor();

    CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, hairline)];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.backgroundColor = GHSeparatorColor();
    [header addSubview:line];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(kReleaseSidePadding, 24, width - kReleaseSidePadding * 2, 22)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont systemFontOfSize:17];
    label.textColor = GHSecondaryTextColor();
    label.text = title;
    [header addSubview:label];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    NSString *title = [self titleForSectionKind:[self kindForSection:section]];
    if (GHUsesLegacyLook()) return GHGroupedSectionHeaderHeight(title);
    return title.length > 0 ? kReleaseSectionHeaderHeight : 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ([self kindForSection:section]) {
        case GHReleaseSectionKindHeader: return 1;
        case GHReleaseSectionKindNotes: return 1;
        case GHReleaseSectionKindContributors:
            return [self visibleContributorCount] + ([self showsViewAllContributorsRow] ? 1 : 0);
        case GHReleaseSectionKindInfo: return [self infoRows].count;
        case GHReleaseSectionKindAssets: return self.downloadItems.count;
    }
    return 0;
}

- (UITableViewCell *)releaseCellForTableView:(UITableView *)tableView identifier:(NSString *)identifier indexPath:(NSIndexPath *)indexPath {
    BOOL legacy = GHUsesLegacyLook();
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        Class cellClass = legacy ? [GHReleaseCardCell class] : [UITableViewCell class];
        cell = [[cellClass alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    }
    if (legacy) {
        UIRectCorner corners = 0;
        if (indexPath.row == 0) corners |= UIRectCornerTopLeft | UIRectCornerTopRight;
        if (indexPath.row + 1 == [self tableView:tableView numberOfRowsInSection:indexPath.section]) {
            corners |= UIRectCornerBottomLeft | UIRectCornerBottomRight;
        }
        cell.backgroundColor = [UIColor clearColor];
        cell.contentView.backgroundColor = [UIColor clearColor];
        [(GHReleaseCardCell *)cell setCardCorners:corners];
    } else {
        cell.backgroundColor = GHCellBackgroundColor();
        cell.contentView.backgroundColor = GHCellBackgroundColor();
    }
    cell.textLabel.text = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    GHReleaseSectionKind kind = [self kindForSection:indexPath.section];
    CGFloat width = GHReleaseContentWidth(CGRectGetWidth(tableView.bounds));
    BOOL legacy = GHUsesLegacyLook();
    UITableViewCellSelectionStyle selection = legacy ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleGray;

    if (kind == GHReleaseSectionKindHeader) {
        UITableViewCell *cell = [self releaseCellForTableView:tableView identifier:@"ReleaseHeaderCell" indexPath:indexPath];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        [self layoutHeaderInView:cell.contentView width:width];
        return cell;
    }

    if (kind == GHReleaseSectionKindNotes) {
        UITableViewCell *cell = [self releaseCellForTableView:tableView identifier:@"NotesCell" indexPath:indexPath];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

        CGFloat notesHeight = [self notesContentHeight];
        UILabel *placeholder = GHReleaseLabel(cell.contentView, kNotesPlaceholderTag);
        placeholder.hidden = self.notesHTMLReady && self.notesWebView != nil;

        if (placeholder.hidden) {
            if (self.notesWebView.superview != cell.contentView) {
                [self.notesWebView removeFromSuperview];
                [cell.contentView addSubview:self.notesWebView];
            }
            CGRect frame = self.notesWebView.frame;
            frame.origin = CGPointMake(10, kNotesVerticalPadding);
            self.notesWebView.frame = frame;
        } else {
            id bodyValue = self.releaseInfo[@"body"];
            BOOL hasBody = [bodyValue isKindOfClass:[NSString class]] && [(NSString *)bodyValue length] > 0;
            placeholder.text = hasBody ? GHL(@"Загрузка описания…") : GHL(@"У этого релиза нет описания");
            placeholder.textColor = GHSecondaryTextColor();
            placeholder.numberOfLines = 0;
            placeholder.font = [UIFont systemFontOfSize:15];
            placeholder.frame = CGRectMake(kReleaseSidePadding, kNotesVerticalPadding, width - kReleaseSidePadding * 2, notesHeight);
        }

        [self layoutReactionButtonsInCell:cell topY:kNotesVerticalPadding + notesHeight];
        return cell;
    }

    if (kind == GHReleaseSectionKindContributors) {
        if (indexPath.row >= [self visibleContributorCount]) {
            UITableViewCell *cell = [self releaseCellForTableView:tableView identifier:@"ReleaseViewAllCell" indexPath:indexPath];
            cell.selectionStyle = selection;

            if (!legacy) {
                CGFloat hairline = 1.0 / [UIScreen mainScreen].scale;
                UIView *line = [cell.contentView viewWithTag:kViewAllHairlineTag];
                if (!line) {
                    line = [[UIView alloc] initWithFrame:CGRectZero];
                    line.tag = kViewAllHairlineTag;
                    [cell.contentView addSubview:line];
                }
                line.backgroundColor = GHSeparatorColor();
                line.frame = CGRectMake(72, 0, width - 72, hairline);
            }

            UILabel *title = GHReleaseLabel(cell.contentView, kViewAllTitleTag);
            title.font = [UIFont systemFontOfSize:18];
            title.textColor = GHPrimaryTextColor();
            title.text = GHL(@"Показать всех");
            title.frame = CGRectMake(72, 14, width - 72 - kReleaseSidePadding, 24);

            UILabel *subtitle = GHReleaseLabel(cell.contentView, kViewAllSubtitleTag);
            subtitle.font = [UIFont systemFontOfSize:15];
            subtitle.textColor = GHSecondaryTextColor();
            subtitle.text = [NSString stringWithFormat:GHL(@"Участников: %ld"), (long)self.contributors.count];
            subtitle.frame = CGRectMake(72, 40, width - 72 - kReleaseSidePadding, 20);
            return cell;
        }

        UITableViewCell *cell = [self releaseCellForTableView:tableView identifier:@"ReleaseContributorCell" indexPath:indexPath];
        cell.selectionStyle = selection;
        NSString *login = self.contributors[indexPath.row];

        UIImageView *avatar = GHReleaseImageView(cell.contentView, kContributorAvatarTag, 20);
        avatar.backgroundColor = GHReactionPillBackgroundColor();
        avatar.frame = CGRectMake(kReleaseSidePadding, (kReleaseContributorRowHeight - 40) / 2.0, 40, 40);
        GHReleaseLoadAvatar(avatar, GHReleaseAvatarURLForLogin(login));

        UILabel *loginLabel = GHReleaseLabel(cell.contentView, kContributorLoginTag);
        loginLabel.font = [UIFont systemFontOfSize:18];
        loginLabel.textColor = GHPrimaryTextColor();
        loginLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        loginLabel.text = login;
        loginLabel.frame = CGRectMake(72, (kReleaseContributorRowHeight - 24) / 2.0, width - 72 - kReleaseSidePadding, 24);
        return cell;
    }

    if (kind == GHReleaseSectionKindInfo) {
        UITableViewCell *cell = [self releaseCellForTableView:tableView identifier:@"ReleaseInfoCell" indexPath:indexPath];
        NSArray *rows = [self infoRows];
        GHReleaseInfoRow row = (GHReleaseInfoRow)[rows[indexPath.row] integerValue];

        UIImageView *icon = GHReleaseImageView(cell.contentView, kInfoIconTag, 0);
        icon.contentMode = UIViewContentModeCenter;
        CGFloat iconSize = legacy ? kLegacyReleaseIconSize : 24;
        icon.frame = CGRectMake(kReleaseSidePadding, floor((kReleaseInfoRowHeight - iconSize) / 2.0), iconSize, iconSize);

        UILabel *label = GHReleaseLabel(cell.contentView, kInfoLabelTag);
        label.font = [UIFont systemFontOfSize:legacy ? 16 : 18];
        label.textColor = legacy ? GHPrimaryTextColor() : GHSecondaryTextColor();
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
        label.frame = CGRectMake(56, (kReleaseInfoRowHeight - 24) / 2.0, width - 56 - kReleaseSidePadding, 24);

        if (row == GHReleaseInfoRowCommit) {
            NSString *target = GHReleaseString(self.releaseInfo, @"target_commitish");
            BOOL isSHA = [self targetIsCommitSHA];
            icon.image = GHReleaseIcon(isSHA ? GHReleaseIconCommit : GHReleaseIconBranch);
            if (legacy && isSHA) label.textColor = GHLegacyAccentColor();
            label.text = (isSHA && target.length > 7) ? [target substringToIndex:7] : target;
            cell.selectionStyle = isSHA ? selection : UITableViewCellSelectionStyleNone;
        } else {
            icon.image = GHReleaseIcon(GHReleaseIconTag);
            label.text = GHReleaseString(self.releaseInfo, @"tag_name");
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        return cell;
    }

    UITableViewCell *cell = [self releaseCellForTableView:tableView identifier:@"ReleaseAssetCell" indexPath:indexPath];
    cell.selectionStyle = selection;
    [self configureAssetCell:cell atRow:indexPath.row width:width];
    return cell;
}

- (NSString *)pillTextForItem:(GHDownloadItem *)item {
    switch (item.state) {
        case GHDownloadStateDownloading:
            return [NSString stringWithFormat:GHL(@"Скачивание: %.0f%%"), item.downloadProgress * 100];
        case GHDownloadStateSaved:
            return GHL(@"Сохранено");
        case GHDownloadStateFailed:
            return GHL(@"Ошибка скачивания");
        case GHDownloadStateIdle:
            break;
    }
    return item.sizeBytes > 0 ? GHFormattedDownloadSize(item.sizeBytes) : nil;
}

- (CGFloat)heightForAssetItem:(GHDownloadItem *)item {
    return [self pillTextForItem:item].length > 0 ? kReleaseAssetRowHeight : kReleaseAssetCompactRowHeight;
}

- (void)configureAssetCell:(UITableViewCell *)cell atRow:(NSInteger)row width:(CGFloat)width {
    if (row < 0 || row >= (NSInteger)self.downloadItems.count) return;
    GHDownloadItem *item = self.downloadItems[row];
    NSString *pillText = [self pillTextForItem:item];
    BOOL hasPill = pillText.length > 0;
    BOOL legacy = GHUsesLegacyLook();
    CGFloat rowHeight = hasPill ? kReleaseAssetRowHeight : kReleaseAssetCompactRowHeight;

    UIImageView *icon = GHReleaseImageView(cell.contentView, kAssetIconTag, 0);
    icon.contentMode = UIViewContentModeCenter;
    icon.image = GHReleaseIcon(item.isSourceArchive ? GHReleaseIconSource : GHReleaseIconAsset);
    CGFloat iconSize = legacy ? kLegacyReleaseIconSize : 26;
    icon.frame = CGRectMake(kReleaseSidePadding, hasPill ? 16 : floor((rowHeight - iconSize) / 2.0), iconSize, iconSize);

    CGFloat moreSize = 44;
    UIButton *moreButton = (UIButton *)[cell.contentView viewWithTag:kAssetMoreButtonTag];
    if (![moreButton isKindOfClass:[UIButton class]]) {
        moreButton = [UIButton buttonWithType:UIButtonTypeCustom];
        moreButton.tag = kAssetMoreButtonTag;
        [moreButton addTarget:self action:@selector(assetMoreButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:moreButton];
    }
    if (legacy) {
        GHStyleBarIconButton(moreButton, [GHIconRenderer moreIconWithColor:[UIColor whiteColor] size:18]);
        moreButton.frame = CGRectMake(width - moreSize - 2, floor((rowHeight - 31) / 2.0), 36, 31);
    } else {
        [moreButton setImage:[GHIconRenderer moreIconWithColor:GHSecondaryTextColor() size:22] forState:UIControlStateNormal];
        moreButton.frame = CGRectMake(width - moreSize - 6, hasPill ? 8 : (rowHeight - moreSize) / 2.0, moreSize, moreSize);
    }

    CGFloat textX = 56;
    CGFloat textWidth = width - textX - moreSize - 10;
    UILabel *nameLabel = GHReleaseLabel(cell.contentView, kAssetNameTag);
    nameLabel.font = legacy ? [UIFont boldSystemFontOfSize:16] : [UIFont systemFontOfSize:17];
    nameLabel.textColor = GHPrimaryTextColor();
    nameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    nameLabel.text = item.displayName;
    nameLabel.frame = CGRectMake(textX, hasPill ? 18 : (rowHeight - 22) / 2.0, textWidth, 22);

    UIView *pill = [cell.contentView viewWithTag:kAssetPillTag];
    if (!pill) {
        pill = [[UIView alloc] initWithFrame:CGRectZero];
        pill.tag = kAssetPillTag;
        pill.userInteractionEnabled = NO;
        pill.layer.cornerRadius = legacy ? 6 : 12;
        pill.layer.masksToBounds = YES;
        [cell.contentView addSubview:pill];
    }
    pill.hidden = !hasPill;
    if (!hasPill) return;

    pill.backgroundColor = GHReactionPillBackgroundColor();
    if (legacy) {
        pill.layer.borderWidth = 1;
        pill.layer.borderColor = GHReactionPillBorderColor().CGColor;
    }
    UIColor *pillTextColor = item.state == GHDownloadStateSaved ? GHReleaseBadgeLatestColor()
                           : (item.state == GHDownloadStateFailed ? [UIColor colorWithRed:0.85 green:0.25 blue:0.22 alpha:1.0]
                                                                  : GHSecondaryTextColor());

    if (!legacy) {
        UIImageView *pillIcon = GHReleaseImageView(pill, kAssetPillIconTag, 0);
        pillIcon.contentMode = UIViewContentModeCenter;
        pillIcon.image = [GHIconRenderer fileZipIconWithColor:pillTextColor size:13];
        pillIcon.frame = CGRectMake(9, 5, 14, 14);
    }

    UILabel *pillLabel = GHReleaseLabel(pill, kAssetPillLabelTag);
    pillLabel.font = legacy ? [UIFont boldSystemFontOfSize:12] : [UIFont systemFontOfSize:14];
    pillLabel.textColor = pillTextColor;
    pillLabel.text = pillText;
    CGSize pillTextSize = [pillText sizeWithFont:pillLabel.font];
    CGFloat inset = legacy ? 9 : 29;
    CGFloat pillWidth = MIN(ceil(pillTextSize.width) + inset + 10, textWidth);
    pillLabel.frame = CGRectMake(inset, 3, MAX(0, pillWidth - inset - 10), 18);
    pill.frame = CGRectMake(textX, 48, pillWidth, 24);
}

- (void)refreshAssetRowForItem:(GHDownloadItem *)item {
    NSInteger section = [self sectionForKind:GHReleaseSectionKindAssets];
    NSUInteger row = [self.downloadItems indexOfObject:item];
    if (section < 0 || row == NSNotFound) return;
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:row inSection:section];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    if (cell) [self configureAssetCell:cell atRow:row width:GHReleaseContentWidth(CGRectGetWidth(self.tableView.bounds))];
}

- (void)reloadAssetRowForItem:(GHDownloadItem *)item {
    NSInteger section = [self sectionForKind:GHReleaseSectionKindAssets];
    NSUInteger row = [self.downloadItems indexOfObject:item];
    if (section < 0 || row == NSNotFound) return;
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:row inSection:section];
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

- (CGFloat)notesContentHeight {
    if (self.notesHTMLReady) return self.notesWebViewHeight;

    id bodyValue = self.releaseInfo[@"body"];
    BOOL hasBody = [bodyValue isKindOfClass:[NSString class]] && [(NSString *)bodyValue length] > 0;
    NSString *placeholder = hasBody ? GHL(@"Загрузка описания…") : GHL(@"У этого релиза нет описания");

    CGFloat width = GHReleaseContentWidth(CGRectGetWidth(self.tableView.bounds)) - kReleaseSidePadding * 2;
    CGSize size = [placeholder sizeWithFont:[UIFont systemFontOfSize:15]
                           constrainedToSize:CGSizeMake(width, CGFLOAT_MAX)
                               lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(size.height, 24);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    switch ([self kindForSection:indexPath.section]) {
        case GHReleaseSectionKindHeader:
            return [self layoutHeaderInView:nil width:GHReleaseContentWidth(CGRectGetWidth(tableView.bounds))];
        case GHReleaseSectionKindNotes:
            return (kNotesVerticalPadding * 2) + [self notesContentHeight] + kReactionsRowHeight;
        case GHReleaseSectionKindContributors:
            return indexPath.row >= [self visibleContributorCount] ? kReleaseViewAllRowHeight : kReleaseContributorRowHeight;
        case GHReleaseSectionKindInfo:
            return kReleaseInfoRowHeight;
        case GHReleaseSectionKindAssets:
            if (indexPath.row < (NSInteger)self.downloadItems.count) {
                return [self heightForAssetItem:self.downloadItems[indexPath.row]];
            }
            return kReleaseAssetRowHeight;
    }
    return 44;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    GHReleaseSectionKind kind = [self kindForSection:indexPath.section];

    if (kind == GHReleaseSectionKindContributors) {
        if (indexPath.row >= [self visibleContributorCount]) {
            self.contributorsExpanded = YES;
            [tableView reloadSections:[NSIndexSet indexSetWithIndex:indexPath.section] withRowAnimation:UITableViewRowAnimationFade];
            return;
        }
        PublicProfileViewController *profileVC = [[PublicProfileViewController alloc] init];
        profileVC.login = self.contributors[indexPath.row];
        [self.navigationController pushViewController:profileVC animated:YES];
        return;
    }

    if (kind == GHReleaseSectionKindInfo) {
        NSArray *rows = [self infoRows];
        if ([rows[indexPath.row] integerValue] == GHReleaseInfoRowCommit && [self targetIsCommitSHA]) {
            CommitDetailViewController *commitVC = [[CommitDetailViewController alloc] init];
            commitVC.ownerLogin = self.ownerLogin;
            commitVC.repoName = self.repoName;
            commitVC.sha = GHReleaseString(self.releaseInfo, @"target_commitish");
            [self.navigationController pushViewController:commitVC animated:YES];
        }
        return;
    }

    if (kind == GHReleaseSectionKindAssets) {
        [self startDownloadForItemAtIndex:indexPath.row];
    }
}

- (void)assetMoreButtonTapped:(UIButton *)sender {
    UIView *view = sender;
    while (view && ![view isKindOfClass:[UITableViewCell class]]) view = view.superview;
    if (!view) return;
    NSIndexPath *indexPath = [self.tableView indexPathForCell:(UITableViewCell *)view];
    if (!indexPath || indexPath.row >= (NSInteger)self.downloadItems.count) return;

    GHDownloadItem *item = self.downloadItems[indexPath.row];
    self.actionSheetItemIndex = indexPath.row;

    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:item.displayName
                                                       delegate:self
                                              cancelButtonTitle:GHL(@"Отмена")
                                         destructiveButtonTitle:nil
                                              otherButtonTitles:GHL(@"Скачать"), GHL(@"Скопировать ссылку"), nil];
    if (self.tabBarController.tabBar && !self.tabBarController.tabBar.hidden) {
        [sheet showFromTabBar:self.tabBarController.tabBar];
    } else {
        [sheet showInView:self.view];
    }
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    NSInteger itemIndex = self.actionSheetItemIndex;
    self.actionSheetItemIndex = -1;
    if (buttonIndex == actionSheet.cancelButtonIndex) return;
    if (itemIndex < 0 || itemIndex >= (NSInteger)self.downloadItems.count) return;

    NSInteger firstOther = actionSheet.firstOtherButtonIndex;
    if (buttonIndex == firstOther) {
        [self startDownloadForItemAtIndex:itemIndex];
    } else if (buttonIndex == firstOther + 1) {
        GHDownloadItem *item = self.downloadItems[itemIndex];
        if (item.downloadURLString.length > 0) {
            GHCopyText(item.downloadURLString);
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ссылка скопирована")
                                                             message:nil
                                                            delegate:nil
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:nil];
            [alert show];
        }
    }
}

- (void)startDownloadForItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.downloadItems.count) return;
    if (self.downloadingIndexPath) return;

    GHDownloadItem *item = self.downloadItems[index];
    NSURL *url = [NSURL URLWithString:item.downloadURLString];
    if (!url) return;

    NSInteger section = [self sectionForKind:GHReleaseSectionKindAssets];
    self.downloadingIndexPath = [NSIndexPath indexPathForRow:index inSection:MAX(section, 0)];
    item.downloadProgress = 0.0;
    item.state = GHDownloadStateDownloading;
    [self reloadAssetRowForItem:item];

    __weak typeof(self) weakSelf = self;
    [[DownloadManager sharedManager] downloadFileAtURL:url
                                                fileName:item.fileName
                                                progress:^(float progress) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        item.downloadProgress = progress;
        [strongSelf refreshAssetRowForItem:item];
    } completion:^(NSString *filePath, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.downloadingIndexPath = nil;
        item.downloadProgress = 0.0;

        if (error) {
            item.state = GHDownloadStateFailed;
            [strongSelf reloadAssetRowForItem:item];

            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка скачивания")
                                                             message:error.localizedDescription
                                                            delegate:nil
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:nil];
            [alert show];
        } else {
            item.state = GHDownloadStateSaved;
            [strongSelf reloadAssetRowForItem:item];

            strongSelf.lastDownloadedFilePath = filePath;

            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Скачивание завершено")
                                                             message:filePath
                                                            delegate:strongSelf
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:GHL(@"Открыть"), nil];
            alert.tag = kDownloadCompleteAlertTag;
            [alert show];
        }
    }];
}

- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex {
    if (alertView.tag == kLoginRequiredAlertTag) {
        if (alertView.cancelButtonIndex == buttonIndex) return;
        SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
        [self.navigationController pushViewController:settingsVC animated:YES];
        return;
    }

    if (alertView.tag != kDownloadCompleteAlertTag) return;
    if (alertView.cancelButtonIndex == buttonIndex) return;
    if (self.lastDownloadedFilePath.length == 0) return;

    self.documentInteractionController = GHOpenDownloadedFile(self.lastDownloadedFilePath, self);
}

@end
