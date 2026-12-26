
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
