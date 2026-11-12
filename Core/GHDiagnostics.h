#import <Foundation/Foundation.h>

// Remembers GitHub's request limit from the latest API answer and keeps a short log of
// errors, so they can be read and copied from Settings.
@interface GHDiagnostics : NSObject

+ (void)recordRateLimitFromResponse:(NSURLResponse *)response;
// "57 of 60 · resets at 21:30", or nil before the first API answer.
+ (NSString *)rateLimitSummary;

+ (void)logError:(NSString *)message context:(NSString *)context;
+ (NSArray *)entries;
+ (NSString *)reportText;
+ (void)clear;

@end
