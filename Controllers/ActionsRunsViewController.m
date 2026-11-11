#import "ActionsRunsViewController.h"
#import "ActionsRunDetailViewController.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "GHListPager.h"
#import "GHEmojiShortcodes.h"

static NSString * const kRunCellID = @"ActionsRunCell";
static NSString * const kRunEmptyCellID = @"ActionsRunEmptyCell";

static const CGFloat kRunMargin = 14;
static const CGFloat kRunIconSize = 20;
static const CGFloat kRunTextLeft = kRunMargin + kRunIconSize + 12;

static NSString *GHRunString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

NSString *GHActionsStateOfItem(NSDictionary *item) {
    NSString *status = GHRunString(item[@"status"]);
    NSString *conclusion = GHRunString(item[@"conclusion"]);
    if ([status isEqualToString:@"completed"] && conclusion.length > 0) return conclusion;
    return status.length > 0 ? status : @"pending";
}

NSString *GHActionsStateText(NSString *state) {
    static NSDictionary *texts = nil;
    if (texts == nil) {
        texts = @{@"success": @"Успешно",
                  @"failure": @"Ошибка",
                  @"cancelled": @"Отменено",
                  @"skipped": @"Пропущено",
                  @"neutral": @"Нейтрально",
                  @"timed_out": @"Превышено время",
                  @"action_required": @"Требует действия",
                  @"startup_failure": @"Ошибка запуска",
                  @"stale": @"Устарело",
                  @"in_progress": @"Выполняется",
                  @"queued": @"В очереди",
                  @"waiting": @"Ожидает",
                  @"requested": @"В очереди",
                  @"pending": @"В очереди"};
    }
    NSString *text = texts[state ?: @""];
    return text ? GHL(text) : (state ?: @"");
}

NSString *GHActionsDurationText(NSString *startISO, NSString *endISO) {
    NSDate *start = GHDateFromISO8601String(GHRunString(startISO));
    NSDate *end = GHRunString(endISO).length > 0 ? GHDateFromISO8601String(endISO) : nil;
    if (start == nil) return @"";
    if (end == nil) end = [NSDate date];
    NSInteger seconds = (NSInteger)MAX(0, [end timeIntervalSinceDate:start]);
    BOOL russian = [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
    NSInteger hours = seconds / 3600;
    NSInteger minutes = (seconds % 3600) / 60;
    NSInteger rest = seconds % 60;
    if (hours > 0) return [NSString stringWithFormat:russian ? @"%ld ч %ld мин" : @"%ldh %ldm", (long)hours, (long)minutes];
    if (minutes > 0) return [NSString stringWithFormat:russian ? @"%ld мин %ld с" : @"%ldm %lds", (long)minutes, (long)rest];
    return [NSString stringWithFormat:russian ? @"%ld с" : @"%lds", (long)rest];
}

UIColor *GHActionsChipBackgroundColor(void) {
    return [GHThemeManager sharedManager].darkModeEnabled
        ? [UIColor colorWithWhite:1.0 alpha:0.09]
        : [UIColor colorWithWhite:0.0 alpha:0.06];
}

NSString *GHActionsRunDurationText(NSDictionary *run) {
    NSString *start = GHRunString(run[@"run_started_at"]) ?: GHRunString(run[@"created_at"]);
    BOOL finished = [GHRunString(run[@"status"]) isEqualToString:@"completed"];
    return GHActionsDurationText(start, finished ? GHRunString(run[@"updated_at"]) : nil);
}

NSString *GHActionsRunSubtitle(NSDictionary *run) {
    NSString *workflow = GHRunString(run[@"name"]) ?: @"";
    id runNumber = run[@"run_number"];
    if ([runNumber respondsToSelector:@selector(integerValue)]) {
        workflow = [NSString stringWithFormat:@"%@ #%ld", workflow, (long)[runNumber integerValue]];
    }
    NSString *event = GHRunString(run[@"event"]);
    if (event.length > 0) {
        workflow = [NSString stringWithFormat:@"%@ (%@ %@)", workflow, GHL(@"через"), event];
    }
    return workflow;
}

@implementation GHActionsChipView

+ (UIFont *)chipFont {
    return [UIFont systemFontOfSize:13];
}

+ (CGFloat)widthForText:(NSString *)text hasIcon:(BOOL)hasIcon {
    CGSize size = GHCachedTextSize(text ?: @"", [self chipFont], CGSizeMake(CGFLOAT_MAX, 20), NSLineBreakByClipping);
    return ceil(size.width) + 16 + (hasIcon ? 18 : 0);
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.layer.cornerRadius = 11;
        self.clipsToBounds = YES;
        _iconView = [[UIImageView alloc] init];
        [self addSubview:_iconView];
        _textLabel = [[UILabel alloc] init];
        _textLabel.backgroundColor = [UIColor clearColor];
        _textLabel.font = [GHActionsChipView chipFont];
        _textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_textLabel];
    }
    return self;
}

