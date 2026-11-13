#import "GHDiagnostics.h"
#import "GHLocalization.h"


static NSInteger gGHRateRemaining = -1;
static NSInteger gGHRateLimit = -1;
static NSTimeInterval gGHRateReset = 0;

@implementation GHDiagnostics

+ (NSString *)headerValue:(NSString *)name inResponse:(NSHTTPURLResponse *)response {
    NSDictionary *headers = response.allHeaderFields;
    for (id key in headers) {
        if ([key isKindOfClass:[NSString class]] && [key caseInsensitiveCompare:name] == NSOrderedSame) {
            return [headers[key] description];
        }
    }
    return nil;
}

+ (void)recordRateLimitFromResponse:(NSURLResponse *)response {
    if (![response isKindOfClass:[NSHTTPURLResponse class]]) return;
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    NSString *remaining = [self headerValue:@"X-RateLimit-Remaining" inResponse:http];
    NSString *limit = [self headerValue:@"X-RateLimit-Limit" inResponse:http];
    if (remaining.length == 0 || limit.length == 0) return;
    // Search and GraphQL have limits of their own; only the core REST limit is shown.
    NSString *resource = [self headerValue:@"X-RateLimit-Resource" inResponse:http];
    if (resource.length > 0 && ![resource isEqualToString:@"core"]) return;
    @synchronized (self) {
        gGHRateRemaining = [remaining integerValue];
        gGHRateLimit = [limit integerValue];
        gGHRateReset = [[self headerValue:@"X-RateLimit-Reset" inResponse:http] doubleValue];
    }
}

+ (NSString *)rateLimitSummary {
    NSInteger remaining, limit;
    NSTimeInterval reset;
    @synchronized (self) {
        remaining = gGHRateRemaining;
        limit = gGHRateLimit;
        reset = gGHRateReset;
    }
    if (limit <= 0) return nil;
    if (reset > 0 && reset < [[NSDate date] timeIntervalSince1970]) remaining = limit;
    NSString *summary = [NSString stringWithFormat:GHL(@"%ld из %ld"), (long)remaining, (long)limit];
    if (reset > 0 && remaining < limit) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterNoStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        NSString *time = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:reset]];
        summary = [summary stringByAppendingFormat:@" · %@", [NSString stringWithFormat:GHL(@"до %@"), time]];
    }
    return summary;
}

@end
