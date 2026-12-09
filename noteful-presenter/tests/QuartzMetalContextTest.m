#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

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

static size_t mismatched(const uint8_t *reference,const uint8_t *image,size_t width,size_t height,
                         BOOL flipImage) {
    size_t different=0;
    for (size_t y=0;y<height;y++) {
        const uint8_t *a=reference+y*width*4;
        const uint8_t *b=image+(flipImage?height-1-y:y)*width*4;
        for (size_t k=0;k<width*4;k+=4) {
            different+=abs(a[k]-b[k])>8||abs(a[k+1]-b[k+1])>8||abs(a[k+2]-b[k+2])>8||a[k+3]!=b[k+3];
        }
    }
    return different;
}

int main(int argc,char **argv) {
    @autoreleasepool {
        BOOL fullSize=argc==2&&!strcmp(argv[1],"--ipad-size");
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

        const size_t width=fullSize?2048:640,height=fullSize?2752:800,stride=width*4;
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
        id<MTLCommandQueue> queue=[device newCommandQueue];
        id<MTLBuffer> readback=[device newBufferWithLength:stride*height options:MTLResourceStorageModeShared];
        CGPDFDocumentRef document=fixturePDF();
        CGPDFPageRef pdf=document?CGPDFDocumentGetPage(document,1):NULL;
        int status=1;
        if (reference&&observed&&pdf&&queue&&readback) {
            const CGRect cameras[]={CGRectMake(0,0,420,540),CGRectMake(63,7,409,510),CGRectMake(51,67,99,109),
                                    CGRectMake(92.15,75.9,24,30),CGRectMake(3.6,14.75,376,470)};
            const CGRect output=CGRectMake(0,0,width,height);
            status=0;
            for (size_t i=0;i<sizeof(cameras)/sizeof(*cameras);i++) {
                draw(reference,pdf,output,cameras[i]);
                CFTimeInterval start=CACurrentMediaTime();
                draw(metal,pdf,output,cameras[i]);
                CGContextFlush(metal);
                CGContextSynchronize(metal);
                double synchronized=(CACurrentMediaTime()-start)*1000;
                id<MTLCommandBuffer> commands=[queue commandBuffer];
                id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
                [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                           sourceSize:MTLSizeMake(width,height,1) toBuffer:readback destinationOffset:0
                   destinationBytesPerRow:stride destinationBytesPerImage:stride*height];
                [blit endEncoding];
                [commands commit];
                [commands waitUntilCompleted];
                if (commands.status!=MTLCommandBufferStatusCompleted) { status=1;break; }
                const uint8_t *expected=CGBitmapContextGetData(reference);
                size_t textureDifferent=mismatched(expected,readback.contents,width,height,NO);
                size_t textureFlipped=mismatched(expected,readback.contents,width,height,YES);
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
                const uint8_t *snapshot=CGBitmapContextGetData(observed);
                size_t different=mismatched(expected,snapshot,width,height,NO);
                size_t textureSnapshot=mismatched(snapshot,readback.contents,width,height,NO);
                printf("quartz_metal_fixture=%zu mismatched_pixels=%zu texture_mismatch=%zu flipped_texture_mismatch=%zu "
                       "texture_snapshot_mismatch=%zu total_pixels=%zu synchronize_ms=%.3f draw_readback_and_snapshot_ms=%.3f\n",
                    i,different,textureDifferent,textureFlipped,textureSnapshot,width*height,synchronized,milliseconds);
                if (different>width*height/200||textureDifferent>width*height/200||textureSnapshot) status=1;
            }
        }
        if (reference) CGContextRelease(reference);
        if (observed) CGContextRelease(observed);
        if (document) CGPDFDocumentRelease(document);
        CGContextRelease(metal);
        return status;
    }
}
