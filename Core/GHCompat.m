
#import "GHCompat.h"
#import "GHAPIClient.h"
#import "GHAvatarLoader.h"
#import "GHIconRenderer.h"
#import "GHMarkdownRenderer.h"
#import "GHLegacyRefreshControl.h"
#import "GHLegacyRuntime.h"
#import "GHLocalization.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>

static NSCache *gGHTextSizeCache = nil;

unsigned long long GHPhysicalMemoryMB(void) {
    static unsigned long long memoryMB = 0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        unsigned long long bytes = 0;
        int mib[2] = { CTL_HW, HW_PHYSMEM };
        uint32_t physMem32 = 0;
        size_t size = sizeof(physMem32);
        if (sysctl(mib, 2, &physMem32, &size, NULL, 0) == 0 && physMem32 > 0) {
            bytes = physMem32;
        }
#ifdef HW_MEMSIZE
        if (bytes == 0) {
            int mib64[2] = { CTL_HW, HW_MEMSIZE };
            uint64_t mem64 = 0;
            size = sizeof(mem64);
            if (sysctl(mib64, 2, &mem64, &size, NULL, 0) == 0 && mem64 > 0) {
                bytes = mem64;
            }
        }
#endif
        if (bytes == 0) {
            NSProcessInfo *processInfo = [NSProcessInfo processInfo];
            if ([processInfo respondsToSelector:@selector(physicalMemory)]) {
                bytes = processInfo.physicalMemory;
            }
        }
        memoryMB = bytes / (1024ULL * 1024ULL);
    });
    return memoryMB;
}

BOOL GHIsLowMemoryDevice(void) {
    static BOOL lowMemory = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        unsigned long long memoryMB = GHPhysicalMemoryMB();
        lowMemory = (memoryMB > 0 && memoryMB <= 512) || GHLegacyRuntimeIsActive();
    });
    return lowMemory;
}

void GHClearTransientMemoryCaches(void) {
    [gGHTextSizeCache removeAllObjects];
    [[NSURLCache sharedURLCache] removeAllCachedResponses];
    [[GHAPIClient sharedClient] clearMemoryCache];
    [[GHAvatarLoader sharedLoader] clearMemoryCache];
    [GHMarkdownRenderer clearCaches];
    [GHIconRenderer clearCache];
}

BOOL GHPullToRefreshAvailable(void) {
    static BOOL available;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        available = (NSClassFromString(@"UIRefreshControl") != Nil);
    });
    return available;
}

NSDateFormatter *GHISODateFormatter(void) {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    });
    return formatter;
}

NSDateFormatter *GHMediumShortDateFormatter(void) {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
    });
    return formatter;
}

NSDateFormatter *GHMediumDateFormatter(void) {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterNoStyle;
    });
    return formatter;
}

static BOOL GHParseDigits(const char *text, int count, int *value) {
    int result = 0;
    for (int i = 0; i < count; i++) {
        if (text[i] < '0' || text[i] > '9') return NO;
        result = result * 10 + (text[i] - '0');
    }
    *value = result;
    return YES;
}

NSString *GHRelativeTimeString(NSString *isoString) {
    if (![isoString isKindOfClass:[NSString class]] || isoString.length == 0) return @"";
    NSDate *date = GHDateFromISO8601String(isoString);
    if (!date) return @"";

    NSTimeInterval seconds = MAX(0, -[date timeIntervalSinceNow]);
    NSInteger minutes = (NSInteger)(seconds / 60);
    NSInteger hours = minutes / 60;
    NSInteger days = hours / 24;
    BOOL russian = [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
    if (minutes < 1) return russian ? @"сейчас" : @"now";
    if (minutes < 60) return [NSString stringWithFormat:russian ? @"%ld мин" : @"%ldm", (long)minutes];
    if (hours < 24) return [NSString stringWithFormat:russian ? @"%ld ч" : @"%ldh", (long)hours];
    if (days < 30) return [NSString stringWithFormat:russian ? @"%ld д" : @"%ldd", (long)days];
    if (days < 365) return [NSString stringWithFormat:russian ? @"%ld мес" : @"%ldmo", (long)(days / 30)];
    return [NSString stringWithFormat:russian ? @"%ld г" : @"%ldy", (long)(days / 365)];
}

NSDate *GHDateFromISO8601String(NSString *isoString) {
    if (![isoString isKindOfClass:[NSString class]] || isoString.length != 20) return nil;
    char text[21];
    if (![isoString getCString:text maxLength:sizeof(text) encoding:NSASCIIStringEncoding]) return nil;
    if (text[4] != '-' || text[7] != '-' || text[10] != 'T' || text[13] != ':' || text[16] != ':' || text[19] != 'Z') return nil;

    int year, month, day, hour, minute, second;
    if (!GHParseDigits(text, 4, &year) || !GHParseDigits(text + 5, 2, &month) || !GHParseDigits(text + 8, 2, &day) ||
        !GHParseDigits(text + 11, 2, &hour) || !GHParseDigits(text + 14, 2, &minute) || !GHParseDigits(text + 17, 2, &second)) {
        return nil;
    }
    if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59) return nil;

    struct tm components;
    memset(&components, 0, sizeof(components));
    components.tm_year = year - 1900;
    components.tm_mon = month - 1;
    components.tm_mday = day;
    components.tm_hour = hour;
    components.tm_min = minute;
    components.tm_sec = second;
    return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)timegm(&components)];
}