- (void)setText:(NSString *)text icon:(UIImage *)icon {
    self.textLabel.text = text;
    self.iconView.image = icon;
    self.iconView.hidden = icon == nil;
    self.backgroundColor = GHActionsChipBackgroundColor();
    self.textLabel.textColor = GHPrimaryTextColor();
    [self setNeedsLayout];
}

- (CGFloat)preferredWidth {
    return [GHActionsChipView widthForText:self.textLabel.text hasIcon:self.iconView.image != nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat x = 8;
    CGFloat height = self.bounds.size.height;
    if (self.iconView.image != nil) {
        self.iconView.frame = CGRectMake(x, floor((height - 14) / 2.0), 14, 14);
        x += 18;
    }
    self.textLabel.frame = CGRectMake(x, 0, MAX(0, self.bounds.size.width - x - 8), height);
}

@end

static const CGFloat kRunChipHeight = 22;

@interface GHActionsRunCell : UITableViewCell
@property (nonatomic, strong) UIImageView *statusView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *workflowLabel;
@property (nonatomic, strong) NSArray *chips;
+ (CGFloat)heightForRun:(NSDictionary *)run width:(CGFloat)width;
- (void)configureWithRun:(NSDictionary *)run;
@end

@implementation GHActionsRunCell

+ (NSString *)titleForRun:(NSDictionary *)run {
    NSString *title = GHRunString(run[@"display_title"]);
    if (title.length == 0) title = GHRunString(run[@"name"]);
    return GHTextByReplacingEmojiShortcodes(title.length > 0 ? title : GHL(@"(без названия)"));
}

+ (CGFloat)heightForText:(NSString *)text font:(UIFont *)font width:(CGFloat)width lines:(NSInteger)lines {
    CGSize size = GHCachedTextSize(text ?: @"", font, CGSizeMake(width, CGFLOAT_MAX), NSLineBreakByWordWrapping);
    return MIN(ceil(size.height), ceil(font.lineHeight) * lines);
}

+ (CGFloat)heightForRun:(NSDictionary *)run width:(CGFloat)width {
    CGFloat textWidth = width - kRunTextLeft - kRunMargin;
    CGFloat height = 14;
    height += [self heightForText:[self titleForRun:run] font:[UIFont boldSystemFontOfSize:16] width:textWidth lines:2];
    height += 3 + [self heightForText:GHActionsRunSubtitle(run) font:[UIFont systemFontOfSize:14] width:textWidth lines:2];
    height += 8 + kRunChipHeight + 14;
    return height;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.statusView = [[UIImageView alloc] init];
        [self.contentView addSubview:self.statusView];

        self.titleLabel = [[UILabel alloc] init];
        self.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        self.titleLabel.numberOfLines = 2;
        self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.titleLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.titleLabel];

        self.workflowLabel = [[UILabel alloc] init];
        self.workflowLabel.font = [UIFont systemFontOfSize:14];
        self.workflowLabel.numberOfLines = 2;
        self.workflowLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.workflowLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.workflowLabel];

        NSMutableArray *chips = [NSMutableArray array];
        for (NSInteger i = 0; i < 3; i++) {
            GHActionsChipView *chip = [[GHActionsChipView alloc] initWithFrame:CGRectZero];
            [self.contentView addSubview:chip];
            [chips addObject:chip];
        }
        self.chips = chips;
    }
    return self;
}

