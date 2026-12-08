#import "../NFNativeTileProgram.h"
#import <assert.h>
#import <stdio.h>
#import <string.h>

static CGContextRef bitmap(size_t width,size_t height,BOOL opaque) {
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo flags=kCGBitmapByteOrder32Little|
        (opaque?kCGImageAlphaNoneSkipFirst:kCGImageAlphaPremultipliedFirst);
    CGContextRef result=CGBitmapContextCreate(NULL,width,height,8,0,color,flags);
    CGColorSpaceRelease(color);
    assert(result);
    return result;
}

static CGPDFDocumentRef testPDF(void) {
    NSMutableData *data=[NSMutableData data];
    CGDataConsumerRef consumer=CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box=CGRectMake(0,0,160,112);
    CGContextRef context=CGPDFContextCreate(consumer,&box,NULL);
    assert(context);
    CGPDFContextBeginPage(context,NULL);
    CGContextSetRGBFillColor(context,.12,.17,.45,1);
    CGContextFillEllipseInRect(context,CGRectMake(26,24,84,62));
    CGContextSetRGBFillColor(context,.15,.66,.71,1);
    CGContextFillRect(context,CGRectMake(9,15,131,12));
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGPDFDocumentRef pdf=CGPDFDocumentCreateWithProvider(provider);
    CGDataProviderRelease(provider);
    assert(pdf);
    return pdf;
}

static void paintProductionOrder(CGContextRef context,CGPDFPageRef pdf,BOOL objectOnTop) {
    CGContextSetRGBFillColor(context,.97,.94,.87,1);
    CGContextFillRect(context,CGRectMake(0,0,160,112));
    CGContextDrawPDFPage(context,pdf);

    CGMutablePathRef erasedInk=CGPathCreateMutable();
    CGPathAddRect(erasedInk,NULL,CGRectMake(22,19,85,24));
    CGPathAddRect(erasedInk,NULL,CGRectMake(48,25,16,12));
    CGContextSetRGBFillColor(context,.31,.08,.63,1);
    CGContextAddPath(context,erasedInk);
    CGContextEOFillPath(context);
    CGPathRelease(erasedInk);

    CGContextSaveGState(context);
    CGContextClipToRect(context,CGRectMake(13,0,136,112));
    CGContextSetBlendMode(context,kCGBlendModeMultiply);
    CGContextSetRGBFillColor(context,1,.71,.06,.39);
    CGContextFillRect(context,CGRectMake(9,24,137,18));
    CGContextRestoreGState(context);

    if (objectOnTop) {
        CGContextSetRGBFillColor(context,.73,.15,.11,.81);
        CGContextFillRect(context,CGRectMake(37,28,29,7));
    }
}

static void tileTransform(CGContextRef context,CGFloat scale) {
    CGContextTranslateCTM(context,-14*scale,123*scale);
    CGContextScaleCTM(context,2*scale,-2*scale);
    CGContextClipToRect(context,CGRectMake(6,11,131,76));
}

int main(void) {
    @autoreleasepool {
        CGPDFDocumentRef pdf=testPDF();
        for (NSUInteger opaque=0;opaque<=1;opaque++) {
            CGContextRef native=bitmap(320,224,opaque!=0);
            CGContextRef edited=bitmap(320,224,opaque!=0);
            tileTransform(native,1);
            tileTransform(edited,1);
            NFNativeTileProgram *program=[NFNativeTileProgram recordInBitmap:native
                operation:^(CGContextRef recorded){
                    paintProductionOrder(recorded,CGPDFDocumentGetPage(pdf,1),YES);
                }];
            assert(program && program.width==320 && program.height==224 && program.density==2);
            paintProductionOrder(native,CGPDFDocumentGetPage(pdf,1),YES);
            paintProductionOrder(edited,CGPDFDocumentGetPage(pdf,1),NO);
            CGImageRef image=CGBitmapContextCreateImage(native);
            CGImageRef removed=CGBitmapContextCreateImage(edited);
            BOOL match=[program matchesNativeImage:image];
            BOOL detected=[program matchesNativeImage:removed]==NO;
            printf("source_opaque=%lu exact_native_tile=%d detected_missing_object_on_top=%d\n",
                   (unsigned long)opaque,match,detected);
            fflush(stdout);
            assert(match && detected);
            CGImageRelease(image);
            CGImageRelease(removed);
            CGContextRelease(native);
            CGContextRelease(edited);
        }
        CGPDFDocumentRelease(pdf);
    }
    return 0;
}
