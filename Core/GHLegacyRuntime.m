#import "GHLegacyRuntime.h"
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <mach-o/reloc.h>
#import <mach/mach_time.h>
#import <libkern/OSAtomic.h>
#import <dlfcn.h>
#import <pthread.h>
#import <string.h>

extern Class GHLegacyRegularExpressionClass(void);
extern Class GHLegacyBezierPathClass(void);
extern Class GHLegacyCacheClass(void);
extern void GHLegacyGraphicsBeginImageContextWithOptions(CGSize size, BOOL opaque, CGFloat scale);
extern void GHLegacyInstallMethodPolyfills(void);

static BOOL gGHLegacyActive = NO;

BOOL GHLegacyRuntimeIsActive(void) {
    return gGHLegacyActive;
}

@interface GHMainThreadDrawingRunner : NSObject {
@public
    void (^_block)(void);
}
- (void)run;
@end

@implementation GHMainThreadDrawingRunner
- (void)run {
    _block();
}
@end

void GHLegacyPerformUIKitDrawing(void (^block)(void)) {
    if (block == nil) return;
    if (!gGHLegacyActive || [NSThread isMainThread]) {
        block();
        return;
    }
    GHMainThreadDrawingRunner *runner = [[GHMainThreadDrawingRunner alloc] init];
    runner->_block = block;
    [runner performSelectorOnMainThread:@selector(run) withObject:nil waitUntilDone:YES];
    [runner release];
}

#pragma mark - Blocks runtime (libclosure ABI)

enum {
    GHBlockDeallocating = 0x0001,
    GHBlockRefcountMask = 0xfffe,
    GHBlockNeedsFree = (1 << 24),
    GHBlockHasCopyDispose = (1 << 25),
    GHBlockIsGlobal = (1 << 28),
};

enum {
    GHBlockFieldIsObject = 3,
    GHBlockFieldIsBlock = 7,
    GHBlockFieldIsByref = 8,
    GHBlockFieldIsWeak = 16,
    GHBlockByrefCaller = 128,
};

enum {
    GHByrefLayoutExtended = (1 << 28),
};

struct GHBlockDescriptor {
    unsigned long reserved;
    unsigned long size;
    void (*copy)(void *dst, const void *src);
    void (*dispose)(const void *);
};

struct GHBlockLayout {
    void *isa;
    volatile int32_t flags;
    int32_t reserved;
    void (*invoke)(void *, ...);
    struct GHBlockDescriptor *descriptor;
};

struct GHBlockByref {
    void *isa;
    struct GHBlockByref *forwarding;
    volatile int32_t flags;
    uint32_t size;
    void (*keep)(struct GHBlockByref *dst, struct GHBlockByref *src);
    void (*destroy)(struct GHBlockByref *);
    const char *layout;
};

static Class gGHStackBlockClass, gGHGlobalBlockClass, gGHMallocBlockClass;

static BOOL GHLatchingIncrement(volatile int32_t *where) {
    while (1) {
        int32_t old = *where;
        if ((old & GHBlockRefcountMask) == GHBlockRefcountMask) return YES;
        if (OSAtomicCompareAndSwapIntBarrier(old, old + 2, where)) return YES;
    }
}

static BOOL GHLatchingDecrement(volatile int32_t *where) {
    while (1) {
        int32_t old = *where;
        if ((old & GHBlockRefcountMask) == GHBlockRefcountMask) return NO;
        if ((old & GHBlockRefcountMask) == 0) return NO;
        int32_t updated = old - 2;
        BOOL last = (old & GHBlockRefcountMask) == 2;
        if (last) updated = old - 1;
        if (OSAtomicCompareAndSwapIntBarrier(old, updated, where)) return last;
    }
}