- (void)configureWithRun:(NSDictionary *)run {
    NSString *state = GHActionsStateOfItem(run);
    self.statusView.image = [GHIconRenderer checkStatusIconForState:state size:kRunIconSize];
    self.titleLabel.text = [GHActionsRunCell titleForRun:run];
    self.titleLabel.textColor = GHPrimaryTextColor();
    self.workflowLabel.text = GHActionsRunSubtitle(run);
    self.workflowLabel.textColor = GHSecondaryTextColor();

    UIColor *iconColor = GHSecondaryTextColor();
    NSString *duration = GHActionsRunDurationText(run);
    NSString *branch = GHRunString(run[@"head_branch"]);
    NSString *when = GHRelativeTimeString(GHRunString(run[@"run_started_at"]) ?: GHRunString(run[@"created_at"]));
    NSArray *texts = @[duration ?: @"", branch ?: @"", when.length > 0 ? [NSString stringWithFormat:GHL(@"%@ назад"), when] : @""];
    NSArray *icons = @[[GHIconRenderer stopwatchIconWithColor:iconColor size:14],
                       [GHIconRenderer branchIconWithColor:iconColor size:14],
                       [GHIconRenderer calendarIconWithColor:iconColor size:14]];
    for (NSUInteger i = 0; i < self.chips.count; i++) {
        GHActionsChipView *chip = self.chips[i];
        NSString *text = texts[i];
        chip.hidden = text.length == 0;
        [chip setText:text icon:icons[i]];
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat textWidth = width - kRunTextLeft - kRunMargin;
    CGFloat y = 14;
    self.statusView.frame = CGRectMake(kRunMargin, y + 1, kRunIconSize, kRunIconSize);
    CGFloat titleHeight = [GHActionsRunCell heightForText:self.titleLabel.text font:self.titleLabel.font width:textWidth lines:2];
    self.titleLabel.frame = CGRectMake(kRunTextLeft, y, textWidth, titleHeight);
    y += titleHeight + 3;
    CGFloat subtitleHeight = [GHActionsRunCell heightForText:self.workflowLabel.text font:self.workflowLabel.font width:textWidth lines:2];
    self.workflowLabel.frame = CGRectMake(kRunTextLeft, y, textWidth, subtitleHeight);
    y += subtitleHeight + 8;

    CGFloat x = kRunTextLeft;
    CGFloat maxX = width - kRunMargin;
    for (GHActionsChipView *chip in self.chips) {
        if (chip.hidden) continue;
        CGFloat chipWidth = MIN([chip preferredWidth], maxX - x);
        if (chipWidth < 40) {
            chip.frame = CGRectZero;
            continue;
        }
        chip.frame = CGRectMake(x, y, chipWidth, kRunChipHeight);
        x += chipWidth + 6;
    }
}

@end

@interface ActionsRunsViewController ()
@property (nonatomic, strong) NSMutableArray *runs;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) GHListPager *pager;
@property (nonatomic, assign) BOOL loadAttempted;
@property (nonatomic, copy) NSString *errorMessage;
@end

@implementation ActionsRunsViewController

+ (BOOL)actionsInfoFromURL:(NSURL *)url
                ownerLogin:(NSString **)ownerLogin
                  repoName:(NSString **)repoName
                     runID:(long long *)runID {
    NSString *host = url.host.lowercaseString;
    if (![host isEqualToString:@"github.com"] && ![host isEqualToString:@"www.github.com"]) return NO;
    NSMutableArray *segments = [NSMutableArray array];
    for (NSString *part in [url.path componentsSeparatedByString:@"/"]) {
        if (part.length > 0) [segments addObject:part];
    }
    if (segments.count < 3 || ![[segments[2] lowercaseString] isEqualToString:@"actions"]) return NO;

    long long run = 0;
    if (segments.count >= 5 && [[segments[3] lowercaseString] isEqualToString:@"runs"]) {
        run = [segments[4] longLongValue];
    }
    if (ownerLogin) *ownerLogin = segments[0];
    if (repoName) *repoName = segments[1];
    if (runID) *runID = run;
    return YES;
}

+ (void)openActionsURL:(NSURL *)url fromViewController:(UIViewController *)viewController {
    NSString *owner = nil, *repo = nil;
    long long runID = 0;
    if (![self actionsInfoFromURL:url ownerLogin:&owner repoName:&repo runID:&runID]) return;

    if (runID <= 0) {
        ActionsRunsViewController *runsVC = [[ActionsRunsViewController alloc] init];
        runsVC.ownerLogin = owner;
        runsVC.repoName = repo;
        [viewController.navigationController pushViewController:runsVC animated:YES];
        return;
    }

    ActionsRunDetailViewController *detailVC = [[ActionsRunDetailViewController alloc] init];
    detailVC.ownerLogin = owner;
    detailVC.repoName = repo;
    detailVC.run = @{@"id": @(runID)};
    [viewController.navigationController pushViewController:detailVC animated:YES];
}

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"Actions";
        _runs = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView gh_registerCellClass:[GHActionsRunCell class] forCellReuseIdentifier:kRunCellID];
    [self.tableView gh_registerCellClass:[UITableViewCell class] forCellReuseIdentifier:kRunEmptyCellID];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    self.spinner.hidesWhenStopped = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    }

    __weak typeof(self) weakSelf = self;
    self.pager = [[GHListPager alloc] initWithTableView:self.tableView
                                                 loader:^(NSInteger page, GHJSONCompletionBlock completion) {
        [weakSelf loadPage:page completion:completion];
    } appender:^(NSArray *items) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.runs addObjectsFromArray:items];
        [strongSelf.tableView reloadData];
    }];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [self applyTheme];
    [self reload];
}

