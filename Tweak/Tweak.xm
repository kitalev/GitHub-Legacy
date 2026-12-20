
#import <UIKit/UIKit.h>
#import <WebKit/WKFrameInfo.h>
#import <WebKit/WKNavigationAction.h>
#import <WebKit/WKNavigationDelegate.h>
#import <WebKit/WKUIDelegate.h>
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
        [application openURL:appURL];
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

static NSURL *GHLegacyAppURLForGitHubURL(NSURL *url) {
    if (!GHIsGitHubURL(url) || !GHRedirectEnabled()) return nil;

    // Encode the whole URL as a single query value, including any existing escapes.
    NSCharacterSet *urlValueCharacters = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    NSString *encoded = [url.absoluteString stringByAddingPercentEncodingWithAllowedCharacters:urlValueCharacters];
    return encoded ? [NSURL URLWithString:[NSString stringWithFormat:@"githublegacy://open?url=%@", encoded]] : nil;
}

static BOOL GHTryOpenGitHubURLOnSafari8(NSURL *url) {
    NSURL *appURL = GHLegacyAppURLForGitHubURL(url);
    return appURL && [[UIApplication sharedApplication] openURL:appURL];
}

static BOOL gGHForwardingSafari8IncomingURL = NO;
static BOOL gGHTrackingSafari8AddressField = NO;
static BOOL gGHFocusingSafari8AddressField = NO;
static BOOL gGHSubmittingSafari8Address = NO;
static __weak UITextField *gGHSafari8AddressField;

static BOOL GHCanRedirectSafari8Navigation(void) {
    if (gGHSubmittingSafari8Address) return YES;
    if (!gGHTrackingSafari8AddressField) return !gGHKeyboardVisible;
    return !gGHFocusingSafari8AddressField && ![gGHSafari8AddressField isFirstResponder];
}

%group GHRedirectHooksNotes8
%hook UIApplication

- (BOOL)openURL:(NSURL *)url {
    NSURL *appURL = GHLegacyAppURLForGitHubURL(url);
    if (appURL) {
        BOOL opened = %orig(appURL);
        if (opened) return YES;
    }
    return %orig;
}

%end
%end

%group GHRedirectHooksSafari8ExternalURL
%hook Application

- (void)_applicationOpenURL:(NSURL *)url payload:(id)payload {
    id source = [payload isKindOfClass:[NSDictionary class]]
        ? [payload objectForKey:@"UIApplicationLaunchOptionsSourceApplicationKey"] : nil;
    // GitHub Legacy can send files and unsupported pages back to Safari.
    if (![source isEqual:@"com.githublegacy.app"] && ![source isEqual:@"com.githublegacy.ipa"] &&
        GHTryOpenGitHubURLOnSafari8(url)) {
        return;
    }

    BOOL wasForwarding = gGHForwardingSafari8IncomingURL;
    gGHForwardingSafari8IncomingURL = YES;
    %orig;
    gGHForwardingSafari8IncomingURL = wasForwarding;
}

%end
%end

%group GHRedirectHooksSafari8AddressDelegate
%hook GHSafari8AddressDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField != gGHSafari8AddressField) return %orig;

    BOOL wasSubmitting = gGHSubmittingSafari8Address;
    gGHSubmittingSafari8Address = YES;
    BOOL shouldReturn = %orig;
    gGHSubmittingSafari8Address = wasSubmitting;
    return shouldReturn;
}

%end
%end

%group GHRedirectHooksSafari8AddressField
%hook UnifiedField

- (BOOL)becomeFirstResponder {
    UITextField *field = (UITextField *)self;
    UITextField *previousField = gGHSafari8AddressField;
    BOOL wasFocusing = gGHFocusingSafari8AddressField;
    gGHSafari8AddressField = field;
    gGHFocusingSafari8AddressField = YES;
    BOOL focused = %orig;
    gGHFocusingSafari8AddressField = wasFocusing;
    if (!focused) gGHSafari8AddressField = previousField;

    static BOOL hasDelegateHook = NO;
    Class delegateClass = object_getClass(field.delegate);
    if (focused && !hasDelegateHook && class_getInstanceMethod(delegateClass, @selector(textFieldShouldReturn:))) {
        %init(GHRedirectHooksSafari8AddressDelegate, GHSafari8AddressDelegate = delegateClass);
        hasDelegateHook = YES;
    }
    return focused;
}

