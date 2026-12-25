#import "ProfileViewController.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHIconRenderer.h"
#import "GHProfileHeaderView.h"
#import "SettingsViewController.h"

@interface ProfileViewController ()
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, assign) CGFloat placeholderHeight;
@property (nonatomic, assign) BOOL hasLoadedOnce;
@property (nonatomic, assign) NSTimeInterval lastReloadTime;
@property (nonatomic, copy) NSString *lastLoadedAuthKey;
@end

@implementation ProfileViewController

- (id)init {
    self = [super init];
    if (self) {
        self.title = GHL(@"Профиль");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    self.settingsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.settingsButton.frame = CGRectMake(0, 0, 30, 30);
    [self.settingsButton addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.settingsButton];

    [self applyTheme];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.title = GHL(@"Профиль");
    NSString *authKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    BOOL shouldReload = !self.hasLoadedOnce
        || ![authKey isEqualToString:self.lastLoadedAuthKey]
        || ([NSDate timeIntervalSinceReferenceDate] - self.lastReloadTime) > 120.0;
    if (shouldReload) {
        [self reload];
    }
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (![self showsProfileContent]) {
        UIEdgeInsets insets = self.tableView.contentInset;
        CGFloat visible = MAX(self.tableView.bounds.size.height - insets.top - insets.bottom, 140);
        BOOL widthChanged = fabs(self.tableView.tableHeaderView.frame.size.width - self.tableView.bounds.size.width) > 0.5;
        if (widthChanged || visible > self.placeholderHeight + 0.5 || visible < self.placeholderHeight - 0.5) {
            [self showSignedOutPlaceholder];
        }
    }
}

- (void)handleLanguageDidChange {
    self.title = GHL(@"Профиль");
    if (![self showsProfileContent]) [self showSignedOutPlaceholder];
    [super handleLanguageDidChange];
}

- (void)applyTheme {
    GHStyleSettingsButton(self.settingsButton);
    [super applyTheme];
    if (![self showsProfileContent]) [self showSignedOutPlaceholder];
}

- (BOOL)showsProfileContent {
    return [GHAuthManager sharedManager].isAuthenticated;
}

- (NSString *)profileLogin {
    return [super profileLogin] ?: [GHAuthManager sharedManager].currentUserLogin;
}

- (void)openSettings {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    [self.navigationController pushViewController:settingsVC animated:YES];
}

- (void)showSignedOutPlaceholder {
    CGFloat width = self.tableView.bounds.size.width > 0 ? self.tableView.bounds.size.width : 320;
    UIView *placeholder = GHSignInPlaceholderView(GHL(@"Войдите в аккаунт в Настройках, чтобы видеть свой профиль"),
                                                  width, self, @selector(openSettings));
    // The message and the button are centred together in the visible area.
    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat visible = self.tableView.bounds.size.height - insets.top - insets.bottom;
    CGFloat height = MAX(MAX(visible, 140), placeholder.frame.size.height);
    self.placeholderHeight = MAX(visible, 140);

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    header.backgroundColor = [UIColor clearColor];
    CGRect frame = placeholder.frame;
    frame.origin.y = floor((height - frame.size.height) / 2.0);
    placeholder.frame = frame;
    placeholder.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:placeholder];
    self.tableView.tableHeaderView = header;
}

- (void)reload {
    self.hasLoadedOnce = YES;
    self.lastReloadTime = [NSDate timeIntervalSinceReferenceDate];
    self.lastLoadedAuthKey = [GHAuthManager sharedManager].isAuthenticated
        ? ([GHAuthManager sharedManager].currentUserLogin ?: @"auth")
        : @"";
    if (![self showsProfileContent]) {
        [self resetProfileData];
        [self endRefreshing];
        [self.spinner stopAnimating];
        [self showSignedOutPlaceholder];
        [self.tableView reloadData];
        return;
    }

    [self.spinner startAnimating];
    self.headerLoading = YES;
    [self refreshHeader];

    NSString *knownLogin = [GHAuthManager sharedManager].currentUserLogin;
    if (knownLogin.length > 0) [self fetchOrganizationsForLogin:knownLogin];

    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] currentUserWithCompletion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!error && [jsonObject isKindOfClass:[NSDictionary class]]) {
            strongSelf.userInfo = jsonObject;
            NSString *login = [jsonObject objectForKey:@"login"];
            if ([login isKindOfClass:[NSString class]] && login.length > 0) {
                if (![login isEqualToString:knownLogin]) [strongSelf fetchOrganizationsForLogin:login];
                [GHAuthManager sharedManager].currentUserLogin = login;
            }
        }
        strongSelf.headerLoading = NO;
        [strongSelf refreshHeader];
    }];

    [self fetchPinnedReposWithQuery:[NSString stringWithFormat:@"query { viewer { %@ } }", [self pinnedItemsSelection]]
                            rootKey:@"viewer"];

    [self fetchStarredCountForLogin:nil];

    [[GHAPIClient sharedClient] repositoriesForCurrentUserWithCompletion:^(id jsonObject, NSError *error) {
        [weakSelf handleReposResponse:jsonObject error:error];
    }];
}

- (GHListPageLoader)repositoriesPageLoader {
    return ^(NSInteger page, GHJSONCompletionBlock completion) {
        [[GHAPIClient sharedClient] repositoriesForCurrentUserPage:page completion:completion];
    };
}

@end
