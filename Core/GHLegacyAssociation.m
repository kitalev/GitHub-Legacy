#define GH_ASSOCIATION_IMPLEMENTATION 1
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <pthread.h>
#import "GHLegacyAssociation.h"

typedef void (*GHSetAssociatedFunction)(id, const void *, id, objc_AssociationPolicy);
typedef id (*GHGetAssociatedFunction)(id, const void *);

typedef struct {
    id value;
    BOOL owned;
} GHAssociation;

static GHSetAssociatedFunction gGHNativeSet;
static GHGetAssociatedFunction gGHNativeGet;
static pthread_once_t gGHAssociationOnce = PTHREAD_ONCE_INIT;

// object -> (key -> GHAssociation *), only used when the runtime has no associated objects.
static CFMutableDictionaryRef gGHAssociations;
static pthread_mutex_t gGHAssociationLock = PTHREAD_MUTEX_INITIALIZER;
static IMP gGHObjectDealloc;

extern void GHARCWillReleaseAssociation(id value);

static void GHReleaseAssociation(const void *key, const void *value, void *context) {
    GHAssociation *association = (GHAssociation *)value;
    if (association->owned) {
        GHARCWillReleaseAssociation(association->value);
        [association->value release];
    }
    free(association);
}

static void GHAssociationObjectDealloc(id self, SEL _cmd) {
    CFMutableDictionaryRef table = NULL;
    pthread_mutex_lock(&gGHAssociationLock);
    if (CFDictionaryGetCount(gGHAssociations) > 0) {
        table = (CFMutableDictionaryRef)CFDictionaryGetValue(gGHAssociations, self);
        if (table != NULL) CFDictionaryRemoveValue(gGHAssociations, self);
    }
    pthread_mutex_unlock(&gGHAssociationLock);
    if (table != NULL) {
        CFDictionaryApplyFunction(table, GHReleaseAssociation, NULL);
        CFRelease(table);
    }
    ((void (*)(id, SEL))gGHObjectDealloc)(self, _cmd);
}

static void GHAssociationSetup(void) {
    if (kCFCoreFoundationVersionNumber >= kCFCoreFoundationVersionNumber_iPhoneOS_3_1) {
        gGHNativeSet = (GHSetAssociatedFunction)dlsym(RTLD_DEFAULT, "objc_setAssociatedObject");
        gGHNativeGet = (GHGetAssociatedFunction)dlsym(RTLD_DEFAULT, "objc_getAssociatedObject");
    }
    if (gGHNativeSet != NULL && gGHNativeGet != NULL) return;
    gGHNativeSet = NULL;
    gGHNativeGet = NULL;

    gGHAssociations = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
    Method dealloc = class_getInstanceMethod([NSObject class], @selector(dealloc));
    gGHObjectDealloc = method_getImplementation(dealloc);
    method_setImplementation(dealloc, (IMP)GHAssociationObjectDealloc);
}

void GHSetAssociatedObject(id object, const void *key, id value, objc_AssociationPolicy policy) {
    pthread_once(&gGHAssociationOnce, GHAssociationSetup);
    if (gGHNativeSet != NULL) {
        gGHNativeSet(object, key, value, policy);
        return;
    }
    if (object == nil) return;

    GHAssociation *replacement = NULL;
    if (value != nil) {
        replacement = malloc(sizeof(GHAssociation));
        replacement->owned = policy != OBJC_ASSOCIATION_ASSIGN;
        if (policy == OBJC_ASSOCIATION_COPY || policy == OBJC_ASSOCIATION_COPY_NONATOMIC) {
            replacement->value = [value copy];
        } else if (replacement->owned) {
            replacement->value = [value retain];
        } else {
            replacement->value = value;
        }
    }

    pthread_mutex_lock(&gGHAssociationLock);
    CFMutableDictionaryRef table = (CFMutableDictionaryRef)CFDictionaryGetValue(gGHAssociations, object);
    GHAssociation *previous = table != NULL ? (GHAssociation *)CFDictionaryGetValue(table, key) : NULL;
    if (replacement != NULL) {
        if (table == NULL) {
            table = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
            CFDictionarySetValue(gGHAssociations, object, table);
        }
        CFDictionarySetValue(table, key, replacement);
    } else if (previous != NULL) {
        CFDictionaryRemoveValue(table, key);
    }
    pthread_mutex_unlock(&gGHAssociationLock);

    if (previous != NULL) GHReleaseAssociation(key, previous, NULL);
}

id GHGetAssociatedObject(id object, const void *key) {
    pthread_once(&gGHAssociationOnce, GHAssociationSetup);
    if (gGHNativeGet != NULL) return gGHNativeGet(object, key);
    if (object == nil) return nil;

    id value = nil;
    pthread_mutex_lock(&gGHAssociationLock);
    CFMutableDictionaryRef table = (CFMutableDictionaryRef)CFDictionaryGetValue(gGHAssociations, object);
    GHAssociation *association = table != NULL ? (GHAssociation *)CFDictionaryGetValue(table, key) : NULL;
    if (association != NULL) {
        value = association->owned ? [[association->value retain] autorelease] : association->value;
    }
    pthread_mutex_unlock(&gGHAssociationLock);
    return value;
}
