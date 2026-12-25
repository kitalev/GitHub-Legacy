#import "GHAvatarLoader.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "GHLegacyRuntime.h"
#import "GHDiskCache.h"
#import "GHCompat.h"

static CGImageRef GHCreateCircularAvatarCGImageFromData(NSData *data, CGFloat diameter, CGFloat scale) {
    NSUInteger length = data.length;
    if (length < 8) return NULL;

    const uint8_t *bytes = (const uint8_t *)data.bytes;
    BOOL isPNG = (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47);
    BOOL isJPEG = (bytes[0] == 0xFF && bytes[1] == 0xD8);
    if (!isPNG && !isJPEG) return NULL;

    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    if (provider == NULL) return NULL;

    CGImageRef sourceImage = isPNG
        ? CGImageCreateWithPNGDataProvider(provider, NULL, true, kCGRenderingIntentDefault)
        : CGImageCreateWithJPEGDataProvider(provider, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (sourceImage == NULL) return NULL;

    size_t sourceWidth = CGImageGetWidth(sourceImage);
    size_t sourceHeight = CGImageGetHeight(sourceImage);
    size_t pixelSize = (size_t)ceil(diameter * MAX(scale, 1.0));
    if (sourceWidth == 0 || sourceHeight == 0 || pixelSize == 0) {
        CGImageRelease(sourceImage);
        return NULL;
    }

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL,
                                                 pixelSize,
                                                 pixelSize,
                                                 8,
                                                 pixelSize * 4,
                                                 colorSpace,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) {
        CGImageRelease(sourceImage);
        return NULL;
    }

    CGRect rect = CGRectMake(0, 0, (CGFloat)pixelSize, (CGFloat)pixelSize);
    CGContextAddEllipseInRect(context, rect);
    CGContextClip(context);

    CGFloat fitScale = MAX(rect.size.width / (CGFloat)sourceWidth, rect.size.height / (CGFloat)sourceHeight);
    CGSize drawSize = CGSizeMake((CGFloat)sourceWidth * fitScale, (CGFloat)sourceHeight * fitScale);
    CGRect drawRect = CGRectMake((rect.size.width - drawSize.width) / 2.0,
                                 (rect.size.height - drawSize.height) / 2.0,
                                 drawSize.width,
                                 drawSize.height);
    CGContextDrawImage(context, drawRect, sourceImage);
    CGImageRelease(sourceImage);

    CGImageRef result = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return result;
}

static void * const kGHAvatarURLAssociationKey = (void *)&kGHAvatarURLAssociationKey;

static CGFloat const kGHAvatarDiameter = 30.0;

@interface GHAvatarLoader ()
@property (nonatomic, strong) NSCache *imageCache;
@property (nonatomic, strong) NSMutableDictionary *pendingRequests;
@property (nonatomic, strong) NSOperationQueue *responseQueue;
@property (nonatomic, assign) CGFloat renderScale;
@property (nonatomic, copy) NSString *diskDirectory;
@end

@implementation GHAvatarLoader

+ (instancetype)sharedLoader {
    static GHAvatarLoader *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[GHAvatarLoader alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _imageCache = [[NSCache alloc] init];
        _imageCache.countLimit = GHIsLowMemoryDevice() ? 60 : 300;
        _pendingRequests = [NSMutableDictionary dictionary];
        _responseQueue = [[NSOperationQueue alloc] init];
        _responseQueue.maxConcurrentOperationCount = 1;
        CGFloat screenScale = [UIScreen mainScreen].scale;
        _renderScale = MAX(screenScale, 1.0);
        _diskDirectory = GHDiskCacheDirectory(@"Avatars");
        GHDiskCachePruneInBackground(_diskDirectory, 8 * 1024 * 1024);
    }
    return self;
}

- (void)clearMemoryCache {
    [self.imageCache removeAllObjects];
}

