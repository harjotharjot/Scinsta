#import "NFVectorCameraView.h"
#import "NFVectorDisplayList.h"
#import "NFVectorPDF.h"
#import <math.h>

#ifndef NF_FIXTURE_DURATION_SECONDS
#define NF_FIXTURE_DURATION_SECONDS 4.0
#endif
#ifndef NF_FIXTURE_MANUAL_INPUT
#define NF_FIXTURE_MANUAL_INPUT 0
#endif

// Drive camera input and submission from the same scheduled MTKView tick.
// Only the test harness changes; the renderer and its native pixel grid do not.
@interface NFVectorCameraView (FixtureDrawing)
- (void)drawInMTKView:(MTKView *)view;
@end
@interface NFSynchronizedFixtureView : NFVectorCameraView
@property(nonatomic,copy,nullable) void (^beforeDraw)(CFTimeInterval time);
@property(nonatomic,copy,nullable) void (^cameraChanged)(CFTimeInterval time,CGRect viewport);
@end
@implementation NFSynchronizedFixtureView
- (void)setViewport:(CGRect)viewport {
    CFTimeInterval previous=self.currentCameraTime;
    [super setViewport:viewport];
    if (self.currentCameraTime!=previous && self.cameraChanged)
        self.cameraChanged(self.currentCameraTime,self.viewport);
}
- (void)drawInMTKView:(MTKView *)view {
    void (^tick)(CFTimeInterval)=self.beforeDraw;
    if (tick) tick(CACurrentMediaTime());
    if (!self.paused) [super drawInMTKView:view];
}
@end

@interface NFVectorFixtureApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
- (void)moveCameraAtTime:(CFTimeInterval)time;
- (void)beginMeasurementAtTime:(CFTimeInterval)time;
- (void)replayNextCamera;
@end

@implementation NFVectorFixtureApp {
    NFSynchronizedFixtureView *_view;
    NSMutableArray<NSNumber *> *_cameraSampleTimes;
    NSMutableArray<NSDictionary *> *_presentationEvents;
    CFTimeInterval _start;
    CFTimeInterval _warmupStart;
    NSInteger _thermalStateAtStart;
    NSMutableArray<NSDictionary *> *_thermalSamples;
    NSUInteger _nextThermalSampleSecond;
    NSMutableArray<NSNumber *> *_presentations;
    NSMutableArray<NSNumber *> *_cameraAges;
    NSMutableArray<NSNumber *> *_submissionAges;
    NSMutableDictionary<NSString *,NSMutableArray<NSNumber *> *> *_stageTimings;
    NSMutableDictionary<NSNumber *,NSNumber *> *_presentedCameras;
    NSMutableDictionary<NSNumber *,NSNumber *> *_shownByRevision;
    NSUInteger _zeroTimestamps,_completedFrames,_failedCommands,_revisionChanges;
    NSUInteger _skips[NFVectorFrameSkipGPUBackpressure+1];
    NSUInteger _encodingFailures[NFIndependentFrameInkEncodingFailed+1];
    NFIndependentPage *_original,*_edited,*_erased;
    BOOL _staleRevisionRejected;
    BOOL _abruptReversals;
    NSUInteger _cameraUpdates;
    NSMutableSet<NSNumber *> *_submittedCameras;
    BOOL _settling;
    CFTimeInterval _activeElapsed;
    CFTimeInterval _settleStart;
    NSUInteger _settleSubmissions;
    BOOL _manualReady;
    UILabel *_statusLabel;
    NSMutableArray<NSDictionary *> *_inputEvents;
    NSArray<NSDictionary *> *_replayEvents;
    NSUInteger _replayIndex,_replayCoalesced;
    CFTimeInterval _replayStart;
    BOOL _replayStarted;
}

static CGColorRef fixtureColor(CGFloat r,CGFloat g,CGFloat b,CGFloat a) {
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorRef result=CGColorCreate(color,(CGFloat[]){r,g,b,a});
    CGColorSpaceRelease(color);
    return result;
}

