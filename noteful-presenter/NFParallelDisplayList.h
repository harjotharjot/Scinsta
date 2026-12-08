#import "NFNativeDisplayList.h"

NS_ASSUME_NONNULL_BEGIN

// One reusable frame target owned by one serial render queue. Contents
// remain valid until the next render on this target.
@interface NFParallelDisplayList : NSObject
- (nullable instancetype)initWithWidth:(size_t)width
                                height:(size_t)height
                            recordings:(NSArray<NFNativeDisplayList *> *)recordings;
@property(nonatomic,readonly) size_t width;
@property(nonatomic,readonly) size_t height;
@property(nonatomic,readonly) size_t bytesPerRow;
@property(nonatomic,readonly) const void *pixels;
- (BOOL)renderViewport:(CGRect)viewport;
@end

NS_ASSUME_NONNULL_END
