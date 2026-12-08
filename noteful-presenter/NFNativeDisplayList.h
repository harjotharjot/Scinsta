#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// An immutable, in-memory recording of the original Core Graphics commands.
// The owner serializes replay and enumeration on the same render queue.
@interface NFNativeDisplayList : NSObject
+ (nullable instancetype)recordBounds:(CGRect)bounds
                                 draw:(BOOL (^)(CGContextRef context))draw;
+ (nullable instancetype)recordBounds:(CGRect)bounds
                        clipRecording:(BOOL)clipRecording
                                 draw:(BOOL (^)(CGContextRef context))draw;
- (nullable NFNativeDisplayList *)independentCopy;
@property(nonatomic,readonly) size_t entryCount;
- (void)drawInContext:(CGContextRef)context;
- (void)enumerateEntries:(void (^)(const void *entry, bool *stop))visitor;
@end

NS_ASSUME_NONNULL_END
