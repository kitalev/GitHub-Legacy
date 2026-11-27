#import "GHLegacySVGURLProtocol.h"
#import <UIKit/UIKit.h>
#import <float.h>
#import "GHMarkdownRenderer.h"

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

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSURL *url = request.URL;
    return [request.HTTPMethod isEqualToString:@"GET"] && [url.scheme isEqualToString:@"https"] &&
        [url.host isEqualToString:@"raw.githubusercontent.com"] && [url.path.pathExtension.lowercaseString isEqualToString:@"svg"] &&
        ![NSURLProtocol propertyForKey:kGHForwardedSVG inRequest:request];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

// Some releases of WebKit suppress nested bitmap resources when an SVG is used as an img.
// Draw small embedded JPEGs as SVG paths while leaving the surrounding animation live.
+ (NSString *)vectorImageForTag:(NSString *)tag {
    static NSRegularExpression *jpeg;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        jpeg = [NSRegularExpression regularExpressionWithPattern:
            @"\\s(?:xlink:)?href\\s*=\\s*([\"'])data:image/jpeg;base64,([A-Za-z0-9+/=\\s]+)\\1"
            options:NSRegularExpressionCaseInsensitive error:NULL];
    });
    if (![tag hasPrefix:@"<image"] || ![tag hasSuffix:@"/>"]) return nil;
    NSTextCheckingResult *match = [jpeg firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
    if (!match) return nil;
    NSData *bytes = [GHMarkdownRenderer dataFromBase64Content:[tag substringWithRange:[match rangeAtIndex:2]]];
    UIImage *image = [UIImage imageWithData:bytes];
    CGImageRef bitmap = image.CGImage;
    if (!bitmap) return nil;
    size_t w = CGImageGetWidth(bitmap), h = CGImageGetHeight(bitmap);
    if (!w || !h || w > 2048 || h > 2048 || w * h > 1024 * 1024) return nil;
    CGFloat scale = MIN(1.0, 72.0 / MAX(w, h));
    w = MAX(1, lround(w * scale));
    h = MAX(1, lround(h * scale));
    NSMutableData *pixels = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, w, h, 8, w * 4, space,
        kCGBitmapByteOrder32Big | kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGContextDrawImage(context, CGRectMake(0, 0, w, h), bitmap);
    CGContextRelease(context);

    // Group horizontal runs of similar colours to bound the number of SVG nodes.
    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    const unsigned char *rgb = pixels.bytes;
    for (NSUInteger y = 0; y < h; y++) {
        NSUInteger start = 0;
        unsigned previous = 0;
        for (NSUInteger x = 0; x <= w; x++) {
            unsigned color = 0;
            if (x < w) {
                const unsigned char *p = rgb + 4 * (y * w + x);
                color = ((p[0] >> 4) << 8) | ((p[1] >> 4) << 4) | (p[2] >> 4);
            }
            if (x && (x == w || color != previous)) {
                NSNumber *key = @(previous);
                NSMutableString *path = paths[key];
                if (!path) paths[key] = path = [NSMutableString string];
                [path appendFormat:@"M%lu %luh%luv1H%luz", (unsigned long)start, (unsigned long)y,
                    (unsigned long)(x - start), (unsigned long)start];
                start = x;
            }
            previous = color;
        }
    }
    // Keep clipping and transforms in the original coordinate system. Only the viewport
    // attributes belong on the nested SVG that scales the pixel paths.
    NSMutableString *outer = [tag mutableCopy];
    [outer deleteCharactersInRange:match.range];
    [outer replaceCharactersInRange:NSMakeRange(0, 6) withString:@"<g"];
    [outer deleteCharactersInRange:NSMakeRange(outer.length - 2, 2)];
    NSRegularExpression *viewport = [NSRegularExpression regularExpressionWithPattern:
        @"\\s(?:x|y|width|height|preserveAspectRatio)\\s*=\\s*([\"'])[^\"']*\\1" options:0 error:NULL];
    NSMutableString *inner = [NSMutableString stringWithString:@"<svg"];
    for (NSTextCheckingResult *attribute in [viewport matchesInString:outer options:0 range:NSMakeRange(0, outer.length)]) {
        [inner appendString:[outer substringWithRange:attribute.range]];
    }
    [viewport replaceMatchesInString:outer options:0 range:NSMakeRange(0, outer.length) withTemplate:@""];
    NSMutableString *result = [NSMutableString stringWithFormat:@"%@>%@ viewBox=\"0 0 %zu %zu\"><g shape-rendering=\"crispEdges\">", outer, inner, w, h];
    for (NSNumber *key in paths) {
        [result appendFormat:@"<path fill=\"#%03x\" d=\"%@\"/>", key.unsignedIntValue, paths[key]];
    }
    [result appendString:@"</g></svg></g>"];
    return result;
}

