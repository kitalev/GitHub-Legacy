#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <pthread.h>

static void GHAddMethod(Class cls, SEL selector, IMP implementation, const char *types) {
    if (cls == Nil || class_getInstanceMethod(cls, selector) != NULL) return;
    class_addMethod(cls, selector, implementation, types);
}

static void GHAddClassMethod(Class cls, SEL selector, IMP implementation, const char *types) {
    if (cls == Nil) return;
    GHAddMethod(object_getClass(cls), selector, implementation, types);
}

@interface GHLegacyCache : NSObject {
    NSMutableDictionary *_objects;
    NSMutableArray *_order;
    pthread_mutex_t _lock;
    NSUInteger _countLimit;
    NSUInteger _totalCostLimit;
    NSString *_name;
    id _delegate;
    BOOL _evicts;
}
@end

@implementation GHLegacyCache

- (id)init {
    if ((self = [super init])) {
        _objects = [[NSMutableDictionary alloc] init];
        _order = [[NSMutableArray alloc] init];
        pthread_mutex_init(&_lock, NULL);
        _evicts = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(removeAllObjects)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_objects release];
    [_order release];
    [_name release];
    pthread_mutex_destroy(&_lock);
    [super dealloc];
}

- (id)objectForKey:(id)key {
    if (key == nil) return nil;
    pthread_mutex_lock(&_lock);
    id object = [[_objects objectForKey:key] retain];
    pthread_mutex_unlock(&_lock);
    return [object autorelease];
}

- (void)setObject:(id)object forKey:(id)key cost:(NSUInteger)cost {
    if (key == nil) return;
    if (object == nil) {
        [self removeObjectForKey:key];
        return;
    }
    pthread_mutex_lock(&_lock);
    if ([_objects objectForKey:key] != nil) [_order removeObject:key];
    [_objects setObject:object forKey:key];
    [_order addObject:key];
    while (_countLimit > 0 && _order.count > _countLimit) {
        id oldest = [[_order objectAtIndex:0] retain];
        [_order removeObjectAtIndex:0];
        [_objects removeObjectForKey:oldest];
        [oldest release];
    }
    pthread_mutex_unlock(&_lock);
}

- (void)setObject:(id)object forKey:(id)key {
    [self setObject:object forKey:key cost:0];
}

- (void)removeObjectForKey:(id)key {
    if (key == nil) return;
    pthread_mutex_lock(&_lock);
    [_objects removeObjectForKey:key];
    [_order removeObject:key];
    pthread_mutex_unlock(&_lock);
}

- (void)removeAllObjects {
    pthread_mutex_lock(&_lock);
    [_objects removeAllObjects];
    [_order removeAllObjects];
    pthread_mutex_unlock(&_lock);
}

- (NSUInteger)countLimit { return _countLimit; }
- (void)setCountLimit:(NSUInteger)limit { _countLimit = limit; }
- (NSUInteger)totalCostLimit { return _totalCostLimit; }
- (void)setTotalCostLimit:(NSUInteger)limit { _totalCostLimit = limit; }
- (NSString *)name { return _name; }
- (void)setName:(NSString *)name { [_name autorelease]; _name = [name copy]; }
- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate { _delegate = delegate; }
- (BOOL)evictsObjectsWithDiscardedContent { return _evicts; }
- (void)setEvictsObjectsWithDiscardedContent:(BOOL)evicts { _evicts = evicts; }

@end

Class GHLegacyCacheClass(void) {
    return [GHLegacyCache class];
}

void GHLegacyGraphicsBeginImageContextWithOptions(CGSize size, BOOL opaque, CGFloat scale) {
    UIGraphicsBeginImageContext(size);
}

@interface GHLegacyBlockOperation : NSOperation {
    void (^_block)(void);
}
@end

@implementation GHLegacyBlockOperation

- (id)initWithBlock:(void (^)(void))block {
    if ((self = [super init])) _block = [block copy];
    return self;
}

- (void)dealloc {
    [_block release];
    [super dealloc];
}

- (void)main {
    if (![NSThread isMainThread]) [NSThread setThreadPriority:0.3];
    if (_block) _block();
}

@end

@interface GHLegacyMainOperationQueue : NSOperationQueue
@end

@implementation GHLegacyMainOperationQueue

- (void)addOperation:(NSOperation *)operation {
    [operation performSelectorOnMainThread:@selector(start) withObject:nil waitUntilDone:NO];
}

@end

