#import "CommitHistoryViewController.h"
#import "GHCompat.h"
#import "GHEmojiShortcodes.h"
#import "GHLegacyRefreshControl.h"
#import "CommitDetailViewController.h"
#import "GHAPIClient.h"
#import "GHAvatarLoader.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHIconRenderer.h"
#import "GHAuthManager.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const kCommitCellID = @"CommitCell";

static const CGFloat kCommitMargin = 16;
static const CGFloat kCommitTop = 12;
static const CGFloat kCommitMetaHeight = 20;

@interface GHCommitRowCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *shaLabel;
@property (nonatomic, strong) UIImageView *statusView;
+ (CGFloat)heightForTitle:(NSString *)title width:(CGFloat)width;
@end

@implementation GHCommitRowCell

+ (UIFont *)titleFont {
    return [UIFont boldSystemFontOfSize:16];
}

+ (CGFloat)titleHeight:(NSString *)title width:(CGFloat)width {
    UIFont *font = [self titleFont];
    CGSize size = GHCachedTextSize(title ?: @"", font, CGSizeMake(width, CGFLOAT_MAX), NSLineBreakByTruncatingTail);
    return MAX(ceil(font.lineHeight), MIN(ceil(size.height), ceil(font.lineHeight) * 2));
}

+ (CGFloat)heightForTitle:(NSString *)title width:(CGFloat)width {
    return kCommitTop + [self titleHeight:title width:width - kCommitMargin * 2] + 8 + kCommitMetaHeight + kCommitTop;
}

- (UILabel *)labelWithFont:(UIFont *)font {
    UILabel *label = [[UILabel alloc] init];
    label.font = font;
    label.backgroundColor = [UIColor clearColor];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:label];
    return label;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleBlue;
        self.titleLabel = [self labelWithFont:[GHCommitRowCell titleFont]];
        self.titleLabel.numberOfLines = 2;
        self.avatarView = [[UIImageView alloc] init];
        self.avatarView.layer.cornerRadius = 10;
        self.avatarView.layer.masksToBounds = YES;
        [self.contentView addSubview:self.avatarView];
        self.authorLabel = [self labelWithFont:[UIFont systemFontOfSize:14]];
        self.dateLabel = [self labelWithFont:[UIFont systemFontOfSize:14]];
        self.dateLabel.textAlignment = NSTextAlignmentRight;
        self.shaLabel = [self labelWithFont:[UIFont fontWithName:@"Courier" size:14] ?: [UIFont systemFontOfSize:13]];
        self.shaLabel.textAlignment = NSTextAlignmentRight;
        self.statusView = [[UIImageView alloc] init];
        [self.contentView addSubview:self.statusView];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat contentWidth = width - kCommitMargin * 2;
    CGFloat y = kCommitTop;
    CGFloat titleHeight = [GHCommitRowCell titleHeight:self.titleLabel.text width:contentWidth];
    self.titleLabel.frame = CGRectMake(kCommitMargin, y, contentWidth, titleHeight);
    y += titleHeight + 8;

    CGFloat shaWidth = ceil([self.shaLabel.text sizeWithFont:self.shaLabel.font].width);
    self.shaLabel.frame = CGRectMake(width - kCommitMargin - shaWidth, y, shaWidth, kCommitMetaHeight);
    CGFloat metaRight = width - kCommitMargin - shaWidth;
    if (self.statusView.image) {
        self.statusView.frame = CGRectMake(metaRight - 6 - 14, y + (kCommitMetaHeight - 14) / 2.0, 14, 14);
        metaRight -= 6 + 14;
    } else {
        self.statusView.frame = CGRectZero;
    }

    self.avatarView.frame = CGRectMake(kCommitMargin, y, 20, 20);
    CGFloat x = kCommitMargin + 28;
    CGFloat maxRight = metaRight - 12;
    CGFloat dateWidth = ceil([self.dateLabel.text sizeWithFont:self.dateLabel.font].width);
    CGFloat authorWidth = MIN(ceil([self.authorLabel.text sizeWithFont:self.authorLabel.font].width), MAX(maxRight - x - dateWidth - 6, 0));
    self.authorLabel.frame = CGRectMake(x, y, authorWidth, kCommitMetaHeight);
    x += authorWidth + 6;
    self.dateLabel.frame = CGRectMake(x, y, MIN(dateWidth, MAX(maxRight - x, 0)), kCommitMetaHeight);
}

@end

static const NSInteger kCommitsPerPage = 30;

