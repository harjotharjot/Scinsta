#import "NFNativeDisplayList.h"
#import <Metal/Metal.h>

NS_ASSUME_NONNULL_BEGIN

// One reusable frame target owned by one serial render queue. Contents
// remain valid until the next render on this target.
@interface NFParallelDisplayList : NSObject
- (nullable instancetype)initWithWidth:(size_t)width
                                height:(size_t)height
                            recordings:(NSArray<NFNativeDisplayList *> *)recordings;
- (nullable instancetype)initWithWidth:(size_t)width
                                height:(size_t)height
                            recordings:(NSArray<NFNativeDisplayList *> *)recordings
                           metalDevice:(nullable id<MTLDevice>)device;
@property(nonatomic,readonly) size_t width;
@property(nonatomic,readonly) size_t height;
@property(nonatomic,readonly) size_t bytesPerRow;
// The contiguous CPU-only result is absent on a Metal target.
@property(nonatomic,readonly,nullable) const void *pixels;
- (BOOL)renderViewport:(CGRect)viewport;
- (BOOL)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown clip:(CGRect)clip;
- (BOOL)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown clip:(CGRect)clip
             background:(nullable CGColorRef)background;
// After submitting a blit, keep this target alive and wait for the command
// buffer before using its source pixels for a different frame.
- (BOOL)encodeBlitToTexture:(id<MTLTexture>)texture
              commandBuffer:(id<MTLCommandBuffer>)commands;
@end

NS_ASSUME_NONNULL_END
