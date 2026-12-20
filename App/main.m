#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "GHLegacyRuntime.h"

extern void GHInstallFoundationSubscripting(void);
extern void GHInstallLegacyPolyfills(void);
extern void GHInstallIconCache(void);

#if defined(__arm__) && __ARM_ARCH == 6
#import <mach-o/ldsyms.h>
#import <mach-o/loader.h>

static NSString *missingImports;
static UIWindow *diagnosticWindow;

@interface GHImportCheckDelegate : NSObject <UIApplicationDelegate>
@end

@implementation GHImportCheckDelegate
- (void)applicationDidFinishLaunching:(UIApplication *)application {
    diagnosticWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    UITextView *report = [[UITextView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    report.editable = NO;
    report.font = [UIFont systemFontOfSize:15];
    report.text = [@"GitHub Legacy — missing imports\n\n" stringByAppendingString:missingImports];
    [diagnosticWindow addSubview:report];
    [diagnosticWindow makeKeyAndVisible];
}
@end

// Only diagnostic packages contain this table. Check the original required
// functions before any of the compatibility hooks start calling them.
static NSString *GHMissingImports(void) {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"GHImportCheck" ofType:@"plist"];
    if (!path) return nil;
    NSDictionary *imports = [NSDictionary dictionaryWithContentsOfFile:path];
    NSMutableString *missing = [NSMutableString string];
    const uint8_t *base = (const uint8_t *)&_mh_execute_header;
    const uint8_t *cmd = base + sizeof(struct mach_header);
    uintptr_t text = 0;
    for (unsigned i = 0; i < _mh_execute_header.ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cmd;
        cmd += lc->cmdsize;
        if (lc->cmd != LC_SEGMENT) continue;
        const struct segment_command *seg = (const struct segment_command *)lc;
        if (!strcmp(seg->segname, SEG_TEXT)) text = seg->vmaddr;
        if (strcmp(seg->segname, SEG_DATA)) continue;
        const struct section *section = (const struct section *)(seg + 1);
        for (unsigned j = 0; j < seg->nsects; j++, section++) {
            if (strcmp(section->sectname, "__la_symbol_ptr")) continue;
            uintptr_t start = section->addr - text;
            for (NSString *name in imports) {
                uintptr_t offset = [[imports objectForKey:name] unsignedIntValue];
                if (offset - start >= section->size || offset % sizeof(uintptr_t)) continue;
                if (!*(const uintptr_t *)(base + offset)) [missing appendFormat:@"%@\n", name];
            }
        }
    }
    return missing.length ? missing : nil;
}
#endif

int main(int argc, char *argv[]) {
    // Finish dyld initialization before installing compatibility methods on OS 2.
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
#if defined(__arm__) && __ARM_ARCH == 6
        @autoreleasepool {
            missingImports = GHMissingImports();
            if (missingImports) return UIApplicationMain(argc, argv, nil, @"GHImportCheckDelegate");
        }
#endif
        GHLegacyRuntimeInstall();
        GHInstallLegacyPolyfills();
        GHInstallIconCache();
    }
    @autoreleasepool {
        GHInstallFoundationSubscripting();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
