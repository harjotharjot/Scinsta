#import "NFSourceRenderCoordinator.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CFTimeInterval NFMaximumCameraLag = 2.0 / 60.0;
static const CFTimeInterval NFPresentationTimeout = 0.100;

static BOOL NFValidViewport(CGRect r) {
    return !CGRectIsEmpty(r) && !CGRectIsInfinite(r) &&
        isfinite(r.origin.x) && isfinite(r.origin.y) &&
        isfinite(r.size.width) && isfinite(r.size.height);
}

@implementation NFSourceRenderCoordinator {
    __weak UIView *_container;
    UIView *_nativeView;
    NFVectorCameraView *_camera;
    NSTimer *_watchdog;
    dispatch_queue_t _pagePreparation;
    BOOL _pagePreparationBusy;
    uint64_t _token;
    uint64_t _rendererRevision;
    CFTimeInterval _lastPresentedCamera;
    CFTimeInterval _pendingSince;
    BOOL _viewportValid;
    BOOL _eligible;
    BOOL _stopped;
    BOOL _independentVisible;
    CADisplayLink *_gestureDisplayLink;
    NFSourceGestureReport _gestureReport;
    CFTimeInterval _lastGesturePresentation;
    CFTimeInterval _lastGestureDisplayTick;
    BOOL _gestureActive;
}

- (instancetype)initWithContainer:(UIView *)container
                       nativeView:(UIView *)nativeView
                           device:(id<MTLDevice>)device {
    if (!NSThread.isMainThread || nativeView.superview != container ||
        !nativeView.opaque || !device) return nil;
    if (!(self = [super init])) return nil;
    _container = container;
    _nativeView = nativeView;
    _pagePreparation = dispatch_queue_create("nf.source.page-preparation", DISPATCH_QUEUE_SERIAL);
    _camera = [[NFVectorCameraView alloc] initWithFrame:container.bounds device:device];
    if (!_camera) return nil;
    _camera.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _camera.userInteractionEnabled = NO;
    _camera.accessibilityElementsHidden = YES;
    _camera.opaque = YES;
    _camera.paused = YES;
    [container insertSubview:_camera belowSubview:nativeView];

    __weak NFSourceRenderCoordinator *weakSelf = self;
    _camera.didPresentFrame = ^(uint64_t revision, CFTimeInterval cameraTime,
                                 CFTimeInterval presentedTime) {
        [weakSelf handlePresentation:revision cameraTime:cameraTime presentedTime:presentedTime];
    };
    // The validated driver may finish an older revision's command after a
    // document update. The watchdog and current encoding failures govern
    // fallback; an unscoped completion callback must not reject a new page.
    _camera.didCompleteFrame = nil;
    _camera.didFailEncoding = ^(NFIndependentFrameResult result) {
        // A temporarily occupied upload slot is handled by the watchdog.
        if (result != NFIndependentFramePDFSlotsBusy) [weakSelf rejectCurrentPage];
    };
    _watchdog = [NSTimer timerWithTimeInterval:1.0/60.0 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf checkPresentation];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_watchdog forMode:NSRunLoopCommonModes];
    return self;
}

- (BOOL)independentVisible { return _independentVisible; }

- (void)setCandidateVisible:(BOOL)visible {
    UIView *container = _container;
    if (!container || _camera.superview != container || _nativeView.superview != container) {
        _independentVisible = NO;
        return;
    }
    if (_independentVisible == visible) return;
    // Native remains attached, unhidden, and able to receive editor events.
    [container bringSubviewToFront:visible ? _camera : _nativeView];
    _independentVisible = visible;
}

- (void)rejectCurrentPage {
    if (_stopped) return;
    _eligible = NO;
    [self setCandidateVisible:NO];
    _camera.paused = YES;
}