@interface CommitHistoryViewController ()
@property (nonatomic, strong) NSMutableArray *commits;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@property (nonatomic, assign) NSInteger nextPage;
@property (nonatomic, assign) BOOL hasMoreCommits;
@property (nonatomic, assign) BOOL loadingCommits;
@property (nonatomic, assign) BOOL loadingMore;
@property (nonatomic, assign) BOOL loadMoreFailed;
@property (nonatomic, assign) BOOL loadMoreScheduled;
@property (nonatomic, strong) NSMutableDictionary *checkStates;
@property (nonatomic, copy) NSString *baseTag;
@property (nonatomic, copy) NSString *headTag;
@property (nonatomic, assign) NSUInteger loadGeneration;
@property (nonatomic, assign) BOOL comparisonLoaded;
@property (nonatomic, assign) NSUInteger comparisonCommitCount;
@property (nonatomic, copy) NSArray *comparisonFiles;
@end

@implementation CommitHistoryViewController

+ (BOOL)commitHistoryInfoFromURL:(NSURL *)url
                       ownerLogin:(NSString **)ownerLogin
                         repoName:(NSString **)repoName {
    if (url == nil) return NO;
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:
            @"^https?://github\\.com/([^/]+)/([^/]+)/commits(?:/.*)?$"
                                                            options:NSRegularExpressionCaseInsensitive
                                                              error:nil];
    });
    NSString *urlString = url.absoluteString;
    NSTextCheckingResult *match = [regex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
    if (match == nil) return NO;

    if (ownerLogin != NULL) *ownerLogin = [urlString substringWithRange:[match rangeAtIndex:1]];
    if (repoName != NULL) *repoName = [urlString substringWithRange:[match rangeAtIndex:2]];
    return YES;
}

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = GHL(@"Коммиты");
        _commits = [NSMutableArray array];
        _checkStates = [NSMutableDictionary dictionary];
    }
    return self;
}

- (instancetype)initWithBaseReleaseTag:(NSString *)baseTag headReleaseTag:(NSString *)headTag {
    self = [self init];
    if (self) {
        _baseTag = [baseTag copy];
        _headTag = [headTag copy];
        self.title = GHL(@"Сравнение релизов");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    [self.tableView gh_registerCellClass:[GHCommitRowCell class] forCellReuseIdentifier:kCommitCellID];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.hidesWhenStopped = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(loadCommits) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(loadCommits) forControlEvents:UIControlEventValueChanged];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [self applyTheme];

    [self loadCommits];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)applyTheme {
    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();
    self.tableView.separatorStyle = self.baseTag.length > 0 && GHUsesLegacyLook()
        ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    if (!self.loadingCommits) [self updateFilesButton];
    [self updateComparisonHeader];
    [self updatePagingFooter];
    [self.tableView reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.baseTag.length > 0 && self.tableView.tableHeaderView.frame.size.width != self.tableView.bounds.size.width) {
        [self updateComparisonHeader];
    }
}

- (void)updateComparisonHeader {
    if (self.baseTag.length == 0) return;
    CGFloat width = self.tableView.bounds.size.width;
    if (width <= kCommitMargin * 2) return;

    NSString *title = [NSString stringWithFormat:@"%@ → %@", self.baseTag, self.headTag];
    UIFont *font = [UIFont boldSystemFontOfSize:16];
    CGFloat textWidth = width - kCommitMargin * 2;
    CGSize size = [title sizeWithFont:font constrainedToSize:CGSizeMake(textWidth, CGFLOAT_MAX) lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat textHeight = ceil(MIN(size.height, font.lineHeight * 2));
    CGRect frame = CGRectMake(0, 0, width, textHeight + 22);
    UIView *header = [[UIView alloc] initWithFrame:frame];
    header.backgroundColor = GHUsesLegacyLook() ? GHLegacyGroupBackgroundColor() : GHBackgroundColor();
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(kCommitMargin, 11, textWidth, textHeight)];
    label.backgroundColor = [UIColor clearColor];
    label.font = font;
    label.textColor = GHPrimaryTextColor();
    label.numberOfLines = 2;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.text = title;
    if (GHUsesLegacyLook()) GHApplyEngravedText(label, YES);
    [header addSubview:label];
    self.tableView.tableHeaderView = header;
}

- (NSDictionary *)safeDictForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

