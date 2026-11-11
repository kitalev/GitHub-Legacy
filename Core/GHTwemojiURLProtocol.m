#import "GHTwemojiURLProtocol.h"
#import "GHDiskCache.h"
#import <UIKit/UIKit.h>

static NSString * const kGHTwemojiHost = @"cdn.jsdelivr.net";
static NSString * const kGHTwemojiPathPrefix = @"/gh/jdecked/twemoji@";
static NSString * const kGHTwemojiHandledKey = @"GHTwemojiHandled";

@interface GHTwemojiURLProtocol ()
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSMutableData *receivedData;
@property (nonatomic, assign) NSInteger statusCode;
@end

@implementation GHTwemojiURLProtocol

+ (void)registerIfNeeded {
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 5.0f) return;
    [NSURLProtocol registerClass:self];
    GHDiskCachePruneInBackground([self cacheDirectory], 4 * 1024 * 1024);
}

+ (NSString *)cacheDirectory {
    static NSString *directory = nil;
    @synchronized (self) {
        if (directory == nil) directory = GHDiskCacheDirectory(@"Twemoji");
    }
    return directory;
}

+ (NSString *)cachePathForURL:(NSURL *)url {
    NSString *name = url.path.lastPathComponent;
    if (name.length == 0 || [name rangeOfString:@".."].location != NSNotFound) return nil;
    return [[self cacheDirectory] stringByAppendingPathComponent:name];
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSURL *url = request.URL;
    if (![url.host isEqualToString:kGHTwemojiHost]) return NO;
    if (![url.path hasPrefix:kGHTwemojiPathPrefix]) return NO;
    return [NSURLProtocol propertyForKey:kGHTwemojiHandledKey inRequest:request] == nil;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)respondWithData:(NSData *)data {
    NSURLResponse *response = [[NSURLResponse alloc] initWithURL:self.request.URL
                                                        MIMEType:@"image/png"
                                           expectedContentLength:(NSInteger)data.length
                                                textEncodingName:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:data];
    [self.client URLProtocolDidFinishLoading:self];
}

- (void)startLoading {
    NSString *path = [[self class] cachePathForURL:self.request.URL];
    NSData *cached = path ? [NSData dataWithContentsOfFile:path] : nil;
    if (cached.length > 0) {
        GHDiskCacheTouch(path);
        [self respondWithData:cached];
        return;
    }

    NSMutableURLRequest *forwarded = [self.request mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:kGHTwemojiHandledKey inRequest:forwarded];
    self.receivedData = [NSMutableData data];
    self.connection = [NSURLConnection connectionWithRequest:forwarded delegate:self];
}

- (void)stopLoading {
    [self.connection cancel];
    self.connection = nil;
}

#pragma mark - NSURLConnection delegate

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    self.statusCode = [response isKindOfClass:[NSHTTPURLResponse class]]
        ? [(NSHTTPURLResponse *)response statusCode] : 200;
    [self.receivedData setLength:0];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    [self.receivedData appendData:data];
    [self.client URLProtocol:self didLoadData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    NSString *path = [[self class] cachePathForURL:self.request.URL];
    if (self.statusCode == 200 && self.receivedData.length > 0 && path) {
        [self.receivedData writeToFile:path atomically:YES];
    }
    self.connection = nil;
    [self.client URLProtocolDidFinishLoading:self];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    self.connection = nil;
    [self.client URLProtocol:self didFailWithError:error];
}

@end
