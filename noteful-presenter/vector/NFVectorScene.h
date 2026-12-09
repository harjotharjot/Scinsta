#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger,NFVectorBlend) {
    NFVectorBlendNormal,
    NFVectorBlendMultiply,
    NFVectorBlendScreen,
};

@interface NFVectorPaint : NSObject
- (nullable instancetype)initWithOutline:(CGPathRef)outline
                                    color:(CGColorRef)color
                                     clip:(CGRect)clip
                                  evenOdd:(BOOL)evenOdd
                                    blend:(NFVectorBlend)blend NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic,readonly) CGPathRef outline;
@property(nonatomic,readonly) CGColorRef color;
@property(nonatomic,readonly) CGRect clip;
@property(nonatomic,readonly) BOOL evenOdd;
@property(nonatomic,readonly) NFVectorBlend blend;
@end

// An immutable page. The geometry buffers remain valid across any camera
// gesture and are replaced only when the document revision changes.
@interface NFVectorScene : NSObject
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                   paints:(NSArray<NFVectorPaint *> *)paints
                               background:(CGColorRef)background
                                    error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic,readonly) NSUInteger residentGeometryBytes;
- (BOOL)encodeViewport:(CGRect)viewport
                texture:(id<MTLTexture>)texture
          commandBuffer:(id<MTLCommandBuffer>)commands;
- (BOOL)encodeViewport:(CGRect)viewport
                texture:(id<MTLTexture>)texture
          commandBuffer:(id<MTLCommandBuffer>)commands
        loadBackground:(BOOL)loadBackground;
// Read the exact matching backdrop pixels in the same render pass as ink.
- (BOOL)encodeViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
          commandBuffer:(id<MTLCommandBuffer>)commands backdrop:(id<MTLTexture>)backdrop;
@end
NS_ASSUME_NONNULL_END