- (NSString *)safeStringForKey:(NSString *)key inDict:(NSDictionary *)dict {
    id value = dict[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

- (void)fetchCommitPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    GHAPIClient *client = [GHAPIClient sharedClient];
    if (self.baseTag.length == 0) {
        [client commitsForOwner:self.ownerLogin repo:self.repoName page:page completion:completion];
        return;
    }

    [client compareReleaseTagsForOwner:self.ownerLogin repo:self.repoName base:self.baseTag head:self.headTag
                                 page:page completion:completion];
}

- (NSArray *)commitsFromResponse:(id)response firstPage:(BOOL)firstPage {
    if (self.baseTag.length == 0) return [response isKindOfClass:[NSArray class]] ? response : @[];
    if (![response isKindOfClass:[NSDictionary class]]) return @[];
    if (firstPage) {
        self.comparisonLoaded = YES;
        id total = response[@"total_commits"];
        self.comparisonCommitCount = [total isKindOfClass:[NSNumber class]] ? [total unsignedIntegerValue] : 0;
        self.comparisonFiles = [response[@"files"] isKindOfClass:[NSArray class]] ? response[@"files"] : nil;
    }
    id commits = response[@"commits"];
    return [commits isKindOfClass:[NSArray class]] ? commits : @[];
}

- (BOOL)hasMoreAfterCommitPage:(NSArray *)page {
    if (self.baseTag.length == 0) return page.count >= kCommitsPerPage;
    return page.count > 0 && self.commits.count < self.comparisonCommitCount;
}

- (void)updateFilesButton {
    self.navigationItem.rightBarButtonItem = self.comparisonFiles
        ? GHMakeThemedTextBarButton(GHL(@"Файлы"), self, @selector(openComparisonFiles))
        : [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
}

- (void)openComparisonFiles {
    CommitDetailViewController *detail = [[CommitDetailViewController alloc] init];
    detail.comparisonFiles = self.comparisonFiles;
    [self.navigationController pushViewController:detail animated:YES];
}

- (NSError *)invalidCommitPageErrorForResponse:(id)response {
    BOOL comparison = self.baseTag.length > 0;
    id items = comparison && [response isKindOfClass:[NSDictionary class]] ? response[@"commits"] : response;
    if ([items isKindOfClass:[NSArray class]]) {
        id total = comparison ? response[@"total_commits"] : nil;
        if ([(NSArray *)items count] > 0 || ![total isKindOfClass:[NSNumber class]] || [total integerValue] == 0) return nil;
    }
    return [NSError errorWithDomain:@"CommitHistory" code:1 userInfo:@{NSLocalizedDescriptionKey: GHL(@"Не удалось загрузить коммиты.")}];
}

- (void)loadCommits {
    if (self.loadingCommits) return;
    self.loadingCommits = YES;
    [self.spinner startAnimating];
    NSUInteger generation = ++self.loadGeneration;
    self.loadingMore = NO;
    self.loadMoreFailed = NO;
    self.loadMoreScheduled = NO;
    [self updatePagingFooter];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    __weak typeof(self) weakSelf = self;
    [self fetchCommitPage:1 completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadGeneration != generation) return;
        strongSelf.loadingCommits = NO;
        [strongSelf.spinner stopAnimating];
        if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }

        NSError *pageError = error ?: [strongSelf invalidCommitPageErrorForResponse:jsonObject];
        if (pageError) {
            strongSelf.loadMoreFailed = strongSelf.hasMoreCommits;
            [strongSelf updatePagingFooter];
            [strongSelf updateFilesButton];
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка")
                                                             message:pageError.localizedDescription
                                                            delegate:nil
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:nil];
            [alert show];
            return;
        }

        NSUInteger previousTotal = strongSelf.comparisonCommitCount;
        NSArray *page = [strongSelf commitsFromResponse:jsonObject firstPage:YES];
        [strongSelf updateFilesButton];
        BOOL sameComparison = strongSelf.baseTag.length > 0 && strongSelf.commits.count > page.count &&
            previousTotal == strongSelf.comparisonCommitCount &&
            [[strongSelf.commits subarrayWithRange:NSMakeRange(0, page.count)] isEqualToArray:page];
        if (sameComparison) {
            NSIndexPath *lastCommit = [NSIndexPath indexPathForRow:strongSelf.commits.count - 1 inSection:0];
            if ([strongSelf.tableView cellForRowAtIndexPath:lastCommit]) [strongSelf loadMoreCommitsIfNeeded];
        } else {
            [strongSelf.commits setArray:page];
            strongSelf.hasMoreCommits = [strongSelf hasMoreAfterCommitPage:page];
            strongSelf.nextPage = 2;
            [strongSelf.tableView reloadData];
        }
        [strongSelf loadCheckStatesForCommits:page];
    }];
}

