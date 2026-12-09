#import "NFVectorPDF.h"
#import "NFInkOutline.h"
#import "NFIndependentPage.h"
#import "NFQuartzMetalSurface.h"
#import "NFVectorDisplayList.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <cstring>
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
    const NFInkSample samples[]={{{27,100},2},{{46,85},4},{{70,103},9},{{85,117},7},{{106,96},3}};
    CGPathRef eraser=CGPathCreateWithEllipseInRect(CGRectMake(67,98,6,11),NULL);
    CGPathRef inkPath=NFCreateInkOutline(samples,sizeof(samples)/sizeof(*samples),eraser);
    assert(inkPath && !CGPathContainsPoint(inkPath,NULL,CGPointMake(70,103),false));
    assert(CGPathContainsPoint(inkPath,NULL,CGPointMake(85,117),false));
    NFVectorPaint *pressure=paint(inkPath,.16,.54,.23,.89,CGRectNull,NO,NFVectorBlendNormal);
    CGPathRelease(inkPath);
    CGPathRelease(eraser);
    return @[pen,highlighter,translucent,pressure];
}

static void checkViewport(id scene,id<MTLCommandQueue> queue,id<MTLTexture> texture,
                          NSArray<NFVectorPaint *> *paints,CGRect viewport,CGPDFPageRef pdf=NULL,
                          CGAffineTransform placement=CGAffineTransformMake(1,0,0,-1,0,150),
                          CGRect pageBounds=CGRectMake(0,0,200,150),NFNativeDisplayList *recorded=nil) {
    NSUInteger width=texture.width,height=texture.height;
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    assert([scene encodeViewport:viewport texture:texture commandBuffer:commands]);
    const size_t stride=width*4;
    // A drawable can have private GPU storage. Read back its completed pixels
    // through a blit rather than testing only CPU-readable render targets.
    const size_t readbackStride=(stride+255)&~size_t(255);
    id<MTLBuffer> readback=nil;
    if (texture.storageMode==MTLStorageModePrivate) {
        readback=[texture.device newBufferWithLength:readbackStride*height options:MTLResourceStorageModeShared];
        assert(readback);
        id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
        assert(blit);
        [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                   sourceSize:MTLSizeMake(width,height,1) toBuffer:readback destinationOffset:0
           destinationBytesPerRow:readbackStride destinationBytesPerImage:readbackStride*height];
        [blit endEncoding];
    }
    [commands commit];
    [commands waitUntilCompleted];
    assert(commands.status==MTLCommandBufferStatusCompleted);

    std::vector<uint8_t> actual(stride*height),expected(stride*height);
    if (readback) {
        const uint8_t *source=static_cast<const uint8_t *>(readback.contents);
        for (NSUInteger y=0;y<height;y++) std::memcpy(actual.data()+y*stride,source+y*readbackStride,stride);
    } else [texture getBytes:actual.data() bytesPerRow:stride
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
    if (pdf) {
        CGContextSaveGState(context);
        CGContextClipToRect(context,pageBounds);
        CGContextConcatCTM(context,placement);
        CGContextClipToRect(context,CGPDFPageGetBoxRect(pdf,kCGPDFCropBox));
        CGContextDrawPDFPage(context,pdf);
        CGContextRestoreGState(context);
    }
    if (recorded) [recorded drawInContext:context];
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
    for (NSUInteger y=2;y+2<height;y++) {
        for (NSUInteger x=2;x+2<width;x++) {
            size_t at=y*stride+x*4;
            const uint8_t *p=expected.data()+at;
            if (delta(p,actual.data()+at)<=4) continue;
            changed++;
            BOOL sameNeighborhood=YES;
            for (ptrdiff_t dy=-2;dy<=2&&sameNeighborhood;dy++) {
                for (ptrdiff_t dx=-2;dx<=2&&sameNeighborhood;dx++) {
                    const uint8_t *neighbor=p+dy*(ptrdiff_t)stride+dx*4;
                    sameNeighborhood=delta(p,neighbor)<=3;
                }
            }
            flat+=sameNeighborhood;
        }
    }
    printf("viewport_width=%.3f differing=%lu flat_differing=%lu\n",viewport.size.width,
           (unsigned long)changed,(unsigned long)flat);
    fflush(stdout);
    assert(flat==0&&changed<width*height/50);
}

static void checkNativeVectorRecording(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLTexture> texture) {
    const CGRect bounds=CGRectMake(0,0,200,150);
    NSArray<NFVectorPaint *> *samples=samplePaints();
    NFNativeDisplayList *recording=[NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
        for (NFVectorPaint *p in samples) {
            CGContextSaveGState(context);
            if (!CGRectIsNull(p.clip)) CGContextClipToRect(context,p.clip);
            CGContextSetFillColorWithColor(context,p.color);
            CGContextSetBlendMode(context,p.blend==NFVectorBlendMultiply?kCGBlendModeMultiply:kCGBlendModeNormal);
            CGContextTranslateCTM(context,5,4);
            CGContextAddPath(context,p.outline);
            if (p.evenOdd) CGContextEOFillPath(context); else CGContextFillPath(context);
            CGContextRestoreGState(context);
        }
        return YES;
    }];
    NSString *reason=nil;
    NSArray<NFVectorPaint *> *imported=recording?NFImportVectorDisplayList(recording,bounds,&reason):nil;
    if (!imported) fprintf(stderr,"Native vector import failed: %s\n",reason.UTF8String?:"recording");
    assert(imported.count==samples.count);
    CGColorRef white=color(1,1,1,1);
    NFVectorScene *scene=[[NFVectorScene alloc] initWithDevice:device paints:imported background:white error:NULL];
    CGColorRelease(white);
    assert(scene);
    for (CGRect camera:{bounds,CGRectMake(21,25,112,84),CGRectMake(64.5,28.5,28,21)})
        checkViewport(scene,queue,texture,@[],camera,NULL,CGAffineTransformIdentity,bounds,recording);

    for (BOOL raster:{NO,YES}) {
        NFNativeDisplayList *paper=[NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
            CGContextSetRGBFillColor(context,.55,.78,.92,1);
            CGContextFillRect(context,CGRectMake(3,6,192,136));
            CGContextSaveGState(context);
            CGContextClipToRect(context,CGRectMake(8,17,181,111));
            CGContextConcatCTM(context,CGAffineTransformMake(1.05,0,0,1.2,4,-6));
            CGContextSetRGBFillColor(context,.11,.24,.51,.8);
            const CGRect rules[]={CGRectMake(12,12,112,8),CGRectMake(19,42,158,1.3)};
            CGContextFillRects(context,rules,2);
            CGContextRestoreGState(context);
            CGContextSetBlendMode(context,raster?kCGBlendModeScreen:kCGBlendModeNormal);
            CGContextSetRGBFillColor(context,.88,.32,.75,.65);
            CGContextAddEllipseInRect(context,CGRectMake(73,21,92,66));
            CGContextFillPath(context);
            return YES;
        }];
        assert(paper);
        CGColorRef base=color(1,1,1,1);
        NFIndependentPage *page=[[NFIndependentPage alloc] initWithDevice:device bounds:bounds
            paper:base paperRecording:paper ink:imported error:NULL];
        CGColorRelease(base);
        assert(page&&page.requiresBackdropRasterization==raster);
        for (CGRect camera:{bounds,CGRectMake(64.5,28.5,28,21)})
            checkViewport(page,queue,texture,imported,camera,NULL,CGAffineTransformIdentity,bounds,paper);
    }
    NFNativeDisplayList *unsupported=[NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
        CGContextAddEllipseInRect(context,CGRectMake(10,10,120,55));
        CGContextFillPath(context);
        CGContextSetBlendMode(context,kCGBlendModeScreen);
        CGContextAddEllipseInRect(context,CGRectMake(50,25,120,99));
        CGContextFillPath(context);
        return YES;
    }];
    assert(unsupported&&!NFImportVectorDisplayList(unsupported,bounds,&reason)&&reason.length);
    printf("checked_native_paths_ordered_blending_and_whole_recording_rejection\n");
}

