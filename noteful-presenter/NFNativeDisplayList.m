#import "NFNativeDisplayList.h"
#import <dlfcn.h>
#import <math.h>

typedef struct CGDisplayList *NFDisplayListRef;

typedef struct {
    NFDisplayListRef (*create)(CFDictionaryRef, CGRect);
    CGContextRef (*makeContext)(NFDisplayListRef);
    NFDisplayListRef (*copy)(NFDisplayListRef);
    CFStringRef clipKey;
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
        api.copy = dlsym(framework, "CGDisplayListCreateCopy");
        const CFStringRef *key = dlsym(framework, "kCGDisplayListClipRecordingToFrameKey");
        if (key) api.clipKey = *key;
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
    return [self recordBounds:bounds clipRecording:NO draw:draw];
}

+ (instancetype)recordBounds:(CGRect)bounds clipRecording:(BOOL)clipRecording
                        draw:(BOOL (^)(CGContextRef))draw {
    if (!draw || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        bounds.size.width <= 0 || bounds.size.height <= 0) return nil;

    NFDisplayListAPI api = displayListAPI();
    if (!api.create || !api.makeContext || !api.draw || !api.release ||
        !api.count || !api.enumerate) return nil;

    if (clipRecording && !api.clipKey) return nil;
    NSDictionary *options = clipRecording ? @{(__bridge NSString *)api.clipKey: @YES} : nil;
    NFDisplayListRef list = api.create((__bridge CFDictionaryRef)options, bounds);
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

- (NFNativeDisplayList *)independentCopy {
    NFDisplayListAPI api=displayListAPI();
    if (!_list || !api.copy) return nil;
    NFDisplayListRef copy=api.copy(_list);
    if (!copy) return nil;
    NFNativeDisplayList *result=[NFNativeDisplayList new];
    if (!result) {
        api.release(copy);
        return nil;
    }
    result->_list=copy;
    result->_entryCount=api.count(copy);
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