CGSize GHCachedTextSize(NSString *text, UIFont *font, CGSize constraint, NSLineBreakMode lineBreakMode) {
    if (text == nil || font == nil) return CGSizeZero;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gGHTextSizeCache = [[NSCache alloc] init];
        gGHTextSizeCache.countLimit = GHIsLowMemoryDevice() ? 400 : 1500;
    });

    NSString *key = [NSString stringWithFormat:@"%@|%.1f|%.1f|%.1f|%ld|%@",
                     font.fontName, font.pointSize, constraint.width, constraint.height, (long)lineBreakMode, text];
    NSValue *cached = [gGHTextSizeCache objectForKey:key];
    if (cached) return [cached CGSizeValue];

    CGSize size = [text sizeWithFont:font constrainedToSize:constraint lineBreakMode:lineBreakMode];
    [gGHTextSizeCache setObject:[NSValue valueWithCGSize:size] forKey:key];
    return size;
}

UIImage *GHDecodedImageWithData(NSData *data) {
    if (data.length == 0) return nil;
    UIImage *image = [UIImage imageWithData:data];
    CGImageRef cgImage = image.CGImage;
    if (cgImage == NULL) return image;

    size_t width = CGImageGetWidth(cgImage);
    size_t height = CGImageGetHeight(cgImage);
    if (width == 0 || height == 0 || width * height > 2048 * 2048) return image;

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, colorSpace,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) return image;

    CGContextDrawImage(context, CGRectMake(0, 0, width, height), cgImage);
    CGImageRef decoded = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (decoded == NULL) return image;

    UIImage *result = [UIImage imageWithCGImage:decoded scale:image.scale orientation:image.imageOrientation];
    CGImageRelease(decoded);
    return result;
}

void GHDecodeImageDataAsync(NSData *data, void (^completion)(UIImage *image)) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        UIImage *image = GHDecodedImageWithData(data);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(image);
        });
    });
}

static NSString *GHStringConstant(const char *symbolName) {
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) return nil;
    NSString * const *ref = (NSString * const *)dlsym(RTLD_DEFAULT, symbolName);
    return ref ? *ref : nil;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

NSString *GHFontAttributeName(void) {
    static NSString *name = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        name = GHStringConstant("NSFontAttributeName") ?: GHStringConstant("UITextAttributeFont") ?: @"UITextAttributeFont";
    });
    return name;
}

CGRect GHKeyboardEndFrame(NSDictionary *userInfo) {
    NSValue *frame = [userInfo objectForKey:@"UIKeyboardFrameEndUserInfoKey"];
    if (frame != nil) return [frame CGRectValue];
    CGRect bounds = [[userInfo objectForKey:@"UIKeyboardBoundsUserInfoKey"] CGRectValue];
    CGPoint center = [[userInfo objectForKey:@"UIKeyboardCenterEndUserInfoKey"] CGPointValue];
    return CGRectMake(center.x - bounds.size.width / 2, center.y - bounds.size.height / 2, bounds.size.width, bounds.size.height);
}

// iPhone OS 2 has no system pasteboard. Keep copies inside this process.
static NSString *GHLocalClipboard;

void GHCopyText(NSString *text) {
    UIPasteboard *board = [NSClassFromString(@"UIPasteboard") generalPasteboard];
    if (board) board.string = text;
    else GHLocalClipboard = [text copy];
}

NSString *GHPastedText(void) {
    UIPasteboard *board = [NSClassFromString(@"UIPasteboard") generalPasteboard];
    return board ? board.string : GHLocalClipboard;
}

void GHSetWebViewViewportWidth(UIWebView *webView, CGFloat width) {
    NSString *js = [NSString stringWithFormat:
        @"(function(w){var m=null,metas=document.getElementsByTagName('meta');"
         "for(var i=0;i<metas.length;i++){var n=metas[i].getAttribute('name');if(n&&n.toLowerCase()==='viewport'){m=metas[i];break;}}"
         "if(!m){m=document.createElement('meta');m.name='viewport';(document.head||document.getElementsByTagName('head')[0]).appendChild(m);}"
         "m.setAttribute('content','width='+w+', initial-scale=1.0, maximum-scale=1.0, user-scalable=no');"
         "document.documentElement.style.maxWidth=w+'px';"
         "document.documentElement.style.overflowX='hidden';"
         "document.body.style.display='none';document.body.offsetHeight;document.body.style.display='';"
         "if(window.__ghPrepareScrollers)window.__ghPrepareScrollers();})(%.0f);",
        width];
    [webView stringByEvaluatingJavaScriptFromString:js];
    UIScrollView *scrollView = [webView respondsToSelector:@selector(scrollView)] ? webView.scrollView : nil;
    if (!scrollView) return;
    if ([scrollView respondsToSelector:@selector(setZoomScale:)] && scrollView.zoomScale != 1.0) scrollView.zoomScale = 1.0;
    CGFloat left = -scrollView.contentInset.left;
    CGPoint offset = scrollView.contentOffset;
    if (offset.x != left) scrollView.contentOffset = CGPointMake(left, offset.y);
}

