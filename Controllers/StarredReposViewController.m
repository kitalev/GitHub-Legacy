#import "StarredReposViewController.h"
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "RepoOverviewViewController.h"
#import "GHThemeManager.h"
#import "GHStarredRepoCell.h"
#import "GHIconRenderer.h"
#import "SettingsViewController.h"
#import "GHLocalization.h"
#import "GHListPager.h"

@interface StarredReposViewController () <UISearchBarDelegate>
@property (nonatomic, strong) NSMutableArray *repos;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UIView *searchHeader;
@property (nonatomic, strong) UIButton *closeSearchButton;
@property (nonatomic, copy) NSArray *matchingRepos;
@property (nonatomic, strong) GHListPager *pager;
@property (nonatomic, assign) CGFloat signInHeaderHeight;
@property (nonatomic, assign) BOOL hasLoadedOnce;
@property (nonatomic, assign) BOOL needsReload;
@property (nonatomic, assign) NSTimeInterval lastReloadTime;
@property (nonatomic, copy) NSString *lastLoadedAuthKey;
@end

@implementation StarredReposViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {

        self.title = GHL(@"Избранное");
        _repos = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView gh_registerCellClass:[GHStarredRepoCell class] forCellReuseIdentifier:@"StarredCell"];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.hidesWhenStopped = YES;
    if (self.navigationController.viewControllers.count <= 1) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
    }

    self.settingsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.settingsButton.frame = CGRectMake(0, 0, 30, 30);
    [self.settingsButton addTarget:self action:@selector(settingsButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    self.searchButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.searchButton addTarget:self action:@selector(searchButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self updateNavigationButtons];

    if (GHPullToRefreshAvailable()) {
        self.refreshControl = [[UIRefreshControl alloc] init];
        [self.refreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    } else {
        self.gh_legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.tableView];
        [self.gh_legacyRefreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(starredReposDidChange)
                                                  name:kGHStarredReposDidChangeNotification
                                                object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(applyTheme)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleLanguageDidChange)
                                                  name:kGHLanguageDidChangeNotification
                                                object:nil];
    [self applyTheme];

    __weak typeof(self) weakSelf = self;
    self.pager = [[GHListPager alloc] initWithTableView:self.tableView
                                                 loader:^(NSInteger page, GHJSONCompletionBlock completion) {
        [weakSelf loadPage:page completion:completion];
    } appender:^(NSArray *items) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.repos addObjectsFromArray:items];
        [strongSelf reloadFilteredRows];
    }];
}

- (void)loadPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    if (self.viewedLogin.length > 0) {
        [[GHAPIClient sharedClient] starredRepositoriesForUser:self.viewedLogin page:page completion:completion];
    } else {
        [[GHAPIClient sharedClient] starredRepositoriesPage:page completion:completion];
    }
}

- (void)applyFirstPage:(NSArray *)items {
    BOOL unchanged = (self.repos.count >= items.count && items.count > 0);
    for (NSUInteger i = 0; unchanged && i < items.count; i++) {
        id oldID = [self.repos[i] isKindOfClass:[NSDictionary class]] ? self.repos[i][@"id"] : nil;
        id newID = [items[i] isKindOfClass:[NSDictionary class]] ? items[i][@"id"] : nil;
        if (oldID == nil || ![oldID isEqual:newID]) unchanged = NO;
    }
    if (unchanged) {
        [self.repos replaceObjectsInRange:NSMakeRange(0, items.count) withObjectsFromArray:items];
    } else {
        [self.repos removeAllObjects];
        [self.repos addObjectsFromArray:items];
        [self.pager resetWithFirstPage:items];
    }
}

- (BOOL)canSearch {
    return self.viewedLogin.length > 0 || [GHAuthManager sharedManager].isAuthenticated;
}

- (void)updateNavigationButtons {
    UIBarButtonItem *search = [[UIBarButtonItem alloc] initWithCustomView:self.searchButton];
    UIBarButtonItem *settings = [[UIBarButtonItem alloc] initWithCustomView:self.settingsButton];
    self.searchButton.accessibilityLabel = GHL(@"Поиск");
    if (self.viewedLogin.length) self.navigationItem.rightBarButtonItems = @[search];
    else self.navigationItem.rightBarButtonItems = [self canSearch] ? @[settings, search] : @[settings];
}