static NSString *streamObject(NSString *attributes,NSString *content) {
    return [NSString stringWithFormat:@"<< %@ /Length %lu >>\nstream\n%@\nendstream",attributes,
            (unsigned long)[content lengthOfBytesUsingEncoding:NSUTF8StringEncoding],content];
}

static CGPDFDocumentRef makePDF(NSString *content,NSString *attributes=@"",
                                NSString *resources=@"",NSArray<NSString *> *extraObjects=@[]) {
    NSMutableString *pdf=[NSMutableString stringWithString:@"%PDF-1.4\n"];
    NSArray<NSString *> *objects=[@[
        @"<< /Type /Catalog /Pages 2 0 R >>",
        @"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        [NSString stringWithFormat:@"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 150] %@ "
         "/Resources << /Font << /F1 << /Type /Font /Subtype /Type1 "
         "/BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> "
         "/ExtGState << /G1 << /ca 0.56 /CA 0.7 /BM /Multiply >> "
         "/G2 << /ca 0.56 /BM /Screen >> /G3 << /ca 0.56 /BM /Overlay >> >> %@ >> /Contents 4 0 R >>",attributes,resources],
        streamObject(@"",content)
    ] arrayByAddingObjectsFromArray:extraObjects];
    NSMutableArray<NSNumber *> *offsets=[NSMutableArray array];
    for (NSUInteger i=0;i<objects.count;i++) {
        [offsets addObject:@(pdf.length)];
        [pdf appendFormat:@"%lu 0 obj\n%@\nendobj\n",(unsigned long)i+1,objects[i]];
    }
    NSUInteger xref=pdf.length;
    [pdf appendFormat:@"xref\n0 %lu\n0000000000 65535 f \n",(unsigned long)objects.count+1];
    for (NSNumber *offset in offsets) [pdf appendFormat:@"%010llu 00000 n \n",offset.unsignedLongLongValue];
    [pdf appendFormat:@"trailer\n<< /Size %lu /Root 1 0 R >>\nstartxref\n%lu\n%%%%EOF\n",
     (unsigned long)objects.count+1,(unsigned long)xref];
    NSData *data=[pdf dataUsingEncoding:NSUTF8StringEncoding];
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGPDFDocumentRef document=CGPDFDocumentCreateWithProvider(provider);
    CGDataProviderRelease(provider);
    assert(document);
    return document;
}

