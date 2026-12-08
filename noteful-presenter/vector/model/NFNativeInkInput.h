#import "../NFVectorScene.h"

NS_ASSUME_NONNULL_BEGIN
// The snapshots must already be owned by the caller. Reading prepares
// GPU renderer input and does not write any Noteful objects or files.
FOUNDATION_EXPORT NSArray<NFVectorPaint *> * _Nullable NFReadNativeInkPaints(
    void *pageSnapshot,void *layersSnapshot,CGRect bounds,NSString * _Nullable * _Nullable reason);
NS_ASSUME_NONNULL_END