static id GHMainQueue(id self, SEL _cmd) {
    static GHLegacyMainOperationQueue *queue = nil;
    if (queue == nil) queue = [[GHLegacyMainOperationQueue alloc] init];
    return queue;
}

static void GHAddOperationWithBlock(NSOperationQueue *self, SEL _cmd, void (^block)(void)) {
    GHLegacyBlockOperation *operation = [[GHLegacyBlockOperation alloc] initWithBlock:block];
    [self addOperation:operation];
    [operation release];
}

static id GHFirstObject(NSArray *self, SEL _cmd) {
    return self.count > 0 ? [self objectAtIndex:0] : nil;
}

static NSInteger GHComparatorTrampoline(id a, id b, void *context) {
    NSComparisonResult (^comparator)(id, id) = (NSComparisonResult (^)(id, id))context;
    return comparator(a, b);
}

static void GHSortUsingComparator(NSMutableArray *self, SEL _cmd, NSComparisonResult (^comparator)(id, id)) {
    [self sortUsingFunction:GHComparatorTrampoline context:comparator];
}

static NSArray *GHSortedArrayUsingComparator(NSArray *self, SEL _cmd, NSComparisonResult (^comparator)(id, id)) {
    return [self sortedArrayUsingFunction:GHComparatorTrampoline context:comparator];
}

static NSUInteger GHIndexOfObjectPassingTest(NSArray *self, SEL _cmd, BOOL (^predicate)(id, NSUInteger, BOOL *)) {
    BOOL stop = NO;
    NSUInteger count = self.count;
    for (NSUInteger i = 0; i < count; i++) {
        if (predicate([self objectAtIndex:i], i, &stop)) return i;
        if (stop) break;
    }
    return NSNotFound;
}

static void GHEnumerateObjectsUsingBlock(NSArray *self, SEL _cmd, void (^block)(id, NSUInteger, BOOL *)) {
    BOOL stop = NO;
    NSUInteger count = self.count;
    for (NSUInteger i = 0; i < count && !stop; i++) block([self objectAtIndex:i], i, &stop);
}

static void GHEnumerateIndexesUsingBlock(NSIndexSet *self, SEL _cmd, void (^block)(NSUInteger, BOOL *)) {
    BOOL stop = NO;
    for (NSUInteger i = [self firstIndex]; i != NSNotFound && !stop; i = [self indexGreaterThanIndex:i]) block(i, &stop);
}

static CGFloat GHScaleOne(id self, SEL _cmd) {
    return 1.0;
}

static UIImage *GHImageWithCGImageScaleOrientation(id self, SEL _cmd, CGImageRef image, CGFloat scale, UIImageOrientation orientation) {
    return [UIImage imageWithCGImage:image];
}

static CGFloat GHLineHeight(UIFont *self, SEL _cmd) {
    return ceilf(self.ascender - self.descender);
}

static void GHNoopObject(id self, SEL _cmd, id object) {}
static id GHNilGetter(id self, SEL _cmd) { return nil; }

static IMP gGHAddGestureRecognizer, gGHRemoveGestureRecognizer;

static void GHAddGestureRecognizerIgnoringNil(UIView *self, SEL _cmd, id recognizer) {
    if (recognizer != nil) ((void (*)(id, SEL, id))gGHAddGestureRecognizer)(self, _cmd, recognizer);
}

static void GHRemoveGestureRecognizerIgnoringNil(UIView *self, SEL _cmd, id recognizer) {
    if (recognizer != nil) ((void (*)(id, SEL, id))gGHRemoveGestureRecognizer)(self, _cmd, recognizer);
}

static void GHInstallNilTolerantMethod(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        class_addMethod(cls, selector, (IMP)GHNoopObject, "v@:@");
        return;
    }
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
}

static IMP gGHCellInit, gGHCellLayoutSubviews, gGHCellDetailTextLabel;
static char kGHCellDetailLabelKey;

static id GHCellInitWithStyle(UITableViewCell *self, SEL _cmd, UITableViewCellStyle style, NSString *identifier) {
    BOOL value1 = (style == UITableViewCellStyleValue1);
    self = ((id (*)(id, SEL, UITableViewCellStyle, id))gGHCellInit)(self, _cmd, value1 ? UITableViewCellStyleDefault : style, identifier);
    if (self != nil && value1) {
        UILabel *detail = [[UILabel alloc] initWithFrame:CGRectZero];
        detail.backgroundColor = [UIColor clearColor];
        detail.font = [UIFont systemFontOfSize:17];
        detail.textColor = [UIColor colorWithRed:0.22f green:0.33f blue:0.53f alpha:1.0f];
        detail.highlightedTextColor = [UIColor whiteColor];
        detail.textAlignment = NSTextAlignmentRight;
        objc_setAssociatedObject(self, &kGHCellDetailLabelKey, detail, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.contentView addSubview:detail];
        [detail release];
    }
    return self;
}

