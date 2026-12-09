#import "NFIndependentPage.h"
#import "NFVectorPDF.h"
#import "NFVectorDisplayList.h"
#import "NFQuartzMetalSurface.h"
#import "../NFParallelDisplayList.h"
#import <math.h>
#import <TargetConditionals.h>

@interface NFPDFFrame : NSObject
@property(nonatomic,strong) NFParallelDisplayList *target;
@property(nonatomic,strong) NFQuartzMetalSurface *quartz;
@property(nonatomic,strong) id<MTLSharedEvent> transferDone;
@property(nonatomic) uint64_t reservation;
@property(nonatomic) BOOL inFlight;
- (BOOL)matchesWidth:(NSUInteger)width height:(NSUInteger)height;
- (BOOL)encodeBlitToTexture:(id<MTLTexture>)texture commandBuffer:(id<MTLCommandBuffer>)commands;
@end
@implementation NFPDFFrame
- (BOOL)matchesWidth:(NSUInteger)width height:(NSUInteger)height {
    return _quartz ? _quartz.texture.width==width&&_quartz.texture.height==height :
        _target.width==width&&_target.height==height;
}

- (BOOL)encodeBlitToTexture:(id<MTLTexture>)texture commandBuffer:(id<MTLCommandBuffer>)commands {
    if (!_quartz) return [_target encodeBlitToTexture:texture commandBuffer:commands];
    if (texture.framebufferOnly||texture.pixelFormat!=MTLPixelFormatBGRA8Unorm||texture.sampleCount!=1||
        texture.textureType!=MTLTextureType2D||![self matchesWidth:texture.width height:texture.height]) return NO;
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) return NO;
    [blit copyFromTexture:_quartz.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(texture.width,texture.height,1) toTexture:texture
         destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    [blit endEncoding];
    return YES;
}
@end

@interface NFPDFBackdrop : NSObject
@property(nonatomic,readonly) id<MTLDevice> device;
@property(nonatomic,readonly) NSArray<NFNativeDisplayList *> *recordings;
@property(atomic) NSUInteger quartzMetalPreparations;
- (instancetype)initWithDevice:(id<MTLDevice>)device recordings:(NSArray<NFNativeDisplayList *> *)recordings;
- (NFPDFFrame *)acquireFrameForWidth:(NSUInteger)width height:(NSUInteger)height
                             result:(NFIndependentFrameResult *)result;
- (void)releaseFrame:(NFPDFFrame *)frame reservation:(uint64_t)reservation;
@end

