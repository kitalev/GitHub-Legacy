
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static char kGHHandedOffURLKey;

static BOOL GHIsGitHubURL(NSURL *url) {
    if (![url isKindOfClass:[NSURL class]]) return NO;
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return NO;

    NSString *host = url.host.lowercaseString;
    if (![host isEqualToString:@"github.com"] && ![host isEqualToString:@"www.github.com"]) return NO;

    NSString *path = url.path.lowercaseString;
    NSArray *webOnlyPrefixes = [NSArray arrayWithObjects:@"/login", @"/logout", @"/session", @"/sessions", @"/settings",
                                @"/join", @"/signup", @"/password_reset", @"/apps", @"/marketplace", nil];
    for (NSString *prefix in webOnlyPrefixes) {
        if ([path isEqualToString:prefix] || [path hasPrefix:[prefix stringByAppendingString:@"/"]]) return NO;
    }

    return YES;
}

static BOOL gGHKeyboardVisible = NO;

@interface GHRedirectHelper : NSObject
@end

@implementation GHRedirectHelper

+ (void)openAppURL:(NSURL *)appURL {
    UIApplication *application = [UIApplication sharedApplication];
    SEL modernOpen = NSSelectorFromString(@"openURL:options:completionHandler:");
    if ([application respondsToSelector:modernOpen]) {
        typedef void (*GHOpenURLFunction)(id, SEL, NSURL *, NSDictionary *, id);
        ((GHOpenURLFunction)[application methodForSelector:modernOpen])(application, modernOpen, appURL, [NSDictionary dictionary], nil);
    } else {
        BOOL opened = [application openURL:appURL];
        if ([[[UIDevice currentDevice] systemVersion] hasPrefix:@"8."]) {
            NSLog(@"[GitHubLegacyRedirect] Open GitHub Legacy: %@", opened ? @"accepted" : @"rejected");
        }
    }
}

+ (void)keyboardWillShow:(NSNotification *)note {
    gGHKeyboardVisible = YES;
}

+ (void)keyboardWillHide:(NSNotification *)note {
    gGHKeyboardVisible = NO;
}

@end

static NSString * const kGHSafariRedirectPrefsPath = @"/var/mobile/Library/Preferences/com.githublegacy.safariredirect.plist";
static NSString * const kGHSafariRedirectEnabledKey = @"Enabled";

static BOOL GHRedirectEnabled(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kGHSafariRedirectPrefsPath];
    id value = [prefs objectForKey:kGHSafariRedirectEnabledKey];
    if (value == nil) return YES;
    return [value boolValue];
}