static void checkNestedForms(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLTexture> texture) {
    NSString *outer=streamObject(@"/Type /XObject /Subtype /Form /BBox [0 0 60 30] "
        "/Matrix [1 0 0 1 45 30] /Resources << /XObject << /Nested 6 0 R >> >>",
        @"-5 -10 85 55 re f /Nested Do 0 0 15 11 re f");
    NSString *inner=streamObject(@"/Type /XObject /Subtype /Form /BBox [0 0 30 35] "
        "/Matrix [0 -1 1 0 18 25] /Resources <<>>",@"0.8 0.2 0.4 rg -5 -5 40 32 re f");
    CGPDFDocumentRef document=makePDF(@"0.19 0.62 0.26 rg q 1 0 0 1 8 11 cm /Outer Do Q 10 18 20 24 re f",
                                     @"",@"/XObject << /Outer 5 0 R >>",@[outer,inner]);
    CGPDFPageRef pdf=CGPDFDocumentGetPage(document,1);
    NSString *failure=nil;
    NSArray<NFVectorPaint *> *paints=NFReadVectorPDFPage(pdf,NULL,&failure);
    if (!paints) fprintf(stderr,"PDF form import failed: %s\n",failure.UTF8String);
    assert(paints.count==4);
    CGColorRef paper=color(1,1,1,1);
    NFVectorScene *scene=[[NFVectorScene alloc] initWithDevice:device paints:paints background:paper error:NULL];
    CGColorRelease(paper);
    assert(scene);
    for (CGRect camera:{CGRectMake(0,0,200,150),CGRectMake(54.25,80.5,52,39),CGRectMake(66,100,16,12)})
        checkViewport(scene,queue,texture,@[],camera,pdf);
    CGPDFDocumentRelease(document);

    NSString *cycle=streamObject(@"/Type /XObject /Subtype /Form /BBox [0 0 60 30] "
        "/Resources << /XObject << /Outer 5 0 R >> >>",@"/Outer Do");
    document=makePDF(@"/Outer Do",@"",@"/XObject << /Outer 5 0 R >>",@[cycle]);
    assert(!NFReadVectorPDFPage(CGPDFDocumentGetPage(document,1),NULL,&failure)&&failure.length);
    CGPDFDocumentRelease(document);
    printf("checked_nested_pdf_form_clipping_and_resource_scope\n");
}

static void checkPlacedPDF(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLTexture> texture,
                           NSArray<NFVectorPaint *> *ink) {
    NSString *pageAttributes=@"/CropBox [23 16 170 121] /Rotate 90";
    NSString *content=@"0.4 0.65 0.8 rg 0 0 200 150 re f 0.9 0.1 0.3 rg 32 32 91 57 re f";
    CGPDFDocumentRef document=makePDF(content,pageAttributes);
    CGPDFPageRef pdf=CGPDFDocumentGetPage(document,1);
    CGRect bounds=CGRectMake(12,8,168,132);
    CGColorRef paper=color(1,1,1,1);
    NSError *error=nil;
    const CGAffineTransform axisAligned=CGAffineTransformMake(0,.82,.90,0,15,-5);
    const CGAffineTransform tilted=CGAffineTransformMake(.25,.82,.90,.13,0,-12);
    for (CGAffineTransform placement:{axisAligned,tilted}) {
        NFIndependentPage *page=[[NFIndependentPage alloc] initWithDevice:device bounds:bounds
            paper:paper PDFPage:pdf pdfToModel:placement ink:ink error:&error];
        assert(page && page.requiresBackdropRasterization==CGAffineTransformEqualToTransform(placement,tilted));
        for (CGRect camera:{CGRectMake(0,0,200,150),CGRectMake(6.2,5.4,161.2,120.9),
                            CGRectMake(34.25,16.875,8,6),CGRectMake(91,48,48,36)}) {
            checkViewport(page,queue,texture,ink,camera,pdf,placement,bounds);
        }
        NFIndependentPage *erased=[page pageByReplacingInk:@[] error:&error];
        assert(erased && erased.requiresBackdropRasterization==page.requiresBackdropRasterization);
        CGRect camera=CGRectMake(22.5,27,87,65.25);
        checkViewport(erased,queue,texture,@[],camera,pdf,placement,bounds);
        checkViewport(page,queue,texture,ink,camera,pdf,placement,bounds);
    }
    NFIndependentPage *invalid=[[NFIndependentPage alloc] initWithDevice:device bounds:bounds
        paper:paper PDFPage:pdf pdfToModel:CGAffineTransformMakeScale(0,1) ink:ink error:&error];
    assert(!invalid && error);
    CGColorRelease(paper);
    CGPDFDocumentRelease(document);
}

