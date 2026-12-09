#import "NFVectorCameraView.h"
#import <math.h>
#import <TargetConditionals.h>

@interface NFPreparedCameraFrame : NSObject
@property(nonatomic,strong) NFPreparedBackdrop *backdrop;
@property(nonatomic) uint64_t revision;
@property(nonatomic) uint64_t sequence;
@property(nonatomic) uint64_t generation;
@property(nonatomic) CGRect camera;
@property(nonatomic) CGSize size;
@property(nonatomic) CFTimeInterval cameraTime;
@property(nonatomic) CFTimeInterval queuedAt,startedAt,preparedAt;
@end
@implementation NFPreparedCameraFrame
@end

@interface NFVectorCameraView () <MTKViewDelegate>
- (void)requestLatestPDF;
- (void)scheduleLatestPDF;
@end

@implementation NFVectorCameraView {
    id<MTLCommandQueue> _queue;
    dispatch_queue_t _preparePDF;
    BOOL _preparing;
    BOOL _preparationKickScheduled;
    NSUInteger _inFlightFrames;
    NSUInteger _peakInFlightFrames;
    NFPreparedCameraFrame *_readyFrame;
    uint64_t _nextSequence;
    uint64_t _requestedRevision;
    CFTimeInterval _requestedCameraTime;
    CGSize _requestedSize;
    CFTimeInterval _requestedAt;
    CGRect _pinchStart;
    CGPoint _modelAnchor;
    CGRect _viewport;
    CFTimeInterval _cameraTime;
    CFTimeInterval _lastSubmittedCameraTime;
    CFTimeInterval _lastCompletedCameraTime;
    uint64_t _submissionGeneration;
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
- (NSUInteger)peakInFlightFrames { return _peakInFlightFrames; }
- (CFTimeInterval)currentCameraTime { return _cameraTime; }
- (CFTimeInterval)lastCompletedCameraTime { return _lastCompletedCameraTime; }

- (void)invalidateSubmissionState {
    ++_submissionGeneration;
    _lastSubmittedCameraTime=0;
    _lastCompletedCameraTime=0;
    _readyFrame=nil;
    _requestedRevision=0;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self invalidateSubmissionState];
}

- (void)setViewport:(CGRect)viewport {
    if (!NSThread.isMainThread||CGRectIsEmpty(viewport)||CGRectIsInfinite(viewport)||
        !isfinite(viewport.origin.x)||!isfinite(viewport.origin.y)||
        !isfinite(viewport.size.width)||!isfinite(viewport.size.height)) return;
    if (CGRectEqualToRect(_viewport,viewport)) return;
    _viewport=viewport;
    _cameraTime=CACurrentMediaTime();
    [self requestLatestPDF];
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
    [self invalidateSubmissionState];
}

- (BOOL)installPage:(NFIndependentPage *)page revision:(uint64_t)revision {
    if (!NSThread.isMainThread||revision<=_revision) return NO;
    // Ink-only edits share the exact immutable background. Preserve the
    // unsubmitted prepared background, never old ink or old commands.
    NFPreparedCameraFrame *ready=_readyFrame;
    BOOL retainReady=ready && CGSizeEqualToSize(ready.size,self.drawableSize) &&
        [page canReusePreparedBackdrop:ready.backdrop];
    [self invalidateSubmissionState];
    _page=page;
    _revision=revision;
    if (retainReady) {
        ready.revision=revision;
        ready.generation=_submissionGeneration;
        _readyFrame=ready;
    }
    [self requestLatestPDF];
    return YES;
}

