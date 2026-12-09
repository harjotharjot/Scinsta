#import "NFParallelDisplayList.h"
#import <QuartzCore/CAMetalLayer.h>

#ifndef NF_ENABLE_INDEPENDENT_LAYER
#define NF_ENABLE_INDEPENDENT_LAYER 0
#endif

@class NFIndependentPage;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NFDrawableResult) {
    NFDrawableSubmitted,
    NFDrawableBusy,
    NFDrawableUnavailable,
    NFDrawableSuperseded,
    NFDrawablePresented,
    NFDrawableHidden,
    NFDrawableCommitted,
    NFDrawableDiscarded,
    NFDrawablePartial,
    NFDrawableGPUCompleted,
    NFDrawableBehindNative,
    NFDrawableAcquired,
};

typedef void (^NFDrawableReport)(NFDrawableResult result, uint64_t frame,
                                 CFTimeInterval requested, CFTimeInterval presented,
                                 double detail);

@interface NFDrawablePresenter : NSObject
- (nullable instancetype)initWithRecordings:(NSArray<NFNativeDisplayList *> *)recordings
                                 pageBounds:(CGRect)bounds
                                     report:(NFDrawableReport)report;
#if NF_ENABLE_INDEPENDENT_LAYER
// Host must supply a complete, fidelity-certified immutable revision.
// The same Metal device used to construct the page is required.
- (nullable instancetype)initWithIndependentPage:(NFIndependentPage *)page
                                           device:(id<MTLDevice>)device
                                           report:(NFDrawableReport)report;
#endif
// Only the main thread configures the layer or calls these methods.
- (void)preparePixelWidth:(NSUInteger)width pixelHeight:(NSUInteger)height;
- (void)showInPage:(CALayer *)page
        aboveTiles:(CALayer *)tiles
          viewport:(CGRect)viewport
        pixelWidth:(NSUInteger)width
       pixelHeight:(NSUInteger)height
          deadline:(CFTimeInterval)deadline
      validContent:(BOOL (^)(void))validContent;
- (void)hide;
@end

NS_ASSUME_NONNULL_END