- (void)applyTheme {
    self.tableView.backgroundColor = GHBackgroundColor();
    self.tableView.backgroundView = nil;
    self.tableView.separatorColor = GHSeparatorColor();
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self.tableView reloadData];
}

- (void)loadPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [[GHAPIClient sharedClient] workflowRunsForOwner:self.ownerLogin repo:self.repoName page:page completion:^(id jsonObject, NSError *error) {
        NSArray *runs = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject[@"workflow_runs"] : nil;
        if (![runs isKindOfClass:[NSArray class]]) {
            if (completion) completion(nil, error ?: [NSError errorWithDomain:@"GHAPIClient" code:0 userInfo:nil]);
            return;
        }
        if (completion) completion(runs, nil);
    }];
}

- (void)endRefreshing {
    if (GHPullToRefreshAvailable()) {
        [self.refreshControl endRefreshing];
    } else {
        [self.gh_legacyRefreshControl endRefreshing];
    }
}

- (void)reload {
    if (self.ownerLogin.length == 0 || self.repoName.length == 0) {
        [self endRefreshing];
        return;
    }
    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [self loadPage:1 completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        [strongSelf.spinner stopAnimating];
        [strongSelf endRefreshing];
        strongSelf.loadAttempted = YES;
        if (![jsonObject isKindOfClass:[NSArray class]]) {
            strongSelf.errorMessage = error.localizedDescription.length > 0 && error.code != 0
                ? error.localizedDescription
                : GHL(@"Не удалось загрузить запуски Actions.");
            [strongSelf.tableView reloadData];
            return;
        }
        strongSelf.errorMessage = nil;
        [strongSelf.runs removeAllObjects];
        [strongSelf.runs addObjectsFromArray:jsonObject];
        [strongSelf.pager resetWithFirstPage:jsonObject];
        [strongSelf.tableView reloadData];
    }];
}

- (NSString *)emptyText {
    if (!self.loadAttempted) return GHL(@"Загрузка…");
    if (self.errorMessage.length > 0) return self.errorMessage;
    return GHL(@"В этом репозитории ещё не запускались GitHub Actions");
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(self.runs.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.runs.count == 0) {
        UITableViewCell *cell = [tableView gh_dequeueCellWithIdentifier:kRunEmptyCellID forIndexPath:indexPath];
        cell.backgroundColor = GHCellBackgroundColor();
        cell.textLabel.text = [self emptyText];
        cell.textLabel.textColor = GHSecondaryTextColor();
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    GHActionsRunCell *cell = [tableView gh_dequeueCellWithIdentifier:kRunCellID forIndexPath:indexPath];
    cell.backgroundColor = GHCellBackgroundColor();
    [cell configureWithRun:self.runs[indexPath.row]];
    return cell;
}

#pragma mark - UITableViewDelegate

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.runs.count == 0) {
        CGSize size = GHCachedTextSize([self emptyText], [UIFont systemFontOfSize:15],
                                       CGSizeMake(tableView.bounds.size.width - 40, CGFLOAT_MAX), NSLineBreakByWordWrapping);
        return MAX(44, ceil(size.height) + 24);
    }
    return [GHActionsRunCell heightForRun:self.runs[indexPath.row] width:tableView.bounds.size.width];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [self.pager loadMoreIfNeededForRow:indexPath.row ofCount:self.runs.count];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.runs.count) return;
    ActionsRunDetailViewController *detailVC = [[ActionsRunDetailViewController alloc] init];
    detailVC.ownerLogin = self.ownerLogin;
    detailVC.repoName = self.repoName;
    detailVC.run = self.runs[indexPath.row];
    [self.navigationController pushViewController:detailVC animated:YES];
}

@end
