#import "../NFNativeDisplayList.h"
#import "NFVectorScene.h"

NS_ASSUME_NONNULL_BEGIN
// Import the ordered fill paths produced by the native renderer. A recording
// containing an incompatible operation is rejected as a whole.
FOUNDATION_EXPORT NSArray<NFVectorPaint *> * _Nullable NFImportVectorDisplayList(
    NFNativeDisplayList *list, CGRect bounds, NSString * _Nullable * _Nullable reason);
NS_ASSUME_NONNULL_END