// Pre-transform-box WebKit measures percentage origins against the SVG viewport.
// For straight-sided paths we can express the same centre in viewport coordinates.
+ (void)appendLegacyPivotRulesToSVG:(NSMutableString *)svg {
    NSRegularExpression *rules = [NSRegularExpression regularExpressionWithPattern:
        @"\\.([a-zA-Z_][\\w-]*)\\s*\\{([^{}]*transform-box\\s*:\\s*fill-box[^{}]*)\\}" options:0 error:NULL];
    NSMutableSet *centered = [NSMutableSet set];
    NSMutableString *css = [NSMutableString string];
    for (NSTextCheckingResult *match in [rules matchesInString:svg options:0 range:NSMakeRange(0, svg.length)]) {
        NSString *name = [svg substringWithRange:[match rangeAtIndex:1]];
        NSString *body = [svg substringWithRange:[match rangeAtIndex:2]];
        if ([body rangeOfString:@"transform-origin\\s*:\\s*center\\s*(?:;|$)" options:NSRegularExpressionSearch].location != NSNotFound) {
            [centered addObject:name];
        }
        // Keep opacity/colour effects on elements whose transform pivot cannot be represented.
        [css appendFormat:@".%@:not([data-gh-pivot]){-webkit-transform:none!important}", name];
    }
    if (!css.length) return;
    NSRegularExpression *paths = [NSRegularExpression regularExpressionWithPattern:@"<path\\b[^>]*>" options:0 error:NULL];
    NSRegularExpression *geometry = [NSRegularExpression regularExpressionWithPattern:@"\\sd=([\"'])([MLZ0-9.,+eE\\s-]+)\\1" options:0 error:NULL];
    NSRegularExpression *classes = [NSRegularExpression regularExpressionWithPattern:@"\\sclass=([\"'])([^\"']+)\\1" options:0 error:NULL];
    NSArray *tags = [paths matchesInString:svg options:0 range:NSMakeRange(0, svg.length)];
    for (NSTextCheckingResult *match in [tags reverseObjectEnumerator]) {
        NSString *tag = [svg substringWithRange:match.range];
        NSRange range = NSMakeRange(0, tag.length);
        NSTextCheckingResult *attribute = [classes firstMatchInString:tag options:0 range:range];
        if (!attribute) continue;
        NSArray *names = [[tag substringWithRange:[attribute rangeAtIndex:2]] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![centered intersectsSet:[NSSet setWithArray:names]]) continue;
        NSTextCheckingResult *d = [geometry firstMatchInString:tag options:0 range:range];
        if (!d) continue;
        NSScanner *scanner = [NSScanner scannerWithString:[tag substringWithRange:[d rangeAtIndex:2]]];
        scanner.charactersToBeSkipped = [NSCharacterSet characterSetWithCharactersInString:@"MLZ, \t\r\n"];
        double x, y, left = DBL_MAX, right = -DBL_MAX, top = DBL_MAX, bottom = -DBL_MAX;
        while ([scanner scanDouble:&x] && [scanner scanDouble:&y]) {
            left = MIN(left, x); right = MAX(right, x);
            top = MIN(top, y); bottom = MAX(bottom, y);
        }
        if (left > right || !scanner.isAtEnd) continue;
        NSUInteger key = match.range.location;
        [svg insertString:[NSString stringWithFormat:@" data-gh-pivot=\"%lu\"", (unsigned long)key] atIndex:key + 5];
        [css appendFormat:@"path[data-gh-pivot='%lu']{-webkit-transform-origin:%.3fpx %.3fpx!important}", (unsigned long)key, (left+right)*0.5, (top+bottom)*0.5];
    }
    NSRange end = [svg rangeOfString:@"</svg>" options:NSBackwardsSearch];
    if (end.location != NSNotFound) [svg insertString:[NSString stringWithFormat:@"<style>%@</style>",css] atIndex:end.location];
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
    NSUInteger vectorImages = 0;
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        NSString *tag = [source substringWithRange:match.range];
        NSString *vector = vectorImages < 2 ? [self vectorImageForTag:tag] : nil;
        if (vector) {
            if (!svg) svg = [source mutableCopy];
            [svg replaceCharactersInRange:match.range withString:vector];
            vectorImages++;
            continue;
        }
        if ([tag rangeOfString:@"xlink:href"].location != NSNotFound) continue;
        NSRange attribute = [href rangeOfFirstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
        if (attribute.location == NSNotFound) continue;
        if (!svg) svg = [source mutableCopy];
        [svg insertString:@"xlink:" atIndex:match.range.location + attribute.location + 1];
    }
    if ([[UIDevice currentDevice].systemVersion floatValue] < 9 && [source rangeOfString:@"@keyframes"].location != NSNotFound) {
        if (!svg) svg = [source mutableCopy];
        [self appendLegacyPivotRulesToSVG:svg];
        [svg replaceOccurrencesOfString:@"@keyframes" withString:@"@-webkit-keyframes" options:0 range:NSMakeRange(0, svg.length)];
        NSRegularExpression *declaration = [NSRegularExpression regularExpressionWithPattern:
            @"([;{\"']\\s*)(animation(?:-[a-z-]+)?|transform(?:-origin)?)\\s*:" options:0 error:NULL];
        [declaration replaceMatchesInString:svg options:0 range:NSMakeRange(0, svg.length) withTemplate:@"$1-webkit-$2:"];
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
