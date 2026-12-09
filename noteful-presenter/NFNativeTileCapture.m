#import "NFNativeTileCapture.h"
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <string.h>

typedef void (^NFTileImageActions)(UIGraphicsImageRendererContext *);
typedef UIImage *(*NFTileImageImplementation)(UIGraphicsImageRenderer *,SEL,NFTileImageActions);
typedef CGContextRef (*NFContextGetter)(UIGraphicsImageRendererContext *,SEL);

static NFTileImageImplementation nativeImage;
static NFContextGetter nativeContext;
static os_unfair_lock captureLock=OS_UNFAIR_LOCK_INIT;
static NFNativeTileCaptureResult pendingComparison;
static BOOL pendingRequiresObjectOnTop;
static uintptr_t appSlide;

typedef struct {
    const void *object;
    CGContextRef context;
} NFRecordingContext;
static _Thread_local NFRecordingContext recordingContext;

static CGContextRef contextGetter(UIGraphicsImageRendererContext *self,SEL selector) {
    if (recordingContext.object==(__bridge const void *)self) return recordingContext.context;
    return nativeContext(self,selector);
}

static uintptr_t fieldAt(const void *object,size_t offset) {
    uintptr_t value=0;
    memcpy(&value,(const uint8_t *)object+offset,sizeof(value));
    return value;
}

static BOOL nativeTileAction(NFTileImageActions action,BOOL *includesObjectOnTop) {
    const void *block=(__bridge const void *)action;
    // UIKit's block invoke loads a Swift function and its closure from
    // offsets 0x20 and 0x28. These pointers come from the guarded call site.
    if (!block || fieldAt(block,0x10)!=0x1001de984+appSlide ||
        fieldAt(block,0x20)!=0x10001d4e8+appSlide) return NO;
    const void *closure=(const void *)fieldAt(block,0x28);
    if (!closure || fieldAt(closure,0x10)!=0x100a453b0+appSlide) return NO;
    const void *renderer=(const void *)fieldAt(closure,0x18);
    if (!renderer || fieldAt(renderer,0x50)!=0x100a4169c+appSlide) return NO;
    const void *args=(const void *)fieldAt(renderer,0x58);
    if (!args) return NO;
    const uint8_t *descriptor=(const uint8_t *)fieldAt(args,0x18);
    // The producer takes its partial-update branch only when both the
    // previous image and the descriptor's partial-update flag are present.
    if (!descriptor || (descriptor[1] && fieldAt(args,0x10))) return NO;
    *includesObjectOnTop=fieldAt(descriptor,0x20)!=0;
    return descriptor[3] || *includesObjectOnTop;
}

static UIImage *tileImage(UIGraphicsImageRenderer *self,SEL selector,NFTileImageActions action) {
    uintptr_t caller=(uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0));
    if (caller!=0x100a449cc+appSlide || !os_unfair_lock_trylock(&captureLock)) {
        return nativeImage(self,selector,action);
    }
    NFNativeTileCaptureResult comparison=pendingComparison;
    BOOL includesObjectOnTop=NO;
    if (comparison && nativeTileAction(action,&includesObjectOnTop) &&
        (!pendingRequiresObjectOnTop || includesObjectOnTop)) pendingComparison=nil;
    else comparison=nil;
    os_unfair_lock_unlock(&captureLock);
    if (!comparison) return nativeImage(self,selector,action);

    __block NFNativeTileProgram *program=nil;
    UIImage *image=nativeImage(self,selector,^(UIGraphicsImageRendererContext *context) {
        CGContextRef bitmap=nativeContext(context,@selector(CGContext));
        // Read the initial bitmap geometry before native painting. The
        // producer's original action runs once into its own context too.
        program=[NFNativeTileProgram recordInBitmap:bitmap operation:^(CGContextRef recorder) {
            NFRecordingContext previous=recordingContext;
            recordingContext=(NFRecordingContext){(__bridge const void *)context,recorder};
            @try { action(context); }
            @finally { recordingContext=previous; }
        }];
        action(context);
    });
    NFNativeTileProgram *recording=program;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        BOOL match=[recording matchesNativeImage:image.CGImage];
        dispatch_async(dispatch_get_main_queue(),^{
            comparison(image.CGImage,recording,match,includesObjectOnTop);
        });
    });
    return image;
}

static BOOL installCapture(void) {
    // These bytes cover the original UIKit call and both forwarding
    // closures. Refuse to read captures if the packaged app changes.
    appSlide=(uintptr_t)_dyld_get_image_vmaddr_slide(0);
    const struct { uintptr_t address; uint32_t word; } signatures[]={
        {0x100a449c8,0x94256aae},{0x1001de984,0xd100c3ff},
        {0x10001d4e8,0xa9410a81},{0x100a453b0,0xfd400a80},
        {0x100a4169c,0xa9410e82},{0x100a412a8,0x394006e8},{0x100a4146c,0xf94012f8},
    };
    for (size_t i=0;i<sizeof(signatures)/sizeof(*signatures);i++) {
        const uint32_t *word=(const uint32_t *)(signatures[i].address+appSlide);
        if (*word!=signatures[i].word) return NO;
    }
    Method renderer=class_getInstanceMethod(UIGraphicsImageRenderer.class,@selector(imageWithActions:));
    Method getter=class_getInstanceMethod(UIGraphicsImageRendererContext.class,@selector(CGContext));
    if (!renderer || !getter) return NO;
    nativeContext=(NFContextGetter)method_getImplementation(getter);
    nativeImage=(NFTileImageImplementation)method_getImplementation(renderer);
    if (!nativeContext || !nativeImage) return NO;
    method_setImplementation(getter,(IMP)contextGetter);
    method_setImplementation(renderer,(IMP)tileImage);
    return YES;
}

BOOL NFRequestNativeTileComparison(BOOL requireObjectOnTop,NFNativeTileCaptureResult result) {
    if (!result || !NSThread.isMainThread) return NO;
    static dispatch_once_t once;
    static BOOL installed;
    dispatch_once(&once,^{installed=installCapture();});
    if (!installed) return NO;
    os_unfair_lock_lock(&captureLock);
    BOOL free=pendingComparison==nil;
    if (free) {
        pendingComparison=[result copy];
        pendingRequiresObjectOnTop=requireObjectOnTop;
    }
    os_unfair_lock_unlock(&captureLock);
    return free;
}

void NFCancelNativeTileComparison(void) {
    if (!NSThread.isMainThread) return;
    os_unfair_lock_lock(&captureLock);
    pendingComparison=nil;
    os_unfair_lock_unlock(&captureLock);
}
