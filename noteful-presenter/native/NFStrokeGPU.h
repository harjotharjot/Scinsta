#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>

// Independent curve backend; no UIKit hooks, drawable acquisition, or
// waits. The owner is one render queue; one instance per page/scene.
// A path must be the native filled outline, not a raw point approximation.
@interface NFStrokeGPU : NSObject
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                            pixelFormat:(MTLPixelFormat)format
                                  error:(NSError **)error;
- (BOOL)stageOutline:(CGPathRef)path
                key:(NSString *)key
                red:(double)r green:(double)g blue:(double)b alpha:(double)a
            evenOdd:(BOOL)evenOdd;
- (void)removeKey:(NSString *)key;
- (void)removeAll;
@property(nonatomic,readonly) NSUInteger residentBytes, rebuildCount;
- (BOOL)encodeKeys:(NSArray<NSString *> *)keys
           encoder:(id<MTLRenderCommandEncoder>)encoder
          viewport:(CGRect)modelRect
        pixelWidth:(NSUInteger)width
       pixelHeight:(NSUInteger)height;
@end