%end
%end

@protocol GHSafari8CompletionList <NSObject>
- (id)_completionItemAtIndexPath:(NSIndexPath *)indexPath;
@end

@protocol GHSafari8CompletionItem <NSObject>
@optional
- (id)originalURLString;
- (NSURL *)URL;
- (BOOL)goesToURL;
- (NSString *)string;
@end

static NSURL *GHURLForSafari8Completion(id<GHSafari8CompletionItem> item) {
    if ([item respondsToSelector:@selector(goesToURL)] && ![item goesToURL]) return nil;

    id address = nil;
    if ([item respondsToSelector:@selector(originalURLString)]) address = [item originalURLString];
    if (!address && [item respondsToSelector:@selector(URL)]) address = [item URL];
    if (!address && [item respondsToSelector:@selector(goesToURL)] && [item respondsToSelector:@selector(string)]) {
        address = [item string];
    }

    if ([address isKindOfClass:[NSURL class]]) return address;
    if (![address isKindOfClass:[NSString class]] || [address length] == 0) return nil;

    NSURL *url = [NSURL URLWithString:address];
    if (url && !url.scheme) {
        NSString *prefix = [address hasPrefix:@"//"] ? @"https:" : @"https://";
        url = [NSURL URLWithString:[prefix stringByAppendingString:address]];
    }
    return url;
}

static BOOL GHRedirectSafari8SelectedCompletion(UIViewController *controller, UITableView *tableView, NSIndexPath *indexPath) {
    SEL itemSelector = @selector(_completionItemAtIndexPath:);
    id<GHSafari8CompletionList> list = (id)controller;
    if (![list respondsToSelector:itemSelector]) list = (id)tableView.dataSource;
    if (![list respondsToSelector:itemSelector]) list = (id)controller.parentViewController;
    if (![list respondsToSelector:itemSelector]) return NO;

    NSURL *url = GHURLForSafari8Completion([list _completionItemAtIndexPath:indexPath]);
    if (!GHTryOpenGitHubURLOnSafari8(url)) return NO;
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    return YES;
}

%group GHRedirectHooksSafari8Suggestions
%hook CatalogViewController

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    // Choosing a preloaded Top Hit can activate a tab without starting a new load.
    if (GHRedirectSafari8SelectedCompletion((UIViewController *)self, tableView, indexPath)) return;

    BOOL wasSubmitting = gGHSubmittingSafari8Address;
    gGHSubmittingSafari8Address = YES;
    %orig;
    gGHSubmittingSafari8Address = wasSubmitting;
}

%end
%end

%group GHRedirectHooksSafari8CompletionList
%hook CompletionListTableViewController

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (GHRedirectSafari8SelectedCompletion((UIViewController *)self, tableView, indexPath)) return;
    %orig;
}

%end
%end

static BOOL GHRedirectSafari8UserLoad(NSURL *url, BOOL userDriven) {
    return userDriven && !gGHForwardingSafari8IncomingURL && GHCanRedirectSafari8Navigation() &&
        GHTryOpenGitHubURLOnSafari8(url);
}

%group GHRedirectHooksSafari8LoadURL
%hook TabDocumentWK2

- (void)loadURL:(NSURL *)url userDriven:(BOOL)userDriven {
    if (GHRedirectSafari8UserLoad(url, userDriven)) return;
    %orig;
}

%end
%end

%group GHRedirectHooksSafari8InternalLoadURL
%hook TabDocumentWK2

- (void)_loadURLInternal:(NSURL *)url userDriven:(BOOL)userDriven {
    if (GHRedirectSafari8UserLoad(url, userDriven)) return;
    %orig;
}

%end
%end

%group GHRedirectHooksSafari8InternalLoadURLReturningObject
%hook TabDocumentWK2

- (id)_loadURLInternal:(NSURL *)url userDriven:(BOOL)userDriven {
    if (GHRedirectSafari8UserLoad(url, userDriven)) return nil;
    return %orig;
}

%end
%end

@interface WKNavigationAction (GHRedirectSafari8)
- (BOOL)_isUserInitiated;
@end