@implementation NFPDFBackdrop {
    NSMutableArray<NFPDFFrame *> *_frames;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device recordings:(NSArray<NFNativeDisplayList *> *)recordings {
    if (!(self=[super init])) return nil;
    _device=device;
    _recordings=recordings;
    _frames=[NSMutableArray arrayWithCapacity:3];
    return self;
}

- (NFPDFFrame *)acquireFrameForWidth:(NSUInteger)width height:(NSUInteger)height
                             result:(NFIndependentFrameResult *)result {
    @synchronized (_frames) {
        for (NFPDFFrame *frame in _frames) {
            // Reuse a completed upload even if its completion callback is
            // delayed. Only the command for this reservation can signal it.
            if (frame.inFlight&&frame.transferDone.signaledValue>=frame.reservation) frame.inFlight=NO;
            if (!frame.inFlight && [frame matchesWidth:width height:height]) {
                frame.inFlight=YES;
                frame.reservation++;
                return frame;
            }
        }
        NSIndexSet *outdated=[_frames indexesOfObjectsPassingTest:^BOOL(NFPDFFrame *frame,
                                                                        NSUInteger index,BOOL *stop) {
            (void)index;
            (void)stop;
            return !frame.inFlight;
        }];
        [_frames removeObjectsAtIndexes:outdated];
        if (_frames.count>=3) {
            *result=NFIndependentFramePDFSlotsBusy;
            return nil;
        }
        NFPDFFrame *frame=[NFPDFFrame new];
        frame.quartz=[[NFQuartzMetalSurface alloc] initWithDevice:_device width:width height:height
                                                        recording:_recordings.firstObject];
        if (!frame.quartz) frame.target=[[NFParallelDisplayList alloc] initWithWidth:width height:height
                                                                         recordings:_recordings metalDevice:_device];
        if (!frame.quartz&&!frame.target) {
            *result=NFIndependentFramePDFTargetAllocationFailed;
            return nil;
        }
        frame.transferDone=[_device newSharedEvent];
        frame.reservation=1;
        frame.inFlight=YES;
        [_frames addObject:frame];
        return frame;
    }
}

- (void)releaseFrame:(NFPDFFrame *)frame reservation:(uint64_t)reservation {
    @synchronized (_frames) {
        if (frame.reservation==reservation) frame.inFlight=NO;
    }
}
@end

@interface NFPreparedBackdrop : NSObject
@property(nonatomic,strong) NFIndependentPage *page;
@property(nonatomic,strong) NFPDFBackdrop *backdrop;
@property(nonatomic,strong) NFPDFFrame *frame;
@property(nonatomic) CGRect viewport;
@property(nonatomic) uint64_t reservation;
@property(nonatomic) BOOL encoded;
@end

@implementation NFPreparedBackdrop
- (void)dealloc {
    [_backdrop releaseFrame:_frame reservation:_reservation];
}
@end

@implementation NFIndependentPage {
    id<MTLDevice> _device;
    NFVectorScene *_scene;
    NFPDFBackdrop *_PDFBackdrop;
    NSArray<NFVectorPaint *> *_PDFPaints;
    CGColorRef _paper;
}

static BOOL validBounds(CGRect r) {
    return isfinite(r.origin.x)&&isfinite(r.origin.y)&&isfinite(r.size.width)&&
           isfinite(r.size.height)&&r.size.width>0&&r.size.height>0;
}

static BOOL validTransform(CGAffineTransform t) {
    CGFloat det=t.a*t.d-t.b*t.c;
    return isfinite(t.a)&&isfinite(t.b)&&isfinite(t.c)&&isfinite(t.d)&&
           isfinite(t.tx)&&isfinite(t.ty)&&isfinite(det)&&fabs(det)>1e-12;
}

static NSArray<NFVectorPaint *> *placePDF(NSArray<NFVectorPaint *> *paints,CGRect bounds,
                                         CGAffineTransform t) {
    if (!paints || !validTransform(t)) return nil;
    // The vector renderer clips with axis-aligned rectangles. A slanted clip
    // must use the PDF renderer to preserve the crop exactly.
    if (!((fabs(t.b)<1e-12&&fabs(t.c)<1e-12)||(fabs(t.a)<1e-12&&fabs(t.d)<1e-12))) return nil;
    NSMutableArray<NFVectorPaint *> *result=[NSMutableArray arrayWithCapacity:paints.count];
    for (NFVectorPaint *paint in paints) {
        CGPathRef outline=CGPathCreateCopyByTransformingPath(paint.outline,&t);
        if (!outline) return nil;
        CGRect clip=CGRectIsNull(paint.clip)?bounds:
            CGRectIntersection(bounds,CGRectApplyAffineTransform(paint.clip,t));
        NFVectorPaint *positioned=CGRectIsEmpty(clip)?nil:
            [[NFVectorPaint alloc] initWithOutline:outline color:paint.color clip:clip
                                          evenOdd:paint.evenOdd blend:paint.blend];
        CGPathRelease(outline);
        if (positioned) [result addObject:positioned];
        else if (!CGRectIsEmpty(clip)) return nil;
    }
    return result;
}

static NSArray<NFNativeDisplayList *> *independentRecordings(NFNativeDisplayList *list) {
    if (!list) return nil;
    NSMutableArray *copies=[NSMutableArray arrayWithObject:list];
    for (NSUInteger i=1;i<4;i++) {
        NFNativeDisplayList *copy=[list independentCopy];
        if (!copy) return nil;
        [copies addObject:copy];
    }
    return [copies copy];
}

static NSArray<NFNativeDisplayList *> *recordPDF(CGPDFPageRef pdf,CGRect bounds,CGAffineTransform placement) {
    CGRect crop=CGPDFPageGetBoxRect(pdf,kCGPDFCropBox);
    NFNativeDisplayList *list=[NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
        CGContextSaveGState(context);
        CGContextClipToRect(context,bounds);
        CGContextConcatCTM(context,placement);
        CGContextClipToRect(context,crop);
        CGContextDrawPDFPage(context,pdf);
        CGContextRestoreGState(context);
        return YES;
    }];
    return independentRecordings(list);
}

