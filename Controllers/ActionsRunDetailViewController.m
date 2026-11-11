#import "ActionsRunDetailViewController.h"
#import "ActionsRunsViewController.h"
#import "CommitDetailViewController.h"
#import "PublicProfileViewController.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "GHEmojiShortcodes.h"
#import "GHAvatarLoader.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const kRunJobCellID = @"RunJobCell";
static NSString * const kRunMessageCellID = @"RunMessageCell";
static NSString * const kRunStepCellID = @"RunStepCell";

static const NSTimeInterval kRunAutoRefreshInterval = 15.0;
static const CGFloat kRunHeaderMargin = 16;
static const CGFloat kRunJobHeaderHeight = 58;

static NSString *GHRunDetailString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSDictionary *GHRunDetailDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static UIFont *GHRunMonospaceFont(CGFloat size) {
    return [UIFont fontWithName:@"Menlo-Regular" size:size] ?: [UIFont fontWithName:@"Courier" size:size];
}

static CGFloat GHRunTextHeight(NSString *text, UIFont *font, CGFloat width) {
    if (text.length == 0) return 0;
    CGSize size = GHCachedTextSize(text, font, CGSizeMake(width, CGFLOAT_MAX), NSLineBreakByWordWrapping);
    return ceil(size.height);
}

static NSString *GHJobSummaryText(NSDictionary *job) {
    NSString *state = GHActionsStateOfItem(job);
    NSString *duration = GHActionsDurationText(GHRunDetailString(job[@"started_at"]), GHRunDetailString(job[@"completed_at"]));
    if (duration.length == 0) return GHActionsStateText(state);
    if ([state isEqualToString:@"success"]) return [NSString stringWithFormat:GHL(@"Успешно за %@"), duration];
    if ([state isEqualToString:@"failure"] || [state isEqualToString:@"timed_out"] || [state isEqualToString:@"startup_failure"]) {
        return [NSString stringWithFormat:GHL(@"Ошибка через %@"), duration];
    }
    if ([state isEqualToString:@"cancelled"]) return [NSString stringWithFormat:GHL(@"Отменено через %@"), duration];
    if ([state isEqualToString:@"in_progress"]) return [NSString stringWithFormat:@"%@ · %@", GHActionsStateText(state), duration];
    return GHActionsStateText(state);
}

@interface GHActionsJobCell : UITableViewCell
@property (nonatomic, strong) UIImageView *statusView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *summaryLabel;
@end

@implementation GHActionsJobCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _statusView = [[UIImageView alloc] init];
        [self.contentView addSubview:_statusView];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.backgroundColor = [UIColor clearColor];
        _nameLabel.font = [UIFont boldSystemFontOfSize:16];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_nameLabel];

        _summaryLabel = [[UILabel alloc] init];
        _summaryLabel.backgroundColor = [UIColor clearColor];
        _summaryLabel.font = [UIFont systemFontOfSize:14];
        _summaryLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_summaryLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    CGFloat left = kRunHeaderMargin + 20 + 12;
    self.statusView.frame = CGRectMake(kRunHeaderMargin, floor((height - 20) / 2.0), 20, 20);
    self.nameLabel.frame = CGRectMake(left, floor(height / 2.0) - 21, width - left - 8, 21);
    self.summaryLabel.frame = CGRectMake(left, floor(height / 2.0) + 1, width - left - 8, 18);
}

@end

@interface GHActionsJobStepsViewController : UITableViewController
@property (nonatomic, strong) NSDictionary *job;
@end

@implementation GHActionsJobStepsViewController

- (id)init {
    return [super initWithStyle:UITableViewStylePlain];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = GHRunDetailString(self.job[@"name"]) ?: GHL(@"Шаги");
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [self applyTheme];
}

- (void)applyTheme {
    self.tableView.backgroundColor = GHBackgroundColor();
    self.tableView.backgroundView = nil;
    self.tableView.separatorColor = GHSeparatorColor();
    [self.tableView reloadData];
}