static void checkBackdropCancellation(NFIndependentPage *page,id<MTLCommandQueue> queue,id<MTLTexture> texture) {
    CGRect camera=CGRectMake(15,27,120,90);
    NFIndependentFrameResult result;
    NSMutableArray<NFPreparedBackdrop *> *prepared=[NSMutableArray array];
    for (NSUInteger i=0;i<3;i++) {
        NFPreparedBackdrop *frame=[page rasterizeBackdropForViewport:camera width:texture.width
                                                               height:texture.height result:&result];
        assert(frame && result==NFIndependentFrameEncoded);
        [prepared addObject:frame];
    }
    assert(![page rasterizeBackdropForViewport:camera width:texture.width height:texture.height result:&result]);
    assert(result==NFIndependentFramePDFSlotsBusy);
    [prepared removeAllObjects];
    NFPreparedBackdrop *frame=[page rasterizeBackdropForViewport:camera width:texture.width
                                                           height:texture.height result:&result];
    assert(frame && result==NFIndependentFrameEncoded);
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    assert([page encodePreparedBackdrop:frame texture:texture commandBuffer:commands]==NFIndependentFrameEncoded);
    assert([page encodePreparedBackdrop:frame texture:texture commandBuffer:commands]==NFIndependentFrameInvalidTarget);
    [commands commit];
    [commands waitUntilCompleted];
    assert(commands.status==MTLCommandBufferStatusCompleted);
    printf("checked_backdrop_slot_release_after_cancel_and_single_submission\n");

    id<MTLSharedEvent> reached=[texture.device newSharedEvent];
    id<MTLSharedEvent> gate=[texture.device newSharedEvent];
    if (!reached || !gate) return;
    for (NSUInteger i=0;i<3;i++) {
        NFPreparedBackdrop *slot=[page rasterizeBackdropForViewport:camera width:texture.width
                                                              height:texture.height result:&result];
        assert(slot && result==NFIndependentFrameEncoded);
        [prepared addObject:slot];
    }
    commands=[queue commandBuffer];
    assert([page encodePreparedBackdrop:prepared.firstObject texture:texture
                          commandBuffer:commands]==NFIndependentFrameEncoded);
    [commands encodeSignalEvent:reached value:1];
    [commands encodeWaitForEvent:gate value:1];
    [commands commit];
    CFTimeInterval deadline=CACurrentMediaTime()+3;
    while (reached.signaledValue==0 && CACurrentMediaTime()<deadline)
        [NSThread sleepForTimeInterval:.001];
    BOOL reachedGate=reached.signaledValue==1;
    NFPreparedBackdrop *reused=reachedGate?[page rasterizeBackdropForViewport:camera width:texture.width
                                                 height:texture.height result:&result]:nil;
    gate.signaledValue=1;
    [commands waitUntilCompleted];
    assert(reachedGate && reused && result==NFIndependentFrameEncoded && commands.status==MTLCommandBufferStatusCompleted);
    printf("checked_backdrop_slot_reuse_before_command_completion\n");
}

