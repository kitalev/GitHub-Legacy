#import <UIKit/UIKit.h>

// Year-long contribution heatmap, as on a github.com profile.
// Each week is a dictionary: firstDay ("YYYY-MM-DD") and contributionDays
// (contributionLevel, weekday), as GraphQL's contributionCalendar returns them; the level
// may also be a number from 0 to 4.
@interface GHContributionsCell : UITableViewCell

+ (CGFloat)cellHeight;

- (void)configureWithWeeks:(NSArray *)weeks;

@end
