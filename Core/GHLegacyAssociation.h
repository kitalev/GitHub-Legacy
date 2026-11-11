// Force-included into every source file (see Makefile).
// iOS 3.0 has no objc_setAssociatedObject / objc_getAssociatedObject (they arrived in 3.1),
// so all uses go through wrappers that fall back to a side table there.

#ifdef __OBJC__
#import <objc/runtime.h>

#ifdef __cplusplus
extern "C" {
#endif

void GHSetAssociatedObject(id object, const void *key, id value, objc_AssociationPolicy policy);
id GHGetAssociatedObject(id object, const void *key);

#ifdef __cplusplus
}
#endif

#ifndef GH_ASSOCIATION_IMPLEMENTATION
#define objc_setAssociatedObject GHSetAssociatedObject
#define objc_getAssociatedObject GHGetAssociatedObject
#endif

#endif
