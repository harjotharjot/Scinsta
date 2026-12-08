#import "NFVectorCameraView.h"
#import <math.h>
#import <TargetConditionals.h>

@interface NFPreparedCameraFrame : NSObject
@property(nonatomic,strong) id<MTLTexture> texture;
@property(nonatomic) uint64_t revision;
@property(nonatomic) uint64_t sequence;
@property(nonatomic) CGRect camera;
@property(nonatomic) CFTimeInterval cameraTime;
@property(nonatomic) BOOL inUse;
@end
@implementation NFPreparedCameraFrame
@end

@interface NFVectorCameraView () <MTKViewDelegate>
- (void)requestLatestPDF;
@end

@implementation NFVectorCameraView {
    id<MTLCommandQueue> _queue;
    id<MTLCommandQueue> _preparationQueue;
    dispatch_queue_t _preparePDF;
    BOOL _preparing;
    BOOL _deliveringPreparedFrame;
    NSMutableArray<NFPreparedCameraFrame *> *_workingFrames;
    NFPreparedCameraFrame *_readyFrame;
    uint64_t _nextSequence,_newestReadySequence;
    uint64_t _requestedRevision;
    CGRect _requestedCamera;
    CGSize _requestedSize;
    CFTimeInterval _requestedAt;
    CGRect _pinchStart;
    CGPoint _modelAnchor;
    CGRect _viewport;
    CFTimeInterval _cameraTime;
}

- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device {
    if (!(self=[super initWithFrame:frame device:device])) return nil;
    _queue=[self.device newCommandQueue];
    _preparationQueue=[self.device newCommandQueue];
    if (!_queue||!_preparationQueue) return nil;
    _workingFrames=[NSMutableArray arrayWithCapacity:3];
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
    _readyFrame.inUse=NO;
    _readyFrame=nil;
    _requestedRevision=0;
}

- (BOOL)installPage:(NFIndependentPage *)page revision:(uint64_t)revision {
    if (!NSThread.isMainThread||revision<=_revision) return NO;
    _readyFrame.inUse=NO;
    _readyFrame=nil;
    _page=page;
    _revision=revision;
    [self requestLatestPDF];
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

- (NFPreparedCameraFrame *)acquireWorkingFrameForSize:(CGSize)size {
    if (!isfinite(size.width)||!isfinite(size.height)||size.width<1||size.height<1||
        size.width>8192||size.height>8192||size.width*size.height>16*1024*1024) return nil;
    for (NFPreparedCameraFrame *frame in _workingFrames) {
        if (!frame.inUse && frame.texture.width==size.width && frame.texture.height==size.height) {
            frame.inUse=YES;
            return frame;
        }
    }
    NSIndexSet *unused=[_workingFrames indexesOfObjectsPassingTest:^BOOL(NFPreparedCameraFrame *frame,
                                                                        __unused NSUInteger index,
                                                                        __unused BOOL *stop) {
        return !frame.inUse;
    }];
    [_workingFrames removeObjectsAtIndexes:unused];
    if (_workingFrames.count>=3) return nil;
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:self.colorPixelFormat width:(NSUInteger)size.width
                                       height:(NSUInteger)size.height mipmapped:NO];
    descriptor.storageMode=MTLStorageModePrivate;
    descriptor.usage=MTLTextureUsageRenderTarget;
    NFPreparedCameraFrame *frame=[NFPreparedCameraFrame new];
    frame.texture=[self.device newTextureWithDescriptor:descriptor];
    if (!frame.texture) return nil;
    frame.inUse=YES;
    [_workingFrames addObject:frame];
    return frame;
}

- (void)finishPreparing:(NFPreparedCameraFrame *)frame result:(NFIndependentFrameResult)result {
    if (result!=NFIndependentFrameEncoded) {
        frame.inUse=NO;
        if (frame.sequence==_nextSequence) _requestedRevision=0;
        [self encodingFailed:result];
        return;
    }
    CGSize currentSize=self.drawableSize;
    if (self.revision!=frame.revision || currentSize.width!=frame.texture.width ||
        currentSize.height!=frame.texture.height) {
        frame.inUse=NO;
        [self skip:NFVectorFrameSkipSupersededRevision];
        return;
    }
    if (frame.sequence<=_newestReadySequence) {
        frame.inUse=NO;
        [self skip:NFVectorFrameSkipExpiredCamera];
        return;
    }
    _newestReadySequence=frame.sequence;
    _readyFrame.inUse=NO;
    _readyFrame=frame;
    if (self.paused || !self.window) return;
    // MTKView services an explicit draw synchronously. This gives a ready
    // frame a chance to reach the next refresh without waiting for the next
    // scheduled draw callback to acquire its drawable.
    _deliveringPreparedFrame=YES;
    [self draw];
    _deliveringPreparedFrame=NO;
}