- (uint64_t)beginDocumentUpdate {
    if (!NSThread.isMainThread || _stopped) return 0;
    [self rejectCurrentPage];
    _lastPresentedCamera = 0;
    _pendingSince = 0;
    [_camera installPage:nil revision:++_rendererRevision];
    return ++_token;
}

- (BOOL)installPage:(NFIndependentPage *)page
        updateToken:(uint64_t)token
   fidelityApproved:(BOOL)approved {
    if (!NSThread.isMainThread || _stopped || !token || token != _token) return NO;
    [self rejectCurrentPage];
    if (!approved || !page) {
        [_camera installPage:nil revision:++_rendererRevision];
        return NO;
    }
    _lastPresentedCamera = 0;
    _pendingSince = CACurrentMediaTime();
    if (![_camera installPage:page revision:++_rendererRevision]) return NO;
    _eligible = YES;
    _camera.paused = !_viewportValid;
    return YES;
}

- (void)preparePaper:(NFNativeDisplayList *)paper
             objects:(NFNativeDisplayList *)objects
          paperColor:(CGColorRef)color
              bounds:(CGRect)bounds
             samples:(NSArray<NFSourcePageSample *> *)samples
         updateToken:(uint64_t)token
  completeComposition:(BOOL)complete
          completion:(void (^)(BOOL, NFSourceFidelityReport, NSString *))completion {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO,(NFSourceFidelityReport){0},@"Preparation must begin on the main thread");
        });
        return;
    }
    if (_stopped || !token || token != _token || !complete || !color ||
        !paper || !objects || !samples.count || _pagePreparationBusy) {
        completion(NO,(NFSourceFidelityReport){0},@"Incomplete, stale or busy page preparation");
        return;
    }
    [self rejectCurrentPage];
    _pagePreparationBusy = YES;
    id<MTLDevice> device = _camera.device;
    NSArray<NFSourcePageSample *> *references = [samples copy];
    CGColorRef retainedColor = CGColorRetain(color);
    __weak NFSourceRenderCoordinator *weakSelf = self;
    dispatch_async(_pagePreparation, ^{
        @autoreleasepool {
            NFSourceFidelityReport report = {0};
            NSString *reason = nil;
            NFIndependentPage *candidate = NFSourceBuildPage(device,bounds,retainedColor,paper,objects,&reason);
            CGColorRelease(retainedColor);
            BOOL approved = candidate && NFSourceCompareWholePage(candidate,device,references,&report);
            if (!approved && !reason) reason = @"Native composition comparison rejected page";
            dispatch_async(dispatch_get_main_queue(), ^{
                NFSourceRenderCoordinator *owner = weakSelf;
                if (owner) owner->_pagePreparationBusy = NO;
                BOOL installed = owner && approved && [owner installPage:candidate
                    updateToken:token fidelityApproved:YES];
                completion(installed,report,installed ? nil : (reason ?: @"Page revision no longer current"));
            });
        }
    });
}

- (void)updateViewport:(CGRect)viewport {
    if (!NSThread.isMainThread || _stopped) return;
    if (!NFValidViewport(viewport)) {
        _viewportValid = NO;
        [self setCandidateVisible:NO];
        _camera.paused = YES;
        return;
    }
    BOOL recovering = !_viewportValid;
    _viewportValid = YES;
    if (recovering && _eligible && _camera.page) {
        // A new submission revision prevents an old callback from promoting
        // a frame drawn before the invalid viewport or layout transition.
        NFIndependentPage *page = _camera.page;
        _lastPresentedCamera = 0;
        _pendingSince = CACurrentMediaTime();
        if (![_camera installPage:page revision:++_rendererRevision]) {
            [self rejectCurrentPage];
            return;
        }
    }
    if (!CGRectEqualToRect(_camera.viewport, viewport)) {
        if (_lastPresentedCamera >= _camera.currentCameraTime || !_pendingSince)
            _pendingSince = CACurrentMediaTime();
        _camera.viewport = viewport;
    }
    if (_eligible) _camera.paused = NO;
}