static void checkQuartzNativeTile(id<MTLDevice> device,id<MTLCommandQueue> queue) {
    const CGRect bounds=CGRectMake(0,0,64,32);
    NFNativeDisplayList *recording=[NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
        CGContextSetRGBFillColor(context,1,0,0,.5);
        CGContextFillRect(context,CGRectMake(8,4,20,9));
        return YES;
    }];
    NFQuartzMetalSurface *surface=[[NFQuartzMetalSurface alloc] initWithDevice:device width:64 height:32 recording:recording];
    if (!surface) return;
    const size_t stride=64*4,height=32;
    id<MTLBuffer> data=[device newBufferWithLength:stride*height options:MTLResourceStorageModeShared];
    assert(data);
    for (BOOL shifted:{NO,YES}) {
        CGRect camera=shifted?CGRectOffset(bounds,34,0):bounds;
        [surface renderViewport:camera modelYDown:NO clip:bounds background:NULL];
        id<MTLCommandBuffer> command=[queue commandBuffer];
        id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
        [blit copyFromTexture:surface.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                   sourceSize:MTLSizeMake(64,height,1) toBuffer:data destinationOffset:0
           destinationBytesPerRow:stride destinationBytesPerImage:stride*height];
        [blit endEncoding];
        [command commit];
        [command waitUntilCompleted];
        assert(command.status==MTLCommandBufferStatusCompleted);
        const auto *bytes=static_cast<const uint8_t *>(data.contents);
        const auto *sample=bytes+24*stride+4*12;
        assert(bytes[7*stride+4*12+3]==0&&sample[0]==0&&sample[1]==0);
        assert(shifted?(sample[2]==0&&sample[3]==0):(abs(sample[2]-128)<=1&&abs(sample[3]-128)<=1));
    }
    printf("checked_quartz_native_tile_orientation_and_transparent_reuse\n");
}

static NSArray<NFVectorPaint *> *pdfPaints(CGPDFDocumentRef *document) {
    *document=makePDF(@"0.4 0.2 0.7 rg\n20 80 90 30 re 50 83 15 10 re f*\n"
                                     @"q 1 0 0 1 5 0 cm 28 25 70 60 re W n\n"
                                     @"0.1 0.5 0.8 RG 11 w 1 J 2 j\n20 36 m 50 91 78 2 98 58 c S Q\n"
                                     @"0.1 0.15 0.3 rg BT /F1 17 Tf 1 0 0 1 25 127 Tm [(Zoom) 20 ( in)] TJ ET");
    CGRect bounds=CGRectZero;
    NSString *failure=nil;
    NSArray<NFVectorPaint *> *paint=NFReadVectorPDFPage(CGPDFDocumentGetPage(*document,1),&bounds,&failure);
    if (!paint) fprintf(stderr,"PDF import failed: %s\n",failure.UTF8String);
    assert(paint.count==8 && paint[0].evenOdd && CGRectEqualToRect(bounds,CGRectMake(0,0,200,150)));
    assert(CGRectEqualToRect(paint[1].clip,CGRectMake(33,65,70,60)));
    CGPDFDocumentRef rejected=makePDF(@"0.8 g 20 20 10 10 re f BT (Unhandled text) Tj ET");
    assert(!NFReadVectorPDFPage(CGPDFDocumentGetPage(rejected,1),NULL,&failure) && failure.length);
    CGPDFDocumentRelease(rejected);
    return paint;
}

static void reportSustained(const char *label,const char *orientation,std::vector<double> samples,
                            NSUInteger longestMissRun) {
    assert(!samples.empty());
    std::sort(samples.begin(),samples.end());
    auto percentile=[&](size_t p){return samples[(samples.size()-1)*p/100];};
    size_t misses=std::count_if(samples.begin(),samples.end(),[](double ms){return ms>16.667;});
    printf("sustained_%s orientation=%s frames=%zu p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f "
           "over_16_7ms=%zu longest_miss_run=%lu\n",label,orientation,samples.size(),percentile(50),
           percentile(95),percentile(99),samples.back(),misses,(unsigned long)longestMissRun);
}

