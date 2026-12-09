#import "NFIndependentPage.h"
#import <MetalKit/MetalKit.h>

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger,NFVectorFrameSkip) {
    NFVectorFrameSkipPDFBusy,
    NFVectorFrameSkipDrawableUnavailable,
    NFVectorFrameSkipEncodingFailed,
    NFVectorFrameSkipSupersededRevision,
    NFVectorFrameSkipExpiredCamera,
    NFVectorFrameSkipGPUBackpressure,
};

@interface NFVectorCameraView : MTKView
@property(nonatomic,readonly,strong,nullable) NFIndependentPage *page;
@property(nonatomic,readonly) uint64_t revision;
// Updated on the main thread. Older builds and duplicate revisions are ignored.
- (BOOL)installPage:(nullable NFIndependentPage *)page revision:(uint64_t)revision;
@property(nonatomic) CGRect viewport;
@property(nonatomic,readonly) NSUInteger peakInFlightFrames;
@property(nonatomic,readonly) CFTimeInterval currentCameraTime;
@property(nonatomic,readonly) CFTimeInterval lastCompletedCameraTime;
@property(nonatomic,copy,nullable) void (^didPresentFrame)(uint64_t revision,
    CFTimeInterval cameraTime,CFTimeInterval presentedTime);
@property(nonatomic,copy,nullable) void (^didCompleteFrame)(BOOL successful);
@property(nonatomic,copy,nullable) void (^didSubmitFrame)(CFTimeInterval cameraTime,CFTimeInterval submittedTime);
// Timings use CACurrentMediaTime seconds, reported as milliseconds.
@property(nonatomic,copy,nullable) void (^didMeasurePreparation)(CFTimeInterval cameraTime,
    double queueMS,double drawMS,double handoffMS);
@property(nonatomic,copy,nullable) void (^didMeasureGPU)(CFTimeInterval cameraTime,
    double completionMS,double gpuMS);
@property(nonatomic,copy,nullable) void (^didSkipFrame)(NFVectorFrameSkip reason);
@property(nonatomic,copy,nullable) void (^didFailEncoding)(NFIndependentFrameResult reason);
@end
NS_ASSUME_NONNULL_END