- (UIImage *)circularAvatarFromImage:(UIImage *)sourceImage {
    CGRect rect = CGRectMake(0, 0, kGHAvatarDiameter, kGHAvatarDiameter);

    UIGraphicsBeginImageContextWithOptions(rect.size, NO, self.renderScale);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextAddEllipseInRect(context, rect);
    CGContextClip(context);

    CGSize sourceSize = sourceImage.size;
    if (sourceSize.width > 0 && sourceSize.height > 0) {
        CGFloat scale = MAX(rect.size.width / sourceSize.width, rect.size.height / sourceSize.height);
        CGSize drawSize = CGSizeMake(sourceSize.width * scale, sourceSize.height * scale);
        CGRect drawRect = CGRectMake((rect.size.width - drawSize.width) / 2.0,
                                     (rect.size.height - drawSize.height) / 2.0,
                                     drawSize.width, drawSize.height);
        [sourceImage drawInRect:drawRect];
    }

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

- (void)styleAvatarImageView:(UIImageView *)imageView {
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    // The loaded image is already a circle on a transparent background. Masking the view on
    // top of that costs an offscreen pass per avatar on every frame of a scroll.
    imageView.clipsToBounds = NO;
}

- (UIImage *)placeholderAvatarImage {
    static UIImage *placeholder = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CGRect rect = CGRectMake(0, 0, kGHAvatarDiameter, kGHAvatarDiameter);
        UIGraphicsBeginImageContextWithOptions(rect.size, NO, 0.0);

        placeholder = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    });
    return placeholder;
}

- (void)loadAvatarWithURLString:(NSString *)urlString intoImageView:(UIImageView *)imageView {
    [self loadAvatarWithURLString:urlString intoImageView:imageView completion:nil];
}

- (void)loadAvatarWithURLString:(NSString *)urlString intoImageView:(UIImageView *)imageView completion:(void (^)(void))completion {
    [self styleAvatarImageView:imageView];

    objc_setAssociatedObject(imageView, kGHAvatarURLAssociationKey, urlString, OBJC_ASSOCIATION_COPY_NONATOMIC);

    if (urlString.length == 0) {

        imageView.image = nil;
        return;
    }

    UIImage *cached = [self.imageCache objectForKey:urlString];
    if (cached) {
        imageView.image = cached;

        return;
    }

    imageView.image = [self placeholderAvatarImage];

    NSURL *url = [self downloadURLForURLString:urlString];
    if (!url) return;

    __weak UIImageView *weakImageView = imageView;
    void (^waiter)(UIImage *) = ^(UIImage *circularImage) {
        UIImageView *strongImageView = weakImageView;
        NSString *currentURL = strongImageView ? objc_getAssociatedObject(strongImageView, kGHAvatarURLAssociationKey) : nil;
        if (circularImage && [currentURL isEqualToString:urlString]) {
            strongImageView.image = circularImage;
            [self nudgeLayoutForImageView:strongImageView];
        }
        if (circularImage && completion) completion();
    };

    NSMutableArray *waiters = self.pendingRequests[urlString];
    if (waiters) {
        [waiters addObject:[waiter copy]];
        return;
    }
    self.pendingRequests[urlString] = [NSMutableArray arrayWithObject:[waiter copy]];

    __weak typeof(self) weakSelf = self;
    [self.responseQueue addOperationWithBlock:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        UIImage *fallbackDiskImage = nil;
        CGImageRef diskCGImage = [strongSelf copyDiskCachedAvatarCGImageForURLString:urlString fallbackImage:&fallbackDiskImage];
        if (diskCGImage != NULL || fallbackDiskImage != nil) {
            [strongSelf finishLoadingURLString:urlString cgImage:diskCGImage fallbackImage:fallbackDiskImage];
            if (diskCGImage != NULL) CGImageRelease(diskCGImage);
            return;
        }

        NSURLRequest *request = [NSURLRequest requestWithURL:url];
        [NSURLConnection sendAsynchronousRequest:request
                                            queue:strongSelf.responseQueue
                                completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
            __strong typeof(weakSelf) innerSelf = weakSelf;
            if (!innerSelf) return;

            CGImageRef cgImage = NULL;
            __block UIImage *fallbackImage = nil;
            BOOL shouldCacheToDisk = NO;
            if (!connectionError && data.length > 0) {
                cgImage = GHCreateCircularAvatarCGImageFromData(data, kGHAvatarDiameter, innerSelf.renderScale);
                if (cgImage == NULL) {
                    GHLegacyPerformUIKitDrawing(^{
                        UIImage *rawImage = [UIImage imageWithData:data];
                        if (rawImage) fallbackImage = [innerSelf circularAvatarFromImage:rawImage];
                    });
                }
                shouldCacheToDisk = (cgImage != NULL || fallbackImage != nil);
            }
            [innerSelf finishLoadingURLString:urlString cgImage:cgImage fallbackImage:fallbackImage];
            if (cgImage != NULL) CGImageRelease(cgImage);
            if (shouldCacheToDisk) {
                NSData *dataCopy = [data copy];
                NSString *diskPath = [innerSelf diskPathForURLString:urlString];
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                    [dataCopy writeToFile:diskPath atomically:YES];
                });
            }
        }];
    }];
}

