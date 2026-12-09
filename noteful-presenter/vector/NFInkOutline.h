#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
typedef struct {
    CGPoint position;
    CGFloat diameter;
} NFInkSample;

// Creates model-space geometry from pen samples. Eraser footprints are
// subtracted when the document changes and never applied as a screen mask.
FOUNDATION_EXPORT CGPathRef _Nullable NFCreateInkOutline(const NFInkSample *samples,size_t count,
                                        CGPathRef _Nullable eraserFootprint) CF_RETURNS_RETAINED;
// Fast nonzero-fill path for a small live stroke segment; no boolean normalization.
FOUNDATION_EXPORT CGPathRef _Nullable NFCreateWetInkOutline(const NFInkSample *samples,size_t count) CF_RETURNS_RETAINED;
NS_ASSUME_NONNULL_END