- (void)submit:(id<MTLCommandBuffer>)commands drawable:(id<CAMetalDrawable>)frame
      revision:(uint64_t)revision cameraTime:(CFTimeInterval)cameraTime {
    // Limit queued drawables so a burst of camera samples cannot build up
    // a long presentation backlog. Release the reservation on every GPU exit.
    _lastSubmittedCameraTime=cameraTime;
    uint64_t generation=_submissionGeneration;
    ++_inFlightFrames;
    _peakInFlightFrames=MAX(_peakInFlightFrames,_inFlightFrames);
    void (^completed)(BOOL)=self.didCompleteFrame;
    void (^measured)(CFTimeInterval,double,double)=self.didMeasureGPU;
    CFTimeInterval committedAt=CACurrentMediaTime();
    __weak NFVectorCameraView *weakView=self;
    [commands addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
        BOOL ok=buffer.status==MTLCommandBufferStatusCompleted;
        double completionMS=(CACurrentMediaTime()-committedAt)*1000;
        double gpuMS=buffer.GPUEndTime>buffer.GPUStartTime&&buffer.GPUStartTime>0?
            (buffer.GPUEndTime-buffer.GPUStartTime)*1000:0;
        dispatch_async(dispatch_get_main_queue(),^{
            NFVectorCameraView *strongView=weakView;
            if (strongView) {
                if (strongView->_inFlightFrames) --strongView->_inFlightFrames;
                if (strongView->_submissionGeneration==generation) {
                    if (ok) strongView->_lastCompletedCameraTime=MAX(strongView->_lastCompletedCameraTime,cameraTime);
                    else if (strongView->_lastSubmittedCameraTime==cameraTime) {
                        strongView->_lastSubmittedCameraTime=0;
                        strongView->_requestedRevision=0;
                    }
                }
            }
            if (completed) completed(ok);
            if (ok&&measured) measured(cameraTime,completionMS,gpuMS);
            // A released GPU reservation may allow a new camera to prepare.
            [strongView scheduleLatestPDF];
        });
    }];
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
    if (self.didSubmitFrame) self.didSubmitFrame(cameraTime,CACurrentMediaTime());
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

- (void)finishPreparing:(NFPreparedCameraFrame *)frame result:(NFIndependentFrameResult)result {
    _preparing=NO;
    if (frame.generation!=_submissionGeneration || self.revision!=frame.revision ||
        !CGSizeEqualToSize(self.drawableSize,frame.size)) {
        [self skip:NFVectorFrameSkipSupersededRevision];
        return;
    }
    if (result!=NFIndependentFrameEncoded) {
        if (frame.sequence==_nextSequence) _requestedRevision=0;
        [self encodingFailed:result];
        return;
    }
    if (self.didMeasurePreparation) self.didMeasurePreparation(frame.cameraTime,
        (frame.startedAt-frame.queuedAt)*1000,(frame.preparedAt-frame.startedAt)*1000,
        (CACurrentMediaTime()-frame.preparedAt)*1000);
    // Exactly one unpublished preparation may exist. The GPU can own at
    // most two submitted frames, leaving one slot for this mailbox.
    NSAssert(!_readyFrame,@"PDF preparation mailbox already occupied");
    _readyFrame=frame;
    if (self.paused || !self.window) return;
    // Publish to the one-frame mailbox only. MTKView's scheduled display
    // callback is the sole drawable acquisition/submission opportunity.
    // Explicit synchronous draw from this callback competed with the
    // display link on device, and can stall the camera sampling thread.
}

- (void)scheduleLatestPDF {
    if (_preparationKickScheduled||!self.page.requiresBackdropRasterization||
        self.paused||!self.window) return;
    _preparationKickScheduled=YES;
    __weak NFVectorCameraView *weakView=self;
    dispatch_async(dispatch_get_main_queue(),^{
        NFVectorCameraView *strongView=weakView;
        if (!strongView) return;
        strongView->_preparationKickScheduled=NO;
        [strongView requestLatestPDF];
    });
}

- (void)requestLatestPDF {
    NFIndependentPage *page=self.page;
    if (!page.requiresBackdropRasterization||self.paused||!self.window) return;
    // Probe and prepare Quartz surfaces only on the preparation queue.
    // Direct drawable rendering is not validated on physical devices.
    CGRect camera=_viewport;
    if (_lastSubmittedCameraTime==_cameraTime) return;
    CGSize size=self.drawableSize;
    if (!isfinite(size.width)||!isfinite(size.height)||size.width<1||size.height<1||
        size.width>8192||size.height>8192||size.width*size.height>16*1024*1024) return;
    // Do not acquire a fourth slot while two commands and a ready PDF own
    // the three-slot pool. Keep the newest camera in _viewport; no FIFO.
    if (_readyFrame) {
        if (_readyFrame.revision==self.revision&&CGSizeEqualToSize(size,_readyFrame.size)&&
            (CGRectEqualToRect(camera,_readyFrame.camera)||
             _cameraTime-_readyFrame.cameraTime<=2./self.preferredFramesPerSecond)) return;
        _readyFrame=nil;
        [self skip:NFVectorFrameSkipExpiredCamera];
    }
    if (_requestedRevision==self.revision&&CGSizeEqualToSize(size,_requestedSize)&&
        _requestedCameraTime==_cameraTime) return;
    CFTimeInterval now=CACurrentMediaTime();
    // Coalesce touch samples arriving faster than the view can display.
    if (_requestedRevision==self.revision&&now-_requestedAt<.7/self.preferredFramesPerSecond) return;
    if (_preparing) {
        [self skip:NFVectorFrameSkipPDFBusy];
        return;
    }
    NFPreparedCameraFrame *frame=[NFPreparedCameraFrame new];
    frame.revision=self.revision;
    frame.sequence=++_nextSequence;
    frame.generation=_submissionGeneration;
    frame.camera=camera;
    frame.size=size;
    frame.cameraTime=_cameraTime;
    _requestedRevision=frame.revision;
    _requestedSize=size;
    _requestedCameraTime=frame.cameraTime;
    _requestedAt=now;
    _preparing=YES;
    frame.queuedAt=CACurrentMediaTime();
    dispatch_async(_preparePDF,^{
        @autoreleasepool {
            frame.startedAt=CACurrentMediaTime();
            NFIndependentFrameResult result=NFIndependentFrameInvalidTarget;
            frame.backdrop=[page rasterizeBackdropForViewport:camera width:(NSUInteger)size.width
                                                       height:(NSUInteger)size.height result:&result];
            frame.preparedAt=CACurrentMediaTime();
            dispatch_async(dispatch_get_main_queue(),^{[self finishPreparing:frame result:result];});
        }
    });
}