- (NSArray *)steps {
    NSArray *steps = self.job[@"steps"];
    return [steps isKindOfClass:[NSArray class]] ? steps : @[];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX([self steps].count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kRunStepCellID];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:kRunStepCellID];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    cell.backgroundColor = GHCellBackgroundColor();
    cell.textLabel.textColor = GHPrimaryTextColor();
    cell.detailTextLabel.textColor = GHSecondaryTextColor();
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:14];

    NSArray *steps = [self steps];
    if (steps.count == 0) {
        cell.imageView.image = nil;
        cell.textLabel.text = GHL(@"В этом запуске нет шагов");
        cell.textLabel.textColor = GHSecondaryTextColor();
        cell.detailTextLabel.text = nil;
        return cell;
    }

    NSDictionary *step = GHRunDetailDict(steps[indexPath.row]);
    cell.imageView.image = [GHIconRenderer checkStatusIconForState:GHActionsStateOfItem(step) size:16];
    cell.textLabel.text = GHRunDetailString(step[@"name"]) ?: @"";
    cell.detailTextLabel.text = GHActionsDurationText(GHRunDetailString(step[@"started_at"]), GHRunDetailString(step[@"completed_at"]));
    return cell;
}

@end

@interface ActionsRunDetailViewController ()
@property (nonatomic, strong) NSArray *jobs;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL jobsLoaded;

@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *breadcrumbLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UILabel *triggerLabel;
@property (nonatomic, strong) UIButton *shaButton;
@property (nonatomic, strong) GHActionsChipView *branchChip;
@property (nonatomic, strong) UIView *cardSeparator;
@property (nonatomic, strong) NSArray *columnCaptions;
@property (nonatomic, strong) NSArray *columnValues;
@property (nonatomic, strong) NSArray *columnSeparators;
@property (nonatomic, strong) UIButton *actorButton;
@property (nonatomic, copy) NSString *loadedAvatarURL;
@end

@implementation ActionsRunDetailViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _jobs = @[];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_refreshTimer invalidate];
}

- (long long)runID {
    id value = self.run[@"id"];
    return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Actions";
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];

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

    [self buildHeader];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [self applyTheme];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateHeader];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self updateRefreshTimer];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (fabs(self.headerView.frame.size.width - self.tableView.bounds.size.width) > 0.5) [self updateHeader];
}

- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)fromInterfaceOrientation {
    [super didRotateFromInterfaceOrientation:fromInterfaceOrientation];
    [self updateHeader];
}

- (void)applyTheme {
    self.tableView.backgroundColor = GHBackgroundColor();
    self.tableView.backgroundView = nil;
    self.tableView.separatorColor = GHSeparatorColor();
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();

    self.headerView.backgroundColor = GHBackgroundColor();
    self.breadcrumbLabel.textColor = GHSecondaryTextColor();
    self.titleLabel.textColor = GHPrimaryTextColor();
    self.subtitleLabel.textColor = GHSecondaryTextColor();
    self.cardView.backgroundColor = GHCellBackgroundColor();
    self.cardView.layer.borderColor = GHSeparatorColor().CGColor;
    self.triggerLabel.textColor = GHSecondaryTextColor();
    [self.shaButton setTitleColor:GHPrimaryTextColor() forState:UIControlStateNormal];
    [self.shaButton setImage:[GHIconRenderer commitIconWithColor:GHPrimaryTextColor() size:18] forState:UIControlStateNormal];
    self.cardSeparator.backgroundColor = GHSeparatorColor();
    for (UILabel *label in self.columnCaptions) label.textColor = GHSecondaryTextColor();
    for (UILabel *label in self.columnValues) label.textColor = GHPrimaryTextColor();
    for (UIView *line in self.columnSeparators) line.backgroundColor = GHSeparatorColor();
    [self updateHeader];
    [self.tableView reloadData];
}

#pragma mark - Header

- (UILabel *)makeLabelWithFont:(UIFont *)font lines:(NSInteger)lines {
    UILabel *label = [[UILabel alloc] init];
    label.backgroundColor = [UIColor clearColor];
    label.font = font;
    label.numberOfLines = lines;
    label.lineBreakMode = lines == 1 ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
    return label;
}

