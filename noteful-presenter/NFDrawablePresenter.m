#import "NFDrawablePresenter.h"
#import "NFPageCoverage.h"
#if NF_ENABLE_INDEPENDENT_LAYER
#import "vector/NFIndependentPage.h"
#endif
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@implementation NFDrawablePresenter {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _commands;
    dispatch_queue_t _replayQueue;
    NSArray<NFNativeDisplayList *> *_recordings;
    NFParallelDisplayList *_target;
#if NF_ENABLE_INDEPENDENT_LAYER
    NFIndependentPage *_independentPage;
#endif
    CAMetalLayer *_layer;
    NFDrawableReport _report;
    CGRect _pageBounds, _latestViewport, _presentedViewport, _presentedCamera;
    NSUInteger _width, _height;
    uint64_t _generation, _sequence, _layerFrame;
    BOOL _busy, _replayAbove;
    CFTimeInterval _retryAfter;
}

static const NSUInteger NFDrawableBorder=16;

static BOOL validSize(NSUInteger width,NSUInteger height) {
    return width>=4 && height>=4 && width<=4096-2*NFDrawableBorder &&
           height<=4096-2*NFDrawableBorder &&
           (width+2*NFDrawableBorder)*(height+2*NFDrawableBorder)<=8500000;
}

static BOOL sameCamera(CGRect a, CGRect b, CGFloat width, CGFloat height) {
    if (CGRectIsNull(a) || CGRectIsNull(b)) return NO;
    CGFloat sx=width/a.size.width, sy=height/a.size.height;
    return fabs(CGRectGetMinX(a)-CGRectGetMinX(b))*sx<0.1 &&
           fabs(CGRectGetMinY(a)-CGRectGetMinY(b))*sy<0.1 &&
           fabs(CGRectGetMaxX(a)-CGRectGetMaxX(b))*sx<0.1 &&
           fabs(CGRectGetMaxY(a)-CGRectGetMaxY(b))*sy<0.1;
}

- (instancetype)initWithRecordings:(NSArray<NFNativeDisplayList *> *)recordings
                        pageBounds:(CGRect)bounds
                            report:(NFDrawableReport)report {
    if (!recordings.count) return nil;
    if (!(self=[self initWithDevice:MTLCreateSystemDefaultDevice() pageBounds:bounds report:report])) return nil;
    _recordings=[recordings copy];
    return self;
}

#if NF_ENABLE_INDEPENDENT_LAYER
- (instancetype)initWithIndependentPage:(NFIndependentPage *)page device:(id<MTLDevice>)device report:(NFDrawableReport)report {
    if (!page || !device) return nil;
    if (!(self=[self initWithDevice:device pageBounds:page.bounds report:report])) return nil;
    _independentPage=page;
    _layer.name=@"NFIndependentPagePresentation";
    return self;
}
#endif

- (instancetype)initWithDevice:(id<MTLDevice>)device pageBounds:(CGRect)bounds report:(NFDrawableReport)report {
    if (!(self=[super init])) return nil;
    _device=device;
    _commands=[_device newCommandQueue];
    if (!_commands) return nil;
    _pageBounds=bounds;
    _latestViewport=_presentedViewport=_presentedCamera=CGRectNull;
    _layerFrame=0;
    _replayAbove=NO;
    _report=[report copy];
    _replayQueue=dispatch_queue_create("noteful.page.replay",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0));
    _layer=[CAMetalLayer layer];
    _layer.name=@"NFNativeCommandReplay";
    _layer.device=_device;
    _layer.pixelFormat=MTLPixelFormatBGRA8Unorm;
    _layer.framebufferOnly=NO;
    _layer.maximumDrawableCount=3;
    _layer.allowsNextDrawableTimeout=YES;
    _layer.presentsWithTransaction=YES;
    _layer.opaque=NO;
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _layer.colorspace=color;
    if (color) CGColorSpaceRelease(color);
    return self;
}

- (void)preparePixelWidth:(NSUInteger)width pixelHeight:(NSUInteger)height {
    if (!validSize(width,height)) return;
#if NF_ENABLE_INDEPENDENT_LAYER
    if (_independentPage) return;
#endif
    width+=2*NFDrawableBorder;
    height+=2*NFDrawableBorder;
    dispatch_async(_replayQueue,^{
        if (self->_target.width==width && self->_target.height==height) return;
        self->_target=[[NFParallelDisplayList alloc] initWithWidth:width height:height
                recordings:self->_recordings metalDevice:self->_device];
    });
}

- (void)hide {
    if (!_layer.superlayer) return;
    _generation++;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_layer removeFromSuperlayer];
    [CATransaction commit];
    _latestViewport=_presentedViewport=_presentedCamera=CGRectNull;
    _layerFrame=0;
    _replayAbove=NO;
    _report(NFDrawableHidden,_sequence,CACurrentMediaTime(),0,0);
}

