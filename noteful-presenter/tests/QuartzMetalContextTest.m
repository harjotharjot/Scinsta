#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <stdio.h>
#import <stdlib.h>

typedef CGContextRef (*CreateMetalContext)(id<MTLTexture>,size_t,size_t,size_t,size_t,CGColorSpaceRef,CGBitmapInfo);
typedef CGImageRef (*CreateMetalImage)(CGContextRef);
typedef id<MTLTexture> (*GetMetalTexture)(CGContextRef);
typedef size_t (*GetDimension)(CGContextRef);

static CGPDFDocumentRef fixturePDF(void) {
    NSMutableData *bytes=[NSMutableData data];
    CGDataConsumerRef consumer=CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)bytes);
    CGRect box=CGRectMake(0,0,420,540);
    CGContextRef context=CGPDFContextCreate(consumer,&box,NULL);
    CGDataConsumerRelease(consumer);
    if (!context) return NULL;
    CGPDFContextBeginPage(context,NULL);
    CGContextSetRGBFillColor(context,.62,.74,.92,1);
    CGContextFillRect(context,CGRectMake(13,25,370,418));
    CGContextSetBlendMode(context,kCGBlendModeOverlay);
    CGContextSetRGBFillColor(context,.93,.42,.14,.59);
    CGContextFillEllipseInRect(context,CGRectMake(70,36,180,320));
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);
    CGPDFDocumentRef document=CGPDFDocumentCreateWithProvider(provider);
    CGDataProviderRelease(provider);
    return document;
}

static void draw(CGContextRef context,CGPDFPageRef page,CGRect target,CGRect camera) {
    CGContextSaveGState(context);
    CGContextSetBlendMode(context,kCGBlendModeCopy);
    CGContextSetRGBFillColor(context,1,1,1,1);
    CGContextFillRect(context,target);
    CGContextSetBlendMode(context,kCGBlendModeNormal);
    CGContextScaleCTM(context,target.size.width/camera.size.width,target.size.height/camera.size.height);
    CGContextTranslateCTM(context,-camera.origin.x,-camera.origin.y);
    CGContextDrawPDFPage(context,page);
    CGContextSetRGBFillColor(context,.08,.25,.60,.91);
    CGContextAddEllipseInRect(context,CGRectMake(50,60,160,130));
    CGContextAddEllipseInRect(context,CGRectMake(89,80,108,62));
    CGContextEOFillPath(context);
    CGContextSetBlendMode(context,kCGBlendModeMultiply);
    CGContextSetRGBFillColor(context,.92,.87,.15,.44);
    CGContextFillRect(context,CGRectMake(11,83,242,35));
    CGContextRestoreGState(context);
}

int main(void) {
    @autoreleasepool {
        void *framework=dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",RTLD_LOCAL|RTLD_NOLOAD);
        if (!framework) return 77;
        CreateMetalContext create=dlsym(framework,"CGMetalContextCreate");
        CreateMetalImage imageFromContext=dlsym(framework,"CGMetalContextCreateImage");
        GetMetalTexture getTexture=dlsym(framework,"CGMetalContextGetTexture");
        GetDimension getWidth=dlsym(framework,"CGMetalContextGetWidth");
        GetDimension getHeight=dlsym(framework,"CGMetalContextGetHeight");
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        if (!create||!imageFromContext||!getTexture||!getWidth||!getHeight||!device) {
            printf("quartz_metal_context=unavailable\n");
            return 77;
        }

        const size_t width=640,height=800,stride=width*4;
        MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                               width:width height:height mipmapped:NO];
        descriptor.storageMode=MTLStorageModeShared;
        descriptor.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
        id<MTLTexture> texture=[device newTextureWithDescriptor:descriptor];
        CGBitmapInfo layout=kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst;
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef metal=texture&&space?create(texture,width,height,8,32,space,layout):NULL;
        if (!metal || getWidth(metal)!=width || getHeight(metal)!=height || getTexture(metal)!=texture) {
            printf("quartz_metal_context=creation_rejected\n");
            if (metal) CGContextRelease(metal);
            if (space) CGColorSpaceRelease(space);
            return 77;
        }

        CGContextRef reference=CGBitmapContextCreate(NULL,width,height,8,stride,space,layout);
        CGContextRef observed=CGBitmapContextCreate(NULL,width,height,8,stride,space,layout);
        CGColorSpaceRelease(space);
        CGPDFDocumentRef document=fixturePDF();
        CGPDFPageRef pdf=document?CGPDFDocumentGetPage(document,1):NULL;
        int status=1;
        if (reference&&observed&&pdf) {
            const CGRect cameras[]={CGRectMake(0,0,420,540),CGRectMake(63,7,409,510),CGRectMake(51,67,99,109),
                                    CGRectMake(92.15,75.9,24,30),CGRectMake(3.6,14.75,376,470)};
            const CGRect output=CGRectMake(0,0,width,height);
            status=0;
            for (size_t i=0;i<sizeof(cameras)/sizeof(*cameras);i++) {
                draw(reference,pdf,output,cameras[i]);
                CFTimeInterval start=CACurrentMediaTime();
                draw(metal,pdf,output,cameras[i]);
                CGContextFlush(metal);
                CGImageRef image=imageFromContext(metal);
                double milliseconds=(CACurrentMediaTime()-start)*1000;
                if (!image||CGImageGetWidth(image)!=width||CGImageGetHeight(image)!=height) {
                    if (image) CGImageRelease(image);
                    status=1;
                    break;
                }
                CGContextSetBlendMode(observed,kCGBlendModeCopy);
                CGContextSetInterpolationQuality(observed,kCGInterpolationNone);
                CGContextDrawImage(observed,output,image);
                CGImageRelease(image);
                const uint8_t *a=CGBitmapContextGetData(reference),*b=CGBitmapContextGetData(observed);
                size_t different=0;
                for (size_t p=0;p<width*height;p++) {
                    size_t k=p*4;
                    different+=abs(a[k]-b[k])>8||abs(a[k+1]-b[k+1])>8||abs(a[k+2]-b[k+2])>8||a[k+3]!=b[k+3];
                }
                printf("quartz_metal_fixture=%zu mismatched_pixels=%zu total_pixels=%zu draw_and_snapshot_ms=%.3f\n",
                    i,different,width*height,milliseconds);
                if (different>width*height/200) status=1;
            }
        }
        if (reference) CGContextRelease(reference);
        if (observed) CGContextRelease(observed);
        if (document) CGPDFDocumentRelease(document);
        CGContextRelease(metal);
        return status;
    }
}