- (void)buildHeader {
    self.headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 200)];

    self.avatarView = [[UIImageView alloc] init];
    self.avatarView.layer.cornerRadius = 4;
    self.avatarView.clipsToBounds = YES;
    [self.headerView addSubview:self.avatarView];

    self.breadcrumbLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:15] lines:1];
    [self.headerView addSubview:self.breadcrumbLabel];

    self.titleLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:24] lines:0];
    [self.headerView addSubview:self.titleLabel];

    self.subtitleLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:18] lines:0];
    [self.headerView addSubview:self.subtitleLabel];

    self.cardView = [[UIView alloc] init];
    self.cardView.layer.cornerRadius = 10;
    self.cardView.layer.borderWidth = 1;
    self.cardView.clipsToBounds = YES;
    [self.headerView addSubview:self.cardView];

    self.triggerLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:15] lines:1];
    [self.cardView addSubview:self.triggerLabel];

    self.shaButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.shaButton.titleLabel.font = GHRunMonospaceFont(16);
    self.shaButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.shaButton.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 0);
    [self.shaButton addTarget:self action:@selector(openCommit) forControlEvents:UIControlEventTouchUpInside];
    [self.cardView addSubview:self.shaButton];

    self.branchChip = [[GHActionsChipView alloc] initWithFrame:CGRectZero];
    self.branchChip.textLabel.font = GHRunMonospaceFont(13);
    [self.cardView addSubview:self.branchChip];

    self.cardSeparator = [[UIView alloc] init];
    [self.cardView addSubview:self.cardSeparator];

    NSMutableArray *captions = [NSMutableArray array];
    NSMutableArray *values = [NSMutableArray array];
    NSMutableArray *separators = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UILabel *caption = [self makeLabelWithFont:[UIFont systemFontOfSize:14] lines:1];
        [self.cardView addSubview:caption];
        [captions addObject:caption];
        UILabel *value = [self makeLabelWithFont:[UIFont systemFontOfSize:16] lines:1];
        [self.cardView addSubview:value];
        [values addObject:value];
        if (i > 0) {
            UIView *line = [[UIView alloc] init];
            [self.cardView addSubview:line];
            [separators addObject:line];
        }
    }
    self.columnCaptions = captions;
    self.columnValues = values;
    self.columnSeparators = separators;

    self.actorButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.actorButton addTarget:self action:@selector(openActor) forControlEvents:UIControlEventTouchUpInside];
    [self.cardView addSubview:self.actorButton];

    self.tableView.tableHeaderView = self.headerView;
}

- (NSString *)runTitle {
    NSString *title = GHRunDetailString(self.run[@"display_title"]);
    if (title.length == 0) title = GHRunDetailString(self.run[@"name"]);
    if (title.length == 0) return self.loading ? GHL(@"Загрузка…") : @"Actions";
    return GHTextByReplacingEmojiShortcodes(title);
}

- (NSString *)actorLogin {
    return GHRunDetailString(GHRunDetailDict(self.run[@"triggering_actor"] ?: self.run[@"actor"])[@"login"]);
}

- (NSString *)avatarURL {
    NSDictionary *owner = GHRunDetailDict(GHRunDetailDict(self.run[@"repository"])[@"owner"]);
    return GHRunDetailString(owner[@"avatar_url"]);
}

