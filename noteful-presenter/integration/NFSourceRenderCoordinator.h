#import <UIKit/UIKit.h>
#import "../vector/NFVectorCameraView.h"
#import "NFSourcePageFidelity.h"

NS_ASSUME_NONNULL_BEGIN

// Actual host gesture telemetry; the native fallback is not counted as an
// independent frame, and any fallback during a gesture fails the sharpness gate.
typedef struct {
    NSUInteger displayIntervals;
    NSUInteger independentIntervals;
    NSUInteger nativeFallbackIntervals;
    NSUInteger presentedFrames;
    NSUInteger missedPresentationIntervals;
    double maximumCameraLagMS;
} NFSourceGestureReport;

// Source-level adapter for an editor that owns its document and rendering views.
// All methods must be called on the main thread. The host retains the coordinator.
@interface NFSourceRenderCoordinator : NSObject
// container must contain only the opaque native page-rendering view and the
// independent view. Editing controls, gestures, selections and live ink remain
// in separate host-owned layers above container. Native rendering stays active.
- (nullable instancetype)initWithContainer:(UIView *)container
                               nativeView:(UIView *)nativeView
                                   device:(id<MTLDevice>)device;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic,readonly) BOOL independentVisible;

// Call before any document edit, page navigation, viewport layout change, or unsupported
// compositing transition. The returned token identifies the new host snapshot.
// This immediately restores native rendering and invalidates older builds.
// Pinch and pan camera changes alone MUST NOT call this method.
- (uint64_t)beginDocumentUpdate;

// Only install an immutable snapshot of the current token that has passed the
// host's fidelity checks for all content in the viewport. A rejected snapshot
// never replaces the native renderer. Nil or unapproved snapshots stay native.
- (BOOL)installPage:(nullable NFIndependentPage *)page
        updateToken:(uint64_t)token
   fidelityApproved:(BOOL)approved;

// Prepare and compare a complete host-owned immutable recording before
// installation. The host supplies full-composition certification separately
// from sampled image comparison. Completion is delivered on the main thread.
- (void)preparePaper:(NFNativeDisplayList *)paper
             objects:(NFNativeDisplayList *)objects
          paperColor:(CGColorRef)color
              bounds:(CGRect)bounds
             samples:(NSArray<NFSourcePageSample *> *)samples
         updateToken:(uint64_t)token
  completeComposition:(BOOL)complete
          completion:(void (^)(BOOL installed, NFSourceFidelityReport report,
                               NSString * _Nullable reason))completion;

// Use the host's camera, in the independent page's y-down model coordinates.
// No independent pinch recognizer or editor input is used.
- (void)updateViewport:(CGRect)viewport;

// Call from the host's existing pinch/pan gesture lifecycle. Measures actual
// CADisplayLink intervals and drawable presentation callbacks, not render calls.
- (void)beginCameraGesture;
- (NFSourceGestureReport)endCameraGesture;

// Permanently detach the independent view and restore native rendering.
- (void)stop;
@end

NS_ASSUME_NONNULL_END