void GHDisposeWebView(UIWebView *webView) {
    if (webView == nil) return;
    webView.delegate = nil;
    [webView stopLoading];
    [webView removeFromSuperview];
    if (kCFCoreFoundationVersionNumber >= kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        [webView loadHTMLString:@"" baseURL:nil];
    } else {
        // On iPhone OS 2, WebThread can still execute queued invocations referencing the web view.
        // Avoid queuing loadHTMLString:@"" and keep the instance alive briefly so WebThread drains.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            (void)webView;
        });
    }
}

NSString *GHForegroundColorAttributeName(void) {
    static NSString *name = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        name = GHStringConstant("NSForegroundColorAttributeName") ?: GHStringConstant("UITextAttributeTextColor") ?: @"UITextAttributeTextColor";
    });
    return name;
}

#pragma clang diagnostic pop

static NSDictionary *GHSoftBankEmojiTable(void) {
    static NSDictionary *table = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = @{
            @"#\u20E3": @"\uE210", @"0\u20E3": @"\uE225", @"1\u20E3": @"\uE21C", @"2\u20E3": @"\uE21D",
            @"3\u20E3": @"\uE21E", @"4\u20E3": @"\uE21F", @"5\u20E3": @"\uE220", @"6\u20E3": @"\uE221",
            @"7\u20E3": @"\uE222", @"8\u20E3": @"\uE223", @"9\u20E3": @"\uE224", @"\U0001F004": @"\uE12D",
            @"\U0001F170": @"\uE532", @"\U0001F171": @"\uE533", @"\U0001F17E": @"\uE535", @"\U0001F17F": @"\uE14F",
            @"\U0001F18E": @"\uE534", @"\U0001F192": @"\uE214", @"\U0001F194": @"\uE229", @"\U0001F195": @"\uE212",
            @"\U0001F197": @"\uE24D", @"\U0001F199": @"\uE213", @"\U0001F19A": @"\uE12E", @"\U0001F1E8\U0001F1F3": @"\uE513",
            @"\U0001F1E9\U0001F1EA": @"\uE50E", @"\U0001F1EA\U0001F1F8": @"\uE511", @"\U0001F1EB\U0001F1F7": @"\uE50D", @"\U0001F1EC\U0001F1E7": @"\uE510",
            @"\U0001F1EE\U0001F1F9": @"\uE50F", @"\U0001F1EF\U0001F1F5": @"\uE50B", @"\U0001F1F0\U0001F1F7": @"\uE514", @"\U0001F1F7\U0001F1FA": @"\uE512",
            @"\U0001F1FA\U0001F1F8": @"\uE50C", @"\U0001F201": @"\uE203", @"\U0001F202": @"\uE228", @"\U0001F21A": @"\uE216",
            @"\U0001F22F": @"\uE22C", @"\U0001F233": @"\uE22B", @"\U0001F235": @"\uE22A", @"\U0001F236": @"\uE215",
            @"\U0001F237": @"\uE217", @"\U0001F238": @"\uE218", @"\U0001F239": @"\uE227", @"\U0001F23A": @"\uE22D",
            @"\U0001F250": @"\uE226", @"\U0001F300": @"\uE443", @"\U0001F302": @"\uE43C", @"\U0001F303": @"\uE44B",
            @"\U0001F304": @"\uE04D", @"\U0001F305": @"\uE449", @"\U0001F306": @"\uE146", @"\U0001F307": @"\uE44A",
            @"\U0001F308": @"\uE44C", @"\U0001F30A": @"\uE43E", @"\U0001F319": @"\uE04C", @"\U0001F31F": @"\uE335",
            @"\U0001F334": @"\uE307", @"\U0001F335": @"\uE308", @"\U0001F337": @"\uE304", @"\U0001F338": @"\uE030",
            @"\U0001F339": @"\uE032", @"\U0001F33A": @"\uE303", @"\U0001F33B": @"\uE305", @"\U0001F33E": @"\uE444",
            @"\U0001F340": @"\uE110", @"\U0001F341": @"\uE118", @"\U0001F342": @"\uE119", @"\U0001F343": @"\uE447",
            @"\U0001F345": @"\uE349", @"\U0001F346": @"\uE34A", @"\U0001F349": @"\uE348", @"\U0001F34A": @"\uE346",
            @"\U0001F34E": @"\uE345", @"\U0001F353": @"\uE347", @"\U0001F354": @"\uE120", @"\U0001F358": @"\uE33D",
            @"\U0001F359": @"\uE342", @"\U0001F35A": @"\uE33E", @"\U0001F35B": @"\uE341", @"\U0001F35C": @"\uE340",
            @"\U0001F35D": @"\uE33F", @"\U0001F35E": @"\uE339", @"\U0001F35F": @"\uE33B", @"\U0001F361": @"\uE33C",
            @"\U0001F362": @"\uE343", @"\U0001F363": @"\uE344", @"\U0001F366": @"\uE33A", @"\U0001F367": @"\uE43F",
            @"\U0001F370": @"\uE046", @"\U0001F371": @"\uE34C", @"\U0001F372": @"\uE34D", @"\U0001F373": @"\uE147",
            @"\U0001F374": @"\uE043", @"\U0001F375": @"\uE338", @"\U0001F376": @"\uE30B", @"\U0001F378": @"\uE044",
            @"\U0001F37A": @"\uE047", @"\U0001F37B": @"\uE30C", @"\U0001F380": @"\uE314", @"\U0001F381": @"\uE112",
            @"\U0001F382": @"\uE34B", @"\U0001F383": @"\uE445", @"\U0001F384": @"\uE033", @"\U0001F385": @"\uE448",
            @"\U0001F386": @"\uE117", @"\U0001F387": @"\uE440", @"\U0001F388": @"\uE310", @"\U0001F389": @"\uE312",
            @"\U0001F38C": @"\uE143", @"\U0001F38D": @"\uE436", @"\U0001F38E": @"\uE438", @"\U0001F38F": @"\uE43B",
            @"\U0001F390": @"\uE442", @"\U0001F391": @"\uE446", @"\U0001F392": @"\uE43A", @"\U0001F393": @"\uE439",
            @"\U0001F3A1": @"\uE124", @"\U0001F3A2": @"\uE433", @"\U0001F3A4": @"\uE03C", @"\U0001F3A5": @"\uE03D",
            @"\U0001F3A6": @"\uE507", @"\U0001F3A7": @"\uE30A", @"\U0001F3A8": @"\uE502", @"\U0001F3A9": @"\uE503",
            @"\U0001F3AB": @"\uE125", @"\U0001F3AC": @"\uE324", @"\U0001F3AF": @"\uE130", @"\U0001F3B0": @"\uE133",
            @"\U0001F3B1": @"\uE42C", @"\U0001F3B5": @"\uE03E", @"\U0001F3B6": @"\uE326", @"\U0001F3B7": @"\uE040",
            @"\U0001F3B8": @"\uE041", @"\U0001F3BA": @"\uE042", @"\U0001F3BE": @"\uE015", @"\U0001F3BF": @"\uE013",
            @"\U0001F3C0": @"\uE42A", @"\U0001F3C1": @"\uE132", @"\U0001F3C3": @"\uE115", @"\U0001F3C4": @"\uE017",
            @"\U0001F3C6": @"\uE131", @"\U0001F3C8": @"\uE42B", @"\U0001F3CA": @"\uE42D", @"\U0001F3E0": @"\uE036",
            @"\U0001F3E2": @"\uE038", @"\U0001F3E3": @"\uE153", @"\U0001F3E5": @"\uE155", @"\U0001F3E6": @"\uE14D",
            @"\U0001F3E7": @"\uE154", @"\U0001F3E8": @"\uE158", @"\U0001F3E9": @"\uE501", @"\U0001F3EA": @"\uE156",
            @"\U0001F3EB": @"\uE157", @"\U0001F3EC": @"\uE504", @"\U0001F3ED": @"\uE508", @"\U0001F3EF": @"\uE505",
            @"\U0001F3F0": @"\uE506", @"\U0001F40D": @"\uE52D", @"\U0001F40E": @"\uE134", @"\U0001F411": @"\uE529",
            @"\U0001F412": @"\uE528", @"\U0001F414": @"\uE52E", @"\U0001F417": @"\uE52F", @"\U0001F418": @"\uE526",
            @"\U0001F419": @"\uE10A", @"\U0001F41A": @"\uE441", @"\U0001F41B": @"\uE525", @"\U0001F41E": @"\uE525",
            @"\U0001F41F": @"\uE019", @"\U0001F420": @"\uE522", @"\U0001F424": @"\uE523", @"\U0001F426": @"\uE521",
            @"\U0001F427": @"\uE055", @"\U0001F428": @"\uE527", @"\U0001F42B": @"\uE530", @"\U0001F42C": @"\uE520",
            @"\U0001F42D": @"\uE053", @"\U0001F42E": @"\uE52B", @"\U0001F42F": @"\uE050", @"\U0001F430": @"\uE52C",
            @"\U0001F431": @"\uE04F", @"\U0001F433": @"\uE054", @"\U0001F434": @"\uE01A", @"\U0001F435": @"\uE109",
            @"\U0001F436": @"\uE052", @"\U0001F437": @"\uE10B", @"\U0001F438": @"\uE531", @"\U0001F439": @"\uE524",
            @"\U0001F43A": @"\uE52A", @"\U0001F43B": @"\uE051", @"\U0001F440": @"\uE419", @"\U0001F442": @"\uE41B",
            @"\U0001F443": @"\uE41A", @"\U0001F444": @"\uE41C", @"\U0001F446": @"\uE22E", @"\U0001F447": @"\uE22F",
            @"\U0001F448": @"\uE230", @"\U0001F449": @"\uE231", @"\U0001F44A": @"\uE00D", @"\U0001F44B": @"\uE41E",
            @"\U0001F44C": @"\uE420", @"\U0001F44D": @"\uE00E", @"\U0001F44E": @"\uE421", @"\U0001F44F": @"\uE41F",
            @"\U0001F450": @"\uE422", @"\U0001F451": @"\uE10E", @"\U0001F452": @"\uE318", @"\U0001F454": @"\uE302",
            @"\U0001F455": @"\uE006", @"\U0001F457": @"\uE319", @"\U0001F458": @"\uE321", @"\U0001F459": @"\uE322",
            @"\U0001F45C": @"\uE323", @"\U0001F45F": @"\uE007", @"\U0001F460": @"\uE13E", @"\U0001F461": @"\uE31A",
            @"\U0001F462": @"\uE31B", @"\U0001F463": @"\uE536", @"\U0001F466": @"\uE001", @"\U0001F467": @"\uE002",
            @"\U0001F468": @"\uE004", @"\U0001F469": @"\uE005", @"\U0001F46B": @"\uE428", @"\U0001F46E": @"\uE152",
            @"\U0001F46F": @"\uE429", @"\U0001F471": @"\uE515", @"\U0001F472": @"\uE516", @"\U0001F473": @"\uE517",
            @"\U0001F474": @"\uE518", @"\U0001F475": @"\uE519", @"\U0001F476": @"\uE51A", @"\U0001F477": @"\uE51B",
            @"\U0001F478": @"\uE51C", @"\U0001F47B": @"\uE11B", @"\U0001F47C": @"\uE04E", @"\U0001F47D": @"\uE10C",
            @"\U0001F47E": @"\uE12B", @"\U0001F47F": @"\uE11A", @"\U0001F480": @"\uE11C", @"\U0001F481": @"\uE253",
            @"\U0001F482": @"\uE51E", @"\U0001F483": @"\uE51F", @"\U0001F484": @"\uE31C", @"\U0001F485": @"\uE31D",
            @"\U0001F486": @"\uE31E", @"\U0001F487": @"\uE31F", @"\U0001F488": @"\uE320", @"\U0001F489": @"\uE13B",
            @"\U0001F48A": @"\uE30F", @"\U0001F48B": @"\uE003", @"\U0001F48D": @"\uE034", @"\U0001F48E": @"\uE035",
            @"\U0001F48F": @"\uE111", @"\U0001F490": @"\uE306", @"\U0001F491": @"\uE425", @"\U0001F492": @"\uE43D",
            @"\U0001F493": @"\uE327", @"\U0001F494": @"\uE023", @"\U0001F497": @"\uE328", @"\U0001F498": @"\uE329",
            @"\U0001F499": @"\uE32A", @"\U0001F49A": @"\uE32B", @"\U0001F49B": @"\uE32C", @"\U0001F49C": @"\uE32D",
            @"\U0001F49D": @"\uE437", @"\U0001F49F": @"\uE204", @"\U0001F4A1": @"\uE10F", @"\U0001F4A2": @"\uE334",
            @"\U0001F4A3": @"\uE311", @"\U0001F4A4": @"\uE13C", @"\U0001F4A6": @"\uE331", @"\U0001F4A8": @"\uE330",
            @"\U0001F4A9": @"\uE05A", @"\U0001F4AA": @"\uE14C", @"\U0001F4B0": @"\uE12F", @"\U0001F4B1": @"\uE149",
            @"\U0001F4B9": @"\uE14A", @"\U0001F4BA": @"\uE11F", @"\U0001F4BB": @"\uE00C", @"\U0001F4BC": @"\uE11E",
            @"\U0001F4BD": @"\uE316", @"\U0001F4BF": @"\uE126", @"\U0001F4C0": @"\uE127", @"\U0001F4D6": @"\uE148",
            @"\U0001F4DD": @"\uE301", @"\U0001F4E0": @"\uE00B", @"\U0001F4E1": @"\uE14B", @"\U0001F4E2": @"\uE142",
            @"\U0001F4E3": @"\uE317", @"\U0001F4E9": @"\uE103", @"\U0001F4EB": @"\uE101", @"\U0001F4EE": @"\uE102",
            @"\U0001F4F1": @"\uE00A", @"\U0001F4F2": @"\uE104", @"\U0001F4F3": @"\uE250", @"\U0001F4F4": @"\uE251",
            @"\U0001F4F6": @"\uE20B", @"\U0001F4F7": @"\uE008", @"\U0001F4FA": @"\uE12A", @"\U0001F4FB": @"\uE128",
            @"\U0001F4FC": @"\uE129", @"\U0001F50A": @"\uE141", @"\U0001F50D": @"\uE114", @"\U0001F511": @"\uE03F",
            @"\U0001F512": @"\uE144", @"\U0001F513": @"\uE145", @"\U0001F514": @"\uE325", @"\U0001F51D": @"\uE24C",
            @"\U0001F51E": @"\uE207", @"\U0001F525": @"\uE11D", @"\U0001F528": @"\uE116", @"\U0001F52B": @"\uE113",
            @"\U0001F52F": @"\uE23E", @"\U0001F530": @"\uE209", @"\U0001F531": @"\uE031", @"\U0001F532": @"\uE21A",
            @"\U0001F533": @"\uE21B", @"\U0001F534": @"\uE219", @"\U0001F550": @"\uE024", @"\U0001F551": @"\uE025",
            @"\U0001F552": @"\uE026", @"\U0001F553": @"\uE027", @"\U0001F554": @"\uE028", @"\U0001F555": @"\uE029",
            @"\U0001F556": @"\uE02A", @"\U0001F557": @"\uE02B", @"\U0001F558": @"\uE02C", @"\U0001F559": @"\uE02D",
            @"\U0001F55A": @"\uE02E", @"\U0001F55B": @"\uE02F", @"\U0001F5FB": @"\uE03B", @"\U0001F5FC": @"\uE509",
            @"\U0001F5FD": @"\uE51D", @"\U0001F601": @"\uE404", @"\U0001F602": @"\uE412", @"\U0001F603": @"\uE057",
            @"\U0001F604": @"\uE415", @"\U0001F609": @"\uE405", @"\U0001F60A": @"\uE056", @"\U0001F60C": @"\uE40A",
            @"\U0001F60D": @"\uE106", @"\U0001F60F": @"\uE402", @"\U0001F612": @"\uE40E", @"\U0001F613": @"\uE108",
            @"\U0001F614": @"\uE403", @"\U0001F616": @"\uE407", @"\U0001F618": @"\uE418", @"\U0001F61A": @"\uE417",
            @"\U0001F61C": @"\uE105", @"\U0001F61D": @"\uE409", @"\U0001F61E": @"\uE058", @"\U0001F620": @"\uE059",
            @"\U0001F621": @"\uE416", @"\U0001F622": @"\uE413", @"\U0001F623": @"\uE406", @"\U0001F625": @"\uE401",
            @"\U0001F628": @"\uE40B", @"\U0001F62A": @"\uE408", @"\U0001F62D": @"\uE411", @"\U0001F630": @"\uE40F",
            @"\U0001F631": @"\uE107", @"\U0001F632": @"\uE410", @"\U0001F633": @"\uE40D", @"\U0001F637": @"\uE40C",
            @"\U0001F645": @"\uE423", @"\U0001F646": @"\uE424", @"\U0001F647": @"\uE426", @"\U0001F64C": @"\uE427",
            @"\U0001F64F": @"\uE41D", @"\U0001F680": @"\uE10D", @"\U0001F683": @"\uE01E", @"\U0001F684": @"\uE435",
            @"\U0001F685": @"\uE01F", @"\U0001F687": @"\uE434", @"\U0001F689": @"\uE039", @"\U0001F68C": @"\uE159",
            @"\U0001F68F": @"\uE150", @"\U0001F691": @"\uE431", @"\U0001F692": @"\uE430", @"\U0001F693": @"\uE432",
            @"\U0001F695": @"\uE15A", @"\U0001F697": @"\uE01B", @"\U0001F699": @"\uE42E", @"\U0001F69A": @"\uE42F",
            @"\U0001F6A2": @"\uE202", @"\U0001F6A4": @"\uE135", @"\U0001F6A5": @"\uE14E", @"\U0001F6A7": @"\uE137",
            @"\U0001F6AC": @"\uE30E", @"\U0001F6AD": @"\uE208", @"\U0001F6B2": @"\uE136", @"\U0001F6B6": @"\uE201",
            @"\U0001F6B9": @"\uE138", @"\U0001F6BA": @"\uE139", @"\U0001F6BB": @"\uE151", @"\U0001F6BC": @"\uE13A",
            @"\U0001F6BD": @"\uE140", @"\U0001F6BE": @"\uE309", @"\U0001F6C0": @"\uE13F", @"\U0001FAB2": @"\uE525",
            @"\u00A9": @"\uE24E", @"\u00AE": @"\uE24F", @"\u2122": @"\uE537", @"\u2196": @"\uE237",
            @"\u2197": @"\uE236", @"\u2198": @"\uE238", @"\u2199": @"\uE239", @"\u23E9": @"\uE23C",
            @"\u23EA": @"\uE23D", @"\u25B6": @"\uE23A", @"\u25C0": @"\uE23B", @"\u2600": @"\uE04A",
            @"\u2601": @"\uE049", @"\u260E": @"\uE009", @"\u2614": @"\uE04B", @"\u2615": @"\uE045",
            @"\u261D": @"\uE00F", @"\u263A": @"\uE414", @"\u2648": @"\uE23F", @"\u2649": @"\uE240",
            @"\u264A": @"\uE241", @"\u264B": @"\uE242", @"\u264C": @"\uE243", @"\u264D": @"\uE244",
            @"\u264E": @"\uE245", @"\u264F": @"\uE246", @"\u2650": @"\uE247", @"\u2651": @"\uE248",
            @"\u2652": @"\uE249", @"\u2653": @"\uE24A", @"\u2660": @"\uE20E", @"\u2663": @"\uE20F",
            @"\u2665": @"\uE20C", @"\u2666": @"\uE20D", @"\u2668": @"\uE123", @"\u267F": @"\uE20A",
            @"\u26A0": @"\uE252", @"\u26A1": @"\uE13D", @"\u26BD": @"\uE018", @"\u26BE": @"\uE016",
            @"\u26C4": @"\uE048", @"\u26CE": @"\uE24B", @"\u26EA": @"\uE037", @"\u26F2": @"\uE121",
            @"\u26F3": @"\uE014", @"\u26F5": @"\uE01C", @"\u26FA": @"\uE122", @"\u26FD": @"\uE03A",
            @"\u2702": @"\uE313", @"\u2708": @"\uE01D", @"\u270A": @"\uE010", @"\u270B": @"\uE012",
            @"\u270C": @"\uE011", @"\u2728": @"\uE32E", @"\u2733": @"\uE206", @"\u2734": @"\uE205",
            @"\u274C": @"\uE333", @"\u2753": @"\uE020", @"\u2754": @"\uE336", @"\u2755": @"\uE337",
            @"\u2757": @"\uE021", @"\u2764": @"\uE022", @"\u27A1": @"\uE234", @"\u27BF": @"\uE211",
            @"\u2B05": @"\uE235", @"\u2B06": @"\uE232", @"\u2B07": @"\uE233", @"\u2B50": @"\uE32F",
            @"\u2B55": @"\uE332", @"\u303D": @"\uE12C", @"\u3297": @"\uE30D", @"\u3299": @"\uE315",
        };
    });
    return table;
}

