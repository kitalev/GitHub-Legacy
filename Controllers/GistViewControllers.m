#import "GistViewControllers.h"
#import "ReadmeViewController.h"
#import "GHAPIClient.h"
#import "GHAuthManager.h"
#import "GHCompat.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "GHLegacyRefreshControl.h"
#import "GHMarkdownRenderer.h"
#import "GHThemeManager.h"

static NSString * const kGistCellID = @"GistCell";
static NSString * const kGistEmptyCellID = @"GistEmptyCell";

static NSString *GHGistString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSArray *GHGistFiles(NSDictionary *gist) {
    NSDictionary *files = [gist[@"files"] isKindOfClass:[NSDictionary class]] ? gist[@"files"] : nil;
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *key in [[files allKeys] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]) {
        if ([files[key] isKindOfClass:[NSDictionary class]]) [result addObject:files[key]];
    }
    return result;
}

static NSString *GHGistTitle(NSDictionary *gist) {
    NSString *description = [GHGistString(gist[@"description"]) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (description.length > 0) return description;
    NSDictionary *first = [GHGistFiles(gist) firstObject];
    return GHGistString(first[@"filename"]) ?: @"Gist";
}

@interface GistListViewController ()
@property (nonatomic, strong) NSArray *gists;
@property (nonatomic, assign) BOOL loaded;
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation GistListViewController

- (id)init {
    return [super initWithStyle:UITableViewStylePlain];
}

- (BOOL)showsOwnGists {
    NSString *me = [GHAuthManager sharedManager].currentUserLogin;
    return [GHAuthManager sharedManager].isAuthenticated && me.length > 0
        && (self.login.length == 0 || [me caseInsensitiveCompare:self.login] == NSOrderedSame);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Gists";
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
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:kGHThemeDidChangeNotification object:nil];
    [self applyTheme];
    [self reload];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)applyTheme {
    self.tableView.backgroundColor = GHBackgroundColor();
    self.tableView.separatorColor = GHSeparatorColor();
    self.spinner.activityIndicatorViewStyle = GHSpinnerStyle();
    [self.tableView reloadData];
}

- (void)reload {
    [self.spinner startAnimating];
    NSString *path = [self showsOwnGists]
        ? @"/gists?per_page=50"
        : [NSString stringWithFormat:@"/users/%@/gists?per_page=50", self.login ?: @""];
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] getJSONFromPath:path completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.spinner stopAnimating];
        if (GHPullToRefreshAvailable()) { [strongSelf.refreshControl endRefreshing]; } else { [strongSelf.gh_legacyRefreshControl endRefreshing]; }
        strongSelf.loaded = YES;
        strongSelf.errorMessage = error.localizedDescription;
        if (!error) strongSelf.gists = [jsonObject isKindOfClass:[NSArray class]] ? jsonObject : @[];
        [strongSelf.tableView reloadData];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(self.gists.count, 1);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.gists.count == 0 ? GHEmptyStateRowHeight(tableView) : 58;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.gists.count == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kGistEmptyCellID];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kGistEmptyCellID];
        cell.backgroundColor = GHCellBackgroundColor();
        BOOL done = self.loaded && self.errorMessage.length == 0;
        NSString *text = !self.loaded ? GHL(@"Загрузка…") : (self.errorMessage ?: GHL(@"Gists нет"));
        GHConfigureEmptyStateCell(cell, done ? [GHIconRenderer codeIconWithColor:GHEmptyStateIconColor() size:64] : nil, text);
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kGistCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:kGistCellID];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    }
    NSDictionary *gist = self.gists[indexPath.row];
    NSUInteger fileCount = GHGistFiles(gist).count;
    BOOL secret = [gist[@"public"] respondsToSelector:@selector(boolValue)] && ![gist[@"public"] boolValue];
    NSString *files = [NSString stringWithFormat:GHL(@"Файлов: %lu"), (unsigned long)fileCount];
    NSString *when = GHRelativeTimeString(GHGistString(gist[@"updated_at"]));
    NSMutableArray *details = [NSMutableArray arrayWithObject:files];
    if (secret) [details addObject:GHL(@"секретный")];
    if (when.length > 0) [details addObject:when];

    cell.backgroundColor = GHCellBackgroundColor();
    cell.textLabel.text = GHGistTitle(gist);
    cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
    cell.textLabel.textColor = GHPrimaryTextColor();
    cell.detailTextLabel.text = [details componentsJoinedByString:@" · "];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
    cell.detailTextLabel.textColor = GHSecondaryTextColor();
    cell.imageView.image = [GHIconRenderer codeIconWithColor:GHSecondaryTextColor() size:22];
    GHApplyDisclosureIndicator(cell);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row >= self.gists.count) return;
    NSDictionary *gist = self.gists[indexPath.row];
    NSString *gistID = GHGistString(gist[@"id"]);
    if (gistID.length == 0) return;
    GistFilesViewController *filesVC = [[GistFilesViewController alloc] init];
    filesVC.gistID = gistID;
    filesVC.gistHTMLURL = GHGistString(gist[@"html_url"]);
    filesVC.title = GHGistTitle(gist);
    [self.navigationController pushViewController:filesVC animated:YES];
}