- (void)beginCameraGesture {
    if (!NSThread.isMainThread || _stopped || _gestureActive) return;
    _gestureReport = (NFSourceGestureReport){0};
    _lastGesturePresentation = 0;
    _lastGestureDisplayTick = 0;
    _gestureActive = YES;
    _gestureDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(sampleGestureInterval:)];
    _gestureDisplayLink.preferredFramesPerSecond = 60;
    [_gestureDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)sampleGestureInterval:(CADisplayLink *)link {
    if (!_gestureActive) return;
    CFTimeInterval nominal = 1.0 / 60.0;
    NSUInteger intervals = 1;
    if (_lastGestureDisplayTick > 0) {
        intervals = MAX((NSUInteger)1,(NSUInteger)llround((link.timestamp-_lastGestureDisplayTick)/nominal));
    }
    _lastGestureDisplayTick = link.timestamp;
    _gestureReport.displayIntervals += intervals;
    if (_independentVisible && _eligible && _viewportValid && _camera.window) {
        ++_gestureReport.independentIntervals;
        // Unknown skipped display intervals are not certified as independent.
        _gestureReport.nativeFallbackIntervals += intervals-1;
    } else {
        _gestureReport.nativeFallbackIntervals += intervals;
    }
}

- (NFSourceGestureReport)endCameraGesture {
    if (!NSThread.isMainThread) return (NFSourceGestureReport){0};
    _gestureActive = NO;
    [_gestureDisplayLink invalidate];
    _gestureDisplayLink = nil;
    return _gestureReport;
}

- (void)handlePresentation:(uint64_t)revision
                cameraTime:(CFTimeInterval)cameraTime
             presentedTime:(CFTimeInterval)presentedTime {
    if (_stopped || !_eligible || !_viewportValid || !_camera.window ||
        revision != _rendererRevision || presentedTime <= 0 ||
        cameraTime < _lastPresentedCamera) return;
    _lastPresentedCamera = cameraTime;
    if (_gestureActive && presentedTime > _lastGesturePresentation) {
        if (_lastGesturePresentation > 0) {
            NSUInteger elapsed = MAX((NSUInteger)1,(NSUInteger)llround((presentedTime-_lastGesturePresentation)*60.0));
            _gestureReport.missedPresentationIntervals += elapsed-1;
        }
        _lastGesturePresentation = presentedTime;
        ++_gestureReport.presentedFrames;
        double lagMS = MAX(0.0,(presentedTime-cameraTime)*1000.0);
        _gestureReport.maximumCameraLagMS = MAX(_gestureReport.maximumCameraLagMS,lagMS);
    }
    if (_camera.currentCameraTime - cameraTime <= NFMaximumCameraLag) {
        _pendingSince = 0;
        [self setCandidateVisible:YES];
    }
}

- (void)checkPresentation {
    if (_stopped || !_eligible || !_viewportValid) return;
    if (!_camera.window) {
        [self setCandidateVisible:NO];
        return;
    }
    CFTimeInterval lag = _camera.currentCameraTime - _lastPresentedCamera;
    if (lag <= 0 && _lastPresentedCamera > 0) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (!_pendingSince) _pendingSince = now;
    if (now - _pendingSince >= NFPresentationTimeout) [self setCandidateVisible:NO];
}

- (void)stop {
    if (!NSThread.isMainThread || _stopped) return;
    [self rejectCurrentPage];
    _stopped = YES;
    [self endCameraGesture];
    [_watchdog invalidate];
    _watchdog = nil;
    _camera.didPresentFrame = nil;
    _camera.didCompleteFrame = nil;
    _camera.didFailEncoding = nil;
    [_camera installPage:nil revision:++_rendererRevision];
    [_camera removeFromSuperview];
}

- (void)dealloc {
    [_watchdog invalidate];
    // The host must call stop before releasing this coordinator.
}
@end