static CGPDFDocumentRef fixturePDF(BOOL needsRasterization) {
    NSMutableData *contents=[NSMutableData data];
    CGDataConsumerRef consumer=CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)contents);
    CGRect box=CGRectMake(0,0,840,1050);
    CGContextRef context=CGPDFContextCreate(consumer,&box,NULL);
    CGPDFContextBeginPage(context,NULL);
    // Overlay exercises the exact raster backdrop. Screen uses the GPU
    // with the same source PDF geometry and camera workload.
    CGContextSetRGBFillColor(context,.7,.87,.90,1);
    CGContextFillRect(context,CGRectMake(16,80,780,310));
    CGContextSetBlendMode(context,needsRasterization?kCGBlendModeOverlay:kCGBlendModeScreen);
    CGContextSetRGBFillColor(context,.9,.55,.67,.61);
    CGContextFillEllipseInRect(context,CGRectMake(175,104,510,180));
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)contents);
    CGPDFDocumentRef doc=CGPDFDocumentCreateWithProvider(provider);
    CGDataProviderRelease(provider);
    return doc;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;
    (void)options;
    CGRect frame=UIScreen.mainScreen.bounds;
    _window=[[UIWindow alloc] initWithFrame:frame];
    UIViewController *controller=[UIViewController new];
    _window.rootViewController=controller;
    _view=[[NFSynchronizedFixtureView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
    if (!_view) {
        [self writeReport:@{@"scene":@NO,@"reason":@"The simulator did not expose a Metal device"}];
        return YES;
    }
    _view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [controller.view addSubview:_view];
    [_window makeKeyAndVisible];

    NSMutableArray *paints=[NSMutableArray array];
    for (NSUInteger i=0;i<1600;i++) {
        CGFloat x=8+(i%32)*26,y=12+(i/32)*21;
        CGMutablePathRef path=CGPathCreateMutable();
        CGPathAddEllipseInRect(path,NULL,CGRectMake(x,y,21,12));
        if (!(i%7)) CGPathAddEllipseInRect(path,NULL,CGRectMake(x+5,y+4,8,4));
        BOOL highlighted=i%9==0;
        CGColorRef color=highlighted?fixtureColor(1,.64,.05,.65):fixtureColor(.16,.26,.54,1);
        NFVectorPaint *paint=[[NFVectorPaint alloc] initWithOutline:path color:color clip:CGRectNull
                                                            evenOdd:YES
                                                              blend:highlighted?NFVectorBlendMultiply:NFVectorBlendNormal];
        if (paint) [paints addObject:paint];
        CGPathRelease(path);
        CGColorRelease(color);
    }
    CGColorRef background=fixtureColor(.99,.97,.92,1);
    NSError *error=nil;
    NSArray<NSString *> *arguments=NSProcessInfo.processInfo.arguments;
    BOOL complexPDF=![arguments containsObject:@"--vector-pdf"];
    _abruptReversals=[arguments containsObject:@"--abrupt-reversals"];
    // The vector scene only writes its drawable as a render attachment.
    // Retain read/write access in the hybrid path for its exact blit fallback.
    _view.framebufferOnly=!complexPDF;
    CGPDFDocumentRef document=fixturePDF(complexPDF);
    CGPDFPageRef pdf=CGPDFDocumentGetPage(document,1);
    CGRect modelBounds=CGRectMake(0,0,840,1050);
    NFNativeDisplayList *inkRecording=[NFNativeDisplayList recordBounds:modelBounds draw:^BOOL(CGContextRef context) {
        for (NFVectorPaint *paint in paints) {
            CGContextSetFillColorWithColor(context,paint.color);
            CGContextSetBlendMode(context,paint.blend==NFVectorBlendMultiply?kCGBlendModeMultiply:kCGBlendModeNormal);
            CGContextAddPath(context,paint.outline);
            if (paint.evenOdd) CGContextEOFillPath(context); else CGContextFillPath(context);
        }
        return YES;
    }];
    NSString *importFailure=nil;
    NSArray<NFVectorPaint *> *nativeInk=inkRecording?NFImportVectorDisplayList(inkRecording,modelBounds,&importFailure):nil;
    if (nativeInk.count!=paints.count) {
        CGPDFDocumentRelease(document);
        CGColorRelease(background);
        [self writeReport:@{@"scene":@NO,@"reason":importFailure?:@"Incomplete native ink recording"}];
        return YES;
    }
    _original=[[NFIndependentPage alloc] initWithDevice:_view.device bounds:modelBounds
                                                 paper:background PDFPage:pdf ink:nativeInk error:&error];
    if (!complexPDF && _original.requiresBackdropRasterization) {
        NSString *reason=nil;
        NFReadVectorPDFPage(pdf,NULL,&reason);
        CGPDFDocumentRelease(document);
        CGColorRelease(background);
        [self writeReport:@{@"scene":@NO,@"reason":reason?:@"The vector PDF unexpectedly required rasterization"}];
        return YES;
    }
    _erased=[_original pageByReplacingInk:[nativeInk subarrayWithRange:NSMakeRange(120,nativeInk.count-120)]
                                  error:&error];
    CGPathRef newInk=CGPathCreateWithEllipseInRect(CGRectMake(384,494,34,20),NULL);
    CGColorRef purple=fixtureColor(.49,.16,.67,1);
    NFVectorPaint *added=[[NFVectorPaint alloc] initWithOutline:newInk color:purple clip:CGRectNull
                                                     evenOdd:NO blend:NFVectorBlendNormal];
    CGColorRelease(purple);
    CGPathRelease(newInk);
    _edited=[_original pageByReplacingInk:[nativeInk arrayByAddingObject:added] error:&error];
    CGPDFDocumentRelease(document);
    CGColorRelease(background);
    if (!_original || !_edited || !_erased || ![_view installPage:_original revision:1]) {
        [self writeReport:@{@"scene":@NO,@"reason":error.localizedDescription?:@"Scene compilation failed"}];
        return YES;
    }

    _presentations=[NSMutableArray array];
    _cameraSampleTimes=[NSMutableArray array];
    _presentationEvents=[NSMutableArray array];
    _thermalSamples=[NSMutableArray array];
    _cameraAges=[NSMutableArray array];
    _submissionAges=[NSMutableArray array];
    _stageTimings=[NSMutableDictionary dictionary];
    for (NSString *key in @[@"pdf_queue",@"pdf_draw",@"pdf_handoff",@"gpu_completion",@"gpu_execution"])
        _stageTimings[key]=[NSMutableArray array];
    _submittedCameras=[NSMutableSet set];
    _presentedCameras=[NSMutableDictionary dictionary];
    _shownByRevision=[NSMutableDictionary dictionary];
    __weak NFVectorFixtureApp *weakSelf=self;
    _view.didPresentFrame=^(uint64_t revision,CFTimeInterval cameraTime,CFTimeInterval time) {
        NFVectorFixtureApp *s=weakSelf;
        if (!s || !s->_start || cameraTime<s->_start ||
            (s->_settling && cameraTime>=s->_settleStart)) return;
        [s->_presentationEvents addObject:@{@"camera_ms":@((cameraTime-s->_start)*1000),
            @"presented_ms":@(time>0?(time-s->_start)*1000:0),@"timestamp_valid":@(time>0),
            @"revision":@(revision)}];
        if (time>0) {
            [s->_presentations addObject:@(time)];
            NSNumber *camera=@(cameraTime);
            NSNumber *previous=s->_presentedCameras[camera];
            if (!previous || time<previous.doubleValue) s->_presentedCameras[camera]=@(time);
            if (time>=cameraTime) [s->_cameraAges addObject:@((time-cameraTime)*1000)];
            NSNumber *key=@(revision);
            s->_shownByRevision[key]=@(s->_shownByRevision[key].unsignedIntegerValue+1);
        } else s->_zeroTimestamps++;
    };
    _view.didCompleteFrame=^(BOOL success) {
        NFVectorFixtureApp *s=weakSelf;
        if (!s) return;
        if (success) s->_completedFrames++;
        else s->_failedCommands++;
    };
    _view.didSubmitFrame=^(CFTimeInterval cameraTime,CFTimeInterval submittedTime) {
        NFVectorFixtureApp *s=weakSelf;
        if (s && s->_settling) { ++s->_settleSubmissions; return; }
        if (s && s->_start && cameraTime>=s->_start && submittedTime>=cameraTime) {
            [s->_submissionAges addObject:@((submittedTime-cameraTime)*1000)];
            [s->_submittedCameras addObject:@(cameraTime)];
        }
    };
    _view.didMeasurePreparation=^(CFTimeInterval cameraTime,double queueMS,double drawMS,double handoffMS) {
        NFVectorFixtureApp *s=weakSelf;
        if (!s || !s->_start || s->_settling || cameraTime<s->_start) return;
        [s->_stageTimings[@"pdf_queue"] addObject:@(queueMS)];
        [s->_stageTimings[@"pdf_draw"] addObject:@(drawMS)];
        [s->_stageTimings[@"pdf_handoff"] addObject:@(handoffMS)];
    };
    _view.didMeasureGPU=^(CFTimeInterval cameraTime,double completionMS,double gpuMS) {
        NFVectorFixtureApp *s=weakSelf;
        if (!s || !s->_start || s->_settling || cameraTime<s->_start) return;
        [s->_stageTimings[@"gpu_completion"] addObject:@(completionMS)];
        if (gpuMS>0) [s->_stageTimings[@"gpu_execution"] addObject:@(gpuMS)];
    };
    _view.didSkipFrame=^(NFVectorFrameSkip reason) {
        NFVectorFixtureApp *s=weakSelf;
        if (s && reason<=NFVectorFrameSkipGPUBackpressure) s->_skips[reason]++;
    };
    _view.didFailEncoding=^(NFIndependentFrameResult reason) {
        NFVectorFixtureApp *s=weakSelf;
        if (s && reason<=NFIndependentFrameInkEncodingFailed) s->_encodingFailures[reason]++;
    };
    if (NF_FIXTURE_MANUAL_INPUT) {
        _inputEvents=[NSMutableArray array];
        NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                               inDomains:NSUserDomainMask].firstObject;
        NSData *replayData=[NSData dataWithContentsOfURL:[documents URLByAppendingPathComponent:@"CameraReplay.json"]];
        if (replayData) {
            id replay=[NSJSONSerialization JSONObjectWithData:replayData options:0 error:NULL];
            id events=[replay isKindOfClass:NSDictionary.class]?replay[@"camera_input_events"]:nil;
            BOOL valid=[events isKindOfClass:NSArray.class] && [events count]>1 && [events count]<=10000;
            double previous=-1;
            if (valid) for (id sample in events) {
                if (![sample isKindOfClass:NSDictionary.class]) { valid=NO; break; }
                for (NSString *key in @[@"camera_ms",@"x",@"y",@"width",@"height"]) {
                    if (![sample[key] isKindOfClass:NSNumber.class] || !isfinite([sample[key] doubleValue])) {
                        valid=NO; break;
                    }
                }
                if (!valid) break;
                double ms=[sample[@"camera_ms"] doubleValue];
                if (ms<previous || ms<0 || ms>NF_FIXTURE_DURATION_SECONDS*1000 ||
                    [sample[@"width"] doubleValue]<=0 || [sample[@"height"] doubleValue]<=0) {
                    valid=NO; break;
                }
                previous=ms;
            }
            if (!valid) {
                [self writeReport:@{@"scene":@NO,@"reason":@"Invalid CameraReplay.json"}];
                return YES;
            }
            _replayEvents=[events copy];
        }
        _statusLabel=[[UILabel alloc] initWithFrame:CGRectMake(16,40,MAX(0,frame.size.width-32),44)];
        _statusLabel.autoresizingMask=UIViewAutoresizingFlexibleWidth;
        _statusLabel.backgroundColor=[UIColor colorWithWhite:0 alpha:.75];
        _statusLabel.textColor=UIColor.whiteColor;
        _statusLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        _statusLabel.textAlignment=NSTextAlignmentCenter;
        _statusLabel.text=@"Preparing renderer";
        _statusLabel.userInteractionEnabled=NO;
        [controller.view addSubview:_statusLabel];
        _view.cameraChanged=^(CFTimeInterval time,CGRect viewport) {
            NFVectorFixtureApp *s=weakSelf;
            if (!s || !s->_manualReady || s->_settling) return;
            if (!s->_start) [s beginMeasurementAtTime:time];
            s->_cameraUpdates++;
            [s->_cameraSampleTimes addObject:@((time-s->_start)*1000)];
            [s->_inputEvents addObject:@{@"camera_ms":@((time-s->_start)*1000),
                @"x":@(viewport.origin.x),@"y":@(viewport.origin.y),
                @"width":@(viewport.size.width),@"height":@(viewport.size.height)}];
        };
    }
    _view.beforeDraw=^(CFTimeInterval time) { [weakSelf moveCameraAtTime:time]; };
    return YES;
}

