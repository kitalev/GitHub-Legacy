#import "GHUserListViewController.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHAvatarLoader.h"
#import "GHThemeManager.h"
#import "PublicProfileViewController.h"
#import "GHLocalization.h"
#import "GHListPager.h"

static NSString * const kUserCellID = @"UserCell";

@interface GHUserListViewController ()
@property (nonatomic, strong) NSMutableArray *users;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, assign) BOOL loadAttempted;
@property (nonatomic, strong) GHListPager *pager;
@end

@implementation GHUserListViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _users = [NSMutableArray array];
    }
    return self;
}

- (void)setTitle:(NSString *)title {
    [super setTitle:title];
    [self updateLegacyTitle];
}

- (void)updateLegacyTitle {
    if (!GHUsesLegacyLook() || !GHPullToRefreshAvailable() || [UINavigationBar instancesRespondToSelector:@selector(setBarTintColor:)]) return;

    // Give the iOS 6 navigation bar the final title size before the push animation.
    UILabel *label = (UILabel *)self.navigationItem.titleView;
    if (!label) {
        label = [[UILabel alloc] init];
        label.backgroundColor = [UIColor clearColor];
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont boldSystemFontOfSize:20];
    }
    label.textColor = [UIColor whiteColor];
    label.shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
    label.shadowOffset = CGSizeMake(0, -1);
    label.text = self.title;
    [label sizeToFit];
    if (!self.navigationItem.titleView) self.navigationItem.titleView = label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView gh_registerCellClass:[UITableViewCell class] forCellReuseIdentifier:kUserCellID];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [self applyTheme];

    __weak typeof(self) weakSelf = self;
    self.pager = [[GHListPager alloc] initWithTableView:self.tableView
                                                 loader:^(NSInteger page, GHJSONCompletionBlock completion) {
        [weakSelf loadPage:page completion:completion];
    } appender:^(NSArray *items) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.users addObjectsFromArray:items];
        [strongSelf.tableView reloadData];
    }];

    [self load];
}

- (void)loadPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    if (self.showingOrganizations) {
        [[GHAPIClient sharedClient] organizationsForUser:self.login page:page completion:completion];
    } else if (self.showingFollowers) {
        [[GHAPIClient sharedClient] followersForUser:self.login page:page completion:completion];
    } else {
        [[GHAPIClient sharedClient] followingForUser:self.login page:page completion:completion];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)applyTheme {
    [self updateLegacyTitle];

    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();
    self.tableView.separatorStyle = GHUsesLegacyLook() ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self.tableView reloadData];
}

- (void)load {
    if (self.login.length == 0) {
        if (GHPullToRefreshAvailable()) { [self.refreshControl endRefreshing]; } else { [self.gh_legacyRefreshControl endRefreshing]; }
        return;
    }

    [self.spinner startAnimating];

    __weak typeof(self) weakSelf = self;
    GHJSONCompletionBlock completion = ^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.spinner stopAnimating];
        if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }
        strongSelf.loadAttempted = YES;

        if (!error && [jsonObject isKindOfClass:[NSArray class]]) {
            [strongSelf.users removeAllObjects];
            [strongSelf.users addObjectsFromArray:jsonObject];
            [strongSelf.pager resetWithFirstPage:jsonObject];
        }
        [strongSelf.tableView reloadData];
    };

    [self loadPage:1 completion:completion];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(self.users.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView gh_dequeueCellWithIdentifier:kUserCellID forIndexPath:indexPath];
    cell.backgroundColor = GHCellBackgroundColor();
    cell.detailTextLabel.text = nil;

    if (self.users.count == 0) {
        cell.textLabel.text = self.loadAttempted
            ? (self.showingOrganizations ? GHL(@"Организаций нет") : (self.showingFollowers ? GHL(@"Подписчиков нет") : GHL(@"Подписок нет")))
            : GHL(@"Загрузка…");
        cell.textLabel.textColor = GHSecondaryTextColor();
        cell.imageView.image = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSDictionary *user = self.users[indexPath.row];
    NSString *login = user[@"login"];
    cell.textLabel.text = login;
    cell.textLabel.textColor = GHPrimaryTextColor();
    GHApplyDisclosureIndicator(cell);
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;

    NSString *avatarURL = [user isKindOfClass:[NSDictionary class]] ? user[@"avatar_url"] : nil;
    [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:avatarURL intoImageView:cell.imageView];

    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.users.count > 0) GHStyleLegacyListRow(cell);
    [self.pager loadMoreIfNeededForRow:indexPath.row ofCount:self.users.count];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.users.count == 0) return;

    NSDictionary *user = self.users[indexPath.row];
    NSString *login = [user isKindOfClass:[NSDictionary class]] ? user[@"login"] : nil;
    if (login.length == 0) return;

    PublicProfileViewController *profileVC = [[PublicProfileViewController alloc] init];
    profileVC.login = login;
    [self.navigationController pushViewController:profileVC animated:YES];
}

@end
