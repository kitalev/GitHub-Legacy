#import "DownloadManager.h"
#import "GHLocalization.h"

NSString * const GHDownloadHistoryDidChangeNotification = @"GHDownloadHistoryDidChange";
static NSString * const GHDownloadHistoryDefaultsKey = @"GHDownloadHistory";

NSString *GHFormattedDownloadSize(long long bytes) {
    if (bytes < 1024) return [NSString stringWithFormat:@"%lld %@", bytes, GHL(@"байт")];
    double kb = bytes / 1024.0;
    if (kb < 1024) return [NSString stringWithFormat:@"%.0f %@", kb, GHL(@"КБ")];
    double mb = kb / 1024.0;
    if (mb < 10) return [NSString stringWithFormat:@"%.1f %@", mb, GHL(@"МБ")];
    if (mb < 1024) return [NSString stringWithFormat:@"%.0f %@", mb, GHL(@"МБ")];
    return [NSString stringWithFormat:@"%.2f %@", mb / 1024.0, GHL(@"ГБ")];
}

@interface GHDownloadContext : NSObject
@property (nonatomic, strong) NSFileHandle *file;
@property (nonatomic, assign) long long expectedLength;
@property (nonatomic, assign) long long expectedSize;
@property (nonatomic, assign) long long receivedLength;
@property (nonatomic, copy) NSString *temporaryPath;
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) GHProgressBlock progressBlock;
@property (nonatomic, copy) GHDownloadCompletionBlock completionBlock;
@end

@implementation GHDownloadContext
@end

@interface DownloadManager ()
@property (nonatomic, strong) NSMutableDictionary *contexts;
@end

@implementation DownloadManager

+ (instancetype)sharedManager {
    static DownloadManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DownloadManager alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) _contexts = [NSMutableDictionary dictionary];
    return self;
}

- (NSArray *)downloadHistory {
    return [[NSUserDefaults standardUserDefaults] arrayForKey:GHDownloadHistoryDefaultsKey] ?: @[];
}

- (void)saveDownloadHistory:(NSArray *)history {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:history forKey:GHDownloadHistoryDefaultsKey];
    [defaults synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:GHDownloadHistoryDidChangeNotification object:self];
}

- (NSIndexSet *)entriesForPath:(NSString *)path inHistory:(NSArray *)history {
    NSMutableIndexSet *matches = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < history.count; index++) {
        if ([history[index][@"path"] isEqualToString:path]) [matches addIndex:index];
    }
    return matches;
}

- (void)recordDownloadAtPath:(NSString *)path size:(long long)size {
    NSMutableArray *history = [[self downloadHistory] mutableCopy];
    NSIndexSet *oldEntries = [self entriesForPath:path inHistory:history];
    [history removeObjectsAtIndexes:oldEntries];
    [history insertObject:@{@"path": path, @"name": path.lastPathComponent,
                            @"date": [NSDate date], @"size": @(size)} atIndex:0];
    [self saveDownloadHistory:history];
}