void *GHLegacyBlockCopy(const void *arg) {
    if (arg == NULL) return NULL;
    struct GHBlockLayout *block = (struct GHBlockLayout *)arg;
    if (block->flags & GHBlockNeedsFree) {
        GHLatchingIncrement(&block->flags);
        return block;
    }
    if (block->flags & GHBlockIsGlobal) return block;

    struct GHBlockLayout *result = malloc(block->descriptor->size);
    if (result == NULL) return NULL;
    memmove(result, block, block->descriptor->size);
    result->flags &= ~(GHBlockRefcountMask | GHBlockDeallocating);
    result->flags |= GHBlockNeedsFree | 2;
    result->isa = gGHMallocBlockClass;
    if (result->flags & GHBlockHasCopyDispose) {
        result->descriptor->copy(result, block);
    }
    return result;
}

void GHLegacyBlockRelease(const void *arg) {
    if (arg == NULL) return;
    struct GHBlockLayout *block = (struct GHBlockLayout *)arg;
    if (block->flags & GHBlockIsGlobal) return;
    if (!(block->flags & GHBlockNeedsFree)) return;
    if (GHLatchingDecrement(&block->flags)) {
        if (block->flags & GHBlockHasCopyDispose) {
            block->descriptor->dispose(block);
        }
        free(block);
    }
}

static struct GHBlockByref *GHByrefCopy(struct GHBlockByref *src) {
    if ((src->forwarding->flags & GHBlockRefcountMask) == 0) {
        struct GHBlockByref *copy = malloc(src->size);
        copy->isa = NULL;
        copy->flags = src->flags | GHBlockNeedsFree | 4;
        copy->forwarding = copy;
        src->forwarding = copy;
        copy->size = src->size;
        if (src->flags & GHBlockHasCopyDispose) {
            copy->keep = src->keep;
            copy->destroy = src->destroy;
            if (src->flags & GHByrefLayoutExtended) copy->layout = src->layout;
            src->keep(copy, src);
        } else {
            size_t header = offsetof(struct GHBlockByref, keep);
            memmove((char *)copy + header, (char *)src + header, src->size - header);
        }
    } else if (src->forwarding->flags & GHBlockNeedsFree) {
        GHLatchingIncrement(&src->forwarding->flags);
    }
    return src->forwarding;
}

static void GHByrefRelease(struct GHBlockByref *byref) {
    byref = byref->forwarding;
    if (!(byref->flags & GHBlockNeedsFree)) return;
    if (GHLatchingDecrement(&byref->flags)) {
        if (byref->flags & GHBlockHasCopyDispose) byref->destroy(byref);
        free(byref);
    }
}

static void GHLegacyBlockObjectAssign(void *destArg, const void *object, const int flags) {
    const void **dest = (const void **)destArg;
    switch (flags & (GHBlockFieldIsObject | GHBlockFieldIsBlock | GHBlockFieldIsByref | GHBlockFieldIsWeak | GHBlockByrefCaller)) {
        case GHBlockFieldIsObject:
            [(id)object retain];
            *dest = object;
            break;
        case GHBlockFieldIsBlock:
            *dest = GHLegacyBlockCopy(object);
            break;
        case GHBlockFieldIsByref | GHBlockFieldIsWeak:
        case GHBlockFieldIsByref:
            *dest = GHByrefCopy((struct GHBlockByref *)object);
            break;
        default:
            *dest = object;
            break;
    }
}

static void GHLegacyBlockObjectDispose(const void *object, const int flags) {
    switch (flags & (GHBlockFieldIsObject | GHBlockFieldIsBlock | GHBlockFieldIsByref | GHBlockFieldIsWeak | GHBlockByrefCaller)) {
        case GHBlockFieldIsByref | GHBlockFieldIsWeak:
        case GHBlockFieldIsByref:
            GHByrefRelease((struct GHBlockByref *)object);
            break;
        case GHBlockFieldIsBlock:
            GHLegacyBlockRelease(object);
            break;
        case GHBlockFieldIsObject:
            [(id)object release];
            break;
        default:
            break;
    }
}

static id GHStackBlockRetain(id self, SEL _cmd) { return self; }
static void GHStackBlockRelease(id self, SEL _cmd) {}
static id GHStackBlockCopy(id self, SEL _cmd) { return (id)GHLegacyBlockCopy(self); }
static id GHStackBlockCopyWithZone(id self, SEL _cmd, NSZone *zone) { return (id)GHLegacyBlockCopy(self); }
static id GHBlockAutorelease(id self, SEL _cmd) { return self; }
static NSUInteger GHGlobalBlockRetainCount(id self, SEL _cmd) { return NSUIntegerMax; }