static BOOL GHIsEmojiCandidateUnit(unichar c) {
    return c >= 0x2000 || c == 0xA9 || c == 0xAE;
}

static NSString *GHSoftBankEmoji(NSString *text) {
    NSUInteger length = text.length;
    if (length == 0) return text;
    unichar *buffer = malloc(sizeof(unichar) * length);
    if (buffer == NULL) return text;
    [text getCharacters:buffer range:NSMakeRange(0, length)];

    BOOL candidate = NO;
    for (NSUInteger i = 0; i < length; i++) {
        if (GHIsEmojiCandidateUnit(buffer[i])) { candidate = YES; break; }
    }
    if (!candidate) {
        free(buffer);
        return text;
    }

    NSDictionary *table = GHSoftBankEmojiTable();
    NSMutableString *result = [NSMutableString stringWithCapacity:length];
    NSUInteger i = 0;
    BOOL changed = NO;
    while (i < length) {
        BOOL matched = NO;
        BOOL startsCandidate = GHIsEmojiCandidateUnit(buffer[i]) || (i + 1 < length && buffer[i + 1] == 0x20E3);
        if (startsCandidate) {
            NSUInteger maxLength = MIN((NSUInteger)4, length - i);
            for (NSUInteger len = maxLength; len >= 1; len--) {
                NSString *key = [[NSString alloc] initWithCharacters:buffer + i length:len];
                NSString *mapped = [table objectForKey:key];
                if (mapped != nil) {
                    [result appendString:mapped];
                    i += len;
                    matched = YES;
                    changed = YES;
                    break;
                }
            }
        }
        if (!matched) {
            [result appendFormat:@"%C", buffer[i]];
            i++;
        }
    }
    free(buffer);
    return changed ? result : text;
}

