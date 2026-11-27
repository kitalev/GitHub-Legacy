#import "ReadmeViewController.h"
#import "GHJSONSerialization.h"
#import "AppDelegate.h"
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHMarkdownRenderer.h"
#import "GHLegacySVGURLProtocol.h"
#import "GHAPIClient.h"
#import "GHLocalization.h"
#import "CommitDetailViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "IssueDetailViewController.h"
#import "IssueListViewController.h"
#import "PullRequestDetailViewController.h"
#import "PullRequestListViewController.h"
#import "CommitHistoryViewController.h"
#import "ForkListViewController.h"
#import "RepoDetailViewController.h"
#import "RepoOverviewViewController.h"
#import <string.h>
#import "GHCompat.h"
#import "GHLegacyRefreshControl.h"

static NSString * const kGHFindScript =
    @"(function(q){"
     "var old=document.querySelectorAll('span.gh-find');"
     "for(var i=0;i<old.length;i++){var s=old[i];var p=s.parentNode;if(!p)continue;p.replaceChild(document.createTextNode(s.textContent),s);p.normalize();}"
     "window.__ghFind=[];window.__ghFindIndex=-1;"
     "if(!document.getElementById('gh-find-style')){var st=document.createElement('style');st.id='gh-find-style';"
     "st.textContent='span.gh-find{background:rgba(255,212,0,0.45);-webkit-border-radius:2px;border-radius:2px;}span.gh-find.gh-cur{background:#ff9632;color:#000;}';"
     "(document.head||document.body).appendChild(st);}"
     "if(!q||!document.body)return '0';"
     "var lq=q.toLowerCase();var nodes=[];"
     "var w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT,null,false);var n;"
     "while((n=w.nextNode())){var pn=n.parentNode?n.parentNode.nodeName:'';if(pn=='SCRIPT'||pn=='STYLE')continue;"
     "var skip=false;for(var up=n.parentNode;up&&up.className!==undefined;up=up.parentNode){var cn=String(up.className);"
     "if(cn.indexOf('code-gutter')>=0||cn.indexOf('show-more')>=0){skip=true;break;}}if(skip)continue;"
     "if(n.nodeValue.toLowerCase().indexOf(lq)>=0)nodes.push(n);}"
     "for(var j=0;j<nodes.length;j++){var node=nodes[j];var t=node.nodeValue;var l=t.toLowerCase();var f=document.createDocumentFragment();var pos=0,idx;"
     "while((idx=l.indexOf(lq,pos))>=0){if(idx>pos)f.appendChild(document.createTextNode(t.substring(pos,idx)));"
     "var sp=document.createElement('span');sp.className='gh-find';sp.appendChild(document.createTextNode(t.substr(idx,q.length)));"
     "f.appendChild(sp);window.__ghFind.push(sp);pos=idx+q.length;}"
     "if(pos<t.length)f.appendChild(document.createTextNode(t.substring(pos)));node.parentNode.replaceChild(f,node);}"
     "return String(window.__ghFind.length);"
     "})(%@[0])";

static NSString * const kGHFindStepScript =
    @"(function(d){try{var a=window.__ghFind||[];if(!a.length)return '';var i=window.__ghFindIndex;"
     "if(i>=0&&a[i])a[i].className='gh-find';i=(i+d+a.length)%%a.length;window.__ghFindIndex=i;var e=a[i];"
     "var ch=e.parentNode;while(ch&&ch.nodeType==1){if(/(^| )more-rows( |$)/.test(ch.className||'')&&ch.style.display=='none')break;ch=ch.parentNode;}"
     "if(ch&&ch.nodeType==1){var k=parseInt(String(ch.id||'').replace('code-chunk-',''),10)||0;"
     "var tr=e;while(tr&&tr.nodeName!='TR')tr=tr.parentNode;var rows=ch.getElementsByTagName('tr');var ri=0;"
     "for(var r=0;r<rows.length;r++){if(rows[r]==tr){ri=r;break;}}"
     "var g=document.getElementById('gutter-chunk-'+k);var ln=g&&g.children[ri]?(g.children[ri].textContent||''):'';"
     "return 'hidden|'+(i+1)+'/'+a.length+'|'+k+'|'+ln;}"
     "e.className='gh-find gh-cur';"
     "var area=e.parentNode;while(area&&area.nodeType==1&&!/(^| )code-area( |$)/.test(area.className||''))area=area.parentNode;"
     "var b=e.getBoundingClientRect();"
     "if(area&&area.nodeType==1){var ab=area.getBoundingClientRect();"
     "if(b.left<ab.left+16||b.right>ab.right-16){area.scrollLeft=Math.max(0,area.scrollLeft+b.left-ab.left-40);b=e.getBoundingClientRect();}}"
     "window.scrollTo(0,Math.max(0,Math.round(window.pageYOffset+b.top-window.innerHeight/3)));"
     "return (i+1)+'/'+a.length;}catch(x){return 'err|'+x;}})(%ld)";

static NSString * const kGHFindRevealScript =
    @"(function(k){var b=document.getElementById('show-more');if(!b||typeof revealNextChunk!='function')return;"
     "for(var guard=0;guard<10000;guard++){var shown=parseInt(b.getAttribute('data-shown'),10)||0;"
     "var total=parseInt(b.getAttribute('data-total'),10)||0;if(shown>=total||(k>0&&shown>=k))break;revealNextChunk();}"
     "})(%ld)";

static const NSInteger kGHFindRevealAlertTag = 7101;