static UILabel *GHCellDetailTextLabel(UITableViewCell *self, SEL _cmd) {
    UILabel *detail = objc_getAssociatedObject(self, &kGHCellDetailLabelKey);
    if (detail != nil) return detail;
    return ((UILabel *(*)(id, SEL))gGHCellDetailTextLabel)(self, _cmd);
}

static void GHCellLayoutSubviews(UITableViewCell *self, SEL _cmd) {
    ((void (*)(id, SEL))gGHCellLayoutSubviews)(self, _cmd);

    UILabel *detail = objc_getAssociatedObject(self, &kGHCellDetailLabelKey);
    if (detail == nil) return;
    UIView *content = self.contentView;
    if (detail.superview != content) [content addSubview:detail];

    CGRect bounds = content.bounds;
    CGFloat right = bounds.size.width - 10;
    UIView *accessory = self.accessoryView;
    if (accessory != nil && !accessory.hidden && accessory.superview != nil) {
        CGFloat accessoryX = [content convertPoint:accessory.frame.origin fromView:accessory.superview].x;
        right = MIN(right, accessoryX - 12);
    }
    detail.hidden = (detail.text.length == 0);
    CGSize size = detail.hidden ? CGSizeZero : [detail.text sizeWithFont:detail.font];
    size.width = MIN(ceilf(size.width), floorf(bounds.size.width / 2.0f));
    detail.frame = CGRectMake(right - size.width, floorf((bounds.size.height - size.height) / 2.0f), size.width, size.height);

    UILabel *title = self.textLabel;
    CGRect frame = title.frame;
    CGFloat limit = detail.hidden ? right : detail.frame.origin.x - 6;
    if (CGRectGetMaxX(frame) > limit) {
        frame.size.width = MAX(0, limit - frame.origin.x);
        title.frame = frame;
    }
}

static void GHSwizzle(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) return;
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
}

static void GHNoopBool(id self, SEL _cmd, BOOL value) {}
static BOOL GHFalseBool(id self, SEL _cmd) { return NO; }
static void GHNoopFloat(id self, SEL _cmd, CGFloat value) {}
static CGFloat GHZeroFloat(id self, SEL _cmd) { return 0; }
static void GHNoopSize(id self, SEL _cmd, CGSize value) {}
static CGSize GHZeroSize(id self, SEL _cmd) { return CGSizeZero; }
static void GHNoopPointer(id self, SEL _cmd, void *value) {}
static void *GHNullPointer(id self, SEL _cmd) { return NULL; }

static NSUInteger GHBeginBackgroundTask(id self, SEL _cmd, void (^handler)(void)) { return 0; }
static void GHEndBackgroundTask(id self, SEL _cmd, NSUInteger task) {}

static char kGHRootViewControllerKey;

static id GHRootViewController(UIWindow *self, SEL _cmd) {
    return objc_getAssociatedObject(self, &kGHRootViewControllerKey);
}

static void GHSetRootViewController(UIWindow *self, SEL _cmd, UIViewController *controller) {
    UIViewController *old = objc_getAssociatedObject(self, &kGHRootViewControllerKey);
    if (old == controller) return;
    [old.view removeFromSuperview];
    objc_setAssociatedObject(self, &kGHRootViewControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (controller != nil) {
        controller.view.frame = [UIScreen mainScreen].applicationFrame;
        [self addSubview:controller.view];
    }
}

@interface GHLegacyAnimationCompletion : NSObject {
@public
    void (^_completion)(BOOL);
}
@end

@implementation GHLegacyAnimationCompletion

- (void)animationDidStop:(NSString *)animationID finished:(NSNumber *)finished context:(void *)context {
    if (_completion) _completion([finished boolValue]);
    [_completion release];
    _completion = nil;
    [self release];
}

@end

static void GHAnimate(NSTimeInterval duration, NSTimeInterval delay, NSUInteger options,
                      void (^animations)(void), void (^completion)(BOOL)) {
    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:duration];
    [UIView setAnimationDelay:delay];
    [UIView setAnimationBeginsFromCurrentState:(options & (1 << 2)) != 0];
    switch ((options >> 16) & 0xf) {
        case 1: [UIView setAnimationCurve:UIViewAnimationCurveEaseIn]; break;
        case 2: [UIView setAnimationCurve:UIViewAnimationCurveEaseOut]; break;
        case 3: [UIView setAnimationCurve:UIViewAnimationCurveLinear]; break;
        default: [UIView setAnimationCurve:UIViewAnimationCurveEaseInOut]; break;
    }
    if (completion) {
        GHLegacyAnimationCompletion *handler = [[GHLegacyAnimationCompletion alloc] init];
        handler->_completion = [completion copy];
        [UIView setAnimationDelegate:handler];
        [UIView setAnimationDidStopSelector:@selector(animationDidStop:finished:context:)];
    }
    if (animations) animations();
    [UIView commitAnimations];
}