static NSString *GHStringByRemovingUnsupportedEmoji(NSString *text) {
    NSUInteger length = text.length;
    if (length == 0) return text;
    unichar *buffer = malloc(sizeof(unichar) * length);
    if (buffer == NULL) return text;
    [text getCharacters:buffer range:NSMakeRange(0, length)];
    NSMutableString *result = nil;
    NSUInteger i = 0;
    while (i < length) {
        unichar c = buffer[i];
        NSUInteger width = 1;
        BOOL drop = NO;
        if (CFStringIsSurrogateHighCharacter(c) && i + 1 < length && CFStringIsSurrogateLowCharacter(buffer[i + 1])) {
            UTF32Char scalar = CFStringGetLongCharacterForSurrogatePair(c, buffer[i + 1]);
            width = 2;
            drop = scalar >= 0x1F000 && scalar <= 0x1FAFF;
        } else if (c == 0x200D || c == 0x20E3) {
            drop = YES;
        }
        if (drop && result == nil) {
            result = [NSMutableString stringWithCharacters:buffer length:i];
        }
        if (!drop && result != nil) {
            [result appendString:[[NSString alloc] initWithCharacters:buffer + i length:width]];
        }
        i += width;
    }
    free(buffer);
    if (result == nil) return text;
    return [result stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

static BOOL GHDeviceSupportsSoftBankEmoji(void) {
    static BOOL supported = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        supported = [[[UIDevice currentDevice] systemVersion] floatValue] >= 2.2f;
    });
    return supported;
}

