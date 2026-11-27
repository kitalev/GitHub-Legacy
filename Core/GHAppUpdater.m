#import "GHAppUpdater.h"
#import "AppDelegate.h"
#import "DownloadManager.h"
#import "GHAPIClient.h"
#import "GHCompat.h"
#import "GHLocalization.h"
#import "ReleaseDetailViewController.h"
#import "GHThemeManager.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const kGHAutomaticUpdates = @"GHAutomaticUpdateChecks";
static NSString * const kGHUpdateOwner = @"kitalev";
static NSString * const kGHUpdateRepo = @"GitHub-Legacy";

static NSString *GHUpdateString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSString *GHInstalledAppVersion(void) {
    return GHUpdateString([[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"]);
}

static NSString *GHUpdateVersion(NSString *value) {
    NSString *version = value.lowercaseString;
    if ([version hasPrefix:@"ios-"]) version = [version substringFromIndex:4];
    if ([version hasPrefix:@"v"]) version = [version substringFromIndex:1];
    NSArray *suffix = [version componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-+"]];
    version = suffix.firstObject;
    NSCharacterSet *nonDigits = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    for (NSString *part in [version componentsSeparatedByString:@"."]) {
        if (part.length == 0 || [part rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return nil;
    }
    return version.length ? version : nil;
}

static BOOL GHUpdateVersionIsNewer(NSString *latest, NSString *current) {
    NSArray *next = [latest componentsSeparatedByString:@"."];
    NSArray *installed = [current componentsSeparatedByString:@"."];
    for (NSUInteger i = 0; i < MAX(next.count, installed.count); i++) {
        long long a = i < next.count ? [next[i] longLongValue] : 0;
        long long b = i < installed.count ? [installed[i] longLongValue] : 0;
        if (a != b) return a > b;
    }
    return NO;
}

static NSDictionary *GHUpdateAsset(NSDictionary *release, NSBundle *bundle) {
    NSString *path = [bundle.bundlePath stringByResolvingSymlinksInPath];
    BOOL debBundle = [bundle.bundleIdentifier isEqualToString:@"com.githublegacy.app"];
    BOOL rootful = debBundle && ([path hasPrefix:@"/Applications/"] || [path hasPrefix:@"/var/stash/"] ||
                                [path hasPrefix:@"/private/var/stash/"]);
    BOOL rootless = debBundle && !rootful && ([bundle.bundlePath hasPrefix:@"/var/jb/"] ||
                    [path hasPrefix:@"/private/preboot/"] || [path hasPrefix:@"/var/jb/"]);
    BOOL ipa = [bundle.bundleIdentifier isEqualToString:@"com.githublegacy.ipa"];
    if (!rootful && !rootless && !ipa) return nil;

    NSArray *assets = [release[@"assets"] isKindOfClass:[NSArray class]] ? release[@"assets"] : nil;
    NSString *prefix = [NSString stringWithFormat:@"/%@/%@/releases/download/", kGHUpdateOwner, kGHUpdateRepo];
    for (id item in assets) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *asset = item;
        NSString *name = GHUpdateString(asset[@"name"]);
        NSString *lower = name.lowercaseString;
        BOOL matches = ipa && [lower hasSuffix:@".ipa"];
        if ([lower hasSuffix:@".deb"]) {
            BOOL packageName = [lower hasPrefix:@"com.githublegacy.app_"];
            matches = (rootful && ([lower rangeOfString:@"_rootful"].location != NSNotFound ||
                                  (packageName && [lower hasSuffix:@"_iphoneos-arm.deb"]))) ||
                      (rootless && ([lower rangeOfString:@"_rootless"].location != NSNotFound ||
                                   (packageName && [lower hasSuffix:@"_iphoneos-arm64.deb"])));
        }
        if (!matches || ![name.lastPathComponent isEqualToString:name]) continue;

        NSURL *url = [NSURL URLWithString:GHUpdateString(asset[@"browser_download_url"])];
        if ([url.scheme.lowercaseString isEqualToString:@"https"] && [url.host.lowercaseString isEqualToString:@"github.com"] &&
            [url.path hasPrefix:prefix] && [url.path.lastPathComponent isEqualToString:name]) return asset;
    }
    return nil;
}

@interface GHAppUpdater () <UIAlertViewDelegate>
@property (nonatomic, assign) BOOL checking;
@property (nonatomic, assign) BOOL downloading;
@property (nonatomic, assign) BOOL didStartAutomaticCheck;
@property (nonatomic, copy) void (^manualCompletion)(void);
@property (nonatomic, strong) UIAlertView *offer;
@property (nonatomic, strong) UIView *downloadOverlay;
@property (nonatomic, strong) UIProgressView *downloadProgress;
@property (nonatomic, strong) NSDictionary *offeredRelease;
@property (nonatomic, strong) NSDictionary *offeredAsset;
@property (nonatomic, copy) NSDictionary *pendingRelease;
@property (nonatomic, copy) NSString *readyPath;
@property (nonatomic, strong) UIDocumentInteractionController *documentController;
@end

@implementation GHAppUpdater

+ (instancetype)sharedUpdater {
    static GHAppUpdater *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[GHAppUpdater alloc] init]; });
    return instance;
}

- (BOOL)automaticChecksEnabled {
    id enabled = [[NSUserDefaults standardUserDefaults] objectForKey:kGHAutomaticUpdates];
    return enabled ? [enabled boolValue] : YES;
}

- (void)setAutomaticChecksEnabled:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kGHAutomaticUpdates];
    if (!enabled) self.pendingRelease = nil;
}

