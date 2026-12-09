#include <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>

#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#endif

// Read exported function entry points before choosing any private signatures.
int main(void) {
    const char *names[] = {
        "CGDisplayListCreate",
        "CGDisplayListCreateCopy",
        "CGDisplayListCreateWithRect",
        "CGDisplayListContextCreate",
        "CGDisplayListDrawInContext",
        "CGDisplayListEnumerateEntriesWithOptions",
        "CGDisplayListGetNumberOfEntries",
        "CGDisplayListEntryGetType",
        "CGDisplayListEntryPathGetCTM",
        "CGDisplayListEntryStateGetAlpha",
        "CGDisplayListEntryStateGetCompositeOperation",
        "CGDisplayListEntryStateGetClipStack",
        "CGDisplayListEntryGetBoundingBox",
        "CGDisplayListEntryRectsCopyRects",
        "CGDisplayListEntryRectsGetCTM",
        "CGDisplayListEntryRectsGetDrawingMode",
        "CGClipStackGetCount",
        "CGClipStackGetClipAtIndex",
        "CGClipStackGetRect",
        "CGClipStackGetBounds",
        "CGClipGetType",
        "CGClipGetRect",
        "CGClipGetPath",
        "CGDisplayListRelease",
        "CGMetalContextCreate",
        "CGMetalContextGetWidth",
        "CGMetalContextGetHeight",
        "CGMetalContextGetBitsPerComponent",
        "CGMetalContextGetBitsPerPixel",
        "CGMetalContextGetBitmapInfo",
        "CGMetalContextGetColorSpace",
        "CGMetalContextGetTexture",
        "CGMetalContextCreateImage",
        "CGContextFlush",
        "CGContextSynchronize",
    };
    void *framework = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                             RTLD_LOCAL | RTLD_NOW);
    if (!framework) {
        fprintf(stderr, "CoreGraphics: %s\n", dlerror());
        return 1;
    }
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        void *symbol = dlsym(framework, names[i]);
        if (!symbol) {
            printf("%s unavailable\n", names[i]);
            continue;
        }
#if __has_feature(ptrauth_calls)
        symbol = ptrauth_strip(symbol, ptrauth_key_function_pointer);
#endif
        const uint8_t *code = symbol;
        printf("%s %p ", names[i], symbol);
        for (size_t j = 0; j < 256; j++) printf("%02x", code[j]);
        putchar('\n');
    }
    return 0;
}
