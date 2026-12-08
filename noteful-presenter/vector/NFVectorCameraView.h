#import "NFIndependentPage.h"
#import <MetalKit/MetalKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface NFVectorCameraView : MTKView
@property(nonatomic,readonly,strong,nullable) NFIndependentPage *page;
@property(nonatomic,readonly) uint64_t revision;
// Updated on the main thread. Older builds and duplicate revisions are ignored.
- (BOOL)installPage:(nullable NFIndependentPage *)page revision:(uint64_t)revision;
@property(nonatomic) CGRect viewport;
@property(nonatomic,copy,nullable) void (^didPresentFrame)(CFTimeInterval timestamp);
@property(nonatomic,copy,nullable) void (^didCompleteFrame)(BOOL successful);
@end
NS_ASSUME_NONNULL_END