static id GHMallocBlockRetain(id self, SEL _cmd) { return (id)GHLegacyBlockCopy(self); }
static void GHMallocBlockRelease(id self, SEL _cmd) { GHLegacyBlockRelease(self); }
static id GHMallocBlockAutorelease(id self, SEL _cmd) {
    [NSAutoreleasePool addObject:self];
    return self;
}
static NSUInteger GHMallocBlockRetainCount(id self, SEL _cmd) {
    return (((struct GHBlockLayout *)self)->flags & GHBlockRefcountMask) / 2;
}

static Class GHMakeBlockClass(const char *name, IMP retain, IMP release, IMP copy, IMP copyWithZone, IMP autorelease, IMP retainCount) {
    Class cls = objc_allocateClassPair([NSObject class], name, 0);
    class_addMethod(cls, @selector(retain), retain, "@@:");
    class_addMethod(cls, @selector(release), release, "v@:");
    class_addMethod(cls, @selector(copy), copy, "@@:");
    class_addMethod(cls, @selector(copyWithZone:), copyWithZone, "@@:^v");
    class_addMethod(cls, @selector(autorelease), autorelease, "@@:");
    class_addMethod(cls, @selector(retainCount), retainCount, "I@:");
    objc_registerClassPair(cls);
    return cls;
}

static void GHInstallBlockClasses(void) {
    gGHStackBlockClass = GHMakeBlockClass("GHLegacyStackBlock", (IMP)GHStackBlockRetain, (IMP)GHStackBlockRelease,
                                          (IMP)GHStackBlockCopy, (IMP)GHStackBlockCopyWithZone, (IMP)GHBlockAutorelease,
                                          (IMP)GHGlobalBlockRetainCount);
    gGHGlobalBlockClass = GHMakeBlockClass("GHLegacyGlobalBlock", (IMP)GHStackBlockRetain, (IMP)GHStackBlockRelease,
                                           (IMP)GHStackBlockRetain, (IMP)GHStackBlockRetain, (IMP)GHBlockAutorelease,
                                           (IMP)GHGlobalBlockRetainCount);
    gGHMallocBlockClass = GHMakeBlockClass("GHLegacyMallocBlock", (IMP)GHMallocBlockRetain, (IMP)GHMallocBlockRelease,
                                           (IMP)GHMallocBlockRetain, (IMP)GHMallocBlockRetain, (IMP)GHMallocBlockAutorelease,
                                           (IMP)GHMallocBlockRetainCount);
}

#pragma mark - GCD replacement

struct GHLegacyQueue {
    int kind;
};

enum { GHQueueMain = 1, GHQueueGlobal = 2 };

static struct GHLegacyQueue gGHMainQueue = { GHQueueMain };
static struct GHLegacyQueue gGHGlobalQueue = { GHQueueGlobal };

@interface GHLegacyDispatchItem : NSObject {
@public
    void (^_block)(void);
    NSTimeInterval _delay;
}
@end

@implementation GHLegacyDispatchItem

- (id)initWithBlock:(void (^)(void))block delay:(NSTimeInterval)delay {
    if ((self = [super init])) {
        _block = GHLegacyBlockCopy(block);
        _delay = delay;
    }
    return self;
}

- (void)dealloc {
    GHLegacyBlockRelease(_block);
    [super dealloc];
}

- (void)run {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    // These devices have a single core: background work must not compete with the UI thread.
    if (!pthread_main_np()) [NSThread setThreadPriority:0.3];
    if (_block) _block();
    [pool drain];
}

