#import "GHListPager.h"
#import "GHThemeManager.h"

static const NSInteger kGHListPagerPrefetchRows = 5;

@interface GHListPager ()
@property (nonatomic, weak) UITableView *tableView;
@property (nonatomic, copy) GHListPageLoader loader;
@property (nonatomic, copy) GHListPageAppender appender;
@property (nonatomic, assign) NSInteger nextPage;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, readwrite) BOOL hasMore;
@property (nonatomic, readwrite) BOOL loading;
@property (nonatomic, strong) UIView *footerView;
@end

@implementation GHListPager

- (instancetype)initWithTableView:(UITableView *)tableView
                           loader:(GHListPageLoader)loader
                         appender:(GHListPageAppender)appender {
    self = [super init];
    if (self) {
        _tableView = tableView;
        _loader = [loader copy];
        _appender = [appender copy];
        _nextPage = 2;
    }
    return self;
}

- (void)resetWithFirstPage:(NSArray *)items {
    self.generation += 1;
    self.nextPage = 2;
    self.hasMore = ((NSInteger)items.count >= GHAPIListPageSize);
    [self setLoading:NO];
}

- (void)setLoading:(BOOL)loading {
    _loading = loading;
    UITableView *tableView = self.tableView;
    if (loading) {
        if (self.footerView == nil) {
            UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 44)];
            footer.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
            spinner.center = CGPointMake(footer.bounds.size.width / 2.0, 22);
            spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
            [spinner startAnimating];
            [footer addSubview:spinner];
            self.footerView = footer;
        }
        tableView.tableFooterView = self.footerView;
    } else if (tableView.tableFooterView == self.footerView && self.footerView != nil) {
        tableView.tableFooterView = nil;
    }
}

- (void)loadMoreIfNeededForRow:(NSInteger)row ofCount:(NSInteger)count {
    if (!self.hasMore || self.loading || self.loader == nil) return;
    if (row < count - kGHListPagerPrefetchRows) return;

    NSInteger page = self.nextPage;
    NSUInteger generation = self.generation;
    [self setLoading:YES];

    __weak typeof(self) weakSelf = self;
    self.loader(page, ^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.generation != generation) return;
        [strongSelf setLoading:NO];

        if (error || ![jsonObject isKindOfClass:[NSArray class]]) {
            return;
        }
        NSArray *items = jsonObject;
        strongSelf.nextPage = page + 1;
        strongSelf.hasMore = ((NSInteger)items.count >= GHAPIListPageSize);
        if (items.count > 0 && strongSelf.appender) strongSelf.appender(items);
    });
}

@end