// GitHub serves avatars at 460 px unless asked otherwise; the list needs 30 pt. Asking for
// the right size makes the download and the decode many times cheaper.
- (NSURL *)downloadURLForURLString:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    NSString *host = [url.host lowercaseString];
    if (![host hasSuffix:@"githubusercontent.com"]) return url;
    NSString *query = url.query;
    if ([query hasPrefix:@"s="] || [query rangeOfString:@"&s="].location != NSNotFound) return url;
    NSInteger pixels = (NSInteger)ceil(kGHAvatarDiameter * self.renderScale);
    NSString *sized = [NSString stringWithFormat:@"%@%@s=%ld", urlString, query.length > 0 ? @"&" : @"?", (long)pixels];
    return [NSURL URLWithString:sized] ?: url;
}

- (void)finishLoadingURLString:(NSString *)urlString cgImage:(CGImageRef)cgImage fallbackImage:(UIImage *)fallbackImage {
    if (cgImage != NULL) CGImageRetain(cgImage);
    dispatch_async(dispatch_get_main_queue(), ^{
        UIImage *circularImage = fallbackImage;
        if (cgImage != NULL) {
            CGFloat scale = MAX((CGFloat)CGImageGetWidth(cgImage) / kGHAvatarDiameter, 1.0);
            if ([UIImage respondsToSelector:@selector(imageWithCGImage:scale:orientation:)]) {
                circularImage = [UIImage imageWithCGImage:cgImage scale:scale orientation:UIImageOrientationUp];
            } else {
                circularImage = [UIImage imageWithCGImage:cgImage];
            }
            CGImageRelease(cgImage);
        }
        if (circularImage) [self.imageCache setObject:circularImage forKey:urlString];
        NSArray *pending = self.pendingRequests[urlString];
        [self.pendingRequests removeObjectForKey:urlString];
        for (void (^pendingWaiter)(UIImage *) in pending) pendingWaiter(circularImage);
    });
}

- (NSString *)diskPathForURLString:(NSString *)urlString {
    return [[self.diskDirectory stringByAppendingPathComponent:GHDiskCacheKey(urlString)]
            stringByAppendingPathExtension:@"png"];
}

- (CGImageRef)copyDiskCachedAvatarCGImageForURLString:(NSString *)urlString fallbackImage:(UIImage **)fallbackImage {
    NSString *path = [self diskPathForURLString:urlString];
    NSDate *created = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL][NSFileCreationDate];
    if (created == nil || -[created timeIntervalSinceNow] > 7 * 24 * 3600) return NULL;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) return NULL;

    CGImageRef cgImage = GHCreateCircularAvatarCGImageFromData(data, kGHAvatarDiameter, self.renderScale);
    if (cgImage != NULL) {
        GHDiskCacheTouch(path);
        return cgImage;
    }

    __block UIImage *image = nil;
    GHLegacyPerformUIKitDrawing(^{
        UIImage *decoded = [UIImage imageWithData:data];
        if (decoded) image = [self circularAvatarFromImage:decoded];
    });
    if (image) {
        GHDiskCacheTouch(path);
        if (fallbackImage) *fallbackImage = image;
    }
    return NULL;
}

- (void)nudgeLayoutForImageView:(UIImageView *)imageView {
    UIView *ancestor = imageView.superview;
    while (ancestor && ![ancestor isKindOfClass:[UITableViewCell class]]) {
        ancestor = ancestor.superview;
    }
    if (!ancestor) return;

    [ancestor setNeedsLayout];
}

@end