@interface ReadmeViewController () <UIScrollViewDelegate, UISearchBarDelegate, UIAlertViewDelegate, UIActionSheetDelegate>
@property (nonatomic, assign) NSInteger pendingRevealChunk;
@property (nonatomic, strong) UIView *findBar;
@property (nonatomic, strong) UISearchBar *findField;
@property (nonatomic, strong) UILabel *findCountLabel;
@property (nonatomic, strong) UISegmentedControl *findNavigation;
@property (nonatomic, strong) UIWebView *webView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@property (nonatomic, assign) CGPoint scrollOffsetBeforeBackgrounding;
@property (nonatomic, assign) BOOL hasPendingScrollRestore;

@property (nonatomic, assign) BOOL contentUnloadedForBackground;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) GHLegacyRefreshControl *legacyRefreshControl;

@property (nonatomic, assign) BOOL waitingForInitialScrollReveal;

@property (nonatomic, strong) NSMutableArray *pendingJavaScript;
@property (nonatomic, assign) BOOL webViewDidFinishLoading;
@property (nonatomic, assign) CGFloat viewportWidth;
@end

@implementation ReadmeViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    if (self.title.length == 0) {
        self.title = @"README";
    }
    self.view.backgroundColor = GHBackgroundColor();

    [self installWebView];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    self.spinner.hidesWhenStopped = YES;
    UIBarButtonItem *findItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSearch
                                                                              target:self
                                                                              action:@selector(toggleFindBar)];
    NSMutableArray *rightItems = [NSMutableArray arrayWithObject:findItem];
    if (self.rawText != nil) {
        [rightItems addObject:[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                                                                            target:self
                                                                            action:@selector(showFileActions)]];
    }
    [rightItems addObject:[[UIBarButtonItem alloc] initWithCustomView:self.spinner]];
    self.navigationItem.rightBarButtonItems = rightItems;
    [self.spinner startAnimating];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleAppDidEnterBackground)
                                                  name:kGHAppDidEnterBackgroundNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleAppWillEnterForeground)
                                                  name:kGHAppWillEnterForegroundNotification
                                                object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleThemeDidChange)
                                                  name:kGHThemeDidChangeNotification
                                                object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(handleLanguageDidChange)
                                                  name:kGHLanguageDidChangeNotification
                                                object:nil];

    self.webViewDidFinishLoading = NO;
    [self.webView loadHTMLString:self.html ?: @"" baseURL:self.baseURL];
}

- (void)showFileActions {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil
                                                       delegate:self
                                              cancelButtonTitle:GHL(@"Отмена")
                                         destructiveButtonTitle:nil
                                              otherButtonTitles:GHL(@"Скопировать"), nil];
    if (self.tabBarController.tabBar) {
        [sheet showFromTabBar:self.tabBarController.tabBar];
    } else {
        [sheet showInView:self.view];
    }
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == actionSheet.cancelButtonIndex || self.rawText == nil) return;
    [UIPasteboard generalPasteboard].string = self.rawText;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Скопировано")
                                                    message:nil
                                                   delegate:nil
                                          cancelButtonTitle:@"OK"
                                          otherButtonTitles:nil];
    [alert show];
}

- (void)installWebView {
    if (self.webView != nil) return;

    self.webView = [[UIWebView alloc] initWithFrame:self.view.bounds];
    self.webView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.webView.delegate = self;
    self.webView.dataDetectorTypes = UIDataDetectorTypeNone;

    self.webView.opaque = NO;
    self.webView.backgroundColor = GHWebViewBackgroundColor();

    self.webView.scalesPageToFit = NO;
    self.webView.scrollView.scrollsToTop = YES;

    self.webView.scrollView.directionalLockEnabled = YES;

    if (self.initialScrollOffset.y > 0) {
        self.waitingForInitialScrollReveal = YES;
        self.webView.hidden = YES;
    }
    [self.view addSubview:self.webView];
    [self layoutFindBar];

    if (self.refreshHandler != nil) {
        if (GHPullToRefreshAvailable()) {
            if (self.refreshControl == nil) {
                self.refreshControl = [[UIRefreshControl alloc] init];
                [self.refreshControl addTarget:self
                                        action:@selector(handlePullToRefresh)
                              forControlEvents:UIControlEventValueChanged];
            }
            [self.webView.scrollView addSubview:self.refreshControl];
        } else if (self.legacyRefreshControl == nil) {
            self.legacyRefreshControl = [GHLegacyRefreshControl gh_attachToScrollView:self.webView.scrollView];
            [self.legacyRefreshControl addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
            self.webView.scrollView.delegate = self;
        }
    }
}

- (void)disableScrollsToTopOnNestedScrollViewsInView:(UIView *)view {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UIScrollView class]]) {
            ((UIScrollView *)subview).scrollsToTop = NO;
        }
        [self disableScrollsToTopOnNestedScrollViewsInView:subview];
    }
}

- (void)refreshScrollsToTopState {
    if (self.webView == nil) return;
    self.webView.scrollView.scrollsToTop = YES;
    [self disableScrollsToTopOnNestedScrollViewsInView:self.webView.scrollView];
}

- (void)destroyWebView {
    if (self.webView == nil) return;

    self.webView.delegate = nil;
    self.webView.scrollView.delegate = nil;
    [self.webView stopLoading];
    self.webViewDidFinishLoading = NO;
    [self.webView loadHTMLString:@"" baseURL:nil];
    [self.legacyRefreshControl removeFromSuperview];
    self.legacyRefreshControl = nil;
    [self.webView removeFromSuperview];
    self.webView = nil;
}

