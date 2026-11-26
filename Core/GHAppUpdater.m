#import "GHAppUpdater.h"
#import "AppDelegate.h"
#import "DownloadManager.h"
#import "GHAPIClient.h"
#import "GHCompat.h"
#import "GHLocalization.h"
#import "ReleaseDetailViewController.h"

static NSString * const kGHAutomaticUpdates = @"GHAutomaticUpdateChecks";
static NSString * const kGHLastUpdateCheck = @"GHLastUpdateCheck";
static NSString * const kGHLastCheckedAppVersion = @"GHLastCheckedAppVersion";
static NSString * const kGHUpdateOwner = @"kitalev";
static NSString * const kGHUpdateRepo = @"GitHub-Legacy";
static const NSTimeInterval kGHUpdateCheckInterval = 24 * 60 * 60;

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
@property (nonatomic, assign) NSTimeInterval lastAttempt;
@property (nonatomic, copy) void (^manualCompletion)(void);
@property (nonatomic, strong) UIAlertView *offer;
@property (nonatomic, strong) UIAlertView *downloadAlert;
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
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSTimeInterval lastCheck = [defaults doubleForKey:kGHLastUpdateCheck];
    NSString *lastVersion = [defaults stringForKey:kGHLastCheckedAppVersion];
    if ([lastVersion isEqualToString:GHInstalledAppVersion()] &&
        lastCheck > 0 && now >= lastCheck && now - lastCheck < kGHUpdateCheckInterval) return;
    if (self.lastAttempt > 0 && now >= self.lastAttempt && now - self.lastAttempt < 300) return;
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
    self.lastAttempt = [NSDate timeIntervalSinceReferenceDate];
    [[GHAPIClient sharedClient] latestReleaseForOwner:kGHUpdateOwner repo:kGHUpdateRepo completion:^(id object, NSError *error) {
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

        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults setObject:GHInstalledAppVersion() forKey:kGHLastCheckedAppVersion];
        [defaults setDouble:[NSDate timeIntervalSinceReferenceDate] forKey:kGHLastUpdateCheck];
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

- (void)downloadAsset:(NSDictionary *)asset {
    self.downloading = YES;
    self.downloadAlert = [[UIAlertView alloc] initWithTitle:GHL(@"Загрузка обновления…")
        message:GHUpdateString(asset[@"name"]) delegate:nil cancelButtonTitle:nil otherButtonTitles:nil];
    [self.downloadAlert show];
    NSURL *url = [NSURL URLWithString:GHUpdateString(asset[@"browser_download_url"])];
    [[DownloadManager sharedManager] downloadFileAtURL:url fileName:GHUpdateString(asset[@"name"]) progress:nil
                                           completion:^(NSString *path, NSError *error) {
        self.downloading = NO;
        [self.downloadAlert dismissWithClickedButtonIndex:-1 animated:NO];
        self.downloadAlert = nil;
        NSDictionary *attributes = path ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] : nil;
        long long expected = [asset[@"size"] isKindOfClass:[NSNumber class]] ? [asset[@"size"] longLongValue] : 0;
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
