#import "NFVectorScene.h"

NS_ASSUME_NONNULL_BEGIN
// Convert supported PDF vector operators to camera-independent paints.
// Results are in page coordinates with the origin at the upper left.
// An unsupported operator rejects the page as a whole.
FOUNDATION_EXPORT NSArray<NFVectorPaint *> * _Nullable NFReadVectorPDFPage(CGPDFPageRef page,
                                                        CGRect * _Nullable bounds,
                                                        NSString * _Nullable * _Nullable failure);
NS_ASSUME_NONNULL_END
