#import <Foundation/Foundation.h>

typedef void (^GHProgressBlock)(float progress);
typedef void (^GHDownloadCompletionBlock)(NSString *filePath, NSError *error);

extern NSString * const GHDownloadHistoryDidChangeNotification;
NSString *GHFormattedDownloadSize(long long bytes);

@interface DownloadManager : NSObject <NSURLConnectionDataDelegate>

+ (instancetype)sharedManager;
// Newest first. Entries contain path, name, date and size.
- (NSArray *)downloadHistory;
- (BOOL)deleteDownload:(NSDictionary *)entry error:(NSError **)error;

- (void)downloadFileAtURL:(NSURL *)url
                  fileName:(NSString *)fileName
                  progress:(GHProgressBlock)progress
                completion:(GHDownloadCompletionBlock)completion;

- (void)downloadFileAtURL:(NSURL *)url
                  fileName:(NSString *)fileName
               expectedSize:(long long)expectedSize
                  progress:(GHProgressBlock)progress
                completion:(GHDownloadCompletionBlock)completion;

@end
