#import "NFVectorScene.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <vector>

static CGColorRef color(CGFloat r,CGFloat g,CGFloat b,CGFloat a) {
    CGColorSpaceRef sRGB=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGFloat components[]={r,g,b,a};
    CGColorRef value=CGColorCreate(sRGB,components);
    CGColorSpaceRelease(sRGB);
    return value;
}

static NFVectorPaint *paint(CGPathRef path,CGFloat r,CGFloat g,CGFloat b,CGFloat a,
                             CGRect clip,BOOL evenOdd,NFVectorBlend blend) {
    CGColorRef c=color(r,g,b,a);
    NFVectorPaint *p=[[NFVectorPaint alloc] initWithOutline:path color:c
                                                     clip:clip evenOdd:evenOdd blend:blend];
    CGColorRelease(c);
    assert(p);
    return p;
}

static NSArray<NFVectorPaint *> *samplePaints(void) {
    CGMutablePathRef ink=CGPathCreateMutable();
    CGPathAddEllipseInRect(ink,NULL,CGRectMake(20,20,160,105));
    CGPathAddRect(ink,NULL,CGRectMake(47,47,37,26));
    NFVectorPaint *pen=paint(ink,.22,.49,.84,1,CGRectNull,YES,NFVectorBlendNormal);
    CGPathRelease(ink);
    CGPathRef stroke=CGPathCreateWithRect(CGRectMake(23,29,158,87),NULL);
    NFVectorPaint *highlighter=paint(stroke,1,.61,.08,.47,CGRectMake(28,38,139,52),NO,NFVectorBlendMultiply);
    CGPathRelease(stroke);
    CGPathRef top=CGPathCreateWithRect(CGRectMake(91,44,32,21),NULL);
    NFVectorPaint *translucent=paint(top,.76,.19,.25,.85,CGRectNull,NO,NFVectorBlendNormal);
    CGPathRelease(top);
    return @[pen,highlighter,translucent];
}

static void checkViewport(NFVectorScene *scene,id<MTLCommandQueue> queue,id<MTLTexture> texture,
                          NSArray<NFVectorPaint *> *paints,CGRect viewport) {
    NSUInteger width=texture.width,height=texture.height;
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    assert([scene encodeViewport:viewport texture:texture commandBuffer:commands]);
    [commands commit];
    [commands waitUntilCompleted];
    assert(commands.status==MTLCommandBufferStatusCompleted);

    const size_t stride=width*4;
    std::vector<uint8_t> actual(stride*height),expected(stride*height);
    [texture getBytes:actual.data() bytesPerRow:stride
           fromRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0];
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(expected.data(),width,height,8,stride,space,
                                  kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    assert(context);
    CGContextSetRGBFillColor(context,1,1,1,1);
    CGContextFillRect(context,CGRectMake(0,0,width,height));
    CGContextTranslateCTM(context,0,height);
    CGContextScaleCTM(context,width/viewport.size.width,-(double)height/viewport.size.height);
    CGContextTranslateCTM(context,-viewport.origin.x,-viewport.origin.y);
    for (NFVectorPaint *paint in paints) {
        CGContextSaveGState(context);
        if (!CGRectIsNull(paint.clip)) CGContextClipToRect(context,paint.clip);
        CGContextSetFillColorWithColor(context,paint.color);
        CGContextSetBlendMode(context,paint.blend==NFVectorBlendMultiply?kCGBlendModeMultiply:kCGBlendModeNormal);
        CGContextAddPath(context,paint.outline);
        if (paint.evenOdd) CGContextEOFillPath(context); else CGContextFillPath(context);
        CGContextRestoreGState(context);
    }
    CGContextRelease(context);

    NSUInteger flat=0,changed=0;
    auto delta=[](const uint8_t *a,const uint8_t *b) {
        return std::max({abs(a[0]-b[0]),abs(a[1]-b[1]),abs(a[2]-b[2]),abs(a[3]-b[3])});
    };
    for (NSUInteger y=1;y+1<height;y++) {
        for (NSUInteger x=1;x+1<width;x++) {
            size_t at=y*stride+x*4;
            const uint8_t *p=expected.data()+at;
            if (delta(p,actual.data()+at)<=4) continue;
            changed++;
            if (delta(p,p-4)<=3&&delta(p,p+4)<=3&&delta(p,p-stride)<=3&&delta(p,p+stride)<=3)
                flat++;
        }
    }
    printf("viewport_width=%.3f differing=%lu flat_differing=%lu\n",viewport.size.width,
           (unsigned long)changed,(unsigned long)flat);
    fflush(stdout);
    assert(flat==0&&changed<width*height/50);
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        if (!device) return 77;
        id<MTLCommandQueue> queue=[device newCommandQueue];
        NSArray<NFVectorPaint *> *sample=samplePaints();
        CGColorRef white=color(1,1,1,1);
        NSError *error=nil;
        NFVectorScene *scene=[[NFVectorScene alloc] initWithDevice:device paints:sample background:white error:&error];
        CGColorRelease(white);
        if (!scene) {
            fprintf(stderr,"Vector initialization failed: %s\n",error.localizedDescription.UTF8String?:"geometry");
            return 1;
        }
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                  width:512 height:384 mipmapped:NO];
        desc.storageMode=MTLStorageModeShared;
        desc.usage=MTLTextureUsageRenderTarget;
        id<MTLTexture> texture=[device newTextureWithDescriptor:desc];
        assert(texture && queue);
        const CGRect cameras[]={
            {{0,0},{200,150}},{{47,37},{64,48}},{{109,86},{17.5,13.125}},
            {{32,20},{161,120.75}},{{56,23},{12,9}},{{31,28},{91,68.25}}
        };
        NSUInteger initial=scene.residentGeometryBytes;
        for (CGRect rect:cameras) checkViewport(scene,queue,texture,sample,rect);
        assert(scene.residentGeometryBytes==initial);
        printf("immutable_geometry_bytes=%lu\n",(unsigned long)initial);
    }
    return 0;
}
