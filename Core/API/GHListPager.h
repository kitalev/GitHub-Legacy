#import <UIKit/UIKit.h>
#import "GHAPIClient.h"

typedef void (^GHListPageLoader)(NSInteger page, GHJSONCompletionBlock completion);
typedef void (^GHListPageAppender)(NSArray *items);

@interface GHListPager : NSObject

- (instancetype)initWithTableView:(UITableView *)tableView
                           loader:(GHListPageLoader)loader
                         appender:(GHListPageAppender)appender;

- (void)resetWithFirstPage:(NSArray *)items;

- (void)loadMoreIfNeededForRow:(NSInteger)row ofCount:(NSInteger)count;

@property (nonatomic, readonly) BOOL hasMore;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;

@end
