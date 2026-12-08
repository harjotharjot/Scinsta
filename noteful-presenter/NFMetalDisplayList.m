#import "NFMetalDisplayList.h"
#import <dlfcn.h>
#import <math.h>

typedef CGContextRef (*NFCreateMetalCGContext)(id<MTLTexture>, size_t width, size_t height,
                                               size_t bitsPerComponent, size_t bytesPerRow,
                                               CGColorSpaceRef colorSpace, CGBitmapInfo bitmapInfo);

BOOL NFDrawNativeDisplayListToTexture(NFNativeDisplayList *list,
                                     id<MTLTexture> texture,
                                     CGRect modelViewport) {
    if (!list.entryCount || !texture || texture.framebufferOnly || texture.sampleCount != 1 ||
        texture.pixelFormat != MTLPixelFormatBGRA8Unorm ||
        !isfinite(modelViewport.origin.x) || !isfinite(modelViewport.origin.y) ||
        !isfinite(modelViewport.size.width) || !isfinite(modelViewport.size.height) ||
        modelViewport.size.width <= 0 || modelViewport.size.height <= 0) return NO;

    static NFCreateMetalCGContext makeContext;
    static id<MTLTexture> (*getTexture)(CGContextRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        makeContext = dlsym(RTLD_DEFAULT, "CGMetalContextCreate");
        getTexture = dlsym(RTLD_DEFAULT, "CGMetalContextGetTexture");
    });
    if (!makeContext || !getTexture) return NO;

    const size_t width = texture.width, height = texture.height;
    if (!width || !height || width > 8192 || height > 8192) return NO;

    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!colorSpace) return NO;
    CGContextRef context = makeContext(texture, width, height, 8, width * 4, colorSpace,
                                        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(colorSpace);
    if (!context) return NO;
    if (getTexture(context) != texture) {
        CGContextRelease(context);
        return NO;
    }

    CGContextClearRect(context, CGRectMake(0, 0, width, height));
    CGContextScaleCTM(context, width / modelViewport.size.width, height / modelViewport.size.height);
    CGContextTranslateCTM(context, -modelViewport.origin.x, -modelViewport.origin.y);
    [list drawInContext:context];
    // The Core Graphics context owns its submit queue. Establish the write
    // boundary before another queue reads the texture or presents a drawable.
    CGContextFlush(context);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CGContextSynchronize(context);
#pragma clang diagnostic pop
    CGContextRelease(context);
    return YES;
}