- (void)runAfterDelayOnCurrentThread {
    [self performSelector:@selector(run)
               withObject:nil
               afterDelay:_delay
                  inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
}

- (void)runInBackgroundAfterDelay {
    if (_delay > 0) [NSThread sleepForTimeInterval:_delay];
    [self run];
}

@end

static NSOperationQueue *GHLegacyBackgroundQueue(void) {
    static NSOperationQueue *queue = nil;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    if (queue == nil) {
        queue = [[NSOperationQueue alloc] init];
        [queue setMaxConcurrentOperationCount:6];
    }
    pthread_mutex_unlock(&lock);
    return queue;
}

static void GHLegacyEnqueue(struct GHLegacyQueue *queue, GHLegacyDispatchItem *item) {
    if (queue == &gGHMainQueue) {
        SEL selector = item->_delay > 0 ? @selector(runAfterDelayOnCurrentThread) : @selector(run);
        [item performSelectorOnMainThread:selector withObject:nil waitUntilDone:NO];
    } else {
        SEL selector = item->_delay > 0 ? @selector(runInBackgroundAfterDelay) : @selector(run);
        NSInvocationOperation *operation = [[NSInvocationOperation alloc] initWithTarget:item selector:selector object:nil];
        [GHLegacyBackgroundQueue() addOperation:operation];
        [operation release];
    }
}

static void GHLegacyDispatchAsync(struct GHLegacyQueue *queue, void (^block)(void)) {
    GHLegacyDispatchItem *item = [[GHLegacyDispatchItem alloc] initWithBlock:block delay:0];
    GHLegacyEnqueue(queue, item);
    [item release];
}

static uint64_t GHLegacyNowNanoseconds(void) {
    static mach_timebase_info_data_t timebase;
    if (timebase.denom == 0) mach_timebase_info(&timebase);
    return mach_absolute_time() * timebase.numer / timebase.denom;
}

static uint64_t GHLegacyDispatchTime(uint64_t when, int64_t delta) {
    if (when == ~0ull) return when;
    uint64_t base = when == 0 ? GHLegacyNowNanoseconds() : when;
    return base + delta;
}

static void GHLegacyDispatchAfter(uint64_t when, struct GHLegacyQueue *queue, void (^block)(void)) {
    if (when == ~0ull) return;
    uint64_t now = GHLegacyNowNanoseconds();
    NSTimeInterval delay = when > now ? (when - now) / 1e9 : 0;
    GHLegacyDispatchItem *item = [[GHLegacyDispatchItem alloc] initWithBlock:block delay:delay];
    GHLegacyEnqueue(queue, item);
    [item release];
}

static struct GHLegacyQueue *GHLegacyGetGlobalQueue(long priority, unsigned long flags) {
    return &gGHGlobalQueue;
}

static pthread_mutex_t gGHOnceLock;
static pthread_once_t gGHOnceLockInit = PTHREAD_ONCE_INIT;

static void GHInitOnceLock(void) {
    pthread_mutexattr_t attributes;
    pthread_mutexattr_init(&attributes);
    pthread_mutexattr_settype(&attributes, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&gGHOnceLock, &attributes);
    pthread_mutexattr_destroy(&attributes);
}

static void GHLegacyDispatchOnce(long *predicate, void (^block)(void)) {
    if (*predicate == ~0l) return;
    pthread_once(&gGHOnceLockInit, GHInitOnceLock);
    pthread_mutex_lock(&gGHOnceLock);
    if (*predicate != ~0l) {
        block();
        OSMemoryBarrier();
        *predicate = ~0l;
    }
    pthread_mutex_unlock(&gGHOnceLock);
}

#pragma mark - Self-rebinding of missing weak imports

static const uintptr_t kGHUIBackgroundTaskInvalid = 0;

typedef struct {
    const char *symbol;
    void *replacement;
    int resolved;
    const char *probe;
} GHRebindEntry;

static BOOL GHSystemClassLacksAPI(const GHRebindEntry *entry, Class cls) {
    if (entry->probe == NULL || cls == Nil) return NO;
    if (entry->probe[0] == '!') return YES;
    SEL selector = sel_registerName(entry->probe + 1);
    Class target = entry->probe[0] == '+' ? object_getClass(cls) : cls;
    return class_getInstanceMethod(target, selector) == NULL;
}

static GHRebindEntry *gGHRebindEntries;
static size_t gGHRebindCount;
static unsigned gGHReboundSlots;

static BOOL GHSymbolNeedsReplacement(GHRebindEntry *entry) {
    static const char kClassPrefix[] = "_OBJC_CLASS_$_";
    if (entry->resolved == 0) {
        BOOL replace;
        if (strncmp(entry->symbol, kClassPrefix, sizeof(kClassPrefix) - 1) == 0) {
            Class system = objc_lookUpClass(entry->symbol + sizeof(kClassPrefix) - 1);
            replace = system == Nil || GHSystemClassLacksAPI(entry, system);
        } else {
            uintptr_t system = (uintptr_t)dlsym(RTLD_DEFAULT, entry->symbol + 1);
            replace = system < 0x1000;
        }
        entry->resolved = replace ? 2 : 1;
    }
    return entry->resolved == 2;
}

static GHRebindEntry *GHRebindEntryForSymbol(const char *symbol) {
    for (size_t i = 0; i < gGHRebindCount; i++) {
        if (strcmp(gGHRebindEntries[i].symbol, symbol) == 0) return &gGHRebindEntries[i];
    }
    return NULL;
}

static uint64_t GHReadULEB(const uint8_t **p, const uint8_t *end) {
    uint64_t result = 0;
    int bit = 0;
    while (*p < end) {
        uint8_t byte = *(*p)++;
        result |= (uint64_t)(byte & 0x7f) << bit;
        bit += 7;
        if (!(byte & 0x80)) break;
    }
    return result;
}

static int64_t GHReadSLEB(const uint8_t **p, const uint8_t *end) {
    int64_t result = 0;
    int bit = 0;
    uint8_t byte = 0;
    while (*p < end) {
        byte = *(*p)++;
        result |= (int64_t)(byte & 0x7f) << bit;
        bit += 7;
        if (!(byte & 0x80)) break;
    }
    if ((byte & 0x40) && bit < 64) result |= -((int64_t)1 << bit);
    return result;
}

typedef struct {
    uintptr_t segmentStarts[16];
    uint32_t segmentCount;
    intptr_t slide;
} GHImageLayout;

static void GHApplyBind(const GHImageLayout *layout, BOOL lazy, uint8_t type, uint32_t segment,
                        uint64_t offset, const char *symbol, int64_t addend) {
    if (symbol == NULL || type != BIND_TYPE_POINTER || segment >= layout->segmentCount) return;
    GHRebindEntry *entry = GHRebindEntryForSymbol(symbol);
    if (entry == NULL) return;
    if (!GHSymbolNeedsReplacement(entry)) return;
    uintptr_t *slot = (uintptr_t *)(layout->segmentStarts[segment] + layout->slide + (uintptr_t)offset);
    *slot = (uintptr_t)entry->replacement + (uintptr_t)addend;
    gGHReboundSlots++;
}

static void GHWalkBindOpcodes(const GHImageLayout *layout, const uint8_t *p, const uint8_t *end, BOOL lazy) {
    const size_t pointerSize = sizeof(void *);
    uint8_t type = BIND_TYPE_POINTER;
    uint32_t segment = 0;
    uint64_t offset = 0;
    const char *symbol = NULL;
    int64_t addend = 0;

    while (p < end) {
        uint8_t immediate = *p & BIND_IMMEDIATE_MASK;
        uint8_t opcode = *p & BIND_OPCODE_MASK;
        p++;
        switch (opcode) {
            case BIND_OPCODE_DONE:
                if (!lazy) return;
                break;
            case BIND_OPCODE_SET_DYLIB_ORDINAL_IMM:
            case BIND_OPCODE_SET_DYLIB_SPECIAL_IMM:
                break;
            case BIND_OPCODE_SET_DYLIB_ORDINAL_ULEB:
                GHReadULEB(&p, end);
                break;
            case BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM:
                symbol = (const char *)p;
                while (p < end && *p) p++;
                p++;
                break;
            case BIND_OPCODE_SET_TYPE_IMM:
                type = immediate;
                break;
            case BIND_OPCODE_SET_ADDEND_SLEB:
                addend = GHReadSLEB(&p, end);
                break;
            case BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB:
                segment = immediate;
                offset = GHReadULEB(&p, end);
                break;
            case BIND_OPCODE_ADD_ADDR_ULEB:
                offset += GHReadULEB(&p, end);
                break;
            case BIND_OPCODE_DO_BIND:
                GHApplyBind(layout, lazy, type, segment, offset, symbol, addend);
                offset += pointerSize;
                break;
            case BIND_OPCODE_DO_BIND_ADD_ADDR_ULEB:
                GHApplyBind(layout, lazy, type, segment, offset, symbol, addend);
                offset += GHReadULEB(&p, end) + pointerSize;
                break;
            case BIND_OPCODE_DO_BIND_ADD_ADDR_IMM_SCALED:
                GHApplyBind(layout, lazy, type, segment, offset, symbol, addend);
                offset += immediate * pointerSize + pointerSize;
                break;
            case BIND_OPCODE_DO_BIND_ULEB_TIMES_SKIPPING_ULEB: {
                uint64_t count = GHReadULEB(&p, end);
                uint64_t skip = GHReadULEB(&p, end);
                for (uint64_t i = 0; i < count; i++) {
                    GHApplyBind(layout, lazy, type, segment, offset, symbol, addend);
                    offset += skip + pointerSize;
                }
                break;
            }
            default:
                return;
        }
    }
}

#ifndef __LP64__

// iOS 3.0's dyld has no LC_DYLD_INFO, so the 32-bit slices use the classic format:
// imports live in the indirect symbol table (pointer sections) and in external
// relocations (pointers anywhere else in __DATA, such as class references).
static void GHRebindClassicSlot(uintptr_t *slot, const struct nlist *symbols, uint32_t symbolCount,
                                const char *strings, uint32_t symbolIndex) {
    if (symbolIndex >= symbolCount) return;
    GHRebindEntry *entry = GHRebindEntryForSymbol(strings + symbols[symbolIndex].n_un.n_strx);
    if (entry == NULL || !GHSymbolNeedsReplacement(entry)) return;
    *slot = (uintptr_t)entry->replacement;
    gGHReboundSlots++;
}

static void GHRebindClassicImage(const struct mach_header *header, intptr_t slide, const uint8_t *linkeditBase) {
    const struct symtab_command *symtab = NULL;
    const struct dysymtab_command *dysymtab = NULL;
    const uint8_t *command = (const uint8_t *)header + sizeof(struct mach_header);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)command;
        if (lc->cmd == LC_SYMTAB) symtab = (const struct symtab_command *)lc;
        if (lc->cmd == LC_DYSYMTAB) dysymtab = (const struct dysymtab_command *)lc;
        command += lc->cmdsize;
    }
    if (symtab == NULL || dysymtab == NULL) return;

    const struct nlist *symbols = (const struct nlist *)(linkeditBase + symtab->symoff);
    const char *strings = (const char *)(linkeditBase + symtab->stroff);
    const uint32_t *indirect = (const uint32_t *)(linkeditBase + dysymtab->indirectsymoff);

    command = (const uint8_t *)header + sizeof(struct mach_header);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)command;
        if (lc->cmd == LC_SEGMENT) {
            const struct segment_command *seg = (const struct segment_command *)lc;
            const struct section *sect = (const struct section *)(seg + 1);
            for (uint32_t j = 0; j < seg->nsects; j++, sect++) {
                uint32_t type = sect->flags & SECTION_TYPE;
                if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
                uintptr_t *slots = (uintptr_t *)(sect->addr + slide);
                uint32_t count = sect->size / sizeof(uintptr_t);
                for (uint32_t k = 0; k < count; k++) {
                    uint32_t index = sect->reserved1 + k;
                    if (index >= dysymtab->nindirectsyms) break;
                    uint32_t symbolIndex = indirect[index];
                    if (symbolIndex & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) continue;
                    GHRebindClassicSlot(&slots[k], symbols, symtab->nsyms, strings, symbolIndex);
                }
            }
        }
        command += lc->cmdsize;
    }

    // For a non-split 32-bit image r_address is relative to the first segment (__PAGEZERO, vmaddr 0).
    const struct relocation_info *relocs = (const struct relocation_info *)(linkeditBase + dysymtab->extreloff);
    for (uint32_t i = 0; i < dysymtab->nextrel; i++) {
        const struct relocation_info *reloc = &relocs[i];
        if ((uint32_t)reloc->r_address & R_SCATTERED) continue;
        if (!reloc->r_extern || reloc->r_pcrel || reloc->r_length != 2 || reloc->r_type != 0) continue;
        GHRebindClassicSlot((uintptr_t *)((uintptr_t)reloc->r_address + slide), symbols, symtab->nsyms, strings, reloc->r_symbolnum);
    }
}