- (void)showInPage:(CALayer *)page
        aboveTiles:(CALayer *)tiles
          viewport:(CGRect)viewport
        pixelWidth:(NSUInteger)width
       pixelHeight:(NSUInteger)height
          deadline:(CFTimeInterval)deadline
      validContent:(BOOL (^)(void))validContent {
    CFTimeInterval requested=CACurrentMediaTime();
    if (!validContent() || !validSize(width,height) ||
        CGRectIsEmpty(viewport) || CGRectIsInfinite(viewport) || tiles.superlayer!=page) {
        [self hide];
        return;
    }
    const NSUInteger border=NFDrawableBorder;
    CGRect renderRect=CGRectInset(viewport,-(CGFloat)border*viewport.size.width/width,
                                          -(CGFloat)border*viewport.size.height/height);
    width+=2*border;
    height+=2*border;
    if (_layer.superlayer!=page || _width!=width || _height!=height) {
        if (_busy) {
            [self hide];
            return;
        }
        [self hide];
        _width=width;
        _height=height;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _layer.frame=renderRect;
        _layer.drawableSize=CGSizeMake(width,height);
        _layer.zPosition=tiles.zPosition;
        [page insertSublayer:_layer below:tiles];
        [CATransaction commit];
    }

    _latestViewport=viewport;
#if NF_ENABLE_INDEPENDENT_LAYER
    // Independent frames are complete device-resolution camera images, not
    // page-space tile images. Keep the last complete frame at the current
    // viewport footprint until its replacement arrives. A delayed camera
    // therefore causes temporal lag instead of stretching its old pixels
    // with the page or exposing the native tiles on every pinch reversal.
    if (_independentPage) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _layer.frame=renderRect;
        [CATransaction commit];
    } else
