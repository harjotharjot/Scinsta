#import "NFNativeDisplayList.h"
#import <Metal/Metal.h>

NS_ASSUME_NONNULL_BEGIN

// Replays a recording directly into a physical-size BGRA texture.
// Call on one render queue with an exclusively owned destination texture.
BOOL NFDrawNativeDisplayListToTexture(NFNativeDisplayList *list,
                                     id<MTLTexture> texture,
                                     CGRect modelViewport);

NS_ASSUME_NONNULL_END
