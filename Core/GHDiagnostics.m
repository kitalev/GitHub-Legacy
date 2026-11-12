#import "GHDiagnostics.h"
#import <UIKit/UIKit.h>
#import "GHLocalization.h"

static NSString * const kGHDiagnosticsLogKey = @"GHDiagnosticsErrorLog";
static const NSUInteger kGHDiagnosticsMaxEntries = 60;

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

+ (void)logError:(NSString *)message context:(NSString *)context {
    if (message.length == 0) return;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"%@  %@%@", [formatter stringFromDate:[NSDate date]],
                      context.length > 0 ? [context stringByAppendingString:@": "] : @"", message];
    @synchronized (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSMutableArray *entries = [[defaults arrayForKey:kGHDiagnosticsLogKey] mutableCopy] ?: [NSMutableArray array];
        if ([[entries lastObject] hasSuffix:line.length > 21 ? [line substringFromIndex:21] : line]) return;
        [entries addObject:line];
        while (entries.count > kGHDiagnosticsMaxEntries) [entries removeObjectAtIndex:0];
        [defaults setObject:entries forKey:kGHDiagnosticsLogKey];
    }
}

+ (NSArray *)entries {
    @synchronized (self) {
        return [[NSUserDefaults standardUserDefaults] arrayForKey:kGHDiagnosticsLogKey] ?: @[];
    }
}

+ (NSString *)reportText {
    UIDevice *device = [UIDevice currentDevice];
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
    NSMutableString *text = [NSMutableString stringWithFormat:@"GitHub Legacy %@, %@ %@\n", version, device.model, device.systemVersion];
    NSString *limit = [self rateLimitSummary];
    if (limit) [text appendFormat:@"API: %@\n", limit];
    [text appendString:@"\n"];
    NSArray *entries = [self entries];
    if (entries.count == 0) [text appendString:GHL(@"Ошибок нет.")];
    for (NSString *entry in [entries reverseObjectEnumerator]) [text appendFormat:@"%@\n", entry];
    return text;
}

+ (void)clear {
    @synchronized (self) {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kGHDiagnosticsLogKey];
    }
}

@end
