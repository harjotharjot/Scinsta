#import "NFNativeTileProgram.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^NFNativeTileCaptureResult)(CGImageRef _Nullable nativeImage,
                                         NFNativeTileProgram * _Nullable program,
                                         BOOL pixelMatch,
                                         BOOL includesObjectOnTop);

// Arm one comparison on a full foreground tile operation. The original
// renderer draws and returns its native image in every case. The result
// runs on the main queue with strong ownership of any returned values.
BOOL NFRequestNativeTileComparison(BOOL requireObjectOnTop,NFNativeTileCaptureResult result);
// Cancel the pending request. A comparison already drawing may still finish.
void NFCancelNativeTileComparison(void);

NS_ASSUME_NONNULL_END
