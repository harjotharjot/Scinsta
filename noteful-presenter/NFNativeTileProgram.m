#import "NFNativeTileProgram.h"
#import <math.h>
#import <string.h>

@implementation NFNativeTileProgram {
    CGColorSpaceRef _color;
    CGBitmapInfo _bitmapInfo;
}

static BOOL isSupportedBitmap(CGContextRef bitmap) {
    if (!bitmap || CGBitmapContextGetBitsPerComponent(bitmap)!=8 ||
        CGBitmapContextGetBitsPerPixel(bitmap)!=32) return NO;
    CGColorSpaceRef color=CGBitmapContextGetColorSpace(bitmap);
    if (!color || CGColorSpaceGetModel(color)!=kCGColorSpaceModelRGB ||
        CGColorSpaceUsesExtendedRange(color)) return NO;
    size_t width=CGBitmapContextGetWidth(bitmap),height=CGBitmapContextGetHeight(bitmap);
    if (!width || !height || width>2048 || height>2048) return NO;
    CGAffineTransform transform=CGContextGetCTM(bitmap);
    return isfinite(transform.a) && isfinite(transform.d) && isfinite(transform.tx) &&
           isfinite(transform.ty) && transform.a!=0 && transform.d!=0 &&
           transform.b==0 && transform.c==0;
}

+ (instancetype)recordInBitmap:(CGContextRef)bitmap
                     operation:(void (^)(CGContextRef))operation {
    if (!operation || !isSupportedBitmap(bitmap)) return nil;
    const size_t width=CGBitmapContextGetWidth(bitmap),height=CGBitmapContextGetHeight(bitmap);
    CGAffineTransform transform=CGContextGetCTM(bitmap);
    CGColorSpaceRef color=CGBitmapContextGetColorSpace(bitmap);
    const CGRect tile=CGRectMake(0,0,width,height);
    const CGRect clip=CGContextGetClipBoundingBox(bitmap);
    CGInterpolationQuality interpolation=CGContextGetInterpolationQuality(bitmap);
    CGAffineTransform text=CGContextGetTextMatrix(bitmap);
    NFNativeDisplayList *commands=[NFNativeDisplayList recordBounds:tile draw:^BOOL(CGContextRef recorder) {
        CGContextConcatCTM(recorder,transform);
        CGContextClipToRect(recorder,clip);
        CGContextSetInterpolationQuality(recorder,interpolation);
        CGContextSetTextMatrix(recorder,text);
        CGContextSetFillColorSpace(recorder,color);
        CGContextSetStrokeColorSpace(recorder,color);
        operation(recorder);
        return YES;
    }];
    if (!commands) return nil;
    NFNativeTileProgram *program=[self new];
    program->_commands=commands;
    program->_width=width;
    program->_height=height;
    program->_density=fmin(fabs(transform.a),fabs(transform.d));
    program->_color=CGColorSpaceRetain(color);
    program->_bitmapInfo=CGBitmapContextGetBitmapInfo(bitmap);
    return program;
}

- (void)dealloc {
    if (_color) CGColorSpaceRelease(_color);
}

- (BOOL)opaqueTarget {
    CGImageAlphaInfo alpha=_bitmapInfo&kCGBitmapAlphaInfoMask;
    return alpha==kCGImageAlphaNoneSkipFirst||alpha==kCGImageAlphaNoneSkipLast;
}

- (void)replayInContext:(CGContextRef)context tileRect:(CGRect)tileRect {
    if (!context||CGRectIsEmpty(tileRect)||CGRectIsInfinite(tileRect)) return;
    CGContextSaveGState(context);
    CGContextClipToRect(context,tileRect);
    CGContextTranslateCTM(context,tileRect.origin.x,tileRect.origin.y);
    CGContextScaleCTM(context,tileRect.size.width/_width,tileRect.size.height/_height);
    [_commands drawInContext:context];
    CGContextRestoreGState(context);
}

- (BOOL)matchesNativeImage:(CGImageRef)image {
    if (!image || CGImageGetWidth(image)!=_width || CGImageGetHeight(image)!=_height ||
        !CGImageGetColorSpace(image) || !CFEqual(CGImageGetColorSpace(image),_color)) return NO;
    CGBitmapInfo layout=kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst;
    CGContextRef reference=CGBitmapContextCreate(NULL,_width,_height,8,0,_color,layout);
    CGContextRef candidate=CGBitmapContextCreate(NULL,_width,_height,8,0,_color,layout);
    BOOL match=NO;
    if (reference&&candidate) {
        CGRect tile=CGRectMake(0,0,_width,_height);
        CGContextSetBlendMode(reference,kCGBlendModeCopy);
        CGContextSetInterpolationQuality(reference,kCGInterpolationNone);
        CGContextDrawImage(reference,tile,image);
        if (self.opaqueTarget) {
            CGContextSetRGBFillColor(candidate,0,0,0,1);
            CGContextFillRect(candidate,tile);
        }
        [self replayInContext:candidate tileRect:tile];
        size_t aStride=CGBitmapContextGetBytesPerRow(reference);
        size_t bStride=CGBitmapContextGetBytesPerRow(candidate);
        const uint8_t *a=CGBitmapContextGetData(reference),*b=CGBitmapContextGetData(candidate);
        match=a&&b;
        for (size_t y=0;y<_height&&match;y++) {
            match=memcmp(a+y*aStride,b+y*bStride,_width*4)==0;
        }
    }
    if (candidate) CGContextRelease(candidate);
    if (reference) CGContextRelease(reference);
    return match;
}
@end