- (void)updateHeader {
    if (self.headerView == nil) return;
    CGFloat width = self.tableView.bounds.size.width;
    CGFloat inner = width - kRunHeaderMargin * 2;
    CGFloat y = 16;

    NSString *avatarURL = [self avatarURL];
    if (avatarURL.length > 0 && ![avatarURL isEqualToString:self.loadedAvatarURL]) {
        self.loadedAvatarURL = avatarURL;
        [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:avatarURL intoImageView:self.avatarView];
    }
    NSMutableArray *crumbs = [NSMutableArray array];
    if (self.ownerLogin.length > 0) [crumbs addObject:self.ownerLogin];
    if (self.repoName.length > 0) [crumbs addObject:self.repoName];
    NSString *workflow = GHRunDetailString(self.run[@"name"]);
    if (workflow.length > 0) [crumbs addObject:workflow];
    self.breadcrumbLabel.text = [crumbs componentsJoinedByString:@" / "];
    CGFloat crumbLeft = kRunHeaderMargin;
    self.avatarView.hidden = avatarURL.length == 0;
    if (!self.avatarView.hidden) {
        self.avatarView.frame = CGRectMake(kRunHeaderMargin, y, 22, 22);
        crumbLeft += 30;
    }
    self.breadcrumbLabel.frame = CGRectMake(crumbLeft, y + 1, width - crumbLeft - kRunHeaderMargin, 20);
    y += 22 + 14;

    self.titleLabel.text = [self runTitle];
    CGFloat titleHeight = GHRunTextHeight(self.titleLabel.text, self.titleLabel.font, inner);
    self.titleLabel.frame = CGRectMake(kRunHeaderMargin, y, inner, titleHeight);
    y += titleHeight + 4;

    self.subtitleLabel.text = GHActionsRunSubtitle(self.run);
    id runNumber = self.run[@"run_number"];
    if ([runNumber respondsToSelector:@selector(integerValue)]) {
        self.subtitleLabel.text = [NSString stringWithFormat:@"%@ #%ld", workflow ?: @"", (long)[runNumber integerValue]];
    }
    CGFloat subtitleHeight = GHRunTextHeight(self.subtitleLabel.text, self.subtitleLabel.font, inner);
    self.subtitleLabel.frame = CGRectMake(kRunHeaderMargin, y, inner, subtitleHeight);
    y += subtitleHeight + 16;

    BOOL hasDetails = self.run[@"status"] != nil;
    self.cardView.hidden = !hasDetails;
    if (hasDetails) {
        CGFloat cy = 12;
        NSString *event = GHRunDetailString(self.run[@"event"]);
        self.triggerLabel.text = event.length > 0 ? [NSString stringWithFormat:GHL(@"Запущено событием %@"), event] : nil;
        self.triggerLabel.hidden = event.length == 0;
        if (!self.triggerLabel.hidden) {
            self.triggerLabel.frame = CGRectMake(12, cy, inner - 24, 20);
            cy += 20 + 8;
        }

        NSString *sha = GHRunDetailString(self.run[@"head_sha"]);
        NSString *shortSHA = sha.length > 7 ? [sha substringToIndex:7] : sha;
        [self.shaButton setTitle:shortSHA forState:UIControlStateNormal];
        CGSize shaSize = GHCachedTextSize(shortSHA ?: @"", self.shaButton.titleLabel.font, CGSizeMake(CGFLOAT_MAX, 24), NSLineBreakByClipping);
        CGFloat shaWidth = shortSHA.length > 0 ? ceil(shaSize.width) + 18 + 10 : 0;
        self.shaButton.hidden = shortSHA.length == 0;
        self.shaButton.frame = CGRectMake(12, cy, shaWidth, 26);

        NSString *branch = GHRunDetailString(self.run[@"head_branch"]);
        self.branchChip.hidden = branch.length == 0;
        [self.branchChip setText:branch icon:[GHIconRenderer branchIconWithColor:GHSecondaryTextColor() size:14]];
        self.branchChip.textLabel.font = GHRunMonospaceFont(13);
        CGFloat chipX = 12 + shaWidth + (shaWidth > 0 ? 8 : 0);
        CGFloat chipWidth = MIN([self.branchChip preferredWidth] + 4, inner - chipX - 12);
        self.branchChip.frame = CGRectMake(chipX, cy + 1, MAX(0, chipWidth), 24);
        self.branchChip.layer.cornerRadius = 12;
        cy += 26 + 12;

        self.cardSeparator.frame = CGRectMake(0, cy, inner, 1);
        cy += 1;

        NSString *start = GHRunDetailString(self.run[@"run_started_at"]);
        BOOL finished = [GHRunDetailString(self.run[@"status"]) isEqualToString:@"completed"];
        NSString *duration = GHActionsDurationText(start, finished ? GHRunDetailString(self.run[@"updated_at"]) : nil);
        NSString *actor = [self actorLogin];
        NSArray *captions = @[GHL(@"Статус"), GHL(@"Длительность"), GHL(@"Инициатор")];
        NSArray *values = @[GHActionsStateText(GHActionsStateOfItem(self.run)), duration.length > 0 ? duration : @"-", actor.length > 0 ? actor : @"-"];
        CGFloat columnWidth = floor(inner / 3.0);
        for (NSUInteger i = 0; i < 3; i++) {
            CGFloat x = columnWidth * i;
            UILabel *caption = self.columnCaptions[i];
            UILabel *value = self.columnValues[i];
            caption.text = captions[i];
            value.text = values[i];
            caption.frame = CGRectMake(x + 12, cy + 10, columnWidth - 18, 18);
            value.frame = CGRectMake(x + 12, cy + 30, columnWidth - 18, 21);
            if (i > 0) {
                UIView *line = self.columnSeparators[i - 1];
                line.frame = CGRectMake(x, cy, 1, 62);
            }
        }
        UILabel *actorValue = self.columnValues[2];
        actorValue.textColor = actor.length > 0 ? GHAccentColor() : GHPrimaryTextColor();
        self.actorButton.hidden = actor.length == 0;
        self.actorButton.frame = CGRectMake(columnWidth * 2, cy, inner - columnWidth * 2, 62);
        cy += 62;

        self.cardView.frame = CGRectMake(kRunHeaderMargin, y, inner, cy);
        y += cy + 20;
    }

    self.headerView.frame = CGRectMake(0, 0, width, y);
    self.tableView.tableHeaderView = self.headerView;
}

