#import "NFIndependentPage.h"
#import "NFVectorPDF.h"
#import "../NFParallelDisplayList.h"
#import <math.h>

@interface NFPDFFrame : NSObject
@property(nonatomic,strong) NFParallelDisplayList *target;
@property(nonatomic,strong) id<MTLSharedEvent> transferDone;
@property(nonatomic) uint64_t reservation;
@property(nonatomic) BOOL inFlight;
@end
@implementation NFPDFFrame
@end

@interface NFPDFBackdrop : NSObject
@property(nonatomic,readonly) id<MTLDevice> device;
@property(nonatomic,readonly) NSArray<NFNativeDisplayList *> *recordings;
@property(nonatomic,readonly) MTLSharedEventListener *transferListener;
- (instancetype)initWithDevice:(id<MTLDevice>)device recordings:(NSArray<NFNativeDisplayList *> *)recordings;
- (NFPDFFrame *)acquireFrameForWidth:(NSUInteger)width height:(NSUInteger)height
                             result:(NFIndependentFrameResult *)result;
- (void)releaseFrame:(NFPDFFrame *)frame reservation:(uint64_t)reservation;
@end

@implementation NFPDFBackdrop {
    NSMutableArray<NFPDFFrame *> *_frames;
}

// CAMetalLayer may hold three submitted drawables while the worker prepares
// the next camera. Reserve one slot for that work without growing the queue.
static const NSUInteger NFPDFFrameLimit=4;

- (instancetype)initWithDevice:(id<MTLDevice>)device recordings:(NSArray<NFNativeDisplayList *> *)recordings {
    if (!(self=[super init])) return nil;
    _device=device;
    _recordings=recordings;
    _frames=[NSMutableArray arrayWithCapacity:NFPDFFrameLimit];
    dispatch_queue_t events=dispatch_queue_create("noteful.pdf-transfer-events",DISPATCH_QUEUE_SERIAL);
    _transferListener=[[MTLSharedEventListener alloc] initWithDispatchQueue:events];
    return self;
}