#endif

static void GHRebindMainImage(void) {
    Dl_info info;
    if (!dladdr((const void *)&GHRebindMainImage, &info) || info.dli_fbase == NULL) return;
    const struct mach_header *header = (const struct mach_header *)info.dli_fbase;

    GHImageLayout layout;
    memset(&layout, 0, sizeof(layout));
    const struct dyld_info_command *dyldInfo = NULL;
    const uint8_t *linkeditBase = NULL;

#ifdef __LP64__
    const uint8_t *command = (const uint8_t *)header + sizeof(struct mach_header_64);
#else
    const uint8_t *command = (const uint8_t *)header + sizeof(struct mach_header);
#endif
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)command;
#ifdef __LP64__
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
#else
        if (lc->cmd == LC_SEGMENT) {
            const struct segment_command *seg = (const struct segment_command *)lc;
#endif
            if (strcmp(seg->segname, SEG_TEXT) == 0) layout.slide = (intptr_t)header - (intptr_t)seg->vmaddr;
            if (strcmp(seg->segname, SEG_LINKEDIT) == 0) linkeditBase = (const uint8_t *)(uintptr_t)(seg->vmaddr - seg->fileoff);
            if (layout.segmentCount < 16) layout.segmentStarts[layout.segmentCount++] = (uintptr_t)seg->vmaddr;
        } else if (lc->cmd == LC_DYLD_INFO || lc->cmd == LC_DYLD_INFO_ONLY) {
            dyldInfo = (const struct dyld_info_command *)lc;
        }
        command += lc->cmdsize;
    }
    if (linkeditBase == NULL) return;
    linkeditBase += layout.slide;
    if (dyldInfo == NULL) {
#ifndef __LP64__
        GHRebindClassicImage(header, layout.slide, linkeditBase);
#endif
        return;
    }

    if (dyldInfo->bind_size > 0) {
        const uint8_t *start = linkeditBase + dyldInfo->bind_off;
        GHWalkBindOpcodes(&layout, start, start + dyldInfo->bind_size, NO);
    }
    if (dyldInfo->lazy_bind_size > 0) {
        const uint8_t *start = linkeditBase + dyldInfo->lazy_bind_off;
        GHWalkBindOpcodes(&layout, start, start + dyldInfo->lazy_bind_size, YES);
    }
}