- (void)beginMeasurementAtTime:(CFTimeInterval)time {
    _start=time;
    _thermalStateAtStart=NSProcessInfo.processInfo.thermalState;
    _completedFrames=_failedCommands=0;
    for (NSUInteger i=0;i<=NFVectorFrameSkipGPUBackpressure;i++) _skips[i]=0;
    for (NSUInteger i=0;i<=NFIndependentFrameInkEncodingFailed;i++) _encodingFailures[i]=0;
}

- (void)replayNextCamera {
    if (_settling || _replayIndex>=_replayEvents.count) return;
    double elapsed=(CACurrentMediaTime()-_replayStart)*1000;
    double target=[_replayEvents[_replayIndex][@"camera_ms"] doubleValue];
    if (elapsed+.1<target) {
        __weak NFVectorFixtureApp *weakSelf=self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((target-elapsed)*NSEC_PER_MSEC)),
                       dispatch_get_main_queue(),^{ [weakSelf replayNextCamera]; });
        return;
    }
    // Never queue an obsolete camera when the main thread is briefly busy.
    while (_replayIndex+1<_replayEvents.count &&
           [_replayEvents[_replayIndex+1][@"camera_ms"] doubleValue]<=elapsed) {
        ++_replayIndex; ++_replayCoalesced;
    }
    NSDictionary *sample=_replayEvents[_replayIndex++];
    _view.viewport=CGRectMake([sample[@"x"] doubleValue],[sample[@"y"] doubleValue],
                              [sample[@"width"] doubleValue],[sample[@"height"] doubleValue]);
    if (_replayIndex<_replayEvents.count) {
        double delay=fmax(0,[_replayEvents[_replayIndex][@"camera_ms"] doubleValue]-
                               (CACurrentMediaTime()-_replayStart)*1000);
        __weak NFVectorFixtureApp *weakSelf=self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_MSEC)),
                       dispatch_get_main_queue(),^{ [weakSelf replayNextCamera]; });
    }
}