- (void)requestLatestPDF {
    NFIndependentPage *page=self.page;
    if (!page.requiresBackdropRasterization||self.paused||!self.window) return;
    CGRect camera=_viewport;
    CGSize size=self.drawableSize;
    if (_requestedRevision==self.revision&&CGSizeEqualToSize(size,_requestedSize)&&
        CGRectEqualToRect(camera,_requestedCamera)) return;
    CFTimeInterval now=CACurrentMediaTime();
    // Coalesce touch samples arriving faster than the view can display.
    if (_requestedRevision==self.revision&&now-_requestedAt<.7/self.preferredFramesPerSecond) return;
    if (_preparing) {
        [self skip:NFVectorFrameSkipPDFBusy];
        return;
    }
    NFPreparedCameraFrame *frame=[self acquireWorkingFrameForSize:size];
    if (!frame) {
        [self skip:NFVectorFrameSkipWorkingSurfacesBusy];
        return;
    }
    frame.revision=self.revision;
    frame.sequence=++_nextSequence;
    frame.camera=camera;
    frame.cameraTime=_cameraTime;
    _requestedRevision=frame.revision;
    _requestedSize=size;
    _requestedCamera=camera;
    _requestedAt=now;
    _preparing=YES;
    dispatch_async(_preparePDF,^{
        id<MTLCommandBuffer> commands=[self->_preparationQueue commandBuffer];
        NFIndependentFrameResult result=[page prepareViewport:camera texture:frame.texture commandBuffer:commands];
        dispatch_async(dispatch_get_main_queue(),^{self->_preparing=NO;});
        if (result!=NFIndependentFrameEncoded) {
            dispatch_async(dispatch_get_main_queue(),^{[self finishPreparing:frame result:result];});
            return;
        }
        [commands addCompletedHandler:^(id<MTLCommandBuffer> complete) {
            NFIndependentFrameResult completed=complete.status==MTLCommandBufferStatusCompleted?
                NFIndependentFrameEncoded:NFIndependentFrameInkEncodingFailed;
            dispatch_async(dispatch_get_main_queue(),^{[self finishPreparing:frame result:completed];});
        }];
        [commands commit];
    });
}

- (void)presentPreparedFrameInView:(MTKView *)view {
    NFPreparedCameraFrame *frame=_readyFrame;
    if (!frame) return;
    _readyFrame=nil;
    // A prepared PDF and its ink share exactly one camera. Drop an expired
    // camera sample before it can replace a newer pose on screen.
    if (!CGRectEqualToRect(frame.camera,_viewport) && _cameraTime-frame.cameraTime>2./self.preferredFramesPerSecond) {
        frame.inUse=NO;
        [self skip:NFVectorFrameSkipExpiredCamera];
        return;
    }
    id<CAMetalDrawable> drawable=view.currentDrawable;
    id<MTLTexture> texture=drawable.texture;
    if (texture.width!=frame.texture.width||texture.height!=frame.texture.height) {
        frame.inUse=NO;
        if (frame.sequence==_nextSequence) _requestedRevision=0;
        [self skip:NFVectorFrameSkipDrawableUnavailable];
        return;
    }
    id<MTLCommandBuffer> commands=[_queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) {
        frame.inUse=NO;
        if (frame.sequence==_nextSequence) _requestedRevision=0;
        [self encodingFailed:NFIndependentFramePDFTransferFailed];
        return;
    }
    [blit copyFromTexture:frame.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(texture.width,texture.height,1) toTexture:texture
         destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    [blit endEncoding];
    [commands addCompletedHandler:^(id<MTLCommandBuffer> completed) {
        BOOL success=completed.status==MTLCommandBufferStatusCompleted;
        dispatch_async(dispatch_get_main_queue(),^{
            if (!success&&frame.sequence==self->_nextSequence) self->_requestedRevision=0;
            frame.inUse=NO;
        });
    }];
    [self submit:commands drawable:drawable revision:frame.revision cameraTime:frame.cameraTime];
}

- (void)drawInMTKView:(MTKView *)view {
    NFIndependentPage *page=self.page;
    CGRect camera=self.viewport;
    if (!page || CGRectIsEmpty(camera)) return;
    if (page.requiresBackdropRasterization) {
        [self presentPreparedFrameInView:view];
        if (!_deliveringPreparedFrame) [self requestLatestPDF];
        return;
    }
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
