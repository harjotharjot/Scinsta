#import "NFVectorCameraView.h"
#import <math.h>
#import <TargetConditionals.h>

@interface NFVectorCameraView () <MTKViewDelegate>
@end

@implementation NFVectorCameraView {
    id<MTLCommandQueue> _queue;
    dispatch_queue_t _preparePDF;
    BOOL _preparing;
    CGRect _pinchStart;
    CGPoint _modelAnchor;
    CGRect _viewport;
    CFTimeInterval _cameraTime;
}

- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device {
    if (!(self=[super initWithFrame:frame device:device])) return nil;
    _queue=[self.device newCommandQueue];
    if (!_queue) return nil;
    _preparePDF=dispatch_queue_create("noteful.independent-pdf-frame",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0));
    _viewport=CGRectMake(0,0,frame.size.width,frame.size.height);
    _cameraTime=CACurrentMediaTime();
    self.colorPixelFormat=MTLPixelFormatBGRA8Unorm;
    self.framebufferOnly=NO;
    self.preferredFramesPerSecond=60;
    self.enableSetNeedsDisplay=NO;
    self.delegate=self;
    UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self
                                                                             action:@selector(pinch:)];
    [self addGestureRecognizer:pinch];
    return self;
}

- (CGRect)viewport { return _viewport; }

- (void)setViewport:(CGRect)viewport {
    if (!NSThread.isMainThread||CGRectIsEmpty(viewport)||CGRectIsInfinite(viewport)||
        !isfinite(viewport.origin.x)||!isfinite(viewport.origin.y)||
        !isfinite(viewport.size.width)||!isfinite(viewport.size.height)) return;
    _viewport=viewport;
    _cameraTime=CACurrentMediaTime();
}

- (void)pinch:(UIPinchGestureRecognizer *)gesture {
    CGSize canvas=self.bounds.size;
    if (canvas.width<=0||canvas.height<=0) return;
    CGPoint p=[gesture locationInView:self];
    CGPoint unit=CGPointMake(p.x/canvas.width,p.y/canvas.height);
    if (gesture.state==UIGestureRecognizerStateBegan) {
        _pinchStart=self.viewport;
        _modelAnchor=CGPointMake(_pinchStart.origin.x+unit.x*_pinchStart.size.width,
                                 _pinchStart.origin.y+unit.y*_pinchStart.size.height);
    }
    if (gesture.state!=UIGestureRecognizerStateBegan&&gesture.state!=UIGestureRecognizerStateChanged)
        return;
    CGFloat scale=fmax(.03,fmin(48,gesture.scale));
    if (!isfinite(scale)) return;
    CGSize scaled=CGSizeMake(_pinchStart.size.width/scale,_pinchStart.size.height/scale);
    self.viewport=CGRectMake(_modelAnchor.x-unit.x*scaled.width,_modelAnchor.y-unit.y*scaled.height,
                             scaled.width,scaled.height);
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    (void)view;
    (void)size;
}

- (BOOL)installPage:(NFIndependentPage *)page revision:(uint64_t)revision {
    if (!NSThread.isMainThread||revision<=_revision) return NO;
    _page=page;
    _revision=revision;
    return YES;
}

- (void)submit:(id<MTLCommandBuffer>)commands drawable:(id<CAMetalDrawable>)frame
      revision:(uint64_t)revision cameraTime:(CFTimeInterval)cameraTime {
    void (^completed)(BOOL)=self.didCompleteFrame;
    if (completed) {
        [commands addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
            BOOL ok=buffer.status==MTLCommandBufferStatusCompleted;
            dispatch_async(dispatch_get_main_queue(),^{completed(ok);});
        }];
    }
#if !TARGET_OS_SIMULATOR
    void (^presented)(uint64_t,CFTimeInterval,CFTimeInterval)=self.didPresentFrame;
    if (presented) {
        [frame addPresentedHandler:^(id<MTLDrawable> drawable) {
            CFTimeInterval timestamp=drawable.presentedTime;
            dispatch_async(dispatch_get_main_queue(),^{presented(revision,cameraTime,timestamp);});
        }];
    }
#endif
    (void)revision;
    (void)cameraTime;
    [commands presentDrawable:frame];
    [commands commit];
}

- (void)skip:(NFVectorFrameSkip)reason {
    void (^skipped)(NFVectorFrameSkip)=self.didSkipFrame;
    if (skipped) skipped(reason);
}

- (void)encodingFailed:(NFIndependentFrameResult)result {
    [self skip:NFVectorFrameSkipEncodingFailed];
    void (^failed)(NFIndependentFrameResult)=self.didFailEncoding;
    if (failed) failed(result);
}

- (void)drawInMTKView:(MTKView *)view {
    NFIndependentPage *page=self.page;
    CGRect camera=self.viewport;
    if (!page || CGRectIsEmpty(camera)) return;
    if (_preparing) {
        [self skip:NFVectorFrameSkipPDFBusy];
        return;
    }
    id<CAMetalDrawable> frame=view.currentDrawable;
    if (!frame) {
        [self skip:NFVectorFrameSkipDrawableUnavailable];
        return;
    }
    id<MTLCommandBuffer> commands=[_queue commandBuffer];
    id<MTLTexture> texture=frame.texture;
    uint64_t revision=self.revision;
    CFTimeInterval cameraTime=_cameraTime;
    if (!page.requiresPDFRasterization) {
        NFIndependentFrameResult result=[page prepareViewport:camera texture:texture commandBuffer:commands];
        if (result==NFIndependentFrameEncoded)
            [self submit:commands drawable:frame revision:revision cameraTime:cameraTime];
        else [self encodingFailed:result];
        return;
    }

    // Keep PDF preparation off the gesture thread. PDF and ink in the
    // prepared frame use the same pose and are submitted as one drawable.
    _preparing=YES;
    dispatch_async(_preparePDF,^{
        NFIndependentFrameResult result=[page prepareViewport:camera texture:texture commandBuffer:commands];
        dispatch_async(dispatch_get_main_queue(),^{
            self->_preparing=NO;
            if (result!=NFIndependentFrameEncoded) {
                [self encodingFailed:result];
            } else if (self.revision==revision) {
                [self submit:commands drawable:frame revision:revision cameraTime:cameraTime];
            } else {
                [self skip:NFVectorFrameSkipSupersededRevision];
                [commands commit]; // Release GPU storage without presenting an old revision.
            }
        });
    });
}
@end
