#import <UIKit/UIKit.h>

// Year-long contribution heatmap, as on a github.com profile.
// Each week is a dictionary: firstDay ("YYYY-MM-DD") and contributionDays
// (contributionLevel, weekday), exactly as GraphQL's contributionCalendar returns them.
@interface GHContributionsCell : UITableViewCell

+ (CGFloat)cellHeight;

- (void)configureWithWeeks:(NSArray *)weeks;

@end
