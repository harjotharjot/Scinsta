#import "NFNativeTileCheck.h"
#import <stdlib.h>

static CGContextRef contextFor(NSMutableData *storage, size_t w, size_t h) {
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!color) return NULL;
    CGContextRef context=CGBitmapContextCreate(storage.mutableBytes,w,h,8,w*4,color,
                                               kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(color);
    return context;
}

static unsigned difference(const uint8_t *a,const uint8_t *b) {
    unsigned worst=0;
    for (size_t c=0;c<4;c++) {
        unsigned delta=(unsigned)abs(a[c]-b[c]);
        if (delta>worst) worst=delta;
    }
    return worst;
}

static NFNativeTileComparison comparePixels(CGImageRef image,NSData *pixels,size_t bytesPerRow,BOOL full) {
    NFNativeTileComparison result={0};
    if (!image) return result;
    const size_t w=CGImageGetWidth(image), h=CGImageGetHeight(image);
    if (w<5 || h<5 || w>2048 || h>2048 || w*h>2000000 ||
        bytesPerRow<w*4 || bytesPerRow>pixels.length/h) return result;
    NSMutableData *reference=[NSMutableData dataWithLength:w*h*4];
    CGContextRef ref=contextFor(reference,w,h);
    if (ref) {
        CGContextSetInterpolationQuality(ref,kCGInterpolationNone);
        CGContextDrawImage(ref,CGRectMake(0,0,w,h),image);
        CGContextFlush(ref);
        const uint8_t *a=reference.bytes, *b=pixels.bytes;
        const size_t stride=w*4;
        const size_t inset=full?0:2;
        for (size_t y=inset;y<h-inset;y++) {
            for (size_t x=inset;x<w-inset;x++) {
                const uint8_t *p=a+y*stride+x*4, *q=b+y*bytesPerRow+x*4;
                result.pixels++;
                unsigned delta=difference(p,q);
                BOOL edge=(x>0&&difference(p,p-4)>6) || (x+1<w&&difference(p,p+4)>6) ||
                          (y>0&&difference(p,p-stride)>6) || (y+1<h&&difference(p,p+stride)>6);
                result.textured+=edge;
                result.different+=delta>8;
                result.interior+=delta>24 && !edge;
            }
        }
    }
    if (ref) CGContextRelease(ref);
    return result;
}

NFNativeTileComparison NFCompareNativeTilePixels(CGImageRef image,NSData *pixels,size_t bytesPerRow) {
    return comparePixels(image,pixels,bytesPerRow,NO);
}

NFNativeTileComparison NFCompareNativeTilePixelsFull(CGImageRef image,NSData *pixels,size_t bytesPerRow) {
    return comparePixels(image,pixels,bytesPerRow,YES);
}

NFNativeTileComparison NFCompareNativeTile(NFNativeDisplayList *recording,
                                           CGImageRef image,CGRect frame) {
    NFNativeTileComparison result={0};
    if (!recording || !image || CGRectIsEmpty(frame)) return result;
    const size_t w=CGImageGetWidth(image), h=CGImageGetHeight(image);
    if (w<5 || h<5 || w>2048 || h>2048 || w*h>2000000) return result;
    NSMutableData *candidate=[NSMutableData dataWithLength:w*h*4];
    CGContextRef replay=contextFor(candidate,w,h);
    if (!replay) return result;
    CGContextTranslateCTM(replay,0,h);
    CGContextScaleCTM(replay,w/frame.size.width,-(CGFloat)h/frame.size.height);
    CGContextTranslateCTM(replay,-frame.origin.x,-frame.origin.y);
    [recording drawInContext:replay];
    CGContextFlush(replay);
    CGContextRelease(replay);
    return NFCompareNativeTilePixels(image,candidate,w*4);
}