static void benchmarkCamera(id<MTLDevice> device,id<MTLCommandQueue> queue) {
    NSMutableArray<NFVectorPaint *> *paints=[NSMutableArray array];
    for (NSUInteger i=0;i<1600;i++) {
        CGRect shape=CGRectMake(7+(i%32)*26,11+(i/32)*21,21,12);
        CGPathRef outline=CGPathCreateWithEllipseInRect(shape,NULL);
        BOOL highlight=i%9==0;
        [paints addObject:paint(outline,highlight?1:.16,highlight?.64:.26,highlight?.05:.54,
                               highlight?.65:1,CGRectNull,NO,
                               highlight?NFVectorBlendMultiply:NFVectorBlendNormal)];
        CGPathRelease(outline);
    }
    CGColorRef background=color(.99,.97,.92,1);
    NSError *error=nil;
    NFVectorScene *scene=[[NFVectorScene alloc] initWithDevice:device paints:paints
                                                       background:background error:&error];
    assert(scene);
    CGPDFDocumentRef complexDocument=makePDF(@"0.4 0.65 0.8 rg 0 0 200 150 re f "
        "q /G3 gs 0.9 0.13 0.4 rg 32 32 130 56 re f Q");
    NFIndependentPage *complexPage=[[NFIndependentPage alloc] initWithDevice:device
        bounds:CGRectMake(0,0,840,1050) paper:background PDFPage:CGPDFDocumentGetPage(complexDocument,1)
        ink:paints error:&error];
    CGPDFDocumentRelease(complexDocument);
    CGColorRelease(background);
    assert(complexPage&&complexPage.requiresBackdropRasterization);
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:2732 height:2048 mipmapped:NO];
    descriptor.storageMode=MTLStorageModePrivate;
    descriptor.usage=MTLTextureUsageRenderTarget;
    id<MTLTexture> texture=[device newTextureWithDescriptor:descriptor];
    assert(texture);
    std::vector<double> timings;
    for (NSUInteger frame=0;frame<32;frame++) {
        @autoreleasepool {
            CGFloat zoom=1+((frame*7)%23)*.38;
            CGFloat w=840/zoom,h=1050/zoom;
            CGRect camera=CGRectMake((840-w)*(.36+.12*cos(frame*1.7)),
                                     (1050-h)*(.43+.17*sin(frame*2.1)),w,h);
            CFTimeInterval start=CACurrentMediaTime();
            id<MTLCommandBuffer> commands=[queue commandBuffer];
            assert([scene encodeViewport:camera texture:texture commandBuffer:commands]);
            [commands commit];
            [commands waitUntilCompleted];
            assert(commands.status==MTLCommandBufferStatusCompleted);
            if (frame>=2) timings.push_back((CACurrentMediaTime()-start)*1000);
        }
    }
    std::sort(timings.begin(),timings.end());
    NSUInteger over=std::count_if(timings.begin(),timings.end(),[](double ms){return ms>16.667;});
    printf("camera_frames=%zu offscreen_p50_ms=%.3f offscreen_p95_ms=%.3f over_16_7ms=%lu "
           "persistent_bytes=%lu\n",timings.size(),timings[timings.size()/2],
           timings[(timings.size()*95)/100],(unsigned long)over,(unsigned long)scene.residentGeometryBytes);
    // Complex PDF compositing is a separate workload: measure its complete
    // rendering path on a full-size private target with abrupt zoom reversals.
    timings.clear();
    const CGFloat zooms[]={1,12,1.1,9.4,2.1,10.5,1.25,9,1,4.7,1.15,11.4,2.3,9.4,1.15,12};
    for (NSUInteger frame=0;frame<32;frame++) {
        @autoreleasepool {
            CGFloat zoom=zooms[frame%(sizeof(zooms)/sizeof(zooms[0]))];
            CGFloat w=840/zoom,h=1050/zoom;
            CGRect camera=CGRectMake((840-w)*(.5+.3*cos(frame*1.7)),
                                     (1050-h)*(.5+.27*sin(frame*2.1)),w,h);
            CFTimeInterval start=CACurrentMediaTime();
            id<MTLCommandBuffer> commands=[queue commandBuffer];
            assert([complexPage encodeViewport:camera texture:texture commandBuffer:commands]);
            [commands commit];
            [commands waitUntilCompleted];
            assert(commands.status==MTLCommandBufferStatusCompleted);
            if (frame>=2) timings.push_back((CACurrentMediaTime()-start)*1000);
        }
    }
    std::sort(timings.begin(),timings.end());
    over=std::count_if(timings.begin(),timings.end(),[](double ms){return ms>16.667;});
    printf("complex_pdf_camera_frames=%zu offscreen_p50_ms=%.3f offscreen_p95_ms=%.3f max_ms=%.3f over_16_7ms=%lu quartz_preparations=%zu\n",
           timings.size(),timings[timings.size()/2],timings[(timings.size()*95)/100],timings.back(),
           (unsigned long)over,complexPage.quartzMetalBackdropPreparations);

    // Measure sustained, variable-anchor zooming in both physical orientations.
    // Keep the short historical benchmark above unchanged for comparisons.
    for (NSUInteger orientation=0;orientation<2;orientation++) {
        MTLTextureDescriptor *target=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                width:orientation?2048:2732 height:orientation?2732:2048 mipmapped:NO];
        target.storageMode=MTLStorageModePrivate;
        target.usage=MTLTextureUsageRenderTarget;
        id<MTLTexture> output=[device newTextureWithDescriptor:target];
        assert(output);
        for (NSUInteger complex=0;complex<2;complex++) {
            std::vector<double> total,prepare,encode,gpu;
            NSUInteger run=0,longest=0;
            uint32_t rng=0x82a3b519u;
            for (NSUInteger frame=0;frame<248;frame++) {
                @autoreleasepool {
                    // Reproducible but irregular zoom and anchor changes;
                    // the renderer never receives the next camera in advance.
                    rng=rng*1664525u+1013904223u;
                    CGFloat z=1+11.0*(rng>>8)/16777215.0;
                    rng=rng*1664525u+1013904223u;
                    CGFloat ax=(rng>>8)/16777215.0;
                    rng=rng*1664525u+1013904223u;
                    CGFloat ay=(rng>>8)/16777215.0;
                    CGFloat aspect=(CGFloat)output.width/output.height;
                    CGFloat h=fmin(1050.,840./aspect)/z,w=h*aspect;
                    CGRect camera=CGRectMake((840-w)*ax,(1050-h)*ay,w,h);
                    CFTimeInterval start=CACurrentMediaTime();
                    NFPreparedBackdrop *backdrop=nil;
                    NFIndependentFrameResult result=NFIndependentFrameInvalidTarget;
                    if (complex) {
                        backdrop=[complexPage rasterizeBackdropForViewport:camera width:output.width
                                                                  height:output.height result:&result];
                        assert(backdrop&&result==NFIndependentFrameEncoded);
                    }
                    CFTimeInterval prepared=CACurrentMediaTime();
                    id<MTLCommandBuffer> cmd=[queue commandBuffer];
                    if (complex) assert([complexPage encodePreparedBackdrop:backdrop texture:output
                                                           commandBuffer:cmd]==NFIndependentFrameEncoded);
                    else assert([scene encodeViewport:camera texture:output commandBuffer:cmd]);
                    CFTimeInterval encoded=CACurrentMediaTime();
                    [cmd commit];
                    [cmd waitUntilCompleted];
                    assert(cmd.status==MTLCommandBufferStatusCompleted);
                    double ms=(CACurrentMediaTime()-start)*1000;
                    if (frame>=8) {
                        total.push_back(ms);
                        prepare.push_back((prepared-start)*1000);
                        encode.push_back((encoded-prepared)*1000);
                        if (cmd.GPUStartTime>0&&cmd.GPUEndTime>cmd.GPUStartTime)
                            gpu.push_back((cmd.GPUEndTime-cmd.GPUStartTime)*1000);
                        run=ms>16.667?run+1:0;
                        longest=MAX(longest,run);
                    }
                }
            }
            const char *direction=orientation?"portrait":"landscape";
            reportSustained(complex?"complex_pdf":"vector",direction,total,longest);
            reportSustained(complex?"complex_pdf_prepare":"vector_prepare",direction,prepare,0);
            reportSustained(complex?"complex_pdf_encode":"vector_encode",direction,encode,0);
            if (!gpu.empty()) reportSustained(complex?"complex_pdf_gpu":"vector_gpu",direction,gpu,0);
        }
    }
}