#pragma mark - UIScrollViewDelegate

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [self.legacyRefreshControl gh_scrollViewDidScroll];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    [self.legacyRefreshControl gh_scrollViewDidEndDragging];
}

#pragma mark - Тема

#pragma mark - Find in page

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self layoutFindBar];
}

- (void)layoutFindBar {
    CGRect bounds = self.view.bounds;
    CGFloat barHeight = self.findBar && !self.findBar.hidden ? 44 : 0;
    if (self.findBar) {
        self.findBar.frame = CGRectMake(0, 0, bounds.size.width, 44);
        CGFloat navWidth = 76;
        CGFloat countWidth = 52;
        self.findNavigation.frame = CGRectMake(bounds.size.width - navWidth - 6, 6, navWidth, 32);
        self.findCountLabel.frame = CGRectMake(bounds.size.width - navWidth - 6 - countWidth, 0, countWidth - 4, 44);
        self.findField.frame = CGRectMake(0, 0, bounds.size.width - navWidth - 6 - countWidth, 44);
    }
    self.webView.frame = CGRectMake(0, barHeight, bounds.size.width, bounds.size.height - barHeight);
    [self updateViewportWidthIfNeeded];
}

- (void)updateViewportWidthIfNeeded {
    if (self.webView == nil || !self.webViewDidFinishLoading) return;
    CGFloat width = floor(self.webView.bounds.size.width);
    if (width <= 0 || fabs(width - self.viewportWidth) < 0.5) return;
    self.viewportWidth = width;

    NSString *js = [NSString stringWithFormat:
        @"(function(){var m=document.querySelector('meta[name=viewport]');"
         "if(!m){m=document.createElement('meta');m.name='viewport';document.head.appendChild(m);}"
         "m.setAttribute('content','width=%.0f, initial-scale=1.0, maximum-scale=1.0, user-scalable=no');"
         "document.body.style.display='none';document.body.offsetHeight;document.body.style.display='';})();",
        width];
    [self.webView stringByEvaluatingJavaScriptFromString:js];
    UIScrollView *scrollView = self.webView.scrollView;
    if ([scrollView respondsToSelector:@selector(setZoomScale:)] && scrollView.zoomScale != 1.0) {
        scrollView.zoomScale = 1.0;
    }
    CGFloat maxOffsetX = MAX(0.0, scrollView.contentSize.width - scrollView.bounds.size.width);
    if (scrollView.contentOffset.x > maxOffsetX) {
        scrollView.contentOffset = CGPointMake(maxOffsetX, scrollView.contentOffset.y);
    }
}

- (void)buildFindBar {
    self.findBar = [[UIView alloc] init];
    self.findBar.hidden = YES;

    self.findField = [[UISearchBar alloc] init];
    self.findField.delegate = self;
    self.findField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.findField.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.findBar addSubview:self.findField];

    self.findCountLabel = [[UILabel alloc] init];
    self.findCountLabel.backgroundColor = [UIColor clearColor];
    self.findCountLabel.font = [UIFont systemFontOfSize:13];
    self.findCountLabel.textAlignment = NSTextAlignmentRight;
    self.findCountLabel.adjustsFontSizeToFitWidth = YES;
    [self.findBar addSubview:self.findCountLabel];

    self.findNavigation = [[UISegmentedControl alloc] initWithItems:@[@"\u25B2", @"\u25BC"]];
    self.findNavigation.segmentedControlStyle = UISegmentedControlStylePlain;
    self.findNavigation.momentary = YES;
    [self.findNavigation addTarget:self action:@selector(findNavigationChanged) forControlEvents:UIControlEventValueChanged];
    [self.findBar addSubview:self.findNavigation];

    [self.view addSubview:self.findBar];
    [self applyFindBarTheme];
}

- (void)applyFindBarTheme {
    if (!self.findBar) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    self.findBar.backgroundColor = GHBackgroundColor();
    self.findField.barStyle = dark ? UIBarStyleBlack : UIBarStyleDefault;
    self.findField.tintColor = GHTintColor();
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0);
    [GHBackgroundColor() setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    self.findField.backgroundImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    self.findField.placeholder = GHL(@"Найти в тексте");
    self.findCountLabel.textColor = GHSecondaryTextColor();
    GHStyleSegmentedControl(self.findNavigation);
}

- (void)toggleFindBar {
    if (!self.findBar) [self buildFindBar];
    BOOL show = self.findBar.hidden;
    self.findBar.hidden = !show;
    [self layoutFindBar];
    if (show) {
        [self.findField becomeFirstResponder];
        if (self.findField.text.length > 0) [self runFind];
    } else {
        [self.findField resignFirstResponder];
        [self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:kGHFindScript, @"[\"\"]"]];
        self.findCountLabel.text = nil;
    }
}

- (void)runFind {
    NSString *query = self.findField.text ?: @"";
    NSData *data = [GHJSONSerialization dataWithJSONObject:@[query] options:0 error:nil];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"[\"\"]";
    NSInteger count = [[self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:kGHFindScript, json]] integerValue];
    if (query.length == 0) {
        self.findCountLabel.text = nil;
    } else if (count == 0) {
        self.findCountLabel.text = @"0";
    } else {
        [self stepFind:1];
    }
}