- (void)openCommit {
    NSString *sha = GHRunDetailString(self.run[@"head_sha"]);
    if (sha.length == 0) return;
    CommitDetailViewController *commitVC = [[CommitDetailViewController alloc] init];
    commitVC.ownerLogin = self.ownerLogin;
    commitVC.repoName = self.repoName;
    commitVC.sha = sha;
    [self.navigationController pushViewController:commitVC animated:YES];
}

- (void)openActor {
    NSString *login = [self actorLogin];
    if (login.length == 0) return;
    PublicProfileViewController *profileVC = [[PublicProfileViewController alloc] init];
    profileVC.login = login;
    [self.navigationController pushViewController:profileVC animated:YES];
}

#pragma mark - Loading

- (BOOL)isRunFinished {
    return [GHRunDetailString(self.run[@"status"]) isEqualToString:@"completed"];
}

- (void)updateRefreshTimer {
    BOOL shouldRun = self.run[@"status"] != nil && ![self isRunFinished] && self.view.window != nil;
    if (shouldRun && self.refreshTimer == nil) {
        self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:kRunAutoRefreshInterval
                                                             target:self
                                                           selector:@selector(refreshTimerFired)
                                                           userInfo:nil
                                                            repeats:YES];
    } else if (!shouldRun) {
        [self.refreshTimer invalidate];
        self.refreshTimer = nil;
    }
}

- (void)refreshTimerFired {
    if (!self.loading) [self reload];
}

- (void)endRefreshing {
    if (GHPullToRefreshAvailable()) {
        [self.refreshControl endRefreshing];
    } else {
        [self.gh_legacyRefreshControl endRefreshing];
    }
}

- (void)reload {
    long long runID = [self runID];
    if (runID <= 0 || self.ownerLogin.length == 0 || self.repoName.length == 0) {
        [self endRefreshing];
        return;
    }

    self.loading = YES;
    [self.spinner startAnimating];
    __block NSInteger pending = 2;
    __weak typeof(self) weakSelf = self;
    void (^finishOne)(void) = ^{
        pending--;
        if (pending > 0) return;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf.loading = NO;
        strongSelf.jobsLoaded = YES;
        [strongSelf.spinner stopAnimating];
        [strongSelf endRefreshing];
        [strongSelf updateHeader];
        [strongSelf.tableView reloadData];
        [strongSelf updateRefreshTimer];
    };

    [[GHAPIClient sharedClient] workflowRunForOwner:self.ownerLogin repo:self.repoName runID:runID completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if ([jsonObject isKindOfClass:[NSDictionary class]]) {
            strongSelf.run = jsonObject;
        } else if (error) {
            strongSelf.errorMessage = error.localizedDescription;
        }
        finishOne();
    }];

    [[GHAPIClient sharedClient] jobsForOwner:self.ownerLogin repo:self.repoName runID:runID completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        NSArray *jobs = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject[@"jobs"] : nil;
        if ([jobs isKindOfClass:[NSArray class]]) {
            strongSelf.jobs = jobs;
            strongSelf.errorMessage = nil;
        } else if (error) {
            strongSelf.errorMessage = error.localizedDescription;
        }
        finishOne();
    }];
}

- (NSDictionary *)jobAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.jobs.count) return nil;
    return GHRunDetailDict(self.jobs[index]);
}

