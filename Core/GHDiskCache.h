#import <Foundation/Foundation.h>

NSString *GHDiskCacheDirectory(NSString *name);

NSString *GHDiskCacheKey(NSString *string);

void GHDiskCacheTouch(NSString *path);

void GHDiskCachePruneInBackground(NSString *directory, unsigned long long maxBytes);