- (void)stepFind:(NSInteger)direction {
    NSString *result = [self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:kGHFindStepScript, (long)direction]];
    if (result.length == 0) return;
    if ([result hasPrefix:@"err|"]) {
        self.findCountLabel.text = @"!";
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка поиска")
                                                         message:[result substringFromIndex:4]
                                                        delegate:nil
                                               cancelButtonTitle:@"OK"
                                               otherButtonTitles:nil];
        [alert show];
        return;
    }
    if (![result hasPrefix:@"hidden|"]) {
        self.findCountLabel.text = result;
        return;
    }
    NSArray *parts = [result componentsSeparatedByString:@"|"];
    if (parts.count < 4) return;
    self.findCountLabel.text = parts[1];
    self.pendingRevealChunk = [parts[2] integerValue];
    NSString *line = parts[3];
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Совпадение в скрытой части файла")
                                                     message:[NSString stringWithFormat:GHL(@"Строка %@ ещё не показана. Длинные файлы открываются частями по 300 строк, чтобы не тормозить. Раскрыть?"), line]
                                                    delegate:self
                                           cancelButtonTitle:GHL(@"Отмена")
                                           otherButtonTitles:GHL(@"До этой строки"), GHL(@"Весь файл"), nil];
    alert.tag = kGHFindRevealAlertTag;
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (alertView.tag != kGHFindRevealAlertTag || buttonIndex == alertView.cancelButtonIndex) return;
    NSInteger target = buttonIndex == alertView.firstOtherButtonIndex ? self.pendingRevealChunk : 0;
    [self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:kGHFindRevealScript, (long)target]];
    [self stepFind:0];
}

- (void)findNavigationChanged {
    NSInteger index = self.findNavigation.selectedSegmentIndex;
    self.findNavigation.selectedSegmentIndex = UISegmentedControlNoSegment;
    [self.findField resignFirstResponder];
    [self stepFind:index == 0 ? -1 : 1];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runFind) object:nil];
    [self performSelector:@selector(runFind) withObject:nil afterDelay:0.35];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runFind) object:nil];
    if ([self.webView stringByEvaluatingJavaScriptFromString:@"String((window.__ghFind||[]).length)"].integerValue == 0) {
        [self runFind];
    } else {
        [self stepFind:1];
    }
}

- (void)handleThemeDidChange {
    [self applyFindBarTheme];
    self.view.backgroundColor = GHBackgroundColor();
    self.webView.backgroundColor = GHWebViewBackgroundColor();

    BOOL isDark = [GHThemeManager sharedManager].darkModeEnabled;
    NSString *js = [GHMarkdownRenderer themeToggleScriptForDarkModeEnabled:isDark];
    [self.webView stringByEvaluatingJavaScriptFromString:js];
}

#pragma mark - Язык

- (void)handleLanguageDidChange {
    self.findField.placeholder = GHL(@"Найти в тексте");

    if (self.titleTranslationKey.length > 0) {
        self.title = GHL(self.titleTranslationKey);
    }

    if (self.codeViewerChunkLineCounts.count == 0) return;

    NSMutableArray *labels = [NSMutableArray array];
    for (NSNumber *countNumber in self.codeViewerChunkLineCounts) {
        NSInteger length = countNumber.integerValue;
        NSString *label = [NSString stringWithFormat:GHL(@"Показать ещё %ld %@"),
                            (long)length, [ReadmeViewController showMoreLinesWordForCount:length]];
        [labels addObject:label];
    }
    NSString *labelsJoined = [labels componentsJoinedByString:@"|"];

    NSString *js = [NSString stringWithFormat:
        @"(function(){"
         "var btn=document.getElementById('show-more');"
         "if(!btn)return;"

         "btn.setAttribute('data-labels','%@');"
         "var shown=parseInt(btn.getAttribute('data-shown'),10)||0;"
         "var labels=btn.getAttribute('data-labels').split('|');"
         "if(labels[shown])btn.innerHTML=labels[shown];"
         "})();",
        [ReadmeViewController escapeForSingleQuotedJavaScriptStringInReadme:labelsJoined]];
    [self evaluateJavaScript:js];
}

+ (NSString *)showMoreLinesWordForCount:(NSInteger)count {
    NSInteger mod100 = count % 100;
    NSInteger mod10 = count % 10;
    if (mod100 >= 11 && mod100 <= 14) return GHL(@"строк");
    if (mod10 == 1) return GHL(@"строку");
    if (mod10 >= 2 && mod10 <= 4) return GHL(@"строки");
    return GHL(@"строк");
}

+ (NSString *)escapeForSingleQuotedJavaScriptStringInReadme:(NSString *)text {
    NSString *escaped = text ?: @"";
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"];
    return escaped;
}

#pragma mark - Фон/жизненный цикл

- (void)handleAppDidEnterBackground {
    if (self.html.length == 0) return;

    self.scrollOffsetBeforeBackgrounding = self.webView.scrollView.contentOffset;
    self.contentUnloadedForBackground = YES;

    if (!self.openedFromProfile && self.ownerLogin.length > 0 && self.repoName.length > 0) {

        NSString *cachePath = [self cachedReadmeHTMLPath];
        BOOL htmlCached = NO;
        if (self.html.length > 0 && cachePath.length > 0) {
            htmlCached = [self.html writeToFile:cachePath
                                     atomically:YES
                                       encoding:NSUTF8StringEncoding
                                          error:NULL];
        }

        NSMutableDictionary *state = [NSMutableDictionary dictionaryWithDictionary:@{
            @"ownerLogin": self.ownerLogin,
            @"repoName": self.repoName,
            @"scrollY": @(self.scrollOffsetBeforeBackgrounding.y),
            @"savedAt": @([NSDate timeIntervalSinceReferenceDate])
        }];
        if (htmlCached) {
            state[@"htmlPath"] = cachePath;
            if (self.baseURL.absoluteString.length > 0) {
                state[@"baseURL"] = self.baseURL.absoluteString;
            }
        }
        [[NSUserDefaults standardUserDefaults] setObject:state forKey:kGHOpenReadmeStateKey];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }

    [self destroyWebView];
}