- (instancetype)initWithDevice:(id<MTLDevice>)device bounds:(CGRect)bounds
                             paper:(CGColorRef)paper PDFPage:(CGPDFPageRef)pdf
                               ink:(NSArray<NFVectorPaint *> *)ink error:(NSError **)error {
    CGAffineTransform placement=pdf&&validBounds(bounds)?NFPDFTransformToBounds(pdf,bounds):CGAffineTransformIdentity;
    return [self initWithDevice:device bounds:bounds paper:paper PDFPage:pdf
                     pdfToModel:placement ink:ink error:error];
}

- (instancetype)initWithDevice:(id<MTLDevice>)device bounds:(CGRect)bounds
                             paper:(CGColorRef)paper PDFPage:(CGPDFPageRef)pdf
                        pdfToModel:(CGAffineTransform)placement
                               ink:(NSArray<NFVectorPaint *> *)ink error:(NSError **)error {
    if (!device || !validBounds(bounds) || !paper || CGColorGetAlpha(paper)!=1) return nil;
    NSArray<NFVectorPaint *> *pdfPaint=nil;
    NFPDFBackdrop *backdrop=nil;
    if (pdf) {
        if (!validTransform(placement)) {
            if (error) *error=[NSError errorWithDomain:@"NFIndependentPage" code:2
                userInfo:@{NSLocalizedDescriptionKey:@"The PDF placement is invalid."}];
            return nil;
        }
        CGRect local=CGRectNull;
        NSArray<NFVectorPaint *> *parsed=NFReadVectorPDFPage(pdf,&local,NULL);
        if (parsed&&validBounds(local)) {
            CGAffineTransform source=NFPDFTransformToBounds(pdf,local);
            if (validTransform(source)) {
                CGAffineTransform intoModel=CGAffineTransformConcat(CGAffineTransformInvert(source),placement);
                pdfPaint=placePDF(parsed,bounds,intoModel);
            }
        }
        if (!pdfPaint) {
            NSArray<NFNativeDisplayList *> *copies=recordPDF(pdf,bounds,placement);
            if (!copies) {
                if (error) *error=[NSError errorWithDomain:@"NFIndependentPage" code:1
                   userInfo:@{NSLocalizedDescriptionKey:@"The PDF page could not be prepared."}];
                return nil;
            }
            backdrop=[[NFPDFBackdrop alloc] initWithDevice:device recordings:copies];
        }
    }
    return [self initWithDevice:device bounds:bounds paper:paper PDFPaints:pdfPaint
                       backdrop:backdrop ink:ink error:error];
}