static void checkThinInk(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLTexture> texture) {
    // Each stroke covers 20 percent of its target pixel even as the camera
    // shifts across positions where fixed subpixel samples miss it.
    CGPathRef horizontal=CGPathCreateWithRect(CGRectMake(2,10.05,20,.2),NULL);
    CGPathRef vertical=CGPathCreateWithRect(CGRectMake(30.05,2,.2,20),NULL);
    NSArray<NFVectorPaint *> *ink=@[paint(horizontal,0,0,0,1,CGRectNull,NO,NFVectorBlendNormal),
                                  paint(vertical,0,0,0,1,CGRectNull,NO,NFVectorBlendNormal)];
    CGPathRelease(horizontal);
    CGPathRelease(vertical);
    CGColorRef paper=color(1,1,1,1);
    NFVectorScene *scene=[[NFVectorScene alloc] initWithDevice:device paints:ink background:paper error:NULL];
    CGColorRelease(paper);
    assert(scene);
    for (CGFloat shift:{-.23,-.05,0.0}) {
        id<MTLCommandBuffer> commands=[queue commandBuffer];
        assert([scene encodeViewport:CGRectMake(shift,shift,texture.width,texture.height)
                             texture:texture commandBuffer:commands]);
        [commands commit];
        [commands waitUntilCompleted];
        assert(commands.status==MTLCommandBufferStatusCompleted);
        for (MTLRegion region:{MTLRegionMake2D(11,10,1,1),MTLRegionMake2D(30,11,1,1)}) {
            uint8_t pixel[4];
            [texture getBytes:pixel bytesPerRow:sizeof(pixel) fromRegion:region mipmapLevel:0];
            assert(abs(pixel[0]-204)<=2&&abs(pixel[1]-204)<=2&&abs(pixel[2]-204)<=2&&pixel[3]==255);
        }
    }
    printf("checked_subpixel_ink_coverage_during_camera_translation\n");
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
        checkThinInk(device,queue,texture);
        checkQuartzNativeTile(device,queue);
        checkNativeVectorRecording(device,queue,texture);
        checkNestedForms(device,queue,texture);
        const CGRect cameras[]={
            {{0,0},{200,150}},{{47,37},{64,48}},{{109,86},{17.5,13.125}},
            {{32,20},{161,120.75}},{{56,23},{12,9}},{{31,28},{91,68.25}}
        };
        NSUInteger initial=scene.residentGeometryBytes;
        for (CGRect rect:cameras) checkViewport(scene,queue,texture,sample,rect);
        assert(scene.residentGeometryBytes==initial);
        CGPDFDocumentRef pdfSource=NULL;
        NSArray<NFVectorPaint *> *pdf=pdfPaints(&pdfSource);
        CGColorRef pdfPaper=color(1,1,1,1);
        NFVectorScene *pdfScene=[[NFVectorScene alloc] initWithDevice:device paints:pdf background:pdfPaper error:&error];
        CGColorRelease(pdfPaper);
        assert(pdfScene);
        for (CGRect rect:cameras) checkViewport(pdfScene,queue,texture,pdf,rect);
        checkViewport(pdfScene,queue,texture,@[],cameras[0],CGPDFDocumentGetPage(pdfSource,1));
        CGPDFDocumentRelease(pdfSource);

        CGColorRef paper=color(1,1,1,1);
        for (NSString *graphicsState in @[@"G1",@"G2",@"G3"]) {
            NSString *drawing=[NSString stringWithFormat:@"0.4 0.65 0.8 rg 0 0 200 150 re f "
                "q /%@ gs 0.9 0.13 0.4 rg 32 32 130 56 re f "
                "0.3 0.35 0.9 RG 3 w 24 23 m 70 89 110 35 v 130 19 187 55 y S Q",graphicsState];
            CGPDFDocumentRef composite=makePDF(drawing);
            CGPDFPageRef page=CGPDFDocumentGetPage(composite,1);
            NFIndependentPage *combined=[[NFIndependentPage alloc] initWithDevice:device
                bounds:CGRectMake(0,0,200,150) paper:paper PDFPage:page ink:sample error:&error];
            BOOL needsSystemPDF=[graphicsState isEqualToString:@"G3"];
            assert(combined && combined.requiresBackdropRasterization==needsSystemPDF);
            if (needsSystemPDF) checkBackdropCancellation(combined,queue,texture);
            printf("checking_pdf_with_graphics_state=%s system_pdf=%d\n",graphicsState.UTF8String,needsSystemPDF);
            for (CGRect rect:cameras) checkViewport(combined,queue,texture,sample,rect,page);
            if (needsSystemPDF) {
                MTLTextureDescriptor *privateDesc=[MTLTextureDescriptor
                    texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                    width:texture.width height:texture.height mipmapped:NO];
                privateDesc.storageMode=MTLStorageModePrivate;
                privateDesc.usage=MTLTextureUsageRenderTarget;
                id<MTLTexture> privateTexture=[device newTextureWithDescriptor:privateDesc];
                assert(privateTexture);
                for (CGRect rect:cameras) checkViewport(combined,queue,privateTexture,sample,rect,page);
                printf("checked_complex_pdf_private_target_pixel_parity\n");
                printf("quartz_metal_backdrop_preparations=%zu\n",combined.quartzMetalBackdropPreparations);
            }
            CGPDFDocumentRelease(composite);
        }
        CGPDFDocumentRef resolvedPDF=makePDF(@"/RGB cs 0.78 0.66 0.35 sc 12 17 159 108 re f "
                                            @"q /G1 gs 0.18 0.62 0.74 sc 55 31 65 56 re f Q "
                                            @"/DeviceGray CS 0.6 SC 2 w 32 39 73 54 re S",@"",
                                            @"/ColorSpace << /RGB /DeviceRGB >>");
        CGPDFPageRef resolved=CGPDFDocumentGetPage(resolvedPDF,1);
        assert(NFReadVectorPDFPage(resolved,NULL,NULL).count==3);
        NFIndependentPage *resolvedPage=[[NFIndependentPage alloc] initWithDevice:device
            bounds:CGRectMake(0,0,200,150) paper:paper PDFPage:resolved ink:sample error:&error];
        assert(resolvedPage&&!resolvedPage.requiresBackdropRasterization);
        for (CGRect rect:cameras) checkViewport(resolvedPage,queue,texture,sample,rect,resolved);
        CGPDFDocumentRelease(resolvedPDF);
        printf("checked_pdf_color_space_and_component_operators\n");
        CGColorRelease(paper);
        printf("checking_rotated_and_cropped_pdf_placement\n");
        checkPlacedPDF(device,queue,texture,sample);
        printf("immutable_geometry_bytes=%lu\n",(unsigned long)initial);
        benchmarkCamera(device,queue);
    }
    return 0;
}
