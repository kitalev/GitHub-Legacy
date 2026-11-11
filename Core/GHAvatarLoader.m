#import "GHAvatarLoader.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "GHLegacyRuntime.h"
#import "GHDiskCache.h"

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
        _imageCache.countLimit = 300;
        _pendingRequests = [NSMutableDictionary dictionary];
        _responseQueue = [[NSOperationQueue alloc] init];
        _responseQueue.maxConcurrentOperationCount = 1;
        _renderScale = [UIScreen mainScreen].scale * 2.0;
        _diskDirectory = GHDiskCacheDirectory(@"Avatars");
        GHDiskCachePruneInBackground(_diskDirectory, 8 * 1024 * 1024);
    }
    return self;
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

        UIImage *diskImage = [strongSelf diskCachedAvatarForURLString:urlString];
        if (diskImage) {
            [strongSelf finishLoadingURLString:urlString image:diskImage];
            return;
        }

        NSURLRequest *request = [NSURLRequest requestWithURL:url];
        [NSURLConnection sendAsynchronousRequest:request
                                            queue:strongSelf.responseQueue
                                completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
            __strong typeof(weakSelf) innerSelf = weakSelf;
            if (!innerSelf) return;

            __block UIImage *circularImage = nil;
            __block NSData *pngData = nil;
            if (!connectionError && data.length > 0) {
                GHLegacyPerformUIKitDrawing(^{
                    UIImage *rawImage = [UIImage imageWithData:data];
                    if (rawImage) circularImage = [innerSelf circularAvatarFromImage:rawImage];
                    if (circularImage) pngData = UIImagePNGRepresentation(circularImage);
                });
            }
            if (pngData.length > 0) {
                [pngData writeToFile:[innerSelf diskPathForURLString:urlString] atomically:YES];
            }
            [innerSelf finishLoadingURLString:urlString image:circularImage];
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

- (void)finishLoadingURLString:(NSString *)urlString image:(UIImage *)circularImage {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (circularImage) [self.imageCache setObject:circularImage forKey:urlString];
        NSArray *pending = self.pendingRequests[urlString];
        [self.pendingRequests removeObjectForKey:urlString];
        for (void (^pendingWaiter)(UIImage *) in pending) pendingWaiter(circularImage);
    });
}

#pragma mark - Disk cache

- (NSString *)diskPathForURLString:(NSString *)urlString {
    return [[self.diskDirectory stringByAppendingPathComponent:GHDiskCacheKey(urlString)]
            stringByAppendingPathExtension:@"png"];
}

- (UIImage *)diskCachedAvatarForURLString:(NSString *)urlString {
    NSString *path = [self diskPathForURLString:urlString];
    NSDate *created = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL][NSFileCreationDate];
    if (created == nil || -[created timeIntervalSinceNow] > 7 * 24 * 3600) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) return nil;

    __block UIImage *image = nil;
    GHLegacyPerformUIKitDrawing(^{
        UIImage *decoded = [UIImage imageWithData:data];
        CGImageRef cgImage = decoded.CGImage;
        if (cgImage == NULL) return;
        CGFloat scale = MAX((CGFloat)CGImageGetWidth(cgImage) / kGHAvatarDiameter, 1.0);
        image = [UIImage imageWithCGImage:cgImage scale:scale orientation:UIImageOrientationUp];
    });
    if (image) GHDiskCacheTouch(path);
    return image;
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