- (NSString *)jobsSummaryText {
    NSInteger passed = 0, failed = 0, running = 0, skipped = 0;
    for (id item in self.jobs) {
        NSDictionary *job = GHRunDetailDict(item);
        if (job == nil) continue;
        NSString *state = GHActionsStateOfItem(job);
        if ([state isEqualToString:@"success"]) passed++;
        else if ([state isEqualToString:@"failure"] || [state isEqualToString:@"timed_out"] || [state isEqualToString:@"startup_failure"]) failed++;
        else if ([state isEqualToString:@"skipped"] || [state isEqualToString:@"cancelled"] || [state isEqualToString:@"neutral"]) skipped++;
        else running++;
    }
    NSMutableArray *parts = [NSMutableArray array];
    if (passed > 0) [parts addObject:[NSString stringWithFormat:GHL(@"%ld успешно"), (long)passed]];
    if (failed > 0) [parts addObject:[NSString stringWithFormat:GHL(@"%ld с ошибкой"), (long)failed]];
    if (running > 0) [parts addObject:[NSString stringWithFormat:GHL(@"%ld выполняется"), (long)running]];
    if (skipped > 0) [parts addObject:[NSString stringWithFormat:GHL(@"%ld пропущено"), (long)skipped]];
    return [parts componentsJoinedByString:@", "];
}

- (NSString *)messageText {
    if (!self.jobsLoaded) return GHL(@"Загрузка…");
    if (self.errorMessage.length > 0) return self.errorMessage;
    return GHL(@"Нет джоб");
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(self.jobs.count, 1);
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, kRunJobHeaderHeight)];
    container.backgroundColor = GHCellBackgroundColor();

    UIView *topLine = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 1)];
    topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    topLine.backgroundColor = GHSeparatorColor();
    [container addSubview:topLine];

    UILabel *title = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:18] lines:1];
    title.frame = CGRectMake(kRunHeaderMargin, 8, tableView.bounds.size.width - kRunHeaderMargin * 2, 22);
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = GHL(@"Джобы");
    title.textColor = GHPrimaryTextColor();
    [container addSubview:title];

    UILabel *summary = [self makeLabelWithFont:[UIFont systemFontOfSize:15] lines:1];
    summary.frame = CGRectMake(kRunHeaderMargin, 31, tableView.bounds.size.width - kRunHeaderMargin * 2, 19);
    summary.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    summary.text = [self jobsSummaryText];
    summary.textColor = GHSecondaryTextColor();
    [container addSubview:summary];

    UIView *bottomLine = [[UIView alloc] initWithFrame:CGRectMake(0, kRunJobHeaderHeight - 1, tableView.bounds.size.width, 1)];
    bottomLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bottomLine.backgroundColor = GHSeparatorColor();
    [container addSubview:bottomLine];
    return container;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return kRunJobHeaderHeight;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.jobs.count == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kRunMessageCellID];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kRunMessageCellID];
            cell.textLabel.backgroundColor = [UIColor clearColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.backgroundColor = GHCellBackgroundColor();
        cell.textLabel.text = [self messageText];
        cell.textLabel.textColor = GHSecondaryTextColor();
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.numberOfLines = 0;
        return cell;
    }

    GHActionsJobCell *cell = [tableView dequeueReusableCellWithIdentifier:kRunJobCellID];
    if (cell == nil) {
        cell = [[GHActionsJobCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kRunJobCellID];
    }
    NSDictionary *job = [self jobAtIndex:indexPath.row];
    cell.backgroundColor = GHCellBackgroundColor();
    cell.statusView.image = [GHIconRenderer checkStatusIconForState:GHActionsStateOfItem(job) size:20];
    cell.nameLabel.text = GHRunDetailString(job[@"name"]) ?: @"";
    cell.nameLabel.textColor = GHPrimaryTextColor();
    cell.summaryLabel.text = GHJobSummaryText(job);
    cell.summaryLabel.textColor = GHSecondaryTextColor();
    GHApplyDisclosureIndicator(cell);
    return cell;
}

#pragma mark - UITableViewDelegate

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.jobs.count == 0) {
        CGFloat height = GHRunTextHeight([self messageText], [UIFont systemFontOfSize:15], tableView.bounds.size.width - 40);
        return MAX(48, height + 24);
    }
    return 64;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *job = [self jobAtIndex:indexPath.row];
    if (job == nil) return;
    GHActionsJobStepsViewController *stepsVC = [[GHActionsJobStepsViewController alloc] init];
    stepsVC.job = job;
    [self.navigationController pushViewController:stepsVC animated:YES];
}

@end