#pragma mark - Installation

static void GHLegacyUncaughtException(NSException *exception) {
    NSMutableString *report = [NSMutableString stringWithFormat:@"%@: %@\n", [exception name], [exception reason]];
    for (NSNumber *address in [exception callStackReturnAddresses]) {
        [report appendFormat:@"0x%lx\n", (unsigned long)[address unsignedLongValue]];
    }
    NSLog(@"GHLegacyRuntime: uncaught %@", report);
    NSString *directory = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    [report writeToFile:[directory stringByAppendingPathComponent:@"GitHubLegacy-exception.txt"]
             atomically:YES
               encoding:NSUTF8StringEncoding
                  error:NULL];
}

#pragma mark - Main-thread release for view controllers and web views

static IMP gGHViewControllerRelease = NULL;
static IMP gGHWebViewRelease = NULL;

static void GHForwardReleaseToMainThread(id self, SEL _cmd, IMP original) {
    if (pthread_main_np()) {
        ((void (*)(id, SEL))original)(self, _cmd);
        return;
    }
    [self performSelectorOnMainThread:_cmd withObject:nil waitUntilDone:NO];
}

static void GHViewControllerRelease(id self, SEL _cmd) {
    GHForwardReleaseToMainThread(self, _cmd, gGHViewControllerRelease);
}

