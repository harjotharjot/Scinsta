#import "../vector/NFIndependentPage.h"
#import "../NFNativeTileCheck.h"

NS_ASSUME_NONNULL_BEGIN

// An immutable sample supplied by the host from a single document revision.
// The reference must be a complete native composition at its original pixel grid.
@interface NFSourcePageSample : NSObject
- (instancetype)initWithImage:(CGImageRef)image viewport:(CGRect)viewport;
@property(nonatomic,readonly) CGImageRef image;
@property(nonatomic,readonly) CGRect viewport;
@end

typedef struct {
    NSUInteger expectedSamples, comparedSamples, texturedSamples, rejectedSamples;
    NFNativeTileComparison totals;
} NFSourceFidelityReport;

// Read-only check for an immutable page on a serial preparation queue.
// A passing sample set is necessary but not sufficient for host certification.
// A caller must still establish complete composition and revision identity.
FOUNDATION_EXPORT BOOL NFSourceComparePage(NFIndependentPage *page, id<MTLDevice> device,
    NSArray<NFSourcePageSample *> *samples, NFSourceFidelityReport * _Nullable report);
NS_ASSUME_NONNULL_END