- (void)searchButtonTapped {
    if (self.searchBar) {
        [self searchBarCancelButtonClicked:self.searchBar];
        return;
    }
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 44)];
    self.searchBar.delegate = self;
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.searchBar.placeholder = GHL(@"Название репозитория");
    self.searchBar.showsCancelButton = YES;
    self.searchHeader = [[UIView alloc] initWithFrame:self.searchBar.frame];
    [self.searchHeader addSubview:self.searchBar];
    self.closeSearchButton = nil;
    [self layoutSearchHeader];
    GHStyleSearchBar(self.searchBar, self.searchHeader.backgroundColor);
    [self updateSignInHeader];
    self.searchBar.text = @"";
    [self.tableView scrollRectToVisible:self.searchHeader.frame animated:NO];
    [self.searchBar setNeedsLayout];
    [self.searchBar layoutIfNeeded];
    [self.searchBar becomeFirstResponder];
}

- (void)layoutSearchHeader {
    if (!self.searchHeader) return;
    CGFloat width = self.tableView.bounds.size.width;
    self.searchHeader.frame = CGRectMake(0, 0, width, 44);
    self.searchHeader.backgroundColor = GHUsesLegacyLook() ? GHLegacyGroupBackgroundColor() : GHBackgroundColor();
    self.searchBar.showsCancelButton = YES;
    self.searchBar.frame = CGRectMake(0, 0, width, 44);
}

- (void)closeStarredSearch {
    [self searchBarCancelButtonClicked:self.searchBar];
}

- (NSArray *)displayedRepos {
    return self.matchingRepos ?: self.repos;
}

- (void)reloadFilteredRows {
    NSString *query = [self.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    self.matchingRepos = nil;
    if (query.length) {
        NSMutableArray *matches = [NSMutableArray array];
        for (NSDictionary *repo in self.repos) {
            for (NSString *key in @[@"full_name", @"name", @"description"]) {
                NSString *value = repo[key];
                if ([value isKindOfClass:[NSString class]] &&
                    [value rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound) {
                    [matches addObject:repo];
                    break;
                }
            }
        }
        self.matchingRepos = matches;
    }
    [self.tableView reloadData];
    // Search all favourites, even if the current pages contain no match.
    if (query.length) [self.pager loadMoreIfNeededForRow:self.repos.count ofCount:self.repos.count];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self reloadFilteredRows];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    searchBar.text = @"";
    [searchBar resignFirstResponder];
    searchBar.delegate = nil;
    [searchBar removeFromSuperview];
    self.searchBar = nil;
    self.searchHeader = nil;
    self.closeSearchButton = nil;
    [self updateSignInHeader];
    [self reloadFilteredRows];
}

- (void)handleLanguageDidChange {
    if (self.viewedLogin.length == 0) self.title = GHL(@"Избранное");
    self.searchBar.placeholder = GHL(@"Название репозитория");
    [self layoutSearchHeader];
    [self updateNavigationButtons];
    [self updateSignInHeader];
    [self.tableView reloadData];
}

- (void)settingsButtonTapped {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    [self.navigationController pushViewController:settingsVC animated:YES];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)applyTheme {
    GHStyleSettingsButton(self.settingsButton);
    UIColor *iconColor = GHUsesLegacyLook() ? [UIColor whiteColor] : GHSettingsIconColor();
    GHStyleBarIconButton(self.searchButton, [GHIconRenderer searchIconWithColor:iconColor size:18]);
    [self layoutSearchHeader];
    GHStyleSearchBar(self.searchBar, self.searchHeader ? self.searchHeader.backgroundColor : GHBackgroundColor());
    GHApplyGroupedTableBackground(self.tableView);
    self.tableView.separatorColor = GHSeparatorColor();
    self.tableView.separatorStyle = GHUsesLegacyLook() ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self.tableView reloadData];
}

- (void)starredReposDidChange {
    self.needsReload = YES;
}

- (void)handlePullToRefresh {
    [[GHAPIClient sharedClient] clearMemoryCache];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    NSString *authKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    BOOL shouldReload = !self.hasLoadedOnce
        || self.needsReload
        || ![authKey isEqualToString:self.lastLoadedAuthKey]
        || ([NSDate timeIntervalSinceReferenceDate] - self.lastReloadTime) > 120.0;
    if (shouldReload) {
        [self reload];
    }

    if (self.viewedLogin.length == 0) {
        self.title = GHL(@"Избранное");
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.searchBar resignFirstResponder];
}

