#import <UIKit/UIKit.h>

@interface GHExploreFeedCell : UITableViewCell
@property (nonatomic, copy) void (^onProfileTapped)(void);
@property (nonatomic, copy) void (^onRepoTapped)(void);

+ (CGFloat)heightForEntryWithRepo:(NSDictionary *)repo release:(NSDictionary *)release width:(CGFloat)width;

- (void)configureWithRepo:(NSDictionary *)repo release:(NSDictionary *)release relativeDate:(NSString *)relativeDate;

@end