- (void)loadMoreCommitsIfNeeded {
    if (!self.hasMoreCommits || self.loadingMore || self.loadingCommits) return;

    self.loadingMore = YES;
    self.loadMoreFailed = NO;

    [self updatePagingFooter];

    NSInteger page = self.nextPage;
    NSUInteger generation = self.loadGeneration;
    __weak typeof(self) weakSelf = self;
    [self fetchCommitPage:page completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadGeneration != generation) return;
        strongSelf.loadingMore = NO;

        NSError *pageError = error ?: [strongSelf invalidCommitPageErrorForResponse:jsonObject];
        if (pageError) {
            strongSelf.loadMoreFailed = YES;
            [strongSelf updatePagingFooter];
            return;
        }

        NSArray *newPage = [strongSelf commitsFromResponse:jsonObject firstPage:NO];
        NSUInteger previousCount = strongSelf.commits.count;
        [strongSelf.commits addObjectsFromArray:newPage];
        strongSelf.hasMoreCommits = [strongSelf hasMoreAfterCommitPage:newPage];
        strongSelf.nextPage = page + 1;
        NSMutableArray *paths = [NSMutableArray arrayWithCapacity:newPage.count];
        for (NSUInteger row = previousCount; row < strongSelf.commits.count; row++) {
            [paths addObject:[NSIndexPath indexPathForRow:row inSection:0]];
        }
        if (paths.count > 0) {
            if (strongSelf.tableView.window) {
                [strongSelf.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
            } else {
                [strongSelf.tableView reloadData];
            }
        }
        [strongSelf updatePagingFooter];
        [strongSelf loadCheckStatesForCommits:newPage];
    }];
}

- (void)loadCheckStatesForCommits:(NSArray *)commits {
    if (![GHAuthManager sharedManager].isAuthenticated || commits.count == 0) return;
    NSMutableArray *shas = [NSMutableArray array];
    for (id entry in commits) {
        NSString *sha = [entry isKindOfClass:[NSDictionary class]] ? [self safeStringForKey:@"sha" inDict:entry] : nil;
        if (sha.length > 0) [shas addObject:sha];
    }
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] checkStatesForOwner:self.ownerLogin repo:self.repoName shas:shas completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || ![jsonObject isKindOfClass:[NSDictionary class]] || [(NSDictionary *)jsonObject count] == 0) return;
        [strongSelf.checkStates addEntriesFromDictionary:jsonObject];
        for (NSIndexPath *path in [strongSelf.tableView indexPathsForVisibleRows]) {
            if ((NSUInteger)path.row >= strongSelf.commits.count) continue;
            GHCommitRowCell *cell = (GHCommitRowCell *)[strongSelf.tableView cellForRowAtIndexPath:path];
            if (![cell isKindOfClass:[GHCommitRowCell class]]) continue;
            NSString *sha = [strongSelf safeStringForKey:@"sha" inDict:strongSelf.commits[path.row]] ?: @"";
            NSString *state = strongSelf.checkStates[sha];
            cell.statusView.image = state ? [GHIconRenderer checkStatusIconForState:state size:14] : nil;
            [cell setNeedsLayout];
        }
    }];
}