- (NSString *)cachedReadmeHTMLPath {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *caches = paths.firstObject;
    if (caches.length == 0) return nil;
    return [caches stringByAppendingPathComponent:@"gh_restore_readme.html"];
}

- (void)handleAppWillEnterForeground {
    if (!self.contentUnloadedForBackground) return;

    if (!self.isViewLoaded || !self.view.window) return;

    [self reloadContentAfterBackgroundUnload];
}

- (void)reloadContentAfterBackgroundUnload {
    self.contentUnloadedForBackground = NO;

    [self installWebView];
    if (self.html.length == 0) return;
    self.hasPendingScrollRestore = YES;
    self.webViewDidFinishLoading = NO;
    [self.webView loadHTMLString:self.html baseURL:self.baseURL];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    if (self.contentUnloadedForBackground) {
        [self reloadContentAfterBackgroundUnload];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];

    if (self.isMovingFromParentViewController) {
        self.webView.delegate = nil;
        self.webView.scrollView.delegate = nil;
        [self.webView stopLoading];
        self.webViewDidFinishLoading = NO;
        [self.webView loadHTMLString:@"" baseURL:nil];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - UIWebViewDelegate

- (void)webViewDidFinishLoad:(UIWebView *)webView {
    [self.spinner stopAnimating];

    self.webViewDidFinishLoading = YES;
    self.viewportWidth = 0;
    [self updateViewportWidthIfNeeded];
    [self flushPendingJavaScript];

    self.webView.scrollView.scrollsToTop = YES;

    [self refreshScrollsToTopState];
    __weak typeof(self) weakSelfScroll = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelfScroll refreshScrollsToTopState];
    });

    [self handleThemeDidChange];
    if (self.openedFromProfile) [GHLegacySVGURLProtocol updateBitmapOverlaysInWebView:webView];

    if (self.hasPendingScrollRestore) {
        self.hasPendingScrollRestore = NO;
        [self applyScrollOffsetWithRetries:self.scrollOffsetBeforeBackgrounding attempt:0];
    }

    if (self.initialScrollOffset.y > 0) {
        CGPoint initialOffset = self.initialScrollOffset;
        self.initialScrollOffset = CGPointZero;
        [self applyScrollOffsetWithRetries:initialOffset attempt:0];
    } else if (self.waitingForInitialScrollReveal) {

        [self revealWebViewAfterInitialScroll];
    }
}

- (void)applyScrollOffsetWithRetries:(CGPoint)offset attempt:(NSInteger)attempt {
    if (self.webView == nil) return;

    UIScrollView *scrollView = self.webView.scrollView;
    CGFloat maxOffsetY = MAX(0.0, scrollView.contentSize.height - scrollView.bounds.size.height);
    CGPoint target = CGPointMake(offset.x, MIN(offset.y, maxOffsetY));
    [scrollView setContentOffset:target animated:NO];

    BOOL reachedTarget = (fabs(scrollView.contentOffset.y - offset.y) < 1.0);
    static const NSInteger kMaxScrollRestoreAttempts = 8;

    if (!reachedTarget && attempt < kMaxScrollRestoreAttempts) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf applyScrollOffsetWithRetries:offset attempt:(attempt + 1)];
        });
        return;
    }

    [self revealWebViewAfterInitialScroll];
}

- (void)revealWebViewAfterInitialScroll {
    if (!self.waitingForInitialScrollReveal) return;
    self.waitingForInitialScrollReveal = NO;
    self.webView.alpha = 0.0;
    self.webView.hidden = NO;
    [UIView animateWithDuration:0.15 animations:^{
        self.webView.alpha = 1.0;
    }];
}

- (void)handlePullToRefresh {
    if (self.refreshHandler == nil) {
        [self.refreshControl endRefreshing];
        [self.legacyRefreshControl endRefreshing];
        return;
    }

    CGPoint offset = self.webView.scrollView.contentOffset;

    __weak typeof(self) weakSelf = self;
    self.refreshHandler(^(NSString *freshHTML) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;

        [strongSelf.refreshControl endRefreshing];
        [strongSelf.legacyRefreshControl endRefreshing];
        if (freshHTML.length == 0) return;

        strongSelf.html = freshHTML;
        strongSelf.scrollOffsetBeforeBackgrounding = offset;
        strongSelf.hasPendingScrollRestore = YES;
        strongSelf.webViewDidFinishLoading = NO;
        [strongSelf.webView loadHTMLString:freshHTML baseURL:strongSelf.baseURL];
    });
}

- (void)webView:(UIWebView *)webView didFailLoadWithError:(NSError *)error {
    [self.spinner stopAnimating];
}