- (NFPDFFrame *)acquireFrameForWidth:(NSUInteger)width height:(NSUInteger)height
                             result:(NFIndependentFrameResult *)result {
    @synchronized (_frames) {
        for (NFPDFFrame *frame in _frames) {
            // The GPU can finish the copy before its callback is dispatched.
            if (frame.inFlight && frame.transferDone.signaledValue>=frame.reservation) frame.inFlight=NO;
            if (!frame.inFlight && frame.target.width==width && frame.target.height==height) {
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
        if (_frames.count>=NFPDFFrameLimit) {
            *result=NFIndependentFramePDFSlotsBusy;
            return nil;
        }
        NFPDFFrame *frame=[NFPDFFrame new];
        frame.target=[[NFParallelDisplayList alloc] initWithWidth:width height:height
                                                   recordings:_recordings metalDevice:_device];
        if (!frame.target) {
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

@interface NFPreparedPDFFrame ()
@property(nonatomic,readonly,strong) NFIndependentPage *page;
@property(nonatomic,strong) NFPDFFrame *slot;
@property(nonatomic,readonly,strong) NFPDFBackdrop *backdrop;
@property(nonatomic,readonly) uint64_t reservation;
- (instancetype)initWithPage:(NFIndependentPage *)page backdrop:(NFPDFBackdrop *)backdrop
                         slot:(NFPDFFrame *)slot viewport:(CGRect)viewport;
@end

@implementation NFPreparedPDFFrame
- (instancetype)initWithPage:(NFIndependentPage *)page backdrop:(NFPDFBackdrop *)backdrop
                         slot:(NFPDFFrame *)slot viewport:(CGRect)viewport {
    if (!(self=[super init])) return nil;
    _page=page;
    _slot=slot;
    _backdrop=backdrop;
    _reservation=slot.reservation;
    _viewport=viewport;
    _width=slot.target.width;
    _height=slot.target.height;
    return self;
}

- (void)dealloc {
    if (_slot) [_backdrop releaseFrame:_slot reservation:_reservation];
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
    if (!list) return nil;
    NSMutableArray *copies=[NSMutableArray arrayWithObject:list];
    for (NSUInteger i=1;i<4;i++) {
        NFNativeDisplayList *copy=[list independentCopy];
        if (!copy) return nil;
        [copies addObject:copy];
    }
    return [copies copy];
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

- (void)dealloc {
    if (_paper) CGColorRelease(_paper);
}

- (BOOL)requiresPDFRasterization { return _PDFBackdrop!=nil; }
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
    NFIndependentFrameResult result;
    NFPreparedPDFFrame *frame=[self rasterizePDFViewport:viewport width:texture.width height:texture.height result:&result];
    return frame?[self encodePreparedPDF:frame texture:texture commandBuffer:commands]:result;
}

- (NFPreparedPDFFrame *)rasterizePDFViewport:(CGRect)viewport width:(NSUInteger)width
                                       height:(NSUInteger)height result:(NFIndependentFrameResult *)result {
    if (!_PDFBackdrop||!validBounds(viewport)||!width||!height) {
        *result=NFIndependentFrameInvalidTarget;
        return nil;
    }
    NFPDFBackdrop *backdrop=_PDFBackdrop;
    NFPDFFrame *pdfFrame=[backdrop acquireFrameForWidth:width height:height result:result];
    if (!pdfFrame) return nil;
    BOOL rendered;
    @synchronized (backdrop.recordings) {
        rendered=[pdfFrame.target renderViewport:viewport modelYDown:YES clip:_bounds background:_paper];
    }
    NFPreparedPDFFrame *prepared=rendered?[[NFPreparedPDFFrame alloc] initWithPage:self
        backdrop:backdrop slot:pdfFrame viewport:viewport]:nil;
    if (!prepared) [backdrop releaseFrame:pdfFrame reservation:pdfFrame.reservation];
    *result=prepared?NFIndependentFrameEncoded:NFIndependentFramePDFDrawingFailed;
    return prepared;
}

- (NFIndependentFrameResult)encodePreparedPDF:(NFPreparedPDFFrame *)prepared
                                       texture:(id<MTLTexture>)texture commandBuffer:(id<MTLCommandBuffer>)commands {
    if (prepared.page!=self||texture.device!=_device||commands.device!=_device||texture.framebufferOnly||
        texture.width!=prepared.width||texture.height!=prepared.height) return NFIndependentFrameInvalidTarget;
    NFPDFBackdrop *backdrop=prepared.backdrop;
    const uint64_t reservation=prepared.reservation;
    NFPDFFrame *pdfFrame;
    id<MTLSharedEvent> transfer;
    @synchronized (prepared) {
        pdfFrame=prepared.slot;
        if (!pdfFrame) return NFIndependentFrameInvalidTarget;
        if (![pdfFrame.target encodeBlitToTexture:texture commandBuffer:commands])
            return NFIndependentFramePDFTransferFailed;
        transfer=pdfFrame.transferDone;
        // The upload buffers are only read by the blit. Reuse them once the
        // copy is done even if ink rendering and drawable presentation wait.
        if (transfer) [commands encodeSignalEvent:transfer value:reservation];
        if (![_scene encodeViewport:prepared.viewport texture:texture commandBuffer:commands loadBackground:YES])
            return NFIndependentFrameInkEncodingFailed;
        prepared.slot=nil;
    }
    if (transfer) {
        __weak NFPDFBackdrop *weakBackdrop=backdrop;
        __weak NFPDFFrame *weakFrame=pdfFrame;
        [transfer notifyListener:backdrop.transferListener atValue:reservation
                           block:^(__unused id<MTLSharedEvent> event,uint64_t value) {
            NFPDFFrame *frame=weakFrame;
            if (frame && value>=reservation) [weakBackdrop releaseFrame:frame reservation:reservation];
        }];
    }
    [commands addCompletedHandler:^(__unused id<MTLCommandBuffer> complete) {
        [backdrop releaseFrame:pdfFrame reservation:reservation];
    }];
    return NFIndependentFrameEncoded;
}
@end