static void GHWebViewRelease(id self, SEL _cmd) {
    GHForwardReleaseToMainThread(self, _cmd, gGHWebViewRelease);
}

static void GHInstallMainThreadRelease(Class cls, IMP replacement, IMP *original) {
    if (cls == Nil) return;
    SEL selector = @selector(release);
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) return;
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        *original = method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    }
}

void GHLegacyRuntimeInstall(void) {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;

    GHInstallMainThreadRelease(objc_getClass("UIViewController"), (IMP)GHViewControllerRelease, &gGHViewControllerRelease);
    GHInstallMainThreadRelease(objc_getClass("UIWebView"), (IMP)GHWebViewRelease, &gGHWebViewRelease);

    if (dlsym(RTLD_DEFAULT, "_Block_copy") != NULL) return;
    gGHLegacyActive = YES;

    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    GHInstallBlockClasses();

    GHRebindEntry entries[] = {
        { "__NSConcreteStackBlock", gGHStackBlockClass, 0 },
        { "__NSConcreteGlobalBlock", gGHGlobalBlockClass, 0 },
        { "__NSConcreteMallocBlock", gGHMallocBlockClass, 0 },
        { "__Block_copy", (void *)GHLegacyBlockCopy, 0 },
        { "__Block_release", (void *)GHLegacyBlockRelease, 0 },
        { "__Block_object_assign", (void *)GHLegacyBlockObjectAssign, 0 },
        { "__Block_object_dispose", (void *)GHLegacyBlockObjectDispose, 0 },
        { "__dispatch_main_q", &gGHMainQueue, 0 },
        { "_dispatch_async", (void *)GHLegacyDispatchAsync, 0 },
        { "_dispatch_after", (void *)GHLegacyDispatchAfter, 0 },
        { "_dispatch_once", (void *)GHLegacyDispatchOnce, 0 },
        { "_dispatch_time", (void *)GHLegacyDispatchTime, 0 },
        { "_dispatch_get_global_queue", (void *)GHLegacyGetGlobalQueue, 0 },
        { "_OBJC_CLASS_$_NSRegularExpression", GHLegacyRegularExpressionClass(), 0, "-enumerateMatchesInString:options:range:usingBlock:" },
        { "_OBJC_CLASS_$_UIBezierPath", GHLegacyBezierPathClass(), 0, "+bezierPathWithArcCenter:radius:startAngle:endAngle:clockwise:" },
        { "_OBJC_CLASS_$_NSCache", GHLegacyCacheClass(), 0, "-setObject:forKey:cost:" },
        { "_OBJC_CLASS_$_UITapGestureRecognizer", NULL, 0, "!" },
        { "_OBJC_CLASS_$_UIPopoverController", NULL, 0, "!" },
        { "_OBJC_CLASS_$_UIRefreshControl", NULL, 0, "!" },
        { "_OBJC_CLASS_$_UIDocumentInteractionController", NULL, 0, "+interactionControllerWithURL:" },
        { "_OBJC_CLASS_$_NSMutableAttributedString", NULL, 0, "-addAttribute:value:range:" },
        { "_UIGraphicsBeginImageContextWithOptions", (void *)GHLegacyGraphicsBeginImageContextWithOptions, 0 },
        { "_UIBackgroundTaskInvalid", (void *)&kGHUIBackgroundTaskInvalid, 0 },
    };
    gGHRebindEntries = entries;
    gGHRebindCount = sizeof(entries) / sizeof(entries[0]);
    GHRebindMainImage();
    gGHRebindEntries = NULL;
    gGHRebindCount = 0;

    GHLegacyInstallMethodPolyfills();
    NSSetUncaughtExceptionHandler(GHLegacyUncaughtException);
    NSLog(@"GHLegacyRuntime: iOS 3 mode, %u imports redirected", gGHReboundSlots);
    [pool drain];
}

@interface GHLegacyRuntimeLoader : NSObject
@end

@implementation GHLegacyRuntimeLoader

+ (void)load {
    GHLegacyRuntimeInstall();
}

@end
