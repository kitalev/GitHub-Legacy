#import <Foundation/Foundation.h>

void GHLegacyRuntimeInstall(void);

BOOL GHLegacyRuntimeIsActive(void);

void GHLegacyPerformUIKitDrawing(void (^block)(void));