static void GHAnimateWithDuration(id self, SEL _cmd, NSTimeInterval duration, void (^animations)(void)) {
    GHAnimate(duration, 0, 0, animations, nil);
}

static void GHAnimateWithDurationCompletion(id self, SEL _cmd, NSTimeInterval duration, void (^animations)(void), void (^completion)(BOOL)) {
    GHAnimate(duration, 0, 0, animations, completion);
}

static void GHAnimateWithDurationDelayOptions(id self, SEL _cmd, NSTimeInterval duration, NSTimeInterval delay, NSUInteger options,
                                              void (^animations)(void), void (^completion)(BOOL)) {
    GHAnimate(duration, delay, options, animations, completion);
}

static void GHTransitionWithView(id self, SEL _cmd, UIView *view, NSTimeInterval duration, NSUInteger options,
                                 void (^animations)(void), void (^completion)(BOOL)) {
    GHAnimate(duration, 0, options, animations, completion);
}

extern void GHInstallIOS2Methods(void);

void GHLegacyInstallMethodPolyfills(void) {
    GHAddClassMethod([NSOperationQueue class], @selector(mainQueue), (IMP)GHMainQueue, "@@:");
    GHAddMethod([NSOperationQueue class], @selector(addOperationWithBlock:), (IMP)GHAddOperationWithBlock, "v@:@?");

    GHAddMethod([NSArray class], @selector(firstObject), (IMP)GHFirstObject, "@@:");
    GHAddMethod([NSArray class], @selector(sortedArrayUsingComparator:), (IMP)GHSortedArrayUsingComparator, "@@:@?");
    GHAddMethod([NSArray class], @selector(indexOfObjectPassingTest:), (IMP)GHIndexOfObjectPassingTest, "I@:@?");
    GHAddMethod([NSArray class], @selector(enumerateObjectsUsingBlock:), (IMP)GHEnumerateObjectsUsingBlock, "v@:@?");
    GHAddMethod([NSMutableArray class], @selector(sortUsingComparator:), (IMP)GHSortUsingComparator, "v@:@?");
    GHAddMethod([NSIndexSet class], @selector(enumerateIndexesUsingBlock:), (IMP)GHEnumerateIndexesUsingBlock, "v@:@?");

    GHAddMethod([UIScreen class], @selector(scale), (IMP)GHScaleOne, "f@:");
    GHAddMethod([UIImage class], @selector(scale), (IMP)GHScaleOne, "f@:");
    GHAddClassMethod([UIImage class], @selector(imageWithCGImage:scale:orientation:), (IMP)GHImageWithCGImageScaleOrientation, "@@:^{CGImage=}fi");
    GHAddMethod([UIFont class], @selector(lineHeight), (IMP)GHLineHeight, "f@:");

    GHAddMethod([UIResponder class], @selector(setInputAccessoryView:), (IMP)GHNoopObject, "v@:@");
    GHAddMethod([UIResponder class], @selector(inputAccessoryView), (IMP)GHNilGetter, "@@:");
    GHInstallNilTolerantMethod([UIView class], @selector(addGestureRecognizer:),
                               (IMP)GHAddGestureRecognizerIgnoringNil, &gGHAddGestureRecognizer);
    GHInstallNilTolerantMethod([UIView class], @selector(removeGestureRecognizer:),
                               (IMP)GHRemoveGestureRecognizerIgnoringNil, &gGHRemoveGestureRecognizer);
    GHAddMethod([UIView class], @selector(gestureRecognizers), (IMP)GHNilGetter, "@@:");
    Class cell = [UITableViewCell class];
    GHSwizzle(cell, @selector(initWithStyle:reuseIdentifier:), (IMP)GHCellInitWithStyle, &gGHCellInit);
    GHSwizzle(cell, @selector(detailTextLabel), (IMP)GHCellDetailTextLabel, &gGHCellDetailTextLabel);
    GHSwizzle(cell, @selector(layoutSubviews), (IMP)GHCellLayoutSubviews, &gGHCellLayoutSubviews);
    GHInstallIOS2Methods();
    GHAddMethod([UITableView class], @selector(setBackgroundView:), (IMP)GHNoopObject, "v@:@");
    GHAddMethod([UITableView class], @selector(backgroundView), (IMP)GHNilGetter, "@@:");

    Class layer = [CALayer class];
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        // OS 2 lacks several layer decorations used throughout the UI.
        GHAddMethod(layer, @selector(setCornerRadius:), (IMP)GHNoopFloat, "v@:f");
        GHAddMethod(layer, @selector(cornerRadius), (IMP)GHZeroFloat, "f@:");
        GHAddMethod(layer, @selector(setBorderWidth:), (IMP)GHNoopFloat, "v@:f");
        GHAddMethod(layer, @selector(borderWidth), (IMP)GHZeroFloat, "f@:");
        GHAddMethod(layer, @selector(setBorderColor:), (IMP)GHNoopPointer, "v@:^{CGColor=}");
        GHAddMethod(layer, @selector(borderColor), (IMP)GHNullPointer, "^{CGColor=}@:");
        GHAddMethod(layer, @selector(setMasksToBounds:), (IMP)GHNoopBool, "v@:c");
        GHAddMethod(layer, @selector(masksToBounds), (IMP)GHFalseBool, "c@:");
        GHAddMethod(layer, @selector(setNeedsDisplayOnBoundsChange:), (IMP)GHNoopBool, "v@:c");
        GHAddMethod(layer, @selector(needsDisplayOnBoundsChange), (IMP)GHFalseBool, "c@:");
    }
    GHAddMethod(layer, @selector(setShadowColor:), (IMP)GHNoopPointer, "v@:^{CGColor=}");
    GHAddMethod(layer, @selector(shadowColor), (IMP)GHNullPointer, "^{CGColor=}@:");
    GHAddMethod(layer, @selector(setShadowOpacity:), (IMP)GHNoopFloat, "v@:f");
    GHAddMethod(layer, @selector(shadowOpacity), (IMP)GHZeroFloat, "f@:");
    GHAddMethod(layer, @selector(setShadowRadius:), (IMP)GHNoopFloat, "v@:f");
    GHAddMethod(layer, @selector(shadowRadius), (IMP)GHZeroFloat, "f@:");
    GHAddMethod(layer, @selector(setShadowOffset:), (IMP)GHNoopSize, "v@:{CGSize=ff}");
    GHAddMethod(layer, @selector(shadowOffset), (IMP)GHZeroSize, "{CGSize=ff}@:");
    GHAddMethod(layer, @selector(setShadowPath:), (IMP)GHNoopPointer, "v@:^{CGPath=}");
    GHAddMethod(layer, @selector(shadowPath), (IMP)GHNullPointer, "^{CGPath=}@:");

    GHAddMethod([UIApplication class], @selector(beginBackgroundTaskWithExpirationHandler:), (IMP)GHBeginBackgroundTask, "I@:@?");
    GHAddMethod([UIApplication class], @selector(endBackgroundTask:), (IMP)GHEndBackgroundTask, "v@:I");
    GHAddMethod([UIWindow class], @selector(rootViewController), (IMP)GHRootViewController, "@@:");
    GHAddMethod([UIWindow class], @selector(setRootViewController:), (IMP)GHSetRootViewController, "v@:@");

    GHAddClassMethod([UIView class], @selector(animateWithDuration:animations:), (IMP)GHAnimateWithDuration, "v@:d@?");
    GHAddClassMethod([UIView class], @selector(animateWithDuration:animations:completion:), (IMP)GHAnimateWithDurationCompletion, "v@:d@?@?");
    GHAddClassMethod([UIView class], @selector(animateWithDuration:delay:options:animations:completion:),
                     (IMP)GHAnimateWithDurationDelayOptions, "v@:ddI@?@?");
    GHAddClassMethod([UIView class], @selector(transitionWithView:duration:options:animations:completion:),
                     (IMP)GHTransitionWithView, "v@:@dI@?@?");
}