- (void)moveCameraAtTime:(CFTimeInterval)time {
    // Exclude launch/compositor transition and pipeline startup from the
    // measured motion interval. Exercise native resolution during warmup.
    if (!_warmupStart) _warmupStart=time;
    if (!_start && time-_warmupStart<1.0) {
        double t=time-_warmupStart;
        double zoom=1.5+0.5*sin(t*9.0);
        double w=840/zoom,h=1050/zoom;
        _view.viewport=CGRectMake((840-w)*.5,(1050-h)*.5,w,h);
        return;
    }
    if (!_start && NF_FIXTURE_MANUAL_INPUT) {
        if (!_manualReady) {
            _view.viewport=CGRectMake(0,0,840,1050);
            _manualReady=YES;
            _statusLabel.text=_replayEvents?@"Replaying recorded touch input":@"Pinch to start. Rapidly zoom in and out for 30 seconds.";
            if (_replayEvents && !_replayStarted) {
                _replayStarted=YES;
                for (UIGestureRecognizer *gesture in _view.gestureRecognizers) gesture.enabled=NO;
                __weak NFVectorFixtureApp *weakSelf=self;
                dispatch_async(dispatch_get_main_queue(),^{
                    NFVectorFixtureApp *s=weakSelf;
                    if (!s) return;
                    s->_replayStart=CACurrentMediaTime();
                    [s beginMeasurementAtTime:s->_replayStart];
                    [s replayNextCamera];
                });
            }
        }
        return;
    }
    if (!_start) [self beginMeasurementAtTime:time];
    double elapsed=time-_start;
    if (!_settling && elapsed>=_nextThermalSampleSecond) {
        [_thermalSamples addObject:@{@"elapsed_seconds":@(elapsed),
            @"thermal_state":@(NSProcessInfo.processInfo.thermalState)}];
        _nextThermalSampleSecond=(NSUInteger)elapsed+1;
        if (NF_FIXTURE_MANUAL_INPUT) _statusLabel.text=[NSString stringWithFormat:@"%@ | %.0f seconds remaining",_replayEvents?@"Replay":@"Keep pinching",fmax(0,ceil(NF_FIXTURE_DURATION_SECONDS-elapsed))];
    }
    if (elapsed>NF_FIXTURE_DURATION_SECONDS) {
        if (!_settling) {
            _settling=YES;
            _activeElapsed=elapsed;
            _settleStart=time;
            // A last unpredictable camera change after motion ends must
            // reach the GPU, even if the preceding preparation was busy.
            if (NF_FIXTURE_MANUAL_INPUT) {
                // Drain the last real camera without injecting synthetic motion.
                for (UIGestureRecognizer *gesture in _view.gestureRecognizers) gesture.enabled=NO;
                _statusLabel.text=@"Finishing test";
            } else _view.viewport=CGRectMake(211.125,347.375,97.5,121.875);
            return;
        }
        if (time-_settleStart<.75) return;
        _view.beforeDraw=nil;
        _view.paused=YES;
        _view.didPresentFrame=nil;
        _view.didCompleteFrame=nil;
        _view.didSubmitFrame=nil;
        _view.didSkipFrame=nil;
        _view.didMeasurePreparation=nil;
        _view.didMeasureGPU=nil;
        _view.didFailEncoding=nil;
        [_presentations sortUsingSelector:@selector(compare:)];
        NSTimeInterval span=_presentations.lastObject.doubleValue-_presentations.firstObject.doubleValue;
        NSMutableDictionary *report=[@{@"scene":@YES,@"shown":@(_presentations.count),
              @"distinct_displayed_cameras":@(_presentedCameras.count),@"camera_updates":@(_cameraUpdates),
              @"abrupt_reversals":@(_abruptReversals),@"test_duration_seconds":@(_activeElapsed),
              @"settle_submitted_frames":@(_settleSubmissions),
              @"final_camera_completed":@(_view.lastCompletedCameraTime==_view.currentCameraTime),
              @"zero_timestamps":@(_zeroTimestamps),@"completed_gpu_commands":@(_completedFrames),
              @"failed_gpu_commands":@(_failedCommands),@"geometry_bytes":@(_view.page.residentGeometryBytes),
              @"revision_changes":@(_revisionChanges),@"revision":@(_view.revision),
              @"stale_revision_rejected":@(_staleRevisionRejected),@"raster_pdf":@(_view.page.requiresBackdropRasterization),
              @"quartz_metal_backdrop_preparations":@(_view.page.quartzMetalBackdropPreparations),
              @"display_timestamps_available":@(_presentations.count>0),
              @"submitted_frames":@(_submissionAges.count),
              @"distinct_submitted_cameras":@(_submittedCameras.count),
              @"peak_in_flight_frames":@(_view.peakInFlightFrames),
              @"skipped":@{@"pdf_busy":@(_skips[NFVectorFrameSkipPDFBusy]),
                            @"drawable_unavailable":@(_skips[NFVectorFrameSkipDrawableUnavailable]),
                            @"encoding_failed":@(_skips[NFVectorFrameSkipEncodingFailed]),
                            @"superseded_revision":@(_skips[NFVectorFrameSkipSupersededRevision]),
                            @"expired_camera":@(_skips[NFVectorFrameSkipExpiredCamera]),
                            @"gpu_backpressure":@(_skips[NFVectorFrameSkipGPUBackpressure])},
              @"encoding_failures":@{@"invalid_target":@(_encodingFailures[NFIndependentFrameInvalidTarget]),
                  @"pdf_slots_busy":@(_encodingFailures[NFIndependentFramePDFSlotsBusy]),
                  @"pdf_target_allocation":@(_encodingFailures[NFIndependentFramePDFTargetAllocationFailed]),
                  @"pdf_drawing":@(_encodingFailures[NFIndependentFramePDFDrawingFailed]),
                  @"pdf_transfer":@(_encodingFailures[NFIndependentFramePDFTransferFailed]),
                  @"quartz_target_unsupported":@(_encodingFailures[NFIndependentFrameQuartzTargetUnsupported]),
                  @"ink_encoding":@(_encodingFailures[NFIndependentFrameInkEncodingFailed])}} mutableCopy];
        NSMutableDictionary *stageReport=[NSMutableDictionary dictionary];
        for (NSString *stage in _stageTimings) {
            NSArray<NSNumber *> *samples=[_stageTimings[stage] sortedArrayUsingSelector:@selector(compare:)];
            if (!samples.count) continue;
            stageReport[stage]=@{@"samples":@(samples.count),@"p50_ms":samples[(samples.count-1)/2],
                @"p95_ms":samples[(samples.count-1)*95/100],@"max_ms":samples.lastObject};
        }
        report[@"stage_timings"]=stageReport;
        report[@"test_version"]=NF_FIXTURE_MANUAL_INPUT?@"v8-touch-replay-v5-renderer":@"v6-endurance-v5-renderer";
        report[@"manual_input"]=@(NF_FIXTURE_MANUAL_INPUT);
        if (NF_FIXTURE_MANUAL_INPUT) {
            report[@"camera_input_events"]=_inputEvents;
            report[@"replay_mode"]=@(_replayEvents!=nil);
            if (_replayEvents) {
                report[@"replay_source_samples"]=@(_replayEvents.count);
                report[@"replay_consumed_samples"]=@(_replayIndex);
                report[@"replay_coalesced_samples"]=@(_replayCoalesced);
            }
            report[@"display_gap_interpretation"]=@"Includes intentional idle periods; compare with actual camera input timestamps.";
        }
        report[@"target_duration_seconds"]=@(NF_FIXTURE_DURATION_SECONDS);
        report[@"expected_revision_changes"]=@(NF_FIXTURE_MANUAL_INPUT?0:(NSUInteger)(NF_FIXTURE_DURATION_SECONDS/4.0)*3);
        report[@"thermal_samples"]=_thermalSamples;
        report[@"warmup_seconds"]=@(_start-_warmupStart);
        report[@"thermal_state_at_start"]=@(_thermalStateAtStart);
        report[@"thermal_state_at_end"]=@(NSProcessInfo.processInfo.thermalState);
        report[@"drawable_width"]=@(_view.drawableSize.width);
        report[@"drawable_height"]=@(_view.drawableSize.height);
        report[@"framebuffer_only"]=@(_view.framebufferOnly);
        report[@"camera_sampling_clock"]=NF_FIXTURE_MANUAL_INPUT?@"actual_viewport_changes":@"MTKView_draw_callback";
        report[@"camera_sample_times_ms"]=_cameraSampleTimes;
        report[@"presentation_events"]=_presentationEvents;
        report[@"camera_cohort_distinct_presented_per_second"]=@(_presentedCameras.count/_activeElapsed);
        NSUInteger activeShown=0;
        for (NSNumber *shownTime in _presentedCameras.objectEnumerator)
            if (shownTime.doubleValue>=_start && shownTime.doubleValue<_settleStart) ++activeShown;
        report[@"active_window_distinct_displayed_cameras"]=@(activeShown);
        report[@"active_window_distinct_presented_per_second"]=@(activeShown/_activeElapsed);
        if (_submissionAges.count) {
            [_submissionAges sortUsingSelector:@selector(compare:)];
            report[@"camera_age_at_submission_p95_ms"]=_submissionAges[(_submissionAges.count-1)*95/100];
        }
        if (span>0) {
            double maximumGap=0;
            NSUInteger misses=0;
            for (NSUInteger i=1;i<_presentations.count;i++) {
                double gap=(_presentations[i].doubleValue-_presentations[i-1].doubleValue)*1000;
                maximumGap=fmax(maximumGap,gap);
                misses+=gap>17.7;
            }
            report[@"presented_fps"]=@((_presentations.count-1)/span);
            report[@"maximum_display_gap_ms"]=@(maximumGap);
            report[@"display_gaps_over_17_7ms"]=@(misses);
            NSUInteger minimum=NSUIntegerMax;
            for (NSUInteger end=1;end<=(NSUInteger)_activeElapsed;end++) {
                CFTimeInterval lo=_start+end-1, hi=lo+1;
                NSUInteger unique=0;
                for (NSNumber *time in _presentedCameras.objectEnumerator) {
                    if (time.doubleValue>=lo&&time.doubleValue<hi) unique++;
                }
                minimum=MIN(minimum,unique);
            }
            if (minimum!=NSUIntegerMax) report[@"minimum_distinct_displayed_cameras_per_second"]=@(minimum);
        }
        if (_cameraAges.count) {
            [_cameraAges sortUsingSelector:@selector(compare:)];
            report[@"camera_age_at_presentation_p95_ms"]=_cameraAges[(_cameraAges.count-1)*95/100];
            NSMutableDictionary *breakdown=[NSMutableDictionary dictionary];
            for (NSNumber *revision in _shownByRevision) breakdown[revision.stringValue]=_shownByRevision[revision];
            report[@"displayed_revisions"]=breakdown;
        }
        [self writeReport:report];
        if (NF_FIXTURE_MANUAL_INPUT) _statusLabel.text=@"Test finished. Export VectorCameraResults.json.";
        return;
    }
    if (NF_FIXTURE_MANUAL_INPUT) return;
    // Repeat the original four-second workload without restarting the view.
    // Revision IDs always increase; a missed transition remains measurable.
    NSUInteger cycle=(NSUInteger)(elapsed/4.0);
    double phase=fmod(elapsed,4.0);
    NSUInteger editIndex=cycle*3+(phase>2.80?3:phase>1.65?2:phase>.85?1:0);
    uint64_t targetRevision=(uint64_t)editIndex+1;
    if (targetRevision>_view.revision) {
        NSUInteger kind=editIndex%3;
        NFIndependentPage *next=kind==1?_edited:kind==2?_erased:_original;
        if (kind==0) {
            BOOL rejected=![_view installPage:_edited revision:_view.revision];
            _staleRevisionRejected=editIndex==3?rejected:(_staleRevisionRejected&&rejected);
        }
        _revisionChanges+=[_view installPage:next revision:targetRevision];
    }
    // Changes in magnitude and direction approximate rapid multi-gesture input.
    double zoom=fmax(.9,1.4+2.3*pow(fabs(sin(elapsed*4.2)),3)+6.0*pow(fabs(sin(elapsed*1.7)),14));
    if (_abruptReversals) {
        // Vary the length, direction, and anchor of each segment without
        // letting the renderer infer where the next segment will begin.
        const double stops[]={.12,.31,.43,.69,.76,.94,1.18,1.33,1.53,1.75,1.94,2.18,
                             2.26,2.46,2.65,2.71,2.98,3.12,3.36,3.56,3.67,3.94,4.1};
        const double scales[]={1,12,1.1,9.4,2.1,10.5,1.25,9,1,4.7,1.15,11.4,
                               2.3,9.4,1.15,12,1.25,6.8,1.4,12,1,5,1.2,9};
        NSUInteger segment=0;
        while (phase>=stops[segment]) segment++;
        double start=segment?stops[segment-1]:0;
        double fraction=(phase-start)/(stops[segment]-start);
        zoom=exp(log(scales[segment])*(1-fraction)+log(scales[segment+1])*fraction);
    }
    double w=840/zoom,h=1050/zoom;
    _cameraUpdates++;
    [_cameraSampleTimes addObject:@((time-_start)*1000)];
    _view.viewport=CGRectMake((840-w)*(.50+.30*sin(elapsed*3)),
                              (1050-h)*(.50+.27*cos(elapsed*4)),w,h);
}

- (void)writeReport:(NSDictionary *)report {
    NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    NSData *json=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
    [json writeToURL:[documents URLByAppendingPathComponent:@"VectorCameraResults.json"] atomically:YES];
}
@end

int main(int argc,char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc,argv,nil,NSStringFromClass(NFVectorFixtureApp.class));
    }
}