static void GHHandOffToApp(NSURL *url) {
    static NSString *lastURLString = nil;
    static CFAbsoluteTime lastTime = 0;
    NSString *urlString = url.absoluteString;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if ([lastURLString isEqualToString:urlString] && now - lastTime < 3.0) return;
    lastURLString = [urlString copy];
    lastTime = now;

    NSString *encoded = [urlString stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSURL *appURL = [NSURL URLWithString:[NSString stringWithFormat:@"githublegacy://open?url=%@", encoded]];
    [GHRedirectHelper performSelectorOnMainThread:@selector(openAppURL:) withObject:appURL waitUntilDone:NO];
}

static void GHMarkHandedOff(id tabDocument, NSURL *url) {
    objc_setAssociatedObject(tabDocument, &kGHHandedOffURLKey, [url absoluteString], OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static BOOL GHIsMainFrame(id webView, id frame) {
    if (webView == nil || frame == nil) return YES;
    if (![webView respondsToSelector:@selector(mainFrame)]) return YES;
    id mainFrame = [webView performSelector:@selector(mainFrame)];
    return mainFrame == frame;
}

static BOOL GHFrameInfoIsMainFrame(id frameInfo) {
    if (frameInfo == nil) return YES;
    if (![frameInfo respondsToSelector:@selector(isMainFrame)]) return YES;
    typedef BOOL (*GHBoolGetter)(id, SEL);
    GHBoolGetter getter = (GHBoolGetter)[frameInfo methodForSelector:@selector(isMainFrame)];
    return getter(frameInfo, @selector(isMainFrame));
}

static void GHStartObservingKeyboard(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:[GHRedirectHelper class]
               selector:@selector(keyboardWillShow:)
                   name:UIKeyboardWillShowNotification
                 object:nil];
    [center addObserver:[GHRedirectHelper class]
               selector:@selector(keyboardWillHide:)
                   name:UIKeyboardWillHideNotification
                 object:nil];
}

%group GHRedirectHooksLegacy

%hook TabDocument

- (void)webView:(id)webView
    decidePolicyForNavigationAction:(id)actionInformation
                            request:(id)request
                              frame:(id)frame
                   decisionListener:(id)decisionListener {
    NSURL *url = [request respondsToSelector:@selector(URL)] ? [request URL] : nil;

    if (GHIsGitHubURL(url) && GHIsMainFrame(webView, frame) && !gGHKeyboardVisible &&
        GHRedirectEnabled() && [decisionListener respondsToSelector:@selector(ignore)]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [decisionListener performSelector:@selector(ignore)];
#pragma clang diagnostic pop
        GHMarkHandedOff(self, url);
        GHHandOffToApp(url);
        return;
    }

    %orig;
}

%end

%end

%group GHRedirectHooksLoadURL

%hook TabDocument

- (void)loadURL:(id)url userDriven:(BOOL)userDriven {
    if (GHIsGitHubURL(url) && !gGHKeyboardVisible && GHRedirectEnabled()) {
        GHMarkHandedOff(self, url);
        GHHandOffToApp(url);
        return;
    }
    %orig;
}

%end

%end

%group GHRedirectHooksModern

%hook TabDocument

- (void)webView:(id)webView
    decidePolicyForNavigationAction:(id)actionInformation
                     decisionHandler:(void (^)(NSInteger))decisionHandler {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id request = [actionInformation respondsToSelector:@selector(request)]
        ? [actionInformation performSelector:@selector(request)] : nil;
    NSURL *url = [request respondsToSelector:@selector(URL)] ? [request URL] : nil;
    id targetFrame = [actionInformation respondsToSelector:@selector(targetFrame)]
        ? [actionInformation performSelector:@selector(targetFrame)] : nil;
#pragma clang diagnostic pop
    BOOL isGitHub = GHIsGitHubURL(url);
    BOOL isMain = GHFrameInfoIsMainFrame(targetFrame);
    BOOL enabled = GHRedirectEnabled();
    id selfAsID = self;
    BOOL keyboardVisible = gGHKeyboardVisible;

    if (isGitHub && isMain && !keyboardVisible && enabled) {
        GHMarkHandedOff(selfAsID, url);
        GHHandOffToApp(url);
        decisionHandler(0);
        return;
    }

    %orig;
}

%end

%end

%group GHRedirectHooksPreferences

%hook TabDocument

- (void)webView:(id)webView
    decidePolicyForNavigationAction:(id)actionInformation
                         preferences:(id)preferences
                     decisionHandler:(void (^)(NSInteger, id))decisionHandler {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id request = [actionInformation respondsToSelector:@selector(request)]
        ? [actionInformation performSelector:@selector(request)] : nil;
    NSURL *url = [request respondsToSelector:@selector(URL)] ? [request URL] : nil;
    id targetFrame = [actionInformation respondsToSelector:@selector(targetFrame)]
        ? [actionInformation performSelector:@selector(targetFrame)] : nil;
#pragma clang diagnostic pop
    id selfAsID = self;
    if (GHIsGitHubURL(url) && GHFrameInfoIsMainFrame(targetFrame) && !gGHKeyboardVisible && GHRedirectEnabled()) {
        GHMarkHandedOff(selfAsID, url);
        GHHandOffToApp(url);
        decisionHandler(0, preferences);
        return;
    }

    %orig;
}

%end

%end

%group GHRedirectHooksProvisional

%hook TabDocument

- (void)webView:(id)webView didStartProvisionalNavigation:(id)navigation {
    %orig;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id url = [webView respondsToSelector:@selector(URL)] ? [webView performSelector:@selector(URL)] : nil;
#pragma clang diagnostic pop
    if (![url isKindOfClass:[NSURL class]] || !GHIsGitHubURL(url) || gGHKeyboardVisible || !GHRedirectEnabled()) return;
    id selfAsID = self;
    GHMarkHandedOff(selfAsID, url);
    if ([webView respondsToSelector:@selector(stopLoading)]) [webView stopLoading];
    if ([webView respondsToSelector:@selector(canGoBack)] && [webView respondsToSelector:@selector(goBack)]) {
        typedef BOOL (*GHBoolGetter)(id, SEL);
        if (((GHBoolGetter)[webView methodForSelector:@selector(canGoBack)])(webView, @selector(canGoBack))) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [webView performSelector:@selector(goBack)];
#pragma clang diagnostic pop
        }
    }
    GHHandOffToApp(url);
}

%end

%end

%group GHRedirectHooksActivation

%hook TabDocument

- (void)becameActive {
    %orig;

    id selfAsID = self;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id currentURL = [selfAsID respondsToSelector:@selector(URL)]
        ? [selfAsID performSelector:@selector(URL)] : nil;
#pragma clang diagnostic pop

    if (![currentURL isKindOfClass:[NSURL class]]) return;
    if (!GHIsGitHubURL(currentURL) || !GHRedirectEnabled()) return;

    NSString *urlString = [currentURL absoluteString];
    NSString *alreadyHandedOff = objc_getAssociatedObject(selfAsID, &kGHHandedOffURLKey);
    if ([alreadyHandedOff isEqualToString:urlString]) return;

    objc_setAssociatedObject(selfAsID, &kGHHandedOffURLKey, urlString, OBJC_ASSOCIATION_COPY_NONATOMIC);
    GHHandOffToApp(currentURL);
}

%end

%end

// On iOS 8 the navigation delegate can belong to Safari's content view
// instead of TabDocument. Preserve its optional callbacks and policy defaults.
@interface GHSafariNavigationDelegate : NSObject
@property (nonatomic, weak) id originalDelegate;
@end

@implementation GHSafariNavigationDelegate

- (BOOL)respondsToSelector:(SEL)selector {
    if (selector == @selector(_webView:decidePolicyForNavigationAction:userInfo:decisionHandler:)) {
        return [self.originalDelegate respondsToSelector:selector];
    }
    return [super respondsToSelector:selector] || [self.originalDelegate respondsToSelector:selector];
}

- (id)forwardingTargetForSelector:(SEL)selector {
    id delegate = self.originalDelegate;
    return [delegate respondsToSelector:selector] ? delegate : [super forwardingTargetForSelector:selector];
}

- (BOOL)redirectNavigationAction:(id)action decisionHandler:(void (^)(NSInteger))decisionHandler {
    SEL navigationTypeSelector = @selector(navigationType);
    NSInteger type = -1;
    if ([action respondsToSelector:navigationTypeSelector]) {
        typedef NSInteger (*GHNavigationTypeGetter)(id, SEL);
        type = ((GHNavigationTypeGetter)[action methodForSelector:navigationTypeSelector])(action, navigationTypeSelector);
    }
    id request = [action respondsToSelector:@selector(request)] ? [action performSelector:@selector(request)] : nil;
    NSURL *url = [request respondsToSelector:@selector(URL)] ? [request URL] : nil;
    id frame = [action respondsToSelector:@selector(targetFrame)] ? [action performSelector:@selector(targetFrame)] : nil;
    // WKNavigationTypeLinkActivated is 0. Keep address-bar loads and subframes in Safari.
    if (type == 0 && GHIsGitHubURL(url) && GHFrameInfoIsMainFrame(frame) && !gGHKeyboardVisible && GHRedirectEnabled()) {
        decisionHandler(0);
        GHHandOffToApp(url);
        return YES;
    }
    return NO;
}

- (void)_webView:(id)webView decidePolicyForNavigationAction:(id)action userInfo:(id)userInfo
    decisionHandler:(void (^)(NSInteger))decisionHandler {
    if ([self redirectNavigationAction:action decisionHandler:decisionHandler]) return;
    id delegate = self.originalDelegate;
    if ([delegate respondsToSelector:_cmd]) {
        typedef void (*GHPrivatePolicyHandler)(id, SEL, id, id, id, void (^)(NSInteger));
        ((GHPrivatePolicyHandler)[delegate methodForSelector:_cmd])(delegate, _cmd, webView, action, userInfo, decisionHandler);
    } else {
        decisionHandler(1);
    }
}

- (void)webView:(id)webView decidePolicyForNavigationAction:(id)action decisionHandler:(void (^)(NSInteger))decisionHandler {
    if ([self redirectNavigationAction:action decisionHandler:decisionHandler]) return;
    id delegate = self.originalDelegate;
    if ([delegate respondsToSelector:_cmd]) {
        typedef void (*GHPolicyHandler)(id, SEL, id, id, void (^)(NSInteger));
        ((GHPolicyHandler)[delegate methodForSelector:_cmd])(delegate, _cmd, webView, action, decisionHandler);
    } else {
        decisionHandler(1);
    }
}

@end

%group GHRedirectHooksWKView8
%hook WKWebView

- (void)setNavigationDelegate:(id)delegate {
    static char proxyKey;
    GHSafariNavigationDelegate *proxy = objc_getAssociatedObject(self, &proxyKey);
    if (!delegate || delegate == proxy) {
        %orig;
        if (!delegate) objc_setAssociatedObject(self, &proxyKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!proxy) {
        proxy = [[GHSafariNavigationDelegate alloc] init];
        objc_setAssociatedObject(self, &proxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    proxy.originalDelegate = delegate;
    %orig(proxy);
}

%end
%end

%ctor {
    GHStartObservingKeyboard();
    float version = [[[UIDevice currentDevice] systemVersion] floatValue];
    if (version >= 8.0 && version < 9.0) {
        Class webViewClass = NSClassFromString(@"WKWebView");
        BOOL hasWKDelegate = webViewClass && class_getInstanceMethod(webViewClass, @selector(setNavigationDelegate:));
        NSLog(@"[GitHubLegacyRedirect] Safari 8 tweak loaded, WK navigation delegate: %@", hasWKDelegate ? @"available" : @"unavailable");
        if (hasWKDelegate) {
            %init(GHRedirectHooksWKView8, WKWebView = webViewClass);
        }
    }
    Class tabDocumentClass = objc_getClass("TabDocument");
    if (tabDocumentClass == Nil) return;

    // Safari shipped WebKit 2 on iOS 8. Choose policy callbacks by
    // selector availability instead of assuming that it still uses WebKit 1.
    BOOL hasWKPolicy = class_getInstanceMethod(tabDocumentClass, @selector(webView:decidePolicyForNavigationAction:decisionHandler:)) != NULL;
    if (hasWKPolicy) {
        %init(GHRedirectHooksModern);
    }
    if (class_getInstanceMethod(tabDocumentClass, @selector(webView:decidePolicyForNavigationAction:request:frame:decisionListener:)) != NULL) {
        %init(GHRedirectHooksLegacy);
    }
    if (!hasWKPolicy && class_getInstanceMethod(tabDocumentClass, @selector(loadURL:userDriven:)) != NULL) {
        %init(GHRedirectHooksLoadURL);
    }

    if (class_getInstanceMethod(tabDocumentClass, @selector(webView:decidePolicyForNavigationAction:preferences:decisionHandler:)) != NULL) {
        %init(GHRedirectHooksPreferences);
    }
    if (class_getInstanceMethod(tabDocumentClass, @selector(webView:didStartProvisionalNavigation:)) != NULL) {
        %init(GHRedirectHooksProvisional);
    }
    if (class_getInstanceMethod(tabDocumentClass, @selector(becameActive)) != NULL) {
        %init(GHRedirectHooksActivation);
    }
}
