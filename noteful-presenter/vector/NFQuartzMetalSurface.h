#import "../NFNativeDisplayList.h"
#import <Metal/Metal.h>

NS_ASSUME_NONNULL_BEGIN

// Core Graphics owns the native paint operations. The finished sRGB image
// remains in a Metal texture throughout the camera-frame submission.
@interface NFQuartzMetalSurface : NSObject
+ (BOOL)supportsDevice:(id<MTLDevice>)device;
- (nullable instancetype)initWithTexture:(id<MTLTexture>)texture recording:(NFNativeDisplayList *)recording;
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                  width:(NSUInteger)width height:(NSUInteger)height
                               recording:(NFNativeDisplayList *)recording;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic,readonly) id<MTLTexture> texture;
- (void)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown
                  clip:(CGRect)clip background:(nullable CGColorRef)background;
@end

NS_ASSUME_NONNULL_END
