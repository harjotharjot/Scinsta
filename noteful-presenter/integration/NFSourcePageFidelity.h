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
// Full-page approval requires references covering the complete model bounds,
// not merely the visible viewport. References may be whole-page images drawn
// directly by the host compositor; no native tile cache is required.
// A structurally complete host snapshot is still required independently.
FOUNDATION_EXPORT BOOL NFSourceCompareWholePage(NFIndependentPage *page, id<MTLDevice> device,
    NSArray<NFSourcePageSample *> *samples, NFSourceFidelityReport * _Nullable report);

// Convert the host's complete, ordered native paper and object recordings into
// the independent renderer. Unsupported operations reject the whole page.
// This creates a candidate, not an approval to replace native rendering.
FOUNDATION_EXPORT NFIndependentPage * _Nullable NFSourceBuildPage(
    id<MTLDevice> device, CGRect bounds, CGColorRef paperColor,
    NFNativeDisplayList *paper, NFNativeDisplayList *objects,
    NSString * _Nullable * _Nullable reason);

// Test complete rectangular coverage using the actual union of certified
// rectangles, not their bounding box. Gaps must never count as verified.
FOUNDATION_EXPORT BOOL NFSourceRegionsCoverRect(NSArray<NSValue *> *regions, CGRect target);

NS_ASSUME_NONNULL_END