static BOOL GHRedirectSafari8Link(WKNavigationAction *action) {
    if (!GHCanRedirectSafari8Navigation()) return NO;

    WKFrameInfo *targetFrame = action.targetFrame;
    if (targetFrame && !targetFrame.isMainFrame) return NO;

    WKNavigationType type = action.navigationType;
    BOOL linkTap = type == WKNavigationTypeLinkActivated ||
        (type == WKNavigationTypeOther && [action respondsToSelector:@selector(_isUserInitiated)] && [action _isUserInitiated]);
    return linkTap && GHTryOpenGitHubURLOnSafari8(action.request.URL);
}

%group GHRedirectHooksSafari8
%hook TabDocumentWK2

- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                     decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    if (GHRedirectSafari8Link(action)) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }

    %orig;
}

%end
%end

%group GHRedirectHooksSafari8NewTab
%hook TabDocumentWK2

- (WKWebView *)webView:(WKWebView *)webView
    createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
               forNavigationAction:(WKNavigationAction *)action
                    windowFeatures:(WKWindowFeatures *)windowFeatures {
    if (GHRedirectSafari8Link(action)) return nil;
    return %orig;
}

%end
%end

%ctor {
    BOOL isIOS8 = [[[UIDevice currentDevice] systemVersion] hasPrefix:@"8."];
    if ([[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.mobilenotes"]) {
        if (isIOS8) {
            %init(GHRedirectHooksNotes8);
        }
        return;
    }

    GHStartObservingKeyboard();
    if (isIOS8) {
        // Safari can preload its Top Hit while the address field is still being edited.
        Class addressFieldClass = objc_getClass("UnifiedField");
        if (class_getInstanceMethod(addressFieldClass, @selector(becomeFirstResponder))) {
            %init(GHRedirectHooksSafari8AddressField, UnifiedField = addressFieldClass);
            gGHTrackingSafari8AddressField = YES;
        }
        Class catalogClass = objc_getClass("CatalogViewController");
        if (class_getInstanceMethod(catalogClass, @selector(tableView:didSelectRowAtIndexPath:))) {
            %init(GHRedirectHooksSafari8Suggestions, CatalogViewController = catalogClass);
        }
        Class completionListClass = objc_getClass("CompletionListTableViewController");
        if (class_getInstanceMethod(completionListClass, @selector(tableView:didSelectRowAtIndexPath:))) {
            %init(GHRedirectHooksSafari8CompletionList, CompletionListTableViewController = completionListClass);
        }

        // Incoming URLs reach UIApplication before Safari starts a WebKit navigation.
        Class safariApplication = objc_getClass("Application");
        if (class_getInstanceMethod(safariApplication, @selector(_applicationOpenURL:payload:))) {
            %init(GHRedirectHooksSafari8ExternalURL, Application = safariApplication);
        }

        // Safari 8 uses TabDocumentWK2 for WebKit navigation policy.
        Class tabDocumentWK2Class = objc_getClass("TabDocumentWK2");
        Class safariDocumentClass = tabDocumentWK2Class ?: objc_getClass("TabDocument");

        // The address bar starts a user-driven document load before WebKit classifies it.
        if (class_getInstanceMethod(safariDocumentClass, @selector(loadURL:userDriven:))) {
            %init(GHRedirectHooksSafari8LoadURL, TabDocumentWK2 = safariDocumentClass);
        }
        Method internalLoad = class_getInstanceMethod(safariDocumentClass, @selector(_loadURLInternal:userDriven:));
        if (internalLoad) {
            char returnType[16] = {0};
            method_getReturnType(internalLoad, returnType, sizeof(returnType));
            if (returnType[0] == 'v') {
                %init(GHRedirectHooksSafari8InternalLoadURL, TabDocumentWK2 = safariDocumentClass);
            } else if (returnType[0] == '@') {
                %init(GHRedirectHooksSafari8InternalLoadURLReturningObject, TabDocumentWK2 = safariDocumentClass);
            }
        }

        if (class_getInstanceMethod(tabDocumentWK2Class, @selector(webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:))) {
            %init(GHRedirectHooksSafari8NewTab, TabDocumentWK2 = tabDocumentWK2Class);
        }
        if (class_getInstanceMethod(tabDocumentWK2Class, @selector(webView:decidePolicyForNavigationAction:decisionHandler:))) {
            %init(GHRedirectHooksSafari8, TabDocumentWK2 = tabDocumentWK2Class);
        }
        return;
    }

    Class tabDocumentClass = objc_getClass("TabDocument");
    if (tabDocumentClass == Nil) return;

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