- (BOOL)webView:(UIWebView *)webView
    shouldStartLoadWithRequest:(NSURLRequest *)request
                navigationType:(UIWebViewNavigationType)navigationType {

    if ([request.URL.scheme isEqualToString:@"app"]) {
        if (self.openedFromProfile && [request.URL.host isEqualToString:@"readme-img-loaded"]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (webView == self.webView) [GHLegacySVGURLProtocol updateBitmapOverlaysInWebView:webView];
            });
        }
        return NO;
    }

    if (navigationType == UIWebViewNavigationTypeLinkClicked) {

        if ([self scrollToAnchorFromURLIfNeeded:request.URL]) {
            return NO;
        }

        NSString *owner, *repo, *sha;
        if ([CommitDetailViewController commitInfoFromURL:request.URL ownerLogin:&owner repoName:&repo sha:&sha]) {
            CommitDetailViewController *detailVC = [[CommitDetailViewController alloc] init];
            detailVC.ownerLogin = owner;
            detailVC.repoName = repo;
            detailVC.sha = sha;
            [self.navigationController pushViewController:detailVC animated:YES];
            return NO;
        }

        NSString *issueOwner, *issueRepo;
        NSInteger issueNumber = 0;
        if ([IssueListViewController issueNumberFromURL:request.URL ownerLogin:&issueOwner repoName:&issueRepo number:&issueNumber]) {
            [IssueDetailViewController pushIssueNumber:issueNumber ownerLogin:issueOwner repoName:issueRepo fromViewController:self];
            return NO;
        }

        NSString *issueListOwner, *issueListRepo;
        if ([IssueListViewController issueListInfoFromURL:request.URL ownerLogin:&issueListOwner repoName:&issueListRepo]) {
            IssueListViewController *listVC = [[IssueListViewController alloc] init];
            listVC.ownerLogin = issueListOwner;
            listVC.repoName = issueListRepo;
            [self.navigationController pushViewController:listVC animated:YES];
            return NO;
        }

        NSString *latestOwner, *latestRepo;
        if ([RepoDetailViewController latestReleaseInfoFromURL:request.URL ownerLogin:&latestOwner repoName:&latestRepo]) {
            [RepoDetailViewController pushLatestReleaseForOwnerLogin:latestOwner repoName:latestRepo fromViewController:self];
            return NO;
        }

        NSString *tagOwner, *tagRepo, *tagName;
        if ([RepoDetailViewController releaseByTagInfoFromURL:request.URL ownerLogin:&tagOwner repoName:&tagRepo tag:&tagName]) {
            [RepoDetailViewController pushReleaseForOwnerLogin:tagOwner repoName:tagRepo tag:tagName fromViewController:self];
            return NO;
        }

        NSString *releaseOwner, *releaseRepo;
        if ([RepoDetailViewController releaseListInfoFromURL:request.URL ownerLogin:&releaseOwner repoName:&releaseRepo]) {
            RepoDetailViewController *releasesVC = [[RepoDetailViewController alloc] init];
            releasesVC.ownerLogin = releaseOwner;
            releasesVC.repoName = releaseRepo;

            releasesVC.title = GHL(@"Релизы");
            [self.navigationController pushViewController:releasesVC animated:YES];
            return NO;
        }

        NSString *pullOwner, *pullRepo;
        NSInteger pullNumber = 0;
        if ([PullRequestDetailViewController pullRequestNumberFromURL:request.URL ownerLogin:&pullOwner repoName:&pullRepo number:&pullNumber]) {
            [PullRequestDetailViewController pushPullRequestNumber:pullNumber ownerLogin:pullOwner repoName:pullRepo fromViewController:self];
            return NO;
        }

        NSString *pullListOwner, *pullListRepo;
        if ([PullRequestListViewController pullRequestListInfoFromURL:request.URL ownerLogin:&pullListOwner repoName:&pullListRepo]) {
            PullRequestListViewController *listVC = [[PullRequestListViewController alloc] init];
            listVC.ownerLogin = pullListOwner;
            listVC.repoName = pullListRepo;
            [self.navigationController pushViewController:listVC animated:YES];
            return NO;
        }

        NSString *commitsOwner, *commitsRepo;
        if ([CommitHistoryViewController commitHistoryInfoFromURL:request.URL ownerLogin:&commitsOwner repoName:&commitsRepo]) {
            CommitHistoryViewController *historyVC = [[CommitHistoryViewController alloc] init];
            historyVC.ownerLogin = commitsOwner;
            historyVC.repoName = commitsRepo;
            [self.navigationController pushViewController:historyVC animated:YES];
            return NO;
        }

        NSString *forksOwner, *forksRepo;
        if ([ForkListViewController forkListInfoFromURL:request.URL ownerLogin:&forksOwner repoName:&forksRepo]) {
            ForkListViewController *forksVC = [[ForkListViewController alloc] init];
            forksVC.ownerLogin = forksOwner;
            forksVC.repoName = forksRepo;
            [self.navigationController pushViewController:forksVC animated:YES];
            return NO;
        }

        NSString *fileOwner, *fileRepo, *filePath;
        if ([ReadmeViewController repoTextFileInfoFromURL:request.URL
                                                  ownerLogin:&fileOwner
                                                    repoName:&fileRepo
                                                        path:&filePath]) {
            [ReadmeViewController openRepoFileAtPath:filePath
                                            ownerLogin:fileOwner
                                              repoName:fileRepo
                                    fromViewController:self
                                           fallbackURL:request.URL];
            return NO;
        }

        NSString *rootRelativeFileName;
        if (self.ownerLogin.length > 0 && self.repoName.length > 0 &&
            [ReadmeViewController rootRelativeRawFileNameFromURL:request.URL
                                                          fileName:&rootRelativeFileName]) {
            NSString *rawURLString = [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/HEAD/%@",
                                       self.ownerLogin, self.repoName, rootRelativeFileName];
            [ReadmeViewController openRepoFileAtPath:rootRelativeFileName
                                            ownerLogin:self.ownerLogin
                                              repoName:self.repoName
                                    fromViewController:self
                                           fallbackURL:[NSURL URLWithString:rawURLString]];
            return NO;
        }

        NSString *linkedOwner, *linkedRepo;
        if ([RepoOverviewViewController repoOverviewInfoFromURL:request.URL
                                                        ownerLogin:&linkedOwner
                                                          repoName:&linkedRepo]) {
            [RepoOverviewViewController pushRepoOverviewForOwnerLogin:linkedOwner
                                                               repoName:linkedRepo
                                                     fromViewController:self];
            return NO;
        }

        [[UIApplication sharedApplication] openURL:request.URL];
        return NO;
    }

    return YES;
}