#endif
    if (_replayAbove) {
        CGFloat density;
        CGFloat coverage=NFSharpCoverage(_presentedViewport,_presentedCamera,viewport,
                                       _pageBounds,&density);
        if (coverage<=0) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            // A hidden CAMetalLayer can discard a drawable when the
            // transaction that presents it also tries to unhide it.
            // Keep it attached behind the native tiles during the handoff.
            [page insertSublayer:_layer below:tiles];
            [CATransaction commit];
            _replayAbove=NO;
            _report(NFDrawableBehindNative,_layerFrame,requested,0,density);
        } else if (coverage<.999) {
            _report(NFDrawablePartial,_layerFrame,requested,coverage,density);
        }
    }

    if (_busy) {
        _report(NFDrawableBusy,_sequence,requested,0,0);
        return;
    }
    if (requested<_retryAfter || (_replayAbove&&sameCamera(_presentedCamera,viewport,width,height))) return;
    _busy=YES;
    uint64_t generation=_generation, frame=++_sequence;
    _report(NFDrawableSubmitted,frame,requested,0,(deadline-requested)*1000);
    __weak CALayer *weakPage=page, *weakTiles=tiles;
    dispatch_async(_replayQueue,^{
        CFTimeInterval begin=CACurrentMediaTime();
        BOOL rendered=NO;
#if NF_ENABLE_INDEPENDENT_LAYER
        NFIndependentPage *independent=self->_independentPage;
        NFPreparedBackdrop *prepared=nil;
        if (independent) {
            if (independent.requiresBackdropRasterization) {
                NFIndependentFrameResult result=NFIndependentFrameInvalidTarget;
                prepared=[independent rasterizeBackdropForViewport:renderRect width:width height:height result:&result];
                rendered=prepared!=nil && result==NFIndependentFrameEncoded;
            } else rendered=YES;
        } else
#endif
        {
            if (self->_target.width!=width || self->_target.height!=height) {
                self->_target=[[NFParallelDisplayList alloc] initWithWidth:width height:height
                        recordings:self->_recordings metalDevice:self->_device];
            }
            rendered=[self->_target renderViewport:renderRect modelYDown:YES clip:self->_pageBounds];
        }
        double renderMs=(CACurrentMediaTime()-begin)*1000;
        CFTimeInterval acquireStart=CACurrentMediaTime();
        id<CAMetalDrawable> drawable=rendered ? [self->_layer nextDrawable] : nil;
        double acquireMs=(CACurrentMediaTime()-acquireStart)*1000;
        id<MTLCommandBuffer> buffer=drawable ? [self->_commands commandBuffer] : nil;
        BOOL encoded=NO;
        if (drawable && buffer) {
#if NF_ENABLE_INDEPENDENT_LAYER
            if (independent) {
                NFIndependentFrameResult result=prepared ?
                    [independent encodePreparedBackdrop:prepared texture:drawable.texture commandBuffer:buffer] :
                    [independent prepareViewport:renderRect texture:drawable.texture commandBuffer:buffer];
                encoded=result==NFIndependentFrameEncoded;
            } else
#endif
            encoded=[self->_target encodeBlitToTexture:drawable.texture commandBuffer:buffer];
        }
        if (!encoded) {
            dispatch_async(dispatch_get_main_queue(),^{
                self->_busy=NO;
                self->_retryAfter=CACurrentMediaTime()+.25;
#if NF_ENABLE_INDEPENDENT_LAYER
                if (independent && generation==self->_generation) [self hide];
#endif
                self->_report(NFDrawableUnavailable,frame,requested,0,renderMs);
            });
            return;
        }
        // The GPU may finish after this transaction starts. Metal orders
        // the drawable after the scheduled blit, so the layer transaction
        // can reach the compositor while the blit is still running.
        __block BOOL presentationHandled=NO;
        __block MTLCommandBufferStatus terminalStatus=MTLCommandBufferStatusNotEnqueued;
        [buffer addScheduledHandler:^(__unused id<MTLCommandBuffer> scheduled) {
            dispatch_async(dispatch_get_main_queue(),^{
                if (self->_sequence!=frame||terminalStatus==MTLCommandBufferStatusError) return;
                presentationHandled=YES;
                if (terminalStatus==MTLCommandBufferStatusCompleted) self->_busy=NO;

                CALayer *livePage=weakPage, *liveTiles=weakTiles;
                if (generation!=self->_generation || !livePage || liveTiles.superlayer!=livePage ||
                    self->_layer.superlayer!=livePage || !validContent()) {
                    self->_report(NFDrawableSuperseded,frame,requested,0,renderMs);
                    return;
                }
                CGRect camera=self->_latestViewport;
                CGFloat density, previousDensity;
                CGFloat coverage=NFSharpCoverage(renderRect,viewport,camera,self->_pageBounds,&density);
                CGFloat previous=self->_replayAbove?
                   NFSharpCoverage(self->_presentedViewport,self->_presentedCamera,
                                   camera,self->_pageBounds,&previousDensity):0;
                self->_report(NFDrawableAcquired,frame,requested,0,acquireMs);
                // Page-space replay is valid only where the previous
                // camera provides sharp coverage. Independent camera frames
                // instead cover the full output surface at native density.
#if NF_ENABLE_INDEPENDENT_LAYER
                if (!independent && (coverage<=0 || (coverage<.999&&coverage<previous))) {
#else
                if (coverage<=0 || (coverage<.999&&coverage<previous)) {
#endif
                    self->_report(NFDrawableSuperseded,frame,requested,0,renderMs);
                    return;
                }
                [drawable addPresentedHandler:^(id<MTLDrawable> actual) {
                    CFTimeInterval presented=actual.presentedTime;
                    dispatch_async(dispatch_get_main_queue(),^{
                        NFDrawableResult result=presented>0?NFDrawablePresented:NFDrawableDiscarded;
                        self->_report(result,frame,requested,presented,renderMs);
                    });
                }];
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                CGRect presentationRect=renderRect;
#if NF_ENABLE_INDEPENDENT_LAYER
                if (independent) {
                    // Match the *latest* viewport footprint, not the older
                    // model-space camera used to encode the drawable. Both
                    // have the same fixed device-pixel dimensions.
                    CGRect current=self->_latestViewport;
                    presentationRect=CGRectInset(current,-(CGFloat)NFDrawableBorder*current.size.width/(width-2*NFDrawableBorder),
                                                   -(CGFloat)NFDrawableBorder*current.size.height/(height-2*NFDrawableBorder));
                }
#endif
                self->_layer.frame=presentationRect;
                if (!self->_replayAbove) [livePage insertSublayer:self->_layer above:liveTiles];
                [drawable present];
                self->_replayAbove=YES;
                self->_presentedViewport=renderRect;
                self->_presentedCamera=viewport;
                self->_layerFrame=frame;
                [CATransaction commit];
                self->_report(NFDrawableCommitted,frame,requested,0,renderMs);
            });
        }];
        [buffer addCompletedHandler:^(id<MTLCommandBuffer> completed) {
            MTLCommandBufferStatus status=completed.status;
            dispatch_async(dispatch_get_main_queue(),^{
                terminalStatus=status;
                if (self->_sequence==frame &&
                    (presentationHandled || status!=MTLCommandBufferStatusCompleted)) self->_busy=NO;
                self->_report(NFDrawableGPUCompleted,frame,requested,0,status);
                if (status==MTLCommandBufferStatusCompleted) return;
                if (generation==self->_generation && self->_layerFrame==frame) [self hide];
                self->_report(NFDrawableUnavailable,frame,requested,0,renderMs);
            });
        }];
        [buffer commit];
    });
}
@end
