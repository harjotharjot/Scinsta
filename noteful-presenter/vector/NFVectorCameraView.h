#import "NFVectorScene.h"
#import <MetalKit/MetalKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface NFVectorCameraView : MTKView
@property(nonatomic,strong,nullable) NFVectorScene *vectorScene;
@property(nonatomic) CGRect viewport;
@property(nonatomic,copy,nullable) void (^didPresentFrame)(CFTimeInterval timestamp);
@property(nonatomic,copy,nullable) void (^didCompleteFrame)(BOOL successful);
@end
NS_ASSUME_NONNULL_END