- (UINavigationController *)navigationController {
    AppDelegate *delegate = (AppDelegate *)[UIApplication sharedApplication].delegate;
    return [delegate currentNavigationController];
}

- (BOOL)applicationIsActive {
    UIApplication *application = [UIApplication sharedApplication];
    return ![application respondsToSelector:@selector(applicationState)] || application.applicationState == UIApplicationStateActive;
}

- (void)checkAutomatically {
    if (self.readyPath && [self applicationIsActive]) [self openDownloadedUpdate];
    if (!self.automaticChecksEnabled || self.offer || self.downloading || ![self applicationIsActive]) return;
    if (self.pendingRelease) {
        [self presentRelease:self.pendingRelease];
        return;
    }
    if (self.didStartAutomaticCheck) return;
    self.didStartAutomaticCheck = YES;
    [self checkForUpdates];
}

- (void)checkManuallyWithCompletion:(void (^)(void))completion {
    if (self.offer || self.downloading) {
        if (completion) completion();
        return;
    }
    void (^previous)(void) = self.manualCompletion;
    self.manualCompletion = ^{
        if (previous) previous();
        if (completion) completion();
    };
    [self checkForUpdates];
}

- (void)checkForUpdates {
    if (self.checking) return;
    self.checking = YES;
    [[GHAPIClient sharedClient] latestReleaseForUpdateCheckForOwner:kGHUpdateOwner repo:kGHUpdateRepo completion:^(id object, NSError *error) {
        self.checking = NO;
        void (^completion)(void) = self.manualCompletion;
        self.manualCompletion = nil;
        if (completion) completion();
        BOOL manual = completion != nil;
        if (!manual && !self.automaticChecksEnabled) return;

        NSDictionary *release = [object isKindOfClass:[NSDictionary class]] ? object : nil;
        NSString *latest = GHUpdateVersion(GHUpdateString(release[@"tag_name"]));
        NSString *current = GHUpdateVersion(GHInstalledAppVersion());
        if (error || !latest || !current) {
            if (manual) [self showMessage:GHL(@"Не удалось проверить обновления. Попробуйте позже.")];
            return;
        }

        if (!GHUpdateVersionIsNewer(latest, current)) {
            self.pendingRelease = nil;
            if (manual) [self showMessage:GHL(@"Установлена последняя версия.")];
            return;
        }
        self.pendingRelease = release;
        [self presentRelease:release];
    }];
}

- (void)showMessage:(NSString *)message {
    if (![self applicationIsActive]) return;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Обновления") message:message delegate:nil
                                          cancelButtonTitle:@"OK" otherButtonTitles:nil];
    [alert show];
}

- (void)presentRelease:(NSDictionary *)release {
    if (![self applicationIsActive] || ![self navigationController].topViewController || self.offer) return;
    self.pendingRelease = nil;
    self.offeredRelease = release;
    self.offeredAsset = GHUpdateAsset(release, [NSBundle mainBundle]);
    NSString *latest = GHUpdateVersion(GHUpdateString(release[@"tag_name"]));
    NSString *current = GHUpdateVersion(GHInstalledAppVersion());
    NSString *message = [NSString stringWithFormat:GHL(@"Доступна версия %@. Текущая — %@."), latest, current];
    NSString *action = GHL(@"Открыть релиз");
    if (self.offeredAsset) {
        message = [message stringByAppendingFormat:@"\n\n%@", GHL(@"Приложение скачает пакет и откроет установщик.")];
        action = GHL(@"Скачать и открыть установщик");
    }
    self.offer = [[UIAlertView alloc] initWithTitle:GHL(@"Доступно обновление") message:message delegate:self
                                cancelButtonTitle:GHL(@"Позже") otherButtonTitles:action, nil];
    [self.offer show];
}

- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex {
    NSDictionary *release = self.offeredRelease;
    NSDictionary *asset = self.offeredAsset;
    self.offeredRelease = nil;
    self.offeredAsset = nil;
    self.offer = nil;
    if (buttonIndex == alertView.cancelButtonIndex) return;
    if (asset) {
        [self downloadAsset:asset];
        return;
    }
    ReleaseDetailViewController *detail = [[ReleaseDetailViewController alloc] init];
    detail.releaseInfo = release;
    detail.ownerLogin = kGHUpdateOwner;
    detail.repoName = kGHUpdateRepo;
    detail.title = GHUpdateString(release[@"tag_name"]);
    [[self navigationController] pushViewController:detail animated:YES];
}

- (void)showDownloadProgressForFile:(NSString *)name {
    UIWindow *window = ((AppDelegate *)[UIApplication sharedApplication].delegate).window;
    UIView *host = window.rootViewController.view ?: window;
    if (!host) return;
    UIView *overlay = [[UIView alloc] initWithFrame:host.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42];
    CGFloat width = MIN(286, CGRectGetWidth(overlay.bounds) - 32);
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 112)];
    panel.center = CGPointMake(CGRectGetMidX(overlay.bounds), CGRectGetMidY(overlay.bounds));
    panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
        UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    if (GHUsesLegacyLook()) GHStyleLegacyCard(panel);
    else {
        panel.layer.cornerRadius = 12;
        panel.backgroundColor = GHCellBackgroundColor();
    }
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(12, 12, width - 24, 24)];
    title.backgroundColor = [UIColor clearColor];
    title.textColor = GHPrimaryTextColor();
    title.textAlignment = NSTextAlignmentCenter;
    title.font = [UIFont boldSystemFontOfSize:16];
    title.adjustsFontSizeToFitWidth = YES;
    title.text = GHL(@"Загрузка обновления…");
    [panel addSubview:title];

    UILabel *detail = [[UILabel alloc] initWithFrame:CGRectMake(12, 42, width - 24, 20)];
    detail.backgroundColor = [UIColor clearColor];
    detail.textColor = GHSecondaryTextColor();
    detail.textAlignment = NSTextAlignmentCenter;
    detail.font = [UIFont systemFontOfSize:13];
    detail.lineBreakMode = NSLineBreakByTruncatingMiddle;
    detail.text = name;
    [panel addSubview:detail];

    UIProgressView *progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    progress.frame = CGRectMake(20, 80, width - 40, MAX(3, CGRectGetHeight(progress.frame)));
    progress.accessibilityLabel = title.text;
    [panel addSubview:progress];
    [overlay addSubview:panel];
    [host addSubview:overlay];
    self.downloadOverlay = overlay;
    self.downloadProgress = progress;
}

- (void)downloadAsset:(NSDictionary *)asset {
    self.downloading = YES;
    NSString *name = GHUpdateString(asset[@"name"]);
    [self showDownloadProgressForFile:name];
    NSURL *url = [NSURL URLWithString:GHUpdateString(asset[@"browser_download_url"])];
    long long expected = [asset[@"size"] isKindOfClass:[NSNumber class]] ? [asset[@"size"] longLongValue] : 0;
    [[DownloadManager sharedManager] downloadFileAtURL:url fileName:name expectedSize:expected progress:^(float fraction) {
        self.downloadProgress.progress = fraction;
    } completion:^(NSString *path, NSError *error) {
        self.downloading = NO;
        [self.downloadOverlay removeFromSuperview];
        self.downloadOverlay = nil;
        self.downloadProgress = nil;
        NSDictionary *attributes = path ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] : nil;
        if (error || !attributes || (expected > 0 && [attributes[NSFileSize] longLongValue] != expected)) {
            if (path) {
                DownloadManager *manager = [DownloadManager sharedManager];
                for (NSDictionary *entry in [manager downloadHistory]) {
                    if (![entry[@"path"] isEqualToString:path]) continue;
                    [manager deleteDownload:entry error:nil];
                    break;
                }
            }
            [self showMessage:GHL(@"Не удалось скачать пакет обновления.")];
            return;
        }
        self.readyPath = path;
        if ([self applicationIsActive]) [self openDownloadedUpdate];
    }];
}

- (void)openDownloadedUpdate {
    UIViewController *presenter = [self navigationController].topViewController;
    if (!presenter || !self.readyPath) return;
    NSString *path = self.readyPath;
    self.readyPath = nil;
    self.documentController = GHOpenDownloadedFile(path, presenter);
}

@end
