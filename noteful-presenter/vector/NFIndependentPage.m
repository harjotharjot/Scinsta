#import "NFIndependentPage.h"
#import "NFVectorPDF.h"
#import "../NFParallelDisplayList.h"
#import <math.h>

@interface NFPDFFrame : NSObject
@property(nonatomic,strong) NFParallelDisplayList *target;
@property(nonatomic) BOOL inFlight;
@end
@implementation NFPDFFrame
@end

@implementation NFIndependentPage {
    id<MTLDevice> _device;
    NFVectorScene *_scene;
    NSArray<NFNativeDisplayList *> *_PDFCopies;
    NSMutableArray<NFPDFFrame *> *_PDFFrames;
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
    if (!(self=[super init]) || !device || !validBounds(bounds) || !paper || CGColorGetAlpha(paper)!=1) return nil;
    _device=device;
    _bounds=bounds;
    _paper=CGColorRetain(paper);
    NSArray<NFVectorPaint *> *paints=ink;
    if (pdf) {
        if (!validTransform(placement)) {
            if (error) *error=[NSError errorWithDomain:@"NFIndependentPage" code:2
                userInfo:@{NSLocalizedDescriptionKey:@"The PDF placement is invalid."}];
            return nil;
        }
        CGRect local=CGRectNull;
        NSArray<NFVectorPaint *> *parsed=NFReadVectorPDFPage(pdf,&local,NULL);
        NSArray<NFVectorPaint *> *pdfPaint=nil;
        if (parsed&&validBounds(local)) {
            CGAffineTransform source=NFPDFTransformToBounds(pdf,local);
            if (validTransform(source)) {
                CGAffineTransform intoModel=CGAffineTransformConcat(CGAffineTransformInvert(source),placement);
                pdfPaint=placePDF(parsed,bounds,intoModel);
            }
        }
        if (pdfPaint) {
            paints=[pdfPaint arrayByAddingObjectsFromArray:ink];
        } else {
            _PDFCopies=recordPDF(pdf,bounds,placement);
            if (!_PDFCopies) {
                if (error) *error=[NSError errorWithDomain:@"NFIndependentPage" code:1
                   userInfo:@{NSLocalizedDescriptionKey:@"The PDF page could not be prepared."}];
                return nil;
            }
            _PDFFrames=[NSMutableArray arrayWithCapacity:3];
        }
    }
    _scene=[[NFVectorScene alloc] initWithDevice:device paints:paints background:paper error:error];
    return _scene?self:nil;
}

- (void)dealloc {
    if (_paper) CGColorRelease(_paper);
}

- (BOOL)requiresPDFRasterization { return _PDFCopies!=nil; }
- (NSUInteger)residentGeometryBytes { return _scene.residentGeometryBytes; }

- (NFPDFFrame *)acquirePDFFrameForWidth:(NSUInteger)width height:(NSUInteger)height {
    @synchronized (_PDFFrames) {
        for (NFPDFFrame *frame in _PDFFrames) {
            if (!frame.inFlight && frame.target.width==width && frame.target.height==height) {
                frame.inFlight=YES;
                return frame;
            }
        }
        NSIndexSet *outdated=[_PDFFrames indexesOfObjectsPassingTest:^BOOL(NFPDFFrame *frame,
                                                                         NSUInteger index,BOOL *stop) {
            (void)index;
            (void)stop;
            return !frame.inFlight;
        }];
        [_PDFFrames removeObjectsAtIndexes:outdated];
        if (_PDFFrames.count>=3) return nil;
        NFPDFFrame *frame=[NFPDFFrame new];
        frame.target=[[NFParallelDisplayList alloc] initWithWidth:width height:height
                                                   recordings:_PDFCopies metalDevice:_device];
        if (!frame.target) return nil;
        frame.inFlight=YES;
        [_PDFFrames addObject:frame];
        return frame;
    }
}

- (void)releasePDFFrame:(NFPDFFrame *)frame {
    @synchronized (_PDFFrames) { frame.inFlight=NO; }
}

- (BOOL)encodeViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
           commandBuffer:(id<MTLCommandBuffer>)commands {
    if (!_PDFCopies) return [_scene encodeViewport:viewport texture:texture commandBuffer:commands];
    if (!validBounds(viewport) || !texture || texture.framebufferOnly || texture.device!=_device ||
        !commands || commands.device!=_device) return NO;
    NFPDFFrame *pdfFrame=[self acquirePDFFrameForWidth:texture.width height:texture.height];
    if (!pdfFrame) return NO;
    BOOL ready=[pdfFrame.target renderViewport:viewport modelYDown:YES clip:_bounds background:_paper] &&
        [pdfFrame.target encodeBlitToTexture:texture commandBuffer:commands] &&
        [_scene encodeViewport:viewport texture:texture commandBuffer:commands loadBackground:YES];
    if (!ready) {
        [self releasePDFFrame:pdfFrame];
        return NO;
    }
    [commands addCompletedHandler:^(__unused id<MTLCommandBuffer> complete) {
        [self releasePDFFrame:pdfFrame];
    }];
    return YES;
}
@end
