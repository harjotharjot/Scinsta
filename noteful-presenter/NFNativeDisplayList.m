#import "NFNativeDisplayList.h"
#import <dlfcn.h>
#import <math.h>

typedef struct CGDisplayList *NFDisplayListRef;

typedef struct {
    NFDisplayListRef (*create)(CFDictionaryRef, CGRect);
    CGContextRef (*makeContext)(NFDisplayListRef);
    void (*draw)(NFDisplayListRef, CGContextRef);
    void (*release)(NFDisplayListRef);
    size_t (*count)(NFDisplayListRef);
    void (*enumerate)(NFDisplayListRef, unsigned, void (^)(const void *, bool *));
} NFDisplayListAPI;

static NFDisplayListAPI displayListAPI(void) {
    static NFDisplayListAPI api;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Core Graphics is already loaded as a linked framework.
        void *framework = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                                 RTLD_LOCAL | RTLD_NOLOAD);
        if (!framework) return;
        api.create = dlsym(framework, "CGDisplayListCreateWithRect");
        api.makeContext = dlsym(framework, "CGDisplayListContextCreate");
        api.draw = dlsym(framework, "CGDisplayListDrawInContext");
        api.release = dlsym(framework, "CGDisplayListRelease");
        api.count = dlsym(framework, "CGDisplayListGetNumberOfEntries");
        api.enumerate = dlsym(framework, "CGDisplayListEnumerateEntriesWithOptions");
    });
    return api;
}

@implementation NFNativeDisplayList {
    NFDisplayListRef _list;
    size_t _entryCount;
}

+ (instancetype)recordBounds:(CGRect)bounds draw:(BOOL (^)(CGContextRef))draw {
    if (!draw || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        bounds.size.width <= 0 || bounds.size.height <= 0) return nil;

    NFDisplayListAPI api = displayListAPI();
    if (!api.create || !api.makeContext || !api.draw || !api.release ||
        !api.count || !api.enumerate) return nil;

    NFDisplayListRef list = api.create(NULL, bounds);
    if (!list) return nil;
    BOOL recorded = NO;
    CGContextRef context = api.makeContext(list);
    if (context) {
        @try {
            recorded = draw(context);
        } @finally {
            CGContextRelease(context);
            if (!recorded) api.release(list);
        }
    } else {
        api.release(list);
    }
    if (!recorded) return nil;

    size_t count = api.count(list);
    if (!count) {
        api.release(list);
        return nil;
    }

    NFNativeDisplayList *result = [[self alloc] init];
    if (!result) {
        api.release(list);
        return nil;
    }
    result->_list = list;
    result->_entryCount = count;
    return result;
}

- (void)dealloc {
    if (_list) displayListAPI().release(_list);
}

- (size_t)entryCount {
    return _entryCount;
}

- (void)drawInContext:(CGContextRef)context {
    if (_list && context) displayListAPI().draw(_list, context);
}

- (void)enumerateEntries:(void (^)(const void *, bool *))visitor {
    if (_list && visitor) displayListAPI().enumerate(_list, 0, visitor);
}
@end
