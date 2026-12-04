#import "GHLegacySVGURLProtocol.h"
#import <UIKit/UIKit.h>
#import <float.h>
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

+ (BOOL)isStatsCardURL:(NSURL *)url {
    if ([url.host isEqualToString:@"camo.githubusercontent.com"]) {
        // Hex for https://github-readme-stats-fast.vercel.app/api
        return [url.lastPathComponent hasPrefix:@"68747470733a2f2f6769746875622d726561646d652d73746174732d666173742e76657263656c2e6170702f617069"];
    }
    if (![url.host isEqualToString:@"github-readme-stats-fast.vercel.app"]) return NO;
    NSString *path = url.path;
    return [path isEqualToString:@"/api"] || [path isEqualToString:@"/api/top-langs"];
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSURL *url = request.URL;
    return [request.HTTPMethod isEqualToString:@"GET"] && [url.scheme isEqualToString:@"https"] &&
        (([url.host isEqualToString:@"raw.githubusercontent.com"] && [url.path.pathExtension.lowercaseString isEqualToString:@"svg"]) ||
         [self isStatsCardURL:url]) &&
        ![NSURLProtocol propertyForKey:kGHForwardedSVG inRequest:request];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

// WebKit versions without transform-box can still rotate an SVG path about an
// explicit point using SVG's own animation timeline.
+ (NSString *)svgWithLegacyPathMotion:(NSString *)source {
    if ([source rangeOfString:@"transform-box"].location == NSNotFound) return source;

    static NSRegularExpression *styles, *fullTurn, *sway, *animation, *paths, *pathClass, *geometry, *overrides;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        styles = [NSRegularExpression regularExpressionWithPattern:@"<style\\b[^>]*>(.*?)</style\\s*>"
            options:NSRegularExpressionDotMatchesLineSeparators error:NULL];
        fullTurn = [NSRegularExpression regularExpressionWithPattern:
            @"@keyframes\\s+([\\w-]+)\\s*\\{\\s*(?:to|100%)\\s*\\{\\s*transform\\s*:\\s*rotate\\(\\s*([+-]?360)deg\\s*\\)\\s*;?\\s*\\}\\s*\\}"
            options:0 error:NULL];
        NSString *offset = @"([+-]?[0-9]+(?:\\.[0-9]+)?)";
        NSString *swayPattern = [NSString stringWithFormat:
            @"@keyframes\\s+([\\w-]+)\\s*\\{\\s*0%%\\s*,\\s*100%%\\s*\\{\\s*transform\\s*:\\s*translateY\\(0(?:px)?\\)\\s*rotate\\(0(?:deg)?\\)\\s*;?\\s*\\}\\s*50%%\\s*\\{\\s*transform\\s*:\\s*translateY\\(%@px\\)\\s*rotate\\(%@deg\\)\\s*;?\\s*\\}\\s*\\}", offset, offset];
        sway = [NSRegularExpression regularExpressionWithPattern:swayPattern options:0 error:NULL];
        animation = [NSRegularExpression regularExpressionWithPattern:
            @"\\.([\\w-]+)\\s*\\{\\s*transform-box\\s*:\\s*fill-box\\s*;\\s*transform-origin\\s*:\\s*center\\s*;\\s*animation\\s*:\\s*([\\w-]+)\\s+([0-9]+(?:\\.[0-9]+)?m?s)\\s+(linear|ease-in-out)\\s+infinite(?:\\s+(reverse))?\\s*;?\\s*\\}"
            options:0 error:NULL];
        paths = [NSRegularExpression regularExpressionWithPattern:@"<path\\b[^<>]*?/\\s*>" options:0 error:NULL];
        pathClass = [NSRegularExpression regularExpressionWithPattern:@"\\sclass\\s*=\\s*([\"'])([\\w-]+)\\1" options:0 error:NULL];
        geometry = [NSRegularExpression regularExpressionWithPattern:@"\\sd\\s*=\\s*([\"'])([MLZ0-9.,+eE\\s-]+)\\1" options:0 error:NULL];
        overrides = [NSRegularExpression regularExpressionWithPattern:@"\\s(?:style|transform)\\s*=" options:0 error:NULL];
    });
    NSMutableDictionary *motions = [NSMutableDictionary dictionary];
    for (NSTextCheckingResult *style in [styles matchesInString:source options:0 range:NSMakeRange(0, source.length)]) {
        NSRange css = [style rangeAtIndex:1];
        NSMutableDictionary *turnAngles = [NSMutableDictionary dictionary];
        NSMutableDictionary *swayValues = [NSMutableDictionary dictionary];
        for (NSTextCheckingResult *match in [fullTurn matchesInString:source options:0 range:css]) {
            turnAngles[[source substringWithRange:[match rangeAtIndex:1]]] = [source substringWithRange:[match rangeAtIndex:2]];
        }
        for (NSTextCheckingResult *match in [sway matchesInString:source options:0 range:css]) {
            swayValues[[source substringWithRange:[match rangeAtIndex:1]]] = @[[source substringWithRange:[match rangeAtIndex:2]],
                [source substringWithRange:[match rangeAtIndex:3]]];
        }
        for (NSTextCheckingResult *match in [animation matchesInString:source options:0 range:css]) {
            NSString *className = [source substringWithRange:[match rangeAtIndex:1]];
            NSString *name = [source substringWithRange:[match rangeAtIndex:2]];
            NSString *duration = [source substringWithRange:[match rangeAtIndex:3]];
            if (duration.doubleValue <= 0) continue;
            BOOL reverse = [match rangeAtIndex:5].location != NSNotFound;
            NSString *easing = [source substringWithRange:[match rangeAtIndex:4]];
            if ([easing isEqualToString:@"linear"] && turnAngles[name]) {
                NSInteger degrees = [turnAngles[name] integerValue] * (reverse ? -1 : 1);
                motions[className] = @{@"duration": duration, @"rotation": @(degrees)};
            } else if ([easing isEqualToString:@"ease-in-out"] && swayValues[name]) {
                motions[className] = @{@"duration": duration, @"sway": swayValues[name]};
            }
        }
    }
    if (!motions.count) return source;

    NSMutableString *result = nil;
    NSArray *tags = [paths matchesInString:source options:0 range:NSMakeRange(0, source.length)];
    for (NSTextCheckingResult *tag in [tags reverseObjectEnumerator]) {
        NSTextCheckingResult *classMatch = [pathClass firstMatchInString:source options:0 range:tag.range];
        if (!classMatch) continue;
        NSDictionary *motion = motions[[source substringWithRange:[classMatch rangeAtIndex:2]]];
        if (!motion || [overrides firstMatchInString:source options:0 range:tag.range]) continue;
        NSTextCheckingResult *d = [geometry firstMatchInString:source options:0 range:tag.range];
        if (!d) continue;

        NSScanner *points = [NSScanner scannerWithString:[source substringWithRange:[d rangeAtIndex:2]]];
        points.charactersToBeSkipped = [NSCharacterSet characterSetWithCharactersInString:@"MLZ, \t\r\n"];
        double x, y, left = DBL_MAX, right = -DBL_MAX, top = DBL_MAX, bottom = -DBL_MAX;
        while ([points scanDouble:&x] && [points scanDouble:&y]) {
            left = MIN(left, x);
            right = MAX(right, x);
            top = MIN(top, y);
            bottom = MAX(bottom, y);
        }
        if (!points.isAtEnd || left >= right || top >= bottom) continue;

        NSString *center = [NSString stringWithFormat:@"%.4f %.4f", (left + right) / 2, (top + bottom) / 2];
        NSString *duration = motion[@"duration"];
        NSString *opening = [source substringWithRange:tag.range];
        NSUInteger slash = [opening rangeOfString:@"/" options:NSBackwardsSearch].location;
        opening = [[opening substringToIndex:slash] stringByAppendingString:@" style=\"animation:none!important;-webkit-animation:none!important\">"];
        NSNumber *rotation = motion[@"rotation"];
        NSString *replacement;
        if (rotation) {
            replacement = [NSString stringWithFormat:
                @"%@<animateTransform attributeName=\"transform\" attributeType=\"XML\" type=\"rotate\" from=\"0 %@\" to=\"%@ %@\" dur=\"%@\" repeatCount=\"indefinite\"/></path>",
                opening, center, rotation, center, duration];
        } else {
            NSArray *swayMotion = motion[@"sway"];
            NSString *timing = [NSString stringWithFormat:@"dur=\"%@\" repeatCount=\"indefinite\" calcMode=\"spline\" keyTimes=\"0;0.5;1\" keySplines=\"0.42 0 0.58 1;0.42 0 0.58 1\"", duration];
            replacement = [NSString stringWithFormat:
                @"<g><animateTransform attributeName=\"transform\" attributeType=\"XML\" type=\"translate\" values=\"0 0;0 %@;0 0\" %@/>"
                 "%@<animateTransform attributeName=\"transform\" attributeType=\"XML\" type=\"rotate\" values=\"0 %@;%@ %@;0 %@\" %@/></path></g>",
                swayMotion[0], timing, opening, center, swayMotion[1], center, center, timing];
        }
        if (!result) result = [source mutableCopy];
        [result replaceCharactersInRange:tag.range withString:replacement];
    }
    return result ?: source;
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
    if (svg && [svg rangeOfString:@"xmlns:xlink"].location == NSNotFound) {
        NSUInteger root = NSMaxRange([svg rangeOfString:@"<svg"]);
        [svg insertString:@" xmlns:xlink=\"http://www.w3.org/1999/xlink\"" atIndex:root];
    }
    NSString *updated = svg ?: source;
    if ([[UIDevice currentDevice].systemVersion floatValue] < 11) updated = [self svgWithLegacyPathMotion:updated];
    return updated == source ? data : ([updated dataUsingEncoding:NSUTF8StringEncoding] ?: data);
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
            if ([[self class] isStatsCardURL:self.request.URL] && [[self class] allowsBitmapOverlays]) {
                NSString *source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if ([source rangeOfString:@"<svg"].location != NSNotFound && source.length) {
                    NSRegularExpression *hiddenRow = [NSRegularExpression regularExpressionWithPattern:@"(\\.stagger\\s*\\{\\s*opacity:\\s*)0"
                        options:0 error:NULL];
                    source = [hiddenRow stringByReplacingMatchesInString:source options:0 range:NSMakeRange(0, source.length) withTemplate:@"$1 1"];
                    // Old SVG engines ignore CSS geometry. The coloured rect fills
                    // its nested SVG, whose width already represents the percentage.
                    NSRegularExpression *progress = [NSRegularExpression regularExpressionWithPattern:
                        @"(<rect\\b(?![^>]*\\swidth\\s*=)[^>]*\\bclass=\"lang-progress\"[^>]*)(/>)"
                        options:0 error:NULL];
                    source = [progress stringByReplacingMatchesInString:source options:0 range:NSMakeRange(0, source.length)
                        withTemplate:@"$1 width=\"100%\"$2"];
                    source = [source stringByReplacingOccurrencesOfString:@"@keyframes " withString:@"@-webkit-keyframes "];
                    source = [source stringByReplacingOccurrencesOfString:@"animation:" withString:@"-webkit-animation:"];
                    source = [source stringByReplacingOccurrencesOfString:@"animation-delay:" withString:@"-webkit-animation-delay:"];
                    source = [source stringByReplacingOccurrencesOfString:@"transform:" withString:@"-webkit-transform:"];
                    source = [source stringByReplacingOccurrencesOfString:@"transform-origin:" withString:@"-webkit-transform-origin:"];
                    data = [source dataUsingEncoding:NSUTF8StringEncoding] ?: data;
                }
            } else {
                data = [[self class] svgWithLegacyImageReferences:data];
            }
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