- (NSArray *)downloadDirectories {
    NSArray *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSMutableArray *directories = [NSMutableArray arrayWithObject:@"/var/mobile/Media/Downloads"];
    [directories addObject:[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"]];
    if (documents.count > 0) [directories addObject:[documents[0] stringByAppendingPathComponent:@"Downloads"]];
    return directories;
}

- (NSString *)availablePathForFileName:(NSString *)name inDirectory:(NSString *)directory {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *path = [directory stringByAppendingPathComponent:name];
    NSString *stem = [name stringByDeletingPathExtension];
    NSString *extension = name.pathExtension;
    for (NSUInteger suffix = 2; [fm fileExistsAtPath:path]; suffix++) {
        NSString *candidate = [NSString stringWithFormat:@"%@ (%lu)", stem, (unsigned long)suffix];
        if (extension.length > 0) candidate = [candidate stringByAppendingPathExtension:extension];
        path = [directory stringByAppendingPathComponent:candidate];
    }
    return path;
}

- (NSString *)keyForConnection:(NSURLConnection *)connection {
    return [NSString stringWithFormat:@"%p", connection];
}

static NSError *GHDownloadError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"DownloadManager" code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (BOOL)deleteDownload:(NSDictionary *)entry error:(NSError **)error {
    NSMutableArray *history = [[self downloadHistory] mutableCopy];
    NSUInteger index = [history indexOfObject:entry];
    if (index == NSNotFound) return YES;

    NSString *path = entry[@"path"];
    NSIndexSet *matchingPaths = [self entriesForPath:path inHistory:history];
    if (path.length > 0 && index == matchingPaths.firstIndex) {
        NSFileManager *files = [NSFileManager defaultManager];
        NSError *fileError = nil;
        NSDictionary *attributes = [files attributesOfItemAtPath:path error:&fileError];
        BOOL missing = [fileError.domain isEqualToString:NSCocoaErrorDomain] &&
            (fileError.code == NSFileNoSuchFileError || fileError.code == NSFileReadNoSuchFileError);
        if (!missing) {
            NSString *parent = [[path stringByDeletingLastPathComponent] stringByResolvingSymlinksInPath];
            BOOL inDownloads = NO;
            for (NSString *directory in [self downloadDirectories]) {
                if ([parent isEqualToString:[directory stringByResolvingSymlinksInPath]]) {
                    inDownloads = YES;
                    break;
                }
            }
            if (!inDownloads || ![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
                ![files removeItemAtPath:path error:&fileError]) {
                if (error) *error = fileError ?: GHDownloadError(-3, GHL(@"Не удалось удалить файл"));
                return NO;
            }
        }
        [history removeObjectsAtIndexes:matchingPaths];
    } else {
        [history removeObjectAtIndex:index];
    }
    [self saveDownloadHistory:history];
    return YES;
}

- (void)downloadFileAtURL:(NSURL *)url fileName:(NSString *)fileName
                progress:(GHProgressBlock)progressBlock completion:(GHDownloadCompletionBlock)completionBlock {
    [self downloadFileAtURL:url fileName:fileName expectedSize:0 progress:progressBlock completion:completionBlock];
}

- (void)downloadFileAtURL:(NSURL *)url fileName:(NSString *)fileName expectedSize:(long long)expectedSize
                progress:(GHProgressBlock)progressBlock completion:(GHDownloadCompletionBlock)completionBlock {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    request.timeoutInterval = 60.0;

    NSURLConnection *connection = [[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:NO];
    if (!connection) {
        if (completionBlock) completionBlock(nil, GHDownloadError(-1, GHL(@"Не удалось создать соединение")));
        return;
    }

    NSString *name = fileName.lastPathComponent;
    if (name.length == 0 || [name isEqualToString:@"."] || [name isEqualToString:@".."] || [name isEqualToString:@"/"]) name = @"download";
    NSString *unique = [NSString stringWithFormat:@"GitHubLegacy-%@.part", [[NSProcessInfo processInfo] globallyUniqueString]];
    NSString *temporaryPath = [NSTemporaryDirectory() stringByAppendingPathComponent:unique];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createFileAtPath:temporaryPath contents:nil attributes:nil];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:temporaryPath];
    if (!file) {
        [fm removeItemAtPath:temporaryPath error:nil];
        if (completionBlock) completionBlock(nil, GHDownloadError(-2, GHL(@"Не удалось сохранить файл")));
        return;
    }

    GHDownloadContext *ctx = [[GHDownloadContext alloc] init];
    ctx.file = file;
    ctx.temporaryPath = temporaryPath;
    ctx.fileName = name;
    ctx.progressBlock = progressBlock;
    ctx.expectedSize = expectedSize;
    ctx.completionBlock = completionBlock;
    self.contexts[[self keyForConnection:connection]] = ctx;

    [connection scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [connection start];
}

- (void)endConnection:(NSURLConnection *)connection context:(GHDownloadContext *)ctx path:(NSString *)path error:(NSError *)error {
    [self.contexts removeObjectForKey:[self keyForConnection:connection]];
    [connection cancel];
    [ctx.file closeFile];
    [[NSFileManager defaultManager] removeItemAtPath:ctx.temporaryPath error:nil];
    if (ctx.completionBlock) ctx.completionBlock(path, error);
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    GHDownloadContext *ctx = self.contexts[[self keyForConnection:connection]];
    if (!ctx) return;
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (status < 200 || status >= 300) {
            NSString *message = [NSString stringWithFormat:@"HTTP %ld", (long)status];
            [self endConnection:connection context:ctx path:nil error:GHDownloadError(status, message)];
            return;
        }
    }
    ctx.expectedLength = response.expectedContentLength > 0 ? response.expectedContentLength : ctx.expectedSize;
    ctx.receivedLength = 0;
    @try {
        [ctx.file truncateFileAtOffset:0];
        [ctx.file seekToFileOffset:0];
    } @catch (NSException *exception) {
        [self endConnection:connection context:ctx path:nil error:GHDownloadError(-2, GHL(@"Не удалось сохранить файл"))];
    }
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    GHDownloadContext *ctx = self.contexts[[self keyForConnection:connection]];
    if (!ctx) return;
    @try {
        [ctx.file writeData:data];
    } @catch (NSException *exception) {
        [self endConnection:connection context:ctx path:nil error:GHDownloadError(-2, GHL(@"Не удалось сохранить файл"))];
        return;
    }
    ctx.receivedLength += data.length;
    if (ctx.progressBlock && ctx.expectedLength > 0) {
        ctx.progressBlock(MIN(1.0f, (float)ctx.receivedLength / (float)ctx.expectedLength));
    }
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    GHDownloadContext *ctx = self.contexts[[self keyForConnection:connection]];
    if (ctx) [self endConnection:connection context:ctx path:nil error:error];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    GHDownloadContext *ctx = self.contexts[[self keyForConnection:connection]];
    if (!ctx) return;
    [ctx.file closeFile];
    ctx.file = nil;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *error = nil;
    for (NSString *directory in [self downloadDirectories]) {
        BOOL isDirectory = NO;
        if ([fm fileExistsAtPath:directory isDirectory:&isDirectory]) {
            if (!isDirectory) continue;
        } else if (![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error]) {
            continue;
        }
        NSString *path = [self availablePathForFileName:ctx.fileName inDirectory:directory];
        if ([fm moveItemAtPath:ctx.temporaryPath toPath:path error:&error]) {
            [self recordDownloadAtPath:path size:ctx.receivedLength];
            [self endConnection:connection context:ctx path:path error:nil];
            return;
        }
    }
    [self endConnection:connection context:ctx path:nil error:error ?: GHDownloadError(-2, GHL(@"Не удалось сохранить файл"))];
}

@end
