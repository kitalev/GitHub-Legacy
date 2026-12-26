#import <UIKit/UIKit.h>

@interface GHContributionsCell : UITableViewCell

+ (CGFloat)cellHeight;

- (void)configureWithWeeks:(NSArray *)weeks;

@end
