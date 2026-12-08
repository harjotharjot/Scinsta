#import "NFVectorCameraView.h"
#import <math.h>
#import <TargetConditionals.h>

@interface NFVectorCameraView () <MTKViewDelegate>
@end

@implementation NFVectorCameraView {
    id<MTLCommandQueue> _queue;
    CGRect _pinchStart;
    CGPoint _modelAnchor;
}

- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device {
    if (!(self=[super initWithFrame:frame device:device])) return nil;
    _queue=[self.device newCommandQueue];
    if (!_queue) return nil;
    _viewport=CGRectMake(0,0,frame.size.width,frame.size.height);
    self.colorPixelFormat=MTLPixelFormatBGRA8Unorm;
    self.framebufferOnly=YES;
    self.preferredFramesPerSecond=60;
    self.enableSetNeedsDisplay=NO;
    self.delegate=self;
    UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self
                                                                             action:@selector(pinch:)];
    [self addGestureRecognizer:pinch];
    return self;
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

- (void)drawInMTKView:(MTKView *)view {
    NFVectorScene *scene=self.vectorScene;
    CGRect camera=self.viewport;
    if (!scene || CGRectIsEmpty(camera)) return;
    id<CAMetalDrawable> frame=view.currentDrawable;
    if (!frame) return;
    id<MTLCommandBuffer> commands=[_queue commandBuffer];
    if (![scene encodeViewport:camera texture:frame.texture commandBuffer:commands]) return;
    void (^completed)(BOOL)=self.didCompleteFrame;
    if (completed) {
        [commands addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
            BOOL ok=buffer.status==MTLCommandBufferStatusCompleted;
            dispatch_async(dispatch_get_main_queue(),^{completed(ok);});
        }];
    }
#if !TARGET_OS_SIMULATOR
    void (^presented)(CFTimeInterval)=self.didPresentFrame;
    if (presented) {
        [frame addPresentedHandler:^(id<MTLDrawable> drawable) {
            CFTimeInterval timestamp=drawable.presentedTime;
            dispatch_async(dispatch_get_main_queue(),^{presented(timestamp);});
        }];
    }
#endif
    [commands presentDrawable:frame];
    [commands commit];
}
@end