@end

@implementation GistFilesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *shareItem = GHMakeShareBarButtonItem(self, @selector(shareGistLink));
    if (self.spinner) {
        UIBarButtonItem *spinnerItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
        self.navigationItem.rightBarButtonItems = @[shareItem, spinnerItem];
    } else {
        self.navigationItem.rightBarButtonItem = shareItem;
    }
}

- (void)shareGistLink {
    NSString *urlString = self.gistHTMLURL.length > 0
        ? self.gistHTMLURL
        : (self.gistID.length > 0 ? [NSString stringWithFormat:@"https://gist.github.com/%@", self.gistID] : nil);
    NSURL *url = urlString.length > 0 ? [NSURL URLWithString:urlString] : nil;
    if (!url) return;
    GHPresentLinkActionSheet(self, url, self.title);
}

- (void)loadContents {
    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] getJSONFromPath:[NSString stringWithFormat:@"/gists/%@", self.gistID ?: @""]
                                     completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.spinner stopAnimating];
        [strongSelf endRefreshing];
        if (error) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка") message:error.localizedDescription
                                                           delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
            [alert show];
            return;
        }
        NSDictionary *gist = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject : nil;
        if (self.gistHTMLURL.length == 0) {
            self.gistHTMLURL = GHGistString(gist[@"html_url"]);
        }
        NSMutableArray *entries = [NSMutableArray array];
        for (NSDictionary *file in GHGistFiles(gist)) {
            NSString *name = GHGistString(file[@"filename"]) ?: @"";
            NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:name, @"name", name, @"path", @"file", @"type", nil];
            if (GHGistString(file[@"content"])) entry[@"gist_content"] = file[@"content"];
            if (GHGistString(file[@"raw_url"])) entry[@"download_url"] = file[@"raw_url"];
            if ([file[@"truncated"] respondsToSelector:@selector(boolValue)] && [file[@"truncated"] boolValue]) entry[@"gist_truncated"] = @YES;
            [entries addObject:entry];
        }
        [strongSelf showEntries:entries];
    }];
}

- (void)openFileEntry:(NSDictionary *)entry {
    NSString *name = GHGistString(entry[@"name"]) ?: @"";
    NSString *rawURLString = GHGistString(entry[@"download_url"]);
    NSURL *shareURL = rawURLString.length > 0
        ? [NSURL URLWithString:rawURLString]
        : (self.gistHTMLURL.length > 0 ? [NSURL URLWithString:self.gistHTMLURL] : nil);
    NSString *content = [entry[@"gist_truncated"] boolValue] ? nil : GHGistString(entry[@"gist_content"]);
    if (content != nil) {
        [self presentText:content name:name shareURL:shareURL];
        return;
    }
    NSURL *rawURL = rawURLString.length > 0 ? [NSURL URLWithString:rawURLString] : nil;
    if (rawURL == nil) return;
    [self.spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    [NSURLConnection sendAsynchronousRequest:[NSURLRequest requestWithURL:rawURL]
                                       queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.spinner stopAnimating];
        NSString *text = data.length > 0 ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (text == nil) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка")
                                                            message:error.localizedDescription ?: GHL(@"Не удалось открыть файл")
                                                           delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
            [alert show];
            return;
        }
        [strongSelf presentText:text name:name shareURL:shareURL];
    }];
}

- (void)presentText:(NSString *)text name:(NSString *)name shareURL:(NSURL *)shareURL {
    text = [[text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    NSString *ext = [[name pathExtension] lowercaseString];
    if ([@[@"md", @"markdown", @"mdown"] containsObject:ext]) {
        NSString *body = [GHMarkdownRenderer bodyHTMLFromMarkdown:text];
        ReadmeViewController *viewerVC = [self pushViewerWithHTML:[GHMarkdownRenderer htmlDocumentWrappingBody:body] baseURL:nil title:name rawText:text];
        viewerVC.shareURL = shareURL;
        return;
    }
    [self openCodeViewerForText:text baseURL:nil title:name shareURL:shareURL];
}

@end
