#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static id GHObjectForKeyedSubscript(NSDictionary *dictionary, SEL selector, id key) {
    return [dictionary objectForKey:key];
}

static void GHSetObjectForKeyedSubscript(NSMutableDictionary *dictionary, SEL selector, id value, id<NSCopying> key) {
    if (value) [dictionary setObject:value forKey:key];
    else [dictionary removeObjectForKey:key];
}

static id GHObjectAtIndexedSubscript(NSArray *array, SEL selector, NSUInteger index) {
    return [array objectAtIndex:index];
}

static void GHSetObjectAtIndexedSubscript(NSMutableArray *array, SEL selector, id value, NSUInteger index) {
    if (index == array.count) [array addObject:value];
    else [array replaceObjectAtIndex:index withObject:value];
}

static void GHInstallMissingSubscript(Class cls, SEL selector, IMP implementation, const char *types) {
    if (!class_getInstanceMethod(cls, selector)) class_addMethod(cls, selector, implementation, types);
}

void GHInstallFoundationSubscripting(void) {
    // Foundation added native subscripting in iOS 6. Replacing it with
    // categories also changes calls from frameworks in the same process.
#if __LP64__
    const char *getterTypes = "@@:Q";
    const char *setterTypes = "v@:@Q";
#else
    const char *getterTypes = "@@:I";
    const char *setterTypes = "v@:@I";
#endif
    GHInstallMissingSubscript([NSDictionary class], @selector(objectForKeyedSubscript:), (IMP)GHObjectForKeyedSubscript, "@@:@");
    GHInstallMissingSubscript([NSMutableDictionary class], @selector(setObject:forKeyedSubscript:), (IMP)GHSetObjectForKeyedSubscript, "v@:@@");
    GHInstallMissingSubscript([NSArray class], @selector(objectAtIndexedSubscript:), (IMP)GHObjectAtIndexedSubscript, getterTypes);
    GHInstallMissingSubscript([NSMutableArray class], @selector(setObject:atIndexedSubscript:), (IMP)GHSetObjectAtIndexedSubscript, setterTypes);
}
