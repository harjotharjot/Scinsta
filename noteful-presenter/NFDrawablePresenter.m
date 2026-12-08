#import "NFDrawablePresenter.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@implementation NFDrawablePresenter {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _commands;
    dispatch_queue_t _replayQueue;
    NSArray<NFNativeDisplayList *> *_recordings;
    NFParallelDisplayList *_target;
    CAMetalLayer *_layer;
    NFDrawableReport _report;
    CGRect _pageBounds, _latestViewport, _presentedViewport, _presentedCamera;
    NSUInteger _width, _height;
    uint64_t _generation, _sequence;
    BOOL _busy;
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
    if (!(self=[super init])) return nil;
    _device=MTLCreateSystemDefaultDevice();
    _commands=[_device newCommandQueue];
    if (!_commands || !recordings.count) return nil;
    _recordings=[recordings copy];
    _pageBounds=bounds;
    _latestViewport=_presentedViewport=_presentedCamera=CGRectNull;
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
    _layer.hidden=YES;
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _layer.colorspace=color;
    if (color) CGColorSpaceRelease(color);
    return self;
}

- (void)preparePixelWidth:(NSUInteger)width pixelHeight:(NSUInteger)height {
    if (!validSize(width,height)) return;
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
    _layer.hidden=YES;
    [_layer removeFromSuperlayer];
    [CATransaction commit];
    _latestViewport=_presentedViewport=_presentedCamera=CGRectNull;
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
    if (!validSize(width,height) ||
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
        [page insertSublayer:_layer above:tiles];
        [CATransaction commit];
    }

    _latestViewport=viewport;
    // Geometry remains in native page coordinates. A late image never
    // translates independently from the page's editing layers.
    if (!_layer.hidden) {
        CGFloat sx=viewport.size.width/_presentedCamera.size.width;
        CGFloat sy=viewport.size.height/_presentedCamera.size.height;
        if (MIN(sx,sy)<.98 || !CGRectContainsRect(CGRectInset(_presentedViewport,
                           -.5*_presentedViewport.size.width/width,
                           -.5*_presentedViewport.size.height/height),viewport)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            _layer.hidden=YES;
            [CATransaction commit];
            _presentedViewport=_presentedCamera=CGRectNull;
            _report(NFDrawableHidden,_sequence,requested,0,MIN(sx,sy));
        }
    }

    if (_busy) {
        _report(NFDrawableBusy,_sequence,requested,0,0);
        return;
    }
    if (requested<_retryAfter || sameCamera(_presentedCamera,viewport,width,height)) return;
    _busy=YES;
    uint64_t generation=_generation, frame=++_sequence;
    _report(NFDrawableSubmitted,frame,requested,0,(deadline-requested)*1000);
    __weak CALayer *weakPage=page, *weakTiles=tiles;
    dispatch_async(_replayQueue,^{
        if (self->_target.width!=width || self->_target.height!=height) {
            self->_target=[[NFParallelDisplayList alloc] initWithWidth:width height:height
                    recordings:self->_recordings metalDevice:self->_device];
        }
        CFTimeInterval begin=CACurrentMediaTime();
        BOOL rendered=[self->_target renderViewport:renderRect modelYDown:YES clip:self->_pageBounds];
        double renderMs=(CACurrentMediaTime()-begin)*1000;
        id<CAMetalDrawable> drawable=rendered ? [self->_layer nextDrawable] : nil;
        id<MTLCommandBuffer> buffer=drawable ? [self->_commands commandBuffer] : nil;
        if (!drawable || !buffer || ![self->_target encodeBlitToTexture:drawable.texture commandBuffer:buffer]) {
            dispatch_async(dispatch_get_main_queue(),^{
                self->_busy=NO;
                self->_retryAfter=CACurrentMediaTime()+.25;
                self->_report(NFDrawableUnavailable,frame,requested,0,renderMs);
            });
            return;
        }
        [buffer addCompletedHandler:^(id<MTLCommandBuffer> completed) {
            dispatch_async(dispatch_get_main_queue(),^{
                self->_busy=NO;
                CALayer *livePage=weakPage, *liveTiles=weakTiles;
                if (generation!=self->_generation || !livePage || liveTiles.superlayer!=livePage ||
                    self->_layer.superlayer!=livePage || completed.status!=MTLCommandBufferStatusCompleted ||
                    !validContent()) {
                    self->_report(NFDrawableSuperseded,frame,requested,0,renderMs);
                    return;
                }
                CGRect camera=self->_latestViewport;
                CGFloat density=MIN(camera.size.width/viewport.size.width,camera.size.height/viewport.size.height);
                if (CGRectIsNull(camera) || density<.98 ||
                    !CGRectContainsRect(renderRect,camera)) {
                    self->_report(NFDrawableSuperseded,frame,requested,0,renderMs);
                    return;
                }
                [drawable addPresentedHandler:^(id<MTLDrawable> actual) {
                    CFTimeInterval presented=actual.presentedTime;
                    dispatch_async(dispatch_get_main_queue(),^{
                        self->_report(NFDrawablePresented,frame,requested,presented,renderMs);
                    });
                }];
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                self->_layer.frame=renderRect;
                self->_layer.drawableSize=CGSizeMake(width,height);
                [drawable present];
                self->_layer.hidden=NO;
                self->_presentedViewport=renderRect;
                self->_presentedCamera=viewport;
                [CATransaction commit];
                self->_report(NFDrawableCommitted,frame,requested,0,renderMs);
            });
        }];
        [buffer commit];
    });
}
@end