NSString *GHSoftBankEmojiOrNil(NSString *emoji) {
    if (emoji.length == 0 || !GHDeviceSupportsSoftBankEmoji()) return nil;
    NSMutableString *stripped = [emoji mutableCopy];
    [stripped replaceOccurrencesOfString:@"️" withString:@"" options:0 range:NSMakeRange(0, stripped.length)];
    NSString *mapped = GHSoftBankEmoji(stripped);
    return [mapped isEqualToString:stripped] ? nil : mapped;
}

NSString *GHEmojiForDisplay(NSString *emoji) {
    if (emoji.length == 0) return emoji;

    if (GHPullToRefreshAvailable()) return emoji;

    NSMutableString *stripped = [emoji mutableCopy];
    [stripped replaceOccurrencesOfString:@"\uFE0F"
                              withString:@""
                                 options:0
                                   range:NSMakeRange(0, stripped.length)];
    [stripped replaceOccurrencesOfString:@"\uFE0E"
                              withString:@""
                                 options:0
                                   range:NSMakeRange(0, stripped.length)];
    if (GHLegacyRuntimeIsActive() || NSFoundationVersionNumber < 881.0) {
        NSString *source = GHDeviceSupportsSoftBankEmoji() ? GHSoftBankEmoji(stripped) : stripped;
        return GHStringByRemovingUnsupportedEmoji(source);
    }
    return stripped;
}

