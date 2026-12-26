#import "GHDiskCache.h"
#import <CommonCrypto/CommonDigest.h>

NSString *GHDiskCacheDirectory(NSString *name) {
    NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) lastObject];
    if (caches.length == 0) caches = NSTemporaryDirectory();
    NSString *directory = [caches stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    return directory;
}

NSString *GHDiskCacheKey(NSString *string) {
    const char *bytes = [string ?: @"" UTF8String];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(bytes, (CC_LONG)strlen(bytes), digest);
    NSMutableString *key = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [key appendFormat:@"%02x", digest[i]];
    return key;
}

void GHDiskCacheTouch(NSString *path) {
    if (path.length == 0) return;
    NSString *pathCopy = [path copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSDate *modified = [fileManager attributesOfItemAtPath:pathCopy error:NULL][NSFileModificationDate];
        if (modified == nil || -[modified timeIntervalSinceNow] > 3600) {
            [fileManager setAttributes:@{NSFileModificationDate: [NSDate date]}
                          ofItemAtPath:pathCopy
                                 error:NULL];
        }
    });
}

void GHDiskCachePruneInBackground(NSString *directory, unsigned long long maxBytes) {
    if (directory.length == 0) return;

    static NSMutableSet *pruned = nil;
    @synchronized ([NSFileManager class]) {
        if (pruned == nil) pruned = [NSMutableSet set];
        if ([pruned containsObject:directory]) return;
        [pruned addObject:directory];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSArray *names = [fileManager contentsOfDirectoryAtPath:directory error:NULL];
        NSMutableArray *files = [NSMutableArray array];
        unsigned long long total = 0;
        for (NSString *name in names) {
            NSString *path = [directory stringByAppendingPathComponent:name];
            NSDictionary *attributes = [fileManager attributesOfItemAtPath:path error:NULL];
            if (![attributes[NSFileType] isEqual:NSFileTypeRegular]) continue;
            unsigned long long size = [attributes fileSize];
            NSDate *date = attributes[NSFileModificationDate] ?: [NSDate distantPast];
            total += size;
            [files addObject:@{@"path": path, @"size": @(size), @"date": date}];
        }
        if (total <= maxBytes) return;

        [files sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"date"] compare:b[@"date"]];
        }];
        unsigned long long target = maxBytes / 4 * 3;
        for (NSDictionary *file in files) {
            if (total <= target) break;
            if ([fileManager removeItemAtPath:file[@"path"] error:NULL]) {
                total -= [file[@"size"] unsignedLongLongValue];
            }
        }
    });
}
