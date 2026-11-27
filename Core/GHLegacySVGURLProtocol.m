#import "GHLegacySVGURLProtocol.h"
#import <UIKit/UIKit.h>
#import "GHJSONSerialization.h"

static NSString * const kGHForwardedSVG = @"GHForwardedSVG";
static const NSUInteger kGHMaxRewrittenSVGBytes = 512 * 1024;

@interface GHLegacySVGURLProtocol ()
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSURLResponse *response;
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, assign) BOOL streaming;
@end

@implementation GHLegacySVGURLProtocol

+ (void)registerIfNeeded {
    if ([[UIDevice currentDevice].systemVersion floatValue] < 12) [NSURLProtocol registerClass:self];
}

+ (NSCache *)bitmapSources {
    static NSCache *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 8;
    });
    return cache;
}

+ (BOOL)allowsBitmapOverlays {
    return [[UIDevice currentDevice].systemVersion floatValue] < 9;
}

+ (NSString *)bitmapOverlayScript {
    if (![self allowsBitmapOverlays]) return @"";
    static NSString *script;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *path = [[NSBundle mainBundle] pathForResource:@"ProfileSVGOverlay" ofType:@"js"];
        if (path) script = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    });
    return script ?: @"";
}

+ (void)updateBitmapOverlaysInWebView:(UIWebView *)webView {
    if (![self allowsBitmapOverlays]) return;
    NSString *pending = [webView stringByEvaluatingJavaScriptFromString:
        @"window.ghPendingBitmapSources ? window.ghPendingBitmapSources() : '[]'"];
    if (!pending.length) return;
    id urls = [GHJSONSerialization JSONObjectWithData:[pending dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    if (![urls isKindOfClass:[NSArray class]]) return;
    NSMutableDictionary *sources = [NSMutableDictionary dictionary];
    for (id url in urls) {
        if (![url isKindOfClass:[NSString class]]) continue;
        // URL fragments are visible to WebKit and absent from the network request.
        NSString *key = [[url componentsSeparatedByString:@"#"] firstObject];
        NSString *source = [[self bitmapSources] objectForKey:key];
        sources[url] = source ?: [NSNull null];
    }
    if (!sources.count) return;
    NSData *data = [GHJSONSerialization dataWithJSONObject:sources options:0 error:NULL];
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json.length) return;
    // JavaScript source literals require these escapes on old WebKit.
    json = [json stringByReplacingOccurrencesOfString:@"\u2028" withString:@"\\u2028"];
    json = [json stringByReplacingOccurrencesOfString:@"\u2029" withString:@"\\u2029"];
    [webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"window.ghInstallBitmapOverlays(%@)", json]];
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSURL *url = request.URL;
    return [request.HTTPMethod isEqualToString:@"GET"] && [url.scheme isEqualToString:@"https"] &&
        [url.host isEqualToString:@"raw.githubusercontent.com"] && [url.path.pathExtension.lowercaseString isEqualToString:@"svg"] &&
        ![NSURLProtocol propertyForKey:kGHForwardedSVG inRequest:request];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

+ (NSData *)svgWithLegacyImageReferences:(NSData *)data {
    NSString *source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (source.length == 0 || [source rangeOfString:@"<svg"].location == NSNotFound) return data;

    static NSRegularExpression *referenceTags;
    static NSRegularExpression *href;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        referenceTags = [NSRegularExpression regularExpressionWithPattern:@"<(?:image|use|textPath)\\b[^>]*>"
            options:0 error:NULL];
        href = [NSRegularExpression regularExpressionWithPattern:@"\\shref\\s*=" options:0 error:NULL];
    });
    NSMutableString *svg = nil;
    NSArray *matches = [referenceTags matchesInString:source options:0 range:NSMakeRange(0, source.length)];
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        NSString *tag = [source substringWithRange:match.range];
        if ([tag rangeOfString:@"xlink:href"].location != NSNotFound) continue;
        NSRange attribute = [href rangeOfFirstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
        if (attribute.location == NSNotFound) continue;
        if (!svg) svg = [source mutableCopy];
        [svg insertString:@"xlink:" atIndex:match.range.location + attribute.location + 1];
    }
    if (!svg) return data;
    if ([svg rangeOfString:@"xmlns:xlink"].location == NSNotFound) {
        NSUInteger root = NSMaxRange([svg rangeOfString:@"<svg"]);
        [svg insertString:@" xmlns:xlink=\"http://www.w3.org/1999/xlink\"" atIndex:root];
    }
    return [svg dataUsingEncoding:NSUTF8StringEncoding] ?: data;
}

- (void)startLoading {
    NSMutableURLRequest *request = [self.request mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:kGHForwardedSVG inRequest:request];
    self.buffer = [NSMutableData data];
    self.connection = [NSURLConnection connectionWithRequest:request delegate:self];
}

- (void)stopLoading {
    [self.connection cancel];
    self.connection = nil;
    self.buffer = nil;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    self.response = response;
    [self.buffer setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (!self.streaming && data.length <= kGHMaxRewrittenSVGBytes - self.buffer.length) {
        [self.buffer appendData:data];
        return;
    }
    if (!self.streaming) {
        self.streaming = YES;
        [self.client URLProtocol:self didReceiveResponse:self.response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        if (self.buffer.length) [self.client URLProtocol:self didLoadData:self.buffer];
        self.buffer = nil;
    }
    [self.client URLProtocol:self didLoadData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    if (!self.streaming) {
        NSData *data = self.buffer;
        NSURLResponse *response = self.response;
        if ([response isKindOfClass:[NSHTTPURLResponse class]] && [(NSHTTPURLResponse *)response statusCode] == 200) {
            data = [[self class] svgWithLegacyImageReferences:data];
            if ([[self class] allowsBitmapOverlays]) {
                NSString *source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                NSString *key = [[self.request.URL.absoluteString componentsSeparatedByString:@"#"] firstObject];
                if (key.length && source.length && [source rangeOfString:@"data:image/" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    [[[self class] bitmapSources] setObject:source forKey:key];
                }
            }
            if (data != self.buffer) {
                response = [[NSURLResponse alloc] initWithURL:response.URL MIMEType:@"image/svg+xml"
                    expectedContentLength:data.length textEncodingName:@"UTF-8"];
            }
        }
        [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        if (data.length) [self.client URLProtocol:self didLoadData:data];
    }
    self.connection = nil;
    [self.client URLProtocolDidFinishLoading:self];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    self.connection = nil;
    [self.client URLProtocol:self didFailWithError:error];
}

@end