static const void *kGHRegisteredCellClassesKey = &kGHRegisteredCellClassesKey;

@implementation UITableView (GHCompat)

- (NSMutableDictionary *)gh_registeredCellClasses {
    NSMutableDictionary *table = objc_getAssociatedObject(self, kGHRegisteredCellClassesKey);
    if (table == nil) {
        table = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(self, kGHRegisteredCellClassesKey, table,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return table;
}

- (void)gh_registerCellClass:(Class)cellClass forCellReuseIdentifier:(NSString *)identifier {
    if (cellClass == Nil || identifier.length == 0) return;

    if ([self respondsToSelector:@selector(registerClass:forCellReuseIdentifier:)]) {
        [self registerClass:cellClass forCellReuseIdentifier:identifier];
        return;
    }

    [[self gh_registeredCellClasses] setObject:cellClass forKey:identifier];
}

- (id)gh_dequeueCellWithIdentifier:(NSString *)identifier forIndexPath:(NSIndexPath *)indexPath {
    if ([self respondsToSelector:@selector(dequeueReusableCellWithIdentifier:forIndexPath:)]) {
        return [self dequeueReusableCellWithIdentifier:identifier forIndexPath:indexPath];
    }

    UITableViewCell *cell = [self dequeueReusableCellWithIdentifier:identifier];
    if (cell != nil) return cell;

    Class cellClass = [[self gh_registeredCellClasses] objectForKey:identifier];
    if (cellClass == Nil) cellClass = [UITableViewCell class];

    return [[cellClass alloc] initWithStyle:UITableViewCellStyleDefault
                            reuseIdentifier:identifier];
}

@end

@implementation UIButton (GHCompat)

- (void)gh_setAttributedTitle:(NSAttributedString *)title forState:(UIControlState)state {
    if ([self respondsToSelector:@selector(setAttributedTitle:forState:)]) {
        [self setAttributedTitle:title forState:state];
        return;
    }

    if (title == nil) return;
    [self setTitle:title.string forState:state];

    if (title.length == 0) return;
    UIColor *color = [title attribute:GHForegroundColorAttributeName()
                              atIndex:0
                       effectiveRange:NULL];
    if ([color isKindOfClass:[UIColor class]]) {
        [self setTitleColor:color forState:state];
    }
}

@end

static const void *kGHLegacyRefreshControlKey = &kGHLegacyRefreshControlKey;

@implementation UITableViewController (GHLegacyRefreshControlStorage)

- (GHLegacyRefreshControl *)gh_legacyRefreshControl {
    return objc_getAssociatedObject(self, kGHLegacyRefreshControlKey);
}

- (void)setGh_legacyRefreshControl:(GHLegacyRefreshControl *)control {
    objc_setAssociatedObject(self, kGHLegacyRefreshControlKey, control, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)gh_forwardScrollViewDidScroll {
    [[self gh_legacyRefreshControl] gh_scrollViewDidScroll];
}

- (void)gh_forwardScrollViewDidEndDragging {
    [[self gh_legacyRefreshControl] gh_scrollViewDidEndDragging];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [self gh_forwardScrollViewDidScroll];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    [self gh_forwardScrollViewDidEndDragging];
}

@end
UIDocumentInteractionController *GHOpenDownloadedFile(NSString *path, UIViewController *presenter) {
    if (path.length == 0) return nil;
    NSString *escapedPath = CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)path,
                                                                                    NULL, CFSTR("?#%"), kCFStringEncodingUTF8));
    UIApplication *application = [UIApplication sharedApplication];
    for (NSString *scheme in @[@"ifile://", @"filza://view"]) {
        NSURL *url = [NSURL URLWithString:[scheme stringByAppendingString:escapedPath ?: path]];
        if (url && (![application respondsToSelector:@selector(canOpenURL:)] || [application canOpenURL:url]) && [application openURL:url]) return nil;
    }

    UIDocumentInteractionController *controller = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:path]];
    if ([controller presentOpenInMenuFromRect:presenter.view.bounds inView:presenter.view animated:YES]) return controller;

    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Нет подходящих приложений")
                                                   message:GHL(@"На устройстве не нашлось приложения, заявившего поддержку этого типа файлов.")
                                                  delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
    [alert show];
    return nil;
}
