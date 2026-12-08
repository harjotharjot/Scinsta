#import "NFNativeTileCache.h"
#import "NFNativeCachePolicy.h"
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <os/proc.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>

@protocol NFNativeMemoryCache <NSObject>
@property(nonatomic) NSUInteger costLimit;
@property(nonatomic, readonly) NSUInteger totalCost;
- (id)objectForKey:(NSString *)key;
@end

static uintptr_t imageSlide;
static id<NFNativeMemoryCache> tileCache;
static _Atomic(uintptr_t) tracedCache;
static _Atomic(bool) tracing;
static _Atomic(NSUInteger) hits;
static _Atomic(NSUInteger) misses;
static NSUInteger originalLimit;
static NSUInteger activeLimit;
static NSUInteger headroom;
static BOOL instrumented;

static BOOL matchesExecutable(void) {
    const struct mach_header_64 *header = (const void *)_dyld_get_image_header(0);
    if (!header || header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64 ||
        header->sizeofcmds > 1024 * 1024) return NO;

    const uint8_t expectedUUID[16] = {
        0xa9, 0x25, 0xc8, 0x99, 0x7c, 0x7b, 0x3c, 0xac,
        0x9f, 0xa6, 0x64, 0xa3, 0x7c, 0x3a, 0xfe, 0x8d
    };
    const uint8_t *cursor = (const uint8_t *)(header + 1);
    const uint8_t *end = cursor + header->sizeofcmds;
    BOOL uuidMatches = NO;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if ((size_t)(end - cursor) < sizeof(struct load_command)) return NO;
        const struct load_command *command = (const void *)cursor;
        if (command->cmdsize < sizeof(*command) || (size_t)(end - cursor) < command->cmdsize) return NO;
        if (command->cmd == LC_UUID && command->cmdsize >= sizeof(struct uuid_command)) {
            uuidMatches = memcmp(((const struct uuid_command *)command)->uuid, expectedUUID, 16) == 0;
        }
        cursor += command->cmdsize;
    }
    if (!uuidMatches) return NO;

    imageSlide = (uintptr_t)_dyld_get_image_vmaddr_slide(0);
    const struct { uintptr_t address; uint32_t opcode; } checks[] = {
        {0x100a434a4, 0x9425adcf}, // Remove the tile from the shared cache.
        {0x100a43688, 0x9425cef6}, // Insert with native cost and age.
        {0x100a45510, 0x9425b9d4}, // Set the native cost limit.
        {0x100a45534, 0xf905c913}, // Publish the initialized shared wrapper.
        {0x100a45608, 0x942591a6}, // Retrieve by the native tile key.
    };
    for (NSUInteger i = 0; i < sizeof(checks) / sizeof(checks[0]); ++i) {
        if (*(const uint32_t *)(imageSlide + checks[i].address) != checks[i].opcode) return NO;
    }
    return YES;
}

BOOL NFNativeTileCacheSupported(void) {
    static BOOL supported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ supported = matchesExecutable(); });
    return supported;
}

static id<NFNativeMemoryCache> existingNativeCache(void) {
    // Read only after Swift's one-time initializer has published the wrapper.
    const uintptr_t *onceState = (const void *)(imageSlide + 0x101b64538);
    if (__atomic_load_n(onceState, __ATOMIC_ACQUIRE) != UINTPTR_MAX) return nil;
    uintptr_t wrapper = *(const uintptr_t *)(imageSlide + 0x101bd7b90);
    if (wrapper < 4096 || wrapper % sizeof(void *) != 0) return nil;
    id cache = (__bridge id)(*(void *const *)(wrapper + 0x10));
    if (!cache || object_getClass(cache) != objc_lookUpClass("PINMemoryCache")) return nil;
    if (![cache respondsToSelector:@selector(costLimit)] ||
        ![cache respondsToSelector:@selector(setCostLimit:)] ||
        ![cache respondsToSelector:@selector(totalCost)]) return nil;
    return cache;
}

static id (*originalLookup)(id, SEL, NSString *);
static id tracedLookup(id self, SEL selector, NSString *key) {
    id result = originalLookup(self, selector, key);
    if (atomic_load_explicit(&tracing, memory_order_relaxed) &&
        (uintptr_t)(__bridge void *)self == atomic_load_explicit(&tracedCache, memory_order_relaxed)) {
        if (result) atomic_fetch_add_explicit(&hits, 1, memory_order_relaxed);
        else atomic_fetch_add_explicit(&misses, 1, memory_order_relaxed);
    }
    return result;
}

static void installLookupDiagnostic(void) {
    if (instrumented) return;
    SEL selector = @selector(objectForKey:);
    Class cls = object_getClass(tileCache);
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; ++i) {
        Method method = methods[i];
        if (method_getName(method) != selector || method_getNumberOfArguments(method) != 3) continue;
        char resultType[8];
        method_getReturnType(method, resultType, sizeof(resultType));
        if (resultType[0] != '@') break;
        originalLookup = (id (*)(id, SEL, NSString *))method_getImplementation(method);
        if (!originalLookup) break;
        atomic_store_explicit(&tracedCache, (uintptr_t)(__bridge void *)tileCache, memory_order_relaxed);
        method_setImplementation(method, (IMP)tracedLookup);
        instrumented = YES;
        break;
    }
    free(methods);
}

void NFUpdateNativeTileCache(BOOL suspended) {
    if (!NFNativeTileCacheSupported()) return;
    if (!tileCache) {
        tileCache = existingNativeCache();
        if (!tileCache) return;
        activeLimit = originalLimit = tileCache.costLimit;
        if (atomic_load_explicit(&tracing, memory_order_relaxed)) installLookupDiagnostic();
    }
    headroom = os_proc_available_memory();
    NSUInteger limit = NFNativeTileBudget(originalLimit, headroom, suspended, activeLimit > originalLimit);
    if (limit != activeLimit) {
        tileCache.costLimit = limit;
        activeLimit = tileCache.costLimit;
    }
}

void NFSetNativeTileCacheTracing(BOOL enabled) {
    if (enabled) {
        atomic_store_explicit(&hits, 0, memory_order_relaxed);
        atomic_store_explicit(&misses, 0, memory_order_relaxed);
        if (tileCache) installLookupDiagnostic();
    }
    atomic_store_explicit(&tracing, enabled, memory_order_relaxed);
}

NFNativeTileCacheStats NFReadNativeTileCacheStats(void) {
    return (NFNativeTileCacheStats){
        originalLimit, activeLimit, tileCache.totalCost,
        atomic_load_explicit(&hits, memory_order_relaxed),
        atomic_load_explicit(&misses, memory_order_relaxed),
        headroom, instrumented
    };
}
