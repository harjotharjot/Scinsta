#import "NFNativeDisplayList.h"

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    size_t pixels, different, interior, textured;
} NFNativeTileComparison;

// The comparison uses the original image grid and page coordinates. The
// reference image must be the unscaled tile crop with no CA transformations.
NFNativeTileComparison NFCompareNativeTile(NFNativeDisplayList *recording,
                                           CGImageRef image, CGRect frame);
// Candidate pixels are premultiplied sRGB BGRA in the tile's original grid.
NFNativeTileComparison NFCompareNativeTilePixels(CGImageRef image, NSData *pixels, size_t bytesPerRow);
// Same reference grid, including all boundary pixels. Use when a successful
// comparison will be used to certify adjacent, non-overlapping regions.
NFNativeTileComparison NFCompareNativeTilePixelsFull(CGImageRef image, NSData *pixels, size_t bytesPerRow);
NS_ASSUME_NONNULL_END