#pragma mark - Ссылки на другой markdown/текстовый файл этого же репозитория

+ (BOOL)repoTextFileInfoFromURL:(NSURL *)url
                       ownerLogin:(NSString **)ownerLogin
                         repoName:(NSString **)repoName
                             path:(NSString **)path {
    if (url == nil) return NO;

    static NSRegularExpression *blobRegex = nil;
    static NSRegularExpression *rawRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blobRegex = [NSRegularExpression regularExpressionWithPattern:
            @"^https?://(?:www\\.)?github\\.com/([^/]+)/([^/]+)/(?:blob|raw)/[^/]+/([^?#]+)"
                                                                options:NSRegularExpressionCaseInsensitive
                                                                  error:nil];
        rawRegex = [NSRegularExpression regularExpressionWithPattern:
            @"^https?://raw\\.githubusercontent\\.com/([^/]+)/([^/]+)/[^/]+/([^?#]+)"
                                                                options:NSRegularExpressionCaseInsensitive
                                                                  error:nil];
    });

    NSString *urlString = url.absoluteString;
    NSTextCheckingResult *match = [blobRegex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
    if (match == nil) {
        match = [rawRegex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
    }
    if (match == nil) return NO;

    NSString *matchedPath = [urlString substringWithRange:[match rangeAtIndex:3]];

    NSString *decodedPath = [matchedPath stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: matchedPath;

    NSString *extension = [decodedPath.pathExtension lowercaseString];
    NSSet *allowedExtensions = [NSSet setWithObjects:@"md", @"markdown", @"mdown", @"mkd", @"txt", @"rst", nil];

    NSString *lastComponent = decodedPath.lastPathComponent.lowercaseString;
    BOOL looksLikePlainTextFile = [lastComponent isEqualToString:@"readme"] ||
                                    [lastComponent isEqualToString:@"license"] ||
                                    [lastComponent isEqualToString:@"changelog"] ||
                                    [lastComponent isEqualToString:@"contributing"];
    if (![allowedExtensions containsObject:extension] && !looksLikePlainTextFile) {
        return NO;
    }

    if (ownerLogin != NULL) *ownerLogin = [urlString substringWithRange:[match rangeAtIndex:1]];
    if (repoName != NULL) *repoName = [urlString substringWithRange:[match rangeAtIndex:2]];
    if (path != NULL) *path = decodedPath;
    return YES;
}

- (BOOL)scrollToAnchorFromURLIfNeeded:(NSURL *)url {
    NSString *fragment = url.fragment;
    if (fragment.length == 0) return NO;

    NSString *base = self.baseURL.absoluteString ?: @"";
    NSString *target = url.absoluteString ?: @"";
    NSRange hashRange = [target rangeOfString:@"#" options:NSBackwardsSearch];
    NSString *targetWithoutFragment = hashRange.location != NSNotFound
        ? [target substringToIndex:hashRange.location]
        : target;

    BOOL sameDocument = (targetWithoutFragment.length == 0)
        || [targetWithoutFragment isEqualToString:base]
        || [base hasPrefix:targetWithoutFragment]
        || [targetWithoutFragment hasPrefix:base];
    if (!sameDocument) return NO;

    NSString *decoded = [fragment stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: fragment;
    NSString *escaped = [decoded stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];

    NSString *js = [NSString stringWithFormat:
        @"(function(){var e=document.getElementById('%@');"
         "if(!e){var l=document.getElementsByName('%@');e=l&&l.length?l[0]:null;}"
         "if(!e)return -1;var y=0;while(e){y+=e.offsetTop;e=e.offsetParent;}return y;})()",
        escaped, escaped];

    NSString *result = [self.webView stringByEvaluatingJavaScriptFromString:js];
    if (result.length == 0) return NO;

    CGFloat y = (CGFloat)[result doubleValue];
    if (y < 0) return NO;

    UIScrollView *scrollView = self.webView.scrollView;
    CGFloat maxOffsetY = MAX(0.0, scrollView.contentSize.height - scrollView.bounds.size.height);
    [scrollView setContentOffset:CGPointMake(0, MIN(y, maxOffsetY)) animated:YES];
    return YES;
}

+ (BOOL)rootRelativeRawFileNameFromURL:(NSURL *)url fileName:(NSString **)fileName {
    if (url == nil) return NO;
    if (![url.host.lowercaseString isEqualToString:@"raw.githubusercontent.com"]) return NO;

    NSString *path = url.path;
    if (path.length <= 1) return NO;

    NSString *withoutLeadingSlash = [path substringFromIndex:1];

    if ([withoutLeadingSlash rangeOfString:@"/"].location != NSNotFound) return NO;

    NSString *decoded = [withoutLeadingSlash stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: withoutLeadingSlash;

    NSString *extension = decoded.pathExtension.lowercaseString;
    NSSet *allowedExtensions = [NSSet setWithObjects:@"md", @"markdown", @"mdown", @"mkd", @"txt", @"rst", nil];
    NSString *lowercaseName = decoded.lowercaseString;
    BOOL looksLikePlainTextFile = [lowercaseName isEqualToString:@"readme"] ||
                                    [lowercaseName isEqualToString:@"license"] ||
                                    [lowercaseName isEqualToString:@"changelog"] ||
                                    [lowercaseName isEqualToString:@"contributing"];
    if (![allowedExtensions containsObject:extension] && !looksLikePlainTextFile) return NO;

    if (fileName != NULL) *fileName = decoded;
    return YES;
}

+ (void)openRepoFileAtPath:(NSString *)path
                  ownerLogin:(NSString *)ownerLogin
                    repoName:(NSString *)repoName
          fromViewController:(UIViewController *)fromViewController
                 fallbackURL:(NSURL *)fallbackURL {
    __weak UIViewController *weakFromVC = fromViewController;

    void (^openInSafari)(void) = ^{
        __strong UIViewController *strongFromVC = weakFromVC;
        if (fallbackURL != nil && strongFromVC != nil) {
            [[UIApplication sharedApplication] openURL:fallbackURL];
        }
    };

    [[GHAPIClient sharedClient] fileForOwner:ownerLogin
                                        repo:repoName
                                        path:path
                                  completion:^(id jsonObject, NSError *error) {
        __strong UIViewController *strongFromVC = weakFromVC;
        if (!strongFromVC) return;

        NSDictionary *fileDict = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject : nil;
        id contentValue = fileDict[@"content"];
        NSString *base64Content = [contentValue isKindOfClass:[NSString class]] ? contentValue : nil;

        if (error || base64Content.length == 0) {
            openInSafari();
            return;
        }

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSData *decodedData = [self dataFromBase64String:base64Content];
            NSString *markdownText = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];

            if (markdownText.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    openInSafari();
                });
                return;
            }

            markdownText = [markdownText stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
            markdownText = [markdownText stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];

            NSString *bodyHTML = [GHMarkdownRenderer bodyHTMLFromMarkdown:markdownText
                                                                  repoOwner:ownerLogin
                                                                   repoName:repoName];
            bodyHTML = [GHMarkdownRenderer inlineUserAttachmentImagesInHTML:bodyHTML
                                                                    ownerLogin:ownerLogin
                                                                      repoName:repoName];
            NSString *fullHTML = [GHMarkdownRenderer htmlDocumentWrappingBody:bodyHTML];

            dispatch_async(dispatch_get_main_queue(), ^{
                __strong UIViewController *strongFromVC2 = weakFromVC;
                if (!strongFromVC2) return;

                NSString *directoryPath = path.stringByDeletingLastPathComponent;
                NSString *baseURLString = directoryPath.length > 0
                    ? [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/HEAD/%@/", ownerLogin, repoName, directoryPath]
                    : [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/HEAD/", ownerLogin, repoName];
                NSURL *rawBaseURL = [NSURL URLWithString:baseURLString];

                ReadmeViewController *readmeVC = [[ReadmeViewController alloc] init];
                readmeVC.html = fullHTML;
                readmeVC.baseURL = rawBaseURL;
                readmeVC.ownerLogin = ownerLogin;
                readmeVC.repoName = repoName;
                readmeVC.title = path.lastPathComponent;
                [strongFromVC2.navigationController pushViewController:readmeVC animated:YES];
            });
        });
    }];
}

+ (NSData *)dataFromBase64String:(NSString *)base64String {
    static const char table[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    static char reverseTable[128];
    static BOOL tableBuilt = NO;

    if (!tableBuilt) {
        memset(reverseTable, -1, sizeof(reverseTable));
        for (int i = 0; i < 64; i++) {
            reverseTable[(unsigned char)table[i]] = i;
        }
        tableBuilt = YES;
    }

    const char *input = [base64String cStringUsingEncoding:NSASCIIStringEncoding];
    if (!input) return nil;

    NSUInteger inputLength = strlen(input);
    NSMutableData *output = [NSMutableData dataWithCapacity:(inputLength * 3) / 4];

    int buffer = 0;
    int bitsCollected = 0;

    for (NSUInteger i = 0; i < inputLength; i++) {
        unsigned char c = (unsigned char)input[i];
        if (c >= 128 || reverseTable[c] == -1) {
            continue;
        }

        buffer = (buffer << 6) | reverseTable[c];
        bitsCollected += 6;

        if (bitsCollected >= 8) {
            bitsCollected -= 8;
            unsigned char byte = (buffer >> bitsCollected) & 0xFF;
            [output appendBytes:&byte length:1];
        }
    }

    return output;
}

- (void)evaluateJavaScript:(NSString *)js {
    if (js.length == 0) return;

    if (!self.isViewLoaded || !self.webViewDidFinishLoading) {
        if (self.pendingJavaScript == nil) self.pendingJavaScript = [NSMutableArray array];
        [self.pendingJavaScript addObject:js];
        return;
    }

    [self.webView stringByEvaluatingJavaScriptFromString:js];
}

- (void)flushPendingJavaScript {
    if (self.pendingJavaScript.count == 0) return;

    NSArray *queued = [self.pendingJavaScript copy];
    [self.pendingJavaScript removeAllObjects];

    for (NSString *js in queued) {
        [self.webView stringByEvaluatingJavaScriptFromString:js];
    }
}

@end