- (void)presentPreparedFrameInView:(MTKView *)view {
    NFPreparedCameraFrame *frame=_readyFrame;
    if (!frame) return;
    _readyFrame=nil;
    // A prepared PDF and its ink share exactly one camera. Drop an expired
    // camera sample before it can replace a newer pose on screen.
    if (!CGRectEqualToRect(frame.camera,_viewport) && _cameraTime-frame.cameraTime>2./self.preferredFramesPerSecond) {
        [self skip:NFVectorFrameSkipExpiredCamera];
        return;
    }
    id<CAMetalDrawable> drawable=view.currentDrawable;
    id<MTLTexture> texture=drawable.texture;
    if (!drawable||texture.width!=frame.size.width||texture.height!=frame.size.height) {
        if (frame.sequence==_nextSequence) _requestedRevision=0;
        [self skip:NFVectorFrameSkipDrawableUnavailable];
        return;
    }
    id<MTLCommandBuffer> commands=[_queue commandBuffer];
    NFIndependentFrameResult result=[self.page encodePreparedBackdrop:frame.backdrop texture:texture
                                                        commandBuffer:commands];
    if (result!=NFIndependentFrameEncoded) {
        if (frame.sequence==_nextSequence) _requestedRevision=0;
        [self encodingFailed:result];
        return;
    }
    [commands addCompletedHandler:^(id<MTLCommandBuffer> completed) {
        BOOL success=completed.status==MTLCommandBufferStatusCompleted;
        if (success) return;
        dispatch_async(dispatch_get_main_queue(),^{
            if (frame.generation==self->_submissionGeneration&&frame.sequence==self->_nextSequence)
                self->_requestedRevision=0;
        });
    }];
    [self submit:commands drawable:drawable revision:frame.revision cameraTime:frame.cameraTime];
}

- (void)drawInMTKView:(MTKView *)view {
    NFIndependentPage *page=self.page;
    CGRect camera=self.viewport;
    if (!page || CGRectIsEmpty(camera)) return;
    if (_inFlightFrames>=2) {
        [self skip:NFVectorFrameSkipGPUBackpressure];
        // Preparation can overlap GPU execution, but requestLatestPDF
        // enforces a one-frame mailbox and never queues multiple jobs.
        [self requestLatestPDF];
        return;
    }
    if (page.requiresBackdropRasterization) {
        [self presentPreparedFrameInView:view];
        [self requestLatestPDF];
        return;
    }
    // A stationary vector scene is already retained by the compositor.
    // Never queue duplicate work; document, size and window changes reset
    // the submission generation. A failed command permits a retry.
    if (_lastSubmittedCameraTime==_cameraTime) return;
    id<CAMetalDrawable> frame=view.currentDrawable;
    if (!frame) {
        [self skip:NFVectorFrameSkipDrawableUnavailable];
        return;
    }
    id<MTLCommandBuffer> commands=[_queue commandBuffer];
    NFIndependentFrameResult result=[page prepareViewport:camera texture:frame.texture commandBuffer:commands];
    if (result==NFIndependentFrameEncoded)
        [self submit:commands drawable:frame revision:self.revision cameraTime:_cameraTime];
    else [self encodingFailed:result];
}
@end