- (NSString *)firstLineOfMessage:(NSString *)message {
    if (message.length == 0) return GHL(@"(без сообщения)");
    NSRange newlineRange = [message rangeOfString:@"\n"];
    if (newlineRange.location == NSNotFound) return GHTextByReplacingEmojiShortcodes(message);
    return GHTextByReplacingEmojiShortcodes([message substringToIndex:newlineRange.location]);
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

    if (minutes < 1) return @"now";
    if (minutes < 60) return [NSString stringWithFormat:@"%ldm", (long)minutes];
    if (hours < 24) return [NSString stringWithFormat:@"%ldh", (long)hours];
    if (days < 30) return [NSString stringWithFormat:@"%ldd", (long)days];
    if (months < 12) return [NSString stringWithFormat:@"%ldmo", (long)months];
    return [NSString stringWithFormat:@"%ldy", (long)years];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.comparisonLoaded && self.commits.count == 0 ? 1 : self.commits.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.commits.count == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"EmptyComparison"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"EmptyComparison"];
        cell.backgroundColor = GHCellBackgroundColor();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        GHConfigureEmptyStateCell(cell, [GHIconRenderer commitIconWithColor:GHEmptyStateIconColor() size:64],
                                 GHL(@"У второго релиза нет новых коммитов"));
        return cell;
    }
    GHCommitRowCell *cell = [tableView gh_dequeueCellWithIdentifier:kCommitCellID forIndexPath:indexPath];

    NSDictionary *commitEntry = self.commits[indexPath.row];
    NSDictionary *commitData = [self safeDictForKey:@"commit" inDict:commitEntry];
    NSDictionary *authorData = [self safeDictForKey:@"author" inDict:commitData];
    NSDictionary *githubAuthor = [self safeDictForKey:@"author" inDict:commitEntry];

    NSString *message = [self safeStringForKey:@"message" inDict:commitData];
    NSString *authorName = [self safeStringForKey:@"name" inDict:authorData];
    NSString *authorLogin = [self safeStringForKey:@"login" inDict:githubAuthor];
    NSString *date = [self safeStringForKey:@"date" inDict:authorData];
    NSString *sha = [self safeStringForKey:@"sha" inDict:commitEntry] ?: @"";
    NSString *avatarURL = [self safeStringForKey:@"avatar_url" inDict:githubAuthor];

    cell.backgroundColor = GHCellBackgroundColor();
    cell.titleLabel.text = [self firstLineOfMessage:message];
    cell.titleLabel.textColor = GHPrimaryTextColor();

    cell.authorLabel.text = authorLogin.length > 0 ? authorLogin : (authorName ?: @"");
    cell.authorLabel.textColor = GHPrimaryTextColor();

    NSString *relative = [self relativeDateStringFromISOString:date];
    cell.dateLabel.text = relative.length > 0 ? [NSString stringWithFormat:@"\u00b7 %@", relative] : @"";
    cell.dateLabel.textColor = GHSecondaryTextColor();

    cell.shaLabel.text = sha.length >= 7 ? [sha substringToIndex:7] : sha;
    cell.shaLabel.textColor = GHSecondaryTextColor();

    NSString *checkState = self.checkStates[sha];
    cell.statusView.image = checkState ? [GHIconRenderer checkStatusIconForState:checkState size:14] : nil;

    cell.avatarView.image = nil;
    cell.avatarView.backgroundColor = GHSeparatorColor();
    [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:avatarURL intoImageView:cell.avatarView];
    [cell setNeedsLayout];

    return cell;
}

#pragma mark - UITableViewDelegate

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.commits.count == 0) return GHEmptyStateRowHeight(tableView);
    NSDictionary *commitEntry = self.commits[indexPath.row];
    NSDictionary *commitData = [self safeDictForKey:@"commit" inDict:commitEntry];
    NSString *title = [self firstLineOfMessage:[self safeStringForKey:@"message" inDict:commitData]];
    return [GHCommitRowCell heightForTitle:title width:tableView.bounds.size.width];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.baseTag.length > 0 && self.commits.count > 0) GHStyleLegacyListRow(cell);
    if (!self.hasMoreCommits || self.loadingMore || self.loadMoreScheduled || self.loadMoreFailed || self.loadingCommits ||
        self.commits.count == 0 || indexPath.row != (NSInteger)self.commits.count - 1) return;
    self.loadMoreScheduled = YES;
    NSUInteger generation = self.loadGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadGeneration != generation) return;
        strongSelf.loadMoreScheduled = NO;
        [strongSelf loadMoreCommitsIfNeeded];
    });
}

- (void)updatePagingFooter {
    self.tableView.tableFooterView = [self pagingFooter];
}

- (UIView *)pagingFooter {
    if (!self.loadingMore && !self.loadMoreFailed) return nil;

    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    if (self.loadMoreFailed) {
        UIButton *retry = GHMakeButton(GHButtonStyleSecondary);
        retry.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        [retry setTitle:GHL(@"Повторить загрузку") forState:UIControlStateNormal];
        [retry addTarget:self action:@selector(loadMoreCommitsIfNeeded) forControlEvents:UIControlEventTouchUpInside];
        [retry sizeToFit];
        retry.frame = CGRectMake(floor((CGRectGetWidth(footer.bounds) - CGRectGetWidth(retry.frame)) / 2), 4,
                                 CGRectGetWidth(retry.frame), 36);
        retry.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [footer addSubview:retry];
        return footer;
    }
    UIActivityIndicatorView *footerSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    footerSpinner.center = CGPointMake(CGRectGetMidX(footer.bounds), CGRectGetMidY(footer.bounds));
    footerSpinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
        | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [footerSpinner startAnimating];
    [footer addSubview:footerSpinner];
    return footer;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if ((NSUInteger)indexPath.row >= self.commits.count) return;
    NSDictionary *commitEntry = self.commits[indexPath.row];
    NSString *sha = [self safeStringForKey:@"sha" inDict:commitEntry];
    if (sha.length == 0) return;

    CommitDetailViewController *detailVC = [[CommitDetailViewController alloc] init];
    detailVC.ownerLogin = self.ownerLogin;
    detailVC.repoName = self.repoName;
    detailVC.sha = sha;
    [self.navigationController pushViewController:detailVC animated:YES];
}

@end
