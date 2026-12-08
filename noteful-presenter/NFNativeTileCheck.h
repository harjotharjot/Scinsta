#import "NFNativeDisplayList.h"

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    size_t pixels, different, interior, textured;
} NFNativeTileComparison;

// The comparison uses the original image grid and page coordinates. The
// reference image must be the unscaled tile crop with no CA transformations.
NFNativeTileComparison NFCompareNativeTile(NFNativeDisplayList *recording,
                                           CGImageRef image, CGRect frame);
NS_ASSUME_NONNULL_END