- (instancetype)initWithDevice:(id<MTLDevice>)device bounds:(CGRect)bounds paper:(CGColorRef)paper
                      PDFPaints:(NSArray<NFVectorPaint *> *)pdfPaints backdrop:(NFPDFBackdrop *)backdrop
                            ink:(NSArray<NFVectorPaint *> *)ink error:(NSError **)error {
    if (!(self=[super init])) return nil;
    _device=device;
    _bounds=bounds;
    _paper=CGColorRetain(paper);
    _PDFBackdrop=backdrop;
    _PDFPaints=pdfPaints;
    NSArray<NFVectorPaint *> *paints=pdfPaints?[pdfPaints arrayByAddingObjectsFromArray:ink]:ink;
    _scene=[[NFVectorScene alloc] initWithDevice:device paints:paints background:paper error:error];
    return _scene?self:nil;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device bounds:(CGRect)bounds paper:(CGColorRef)paper
                paperRecording:(NFNativeDisplayList *)recording ink:(NSArray<NFVectorPaint *> *)ink
                          error:(NSError **)error {
    if (!device||!validBounds(bounds)||!paper||CGColorGetAlpha(paper)!=1||!recording) return nil;
    NSArray<NFVectorPaint *> *background=NFImportVectorDisplayList(recording,bounds,NULL);
    NFPDFBackdrop *backdrop=nil;
    if (!background) {
        NSArray<NFNativeDisplayList *> *copies=independentRecordings(recording);
        if (!copies) {
            if (error) *error=[NSError errorWithDomain:@"NFIndependentPage" code:3
                userInfo:@{NSLocalizedDescriptionKey:@"The page background could not be prepared."}];
            return nil;
        }
        backdrop=[[NFPDFBackdrop alloc] initWithDevice:device recordings:copies];
    }
    return [self initWithDevice:device bounds:bounds paper:paper PDFPaints:background
                       backdrop:backdrop ink:ink error:error];
}

- (void)dealloc {
    if (_paper) CGColorRelease(_paper);
}

- (BOOL)requiresBackdropRasterization { return _PDFBackdrop!=nil; }
// The simulator has not validated Quartz against a CAMetalDrawable. Keep its
// asynchronous, pixel-tested staging path rather than probing on the UI thread.
- (BOOL)supportsDirectQuartzBackdrop {
#if TARGET_OS_SIMULATOR
    return NO;
#else
    return _PDFBackdrop && [NFQuartzMetalSurface supportsDevice:_device];
#endif
}
- (NSUInteger)quartzMetalBackdropPreparations { return _PDFBackdrop.quartzMetalPreparations; }
- (NSUInteger)residentGeometryBytes { return _scene.residentGeometryBytes; }

- (NFIndependentPage *)pageByReplacingInk:(NSArray<NFVectorPaint *> *)ink error:(NSError **)error {
    return [[NFIndependentPage alloc] initWithDevice:_device bounds:_bounds paper:_paper
        PDFPaints:_PDFPaints backdrop:_PDFBackdrop ink:ink error:error];
}

- (BOOL)encodeViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
           commandBuffer:(id<MTLCommandBuffer>)commands {
    return [self prepareViewport:viewport texture:texture commandBuffer:commands]==NFIndependentFrameEncoded;
}

- (NFIndependentFrameResult)prepareViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
                               commandBuffer:(id<MTLCommandBuffer>)commands {
    if (!validBounds(viewport) || !texture || texture.device!=_device || !commands || commands.device!=_device)
        return NFIndependentFrameInvalidTarget;
    if (!_PDFBackdrop) return [_scene encodeViewport:viewport texture:texture commandBuffer:commands]?
        NFIndependentFrameEncoded:NFIndependentFrameInkEncodingFailed;
    if (texture.framebufferOnly) return NFIndependentFrameInvalidTarget;
    if (self.supportsDirectQuartzBackdrop) {
        NFIndependentFrameResult quartz=[self drawQuartzBackdropForViewport:viewport texture:texture commandBuffer:commands];
        if (quartz!=NFIndependentFrameQuartzTargetUnsupported) return quartz;
    }
    NFIndependentFrameResult result;
    NFPreparedBackdrop *prepared=[self rasterizeBackdropForViewport:viewport
        width:texture.width height:texture.height result:&result];
    return prepared?[self encodePreparedBackdrop:prepared texture:texture commandBuffer:commands]:result;
}

- (NFIndependentFrameResult)drawQuartzBackdropForViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
                                             commandBuffer:(id<MTLCommandBuffer>)commands {
    if (!self.supportsDirectQuartzBackdrop||!validBounds(viewport)||!texture||texture.device!=_device||
        !commands||commands.device!=_device) return NFIndependentFrameInvalidTarget;
    // The device probe exercises shared, renderable textures only. A private
    // drawable is not equivalent; reject it before invoking Quartz.
    if (texture.storageMode!=MTLStorageModeShared) return NFIndependentFrameQuartzTargetUnsupported;
    NFPDFBackdrop *backdrop=_PDFBackdrop;
    NFQuartzMetalSurface *surface=[[NFQuartzMetalSurface alloc] initWithTexture:texture recording:backdrop.recordings.firstObject];
    if (!surface) return NFIndependentFrameQuartzTargetUnsupported;
    @synchronized (backdrop.recordings) {
        [surface renderViewport:viewport modelYDown:YES clip:_bounds background:_paper];
        backdrop.quartzMetalPreparations++;
    }
    if (![_scene encodeViewport:viewport texture:texture commandBuffer:commands loadBackground:YES])
        return NFIndependentFrameInkEncodingFailed;
    [commands addCompletedHandler:^(__unused id<MTLCommandBuffer> completed) { (void)surface.texture; }];
    return NFIndependentFrameEncoded;
}

- (NFPreparedBackdrop *)rasterizeBackdropForViewport:(CGRect)viewport width:(NSUInteger)width
                                             height:(NSUInteger)height result:(NFIndependentFrameResult *)result {
    if (!_PDFBackdrop||!validBounds(viewport)||!width||!height) {
        *result=NFIndependentFrameInvalidTarget;
        return nil;
    }
    NFPDFBackdrop *backdrop=_PDFBackdrop;
    NFPDFFrame *frame=[backdrop acquireFrameForWidth:width height:height result:result];
    if (!frame) return nil;
    NFPreparedBackdrop *prepared=[NFPreparedBackdrop new];
    prepared.page=self;
    prepared.backdrop=backdrop;
    prepared.frame=frame;
    prepared.reservation=frame.reservation;
    prepared.viewport=viewport;
    BOOL rendered;
    @synchronized (backdrop.recordings) {
        if (frame.quartz) {
            [frame.quartz renderViewport:viewport modelYDown:YES clip:_bounds background:_paper];
            backdrop.quartzMetalPreparations++;
            rendered=YES;
        } else rendered=[frame.target renderViewport:viewport modelYDown:YES clip:_bounds background:_paper];
    }
    *result=rendered?NFIndependentFrameEncoded:NFIndependentFramePDFDrawingFailed;
    return rendered?prepared:nil;
}

- (BOOL)canReusePreparedBackdrop:(NFPreparedBackdrop *)prepared {
    return prepared && !prepared.encoded && _PDFBackdrop &&
        prepared.backdrop==_PDFBackdrop && prepared.page &&
        CGRectEqualToRect(prepared.page.bounds,_bounds) &&
        CGColorEqualToColor(prepared.page->_paper,_paper);
}

- (NFIndependentFrameResult)encodePreparedBackdrop:(NFPreparedBackdrop *)prepared
                                            texture:(id<MTLTexture>)texture
                                      commandBuffer:(id<MTLCommandBuffer>)commands {
    if (![self canReusePreparedBackdrop:prepared]||!texture||texture.device!=_device||!commands||commands.device!=_device)
        return NFIndependentFrameInvalidTarget;
    NFPDFFrame *pdfFrame=prepared.frame;
    const uint64_t reservation=prepared.reservation;
    id<MTLSharedEvent> transfer=pdfFrame.transferDone;
    BOOL useFused=YES;
#if defined(NF_BACKDROP_AB_TEST) && NF_BACKDROP_AB_TEST
    // Standalone benchmark only; production builds do not read an environment option.
    useFused=![[NSProcessInfo.processInfo.environment objectForKey:@"NF_FUSED_BACKDROP"] isEqualToString:@"0"];
#endif
    if (pdfFrame.quartz && useFused) {
        // Avoid a full target copy followed by an attachment load. The
        // backdrop stays reserved until the render pass has finished reading.
        if (![_scene encodeViewport:prepared.viewport texture:texture commandBuffer:commands
                           backdrop:pdfFrame.quartz.texture]) return NFIndependentFrameInkEncodingFailed;
        if (transfer) [commands encodeSignalEvent:transfer value:reservation];
    } else {
        if (![pdfFrame encodeBlitToTexture:texture commandBuffer:commands])
            return NFIndependentFramePDFTransferFailed;
        if (transfer) [commands encodeSignalEvent:transfer value:reservation];
        if (![_scene encodeViewport:prepared.viewport texture:texture commandBuffer:commands loadBackground:YES])
            return NFIndependentFrameInkEncodingFailed;
    }
    prepared.encoded=YES;
    [commands addCompletedHandler:^(__unused id<MTLCommandBuffer> complete) {
        // Keep the reservation alive through completion on devices without
        // shared events and when a command fails before reaching its signal.
        [prepared.backdrop releaseFrame:prepared.frame reservation:prepared.reservation];
    }];
    return NFIndependentFrameEncoded;
}
@end
