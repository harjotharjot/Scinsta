#import "NFNativeDisplayList.h"

NS_ASSUME_NONNULL_BEGIN

// The program's coordinate space is the device grid of the real native
// tile. It retains the producer's complete ordered CGContext commands.
@interface NFNativeTileProgram : NSObject
@property(nonatomic,readonly) size_t width, height;
@property(nonatomic,readonly) float density;
@property(nonatomic,readonly) BOOL opaqueTarget;
@property(nonatomic,readonly) NFNativeDisplayList *commands;

+ (nullable instancetype)recordInBitmap:(CGContextRef)bitmap
                              operation:(void (^)(CGContextRef recorder))operation;

// This context is separate from the producer. The caller owns its CTM,
// clipping and destination, and chooses what part of the tile to show.
- (void)replayInContext:(CGContextRef)context tileRect:(CGRect)tileRect;

// Test the program against the exact image emitted by the producer.
// A match covers every pixel in the image, including opaque interiors,
// transparent edges and translucent paths.
- (BOOL)matchesNativeImage:(CGImageRef)image;
@end
NS_ASSUME_NONNULL_END
