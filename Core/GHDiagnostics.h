#import <Foundation/Foundation.h>

// Remembers GitHub's request limit from the latest API answer, for Settings.
@interface GHDiagnostics : NSObject

+ (void)recordRateLimitFromResponse:(NSURLResponse *)response;
// "57 of 60 · until 21:30", or nil before the first API answer.
+ (NSString *)rateLimitSummary;

@end