- (void)reload {
    self.hasLoadedOnce = YES;
    self.needsReload = NO;
    self.lastReloadTime = [NSDate timeIntervalSinceReferenceDate];
    self.lastLoadedAuthKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    [self updateNavigationButtons];
    [self updateSignInHeader];

    if (self.viewedLogin.length > 0) {
        [self.spinner startAnimating];
        __weak typeof(self) weakSelf = self;
        [self loadPage:1 completion:^(id jsonObject, NSError *error) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [strongSelf.spinner stopAnimating];
            if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }
            if (!error && [jsonObject isKindOfClass:[NSArray class]]) {
                [strongSelf applyFirstPage:jsonObject];
                [strongSelf reloadFilteredRows];
            }
        }];
        return;
    }

    if (![GHAuthManager sharedManager].isAuthenticated) {
        [self.repos removeAllObjects];
        [self.pager resetWithFirstPage:@[]];
        [self reloadFilteredRows];
        if (GHPullToRefreshAvailable()) { [self.refreshControl endRefreshing]; } else { [self.gh_legacyRefreshControl endRefreshing]; }
        return;
    }

    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [self loadPage:1 completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf.spinner stopAnimating];
        if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }

        if (error) {
            GHPresentRetryAlert(GHL(@"Ошибка"), error.localizedDescription, ^{
                [strongSelf reload];
            });
            return;
        }

        [strongSelf applyFirstPage:[jsonObject isKindOfClass:[NSArray class]] ? jsonObject : @[]];
        [strongSelf reloadFilteredRows];
    }];
}

- (void)openSettingsFromPlaceholder {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    [self.navigationController pushViewController:settingsVC animated:YES];
}

- (void)updateSignInHeader {
    if ([self canSearch]) {
        if (self.tableView.tableHeaderView != self.searchHeader) self.tableView.tableHeaderView = self.searchHeader;
        return;
    }
    [self.searchBar resignFirstResponder];
    self.searchBar = nil;
    self.searchHeader = nil;
    self.closeSearchButton = nil;
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : 320;
    UIView *placeholder = GHSignInPlaceholderView(GHL(@"Войдите в аккаунт, чтобы видеть избранные репозитории"),
                                                  width, self, @selector(openSettingsFromPlaceholder));
    // Centred in the visible area, as on the Profile tab.
    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat visible = self.tableView.bounds.size.height - insets.top - insets.bottom;
    CGFloat height = MAX(visible, placeholder.frame.size.height);
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    container.backgroundColor = [UIColor clearColor];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    CGRect frame = placeholder.frame;
    frame.origin.y = floor((height - frame.size.height) / 2.0);
    placeholder.frame = frame;
    placeholder.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [container addSubview:placeholder];
    self.signInHeaderHeight = height;
    self.tableView.tableHeaderView = container;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if ([self canSearch]) {
        if (self.searchHeader && fabs(self.searchHeader.bounds.size.width - self.tableView.bounds.size.width) > 0.5) {
            [self layoutSearchHeader];
            self.tableView.tableHeaderView = self.searchHeader;
        }
        return;
    }
    if (self.tableView.tableHeaderView == nil) return;
    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat visible = self.tableView.bounds.size.height - insets.top - insets.bottom;
    BOOL widthChanged = fabs(self.tableView.tableHeaderView.frame.size.width - self.tableView.bounds.size.width) > 0.5;
    if (widthChanged || fabs(visible - self.signInHeaderHeight) > 0.5) [self updateSignInHeader];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {

    if (self.viewedLogin.length == 0 && ![GHAuthManager sharedManager].isAuthenticated) {
        return 0;
    }
    return self.displayedRepos.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    GHStarredRepoCell *cell = [tableView gh_dequeueCellWithIdentifier:@"StarredCell" forIndexPath:indexPath];
    cell.backgroundColor = GHCellBackgroundColor();
    [cell configureWithRepo:self.displayedRepos[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    GHStyleLegacyRepositoryRow(cell);
    if (!self.matchingRepos) [self.pager loadMoreIfNeededForRow:indexPath.row ofCount:self.repos.count];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [GHStarredRepoCell heightForRepo:self.displayedRepos[indexPath.row] width:tableView.bounds.size.width];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSDictionary *repo = self.displayedRepos[indexPath.row];
    [self.searchBar resignFirstResponder];

    RepoOverviewViewController *overviewVC = [[RepoOverviewViewController alloc] init];
    overviewVC.repo = repo;
    overviewVC.title = repo[@"name"];

    [self.navigationController pushViewController:overviewVC animated:YES];
}

@end
