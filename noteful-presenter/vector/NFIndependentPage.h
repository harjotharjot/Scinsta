#import "NFVectorScene.h"
#import "../NFNativeDisplayList.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger,NFIndependentFrameResult) {
    NFIndependentFrameEncoded,
    NFIndependentFrameInvalidTarget,
    NFIndependentFramePDFSlotsBusy,
    NFIndependentFramePDFTargetAllocationFailed,
    NFIndependentFramePDFDrawingFailed,
    NFIndependentFramePDFTransferFailed,
    NFIndependentFrameQuartzTargetUnsupported,
    NFIndependentFrameInkEncodingFailed,
};

@class NFPreparedBackdrop;

// One immutable document revision, including its paper, PDF and ordered ink.
// A frame is encoded for one camera; the PDF and ink are submitted together.
@interface NFIndependentPage : NSObject
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                 bounds:(CGRect)bounds
                                  paper:(CGColorRef)paper
                                PDFPage:(nullable CGPDFPageRef)pdfPage
                                    ink:(NSArray<NFVectorPaint *> *)ink
                                  error:(NSError **)error;
// pdfToModel maps the PDF's original user-space coordinates into the same
// y-down coordinates as the ink. Use the document's placement if supplied.
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                 bounds:(CGRect)bounds
                                  paper:(CGColorRef)paper
                                PDFPage:(nullable CGPDFPageRef)pdfPage
                             pdfToModel:(CGAffineTransform)pdfToModel
                                    ink:(NSArray<NFVectorPaint *> *)ink
                                  error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;
// Preserve native paper placement and PDF compositing when the editor
// supplies the background as a recording in page coordinates.
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                 bounds:(CGRect)bounds
                                  paper:(CGColorRef)paper
                         paperRecording:(NFNativeDisplayList *)paperRecording
                                    ink:(NSArray<NFVectorPaint *> *)ink
                                  error:(NSError **)error;
// Preserve the background and its prepared resources across an ink edit.
- (nullable NFIndependentPage *)pageByReplacingInk:(NSArray<NFVectorPaint *> *)ink error:(NSError **)error;
@property(nonatomic,readonly) CGRect bounds;
@property(nonatomic,readonly) BOOL requiresBackdropRasterization;
@property(nonatomic,readonly) BOOL supportsDirectQuartzBackdrop;
@property(nonatomic,readonly) NSUInteger quartzMetalBackdropPreparations;
@property(nonatomic,readonly) NSUInteger residentGeometryBytes;
// Return NO if the frame cannot be completed. Commit commands only after a
// successful call. Calls for the same page must be serialized by the driver.
- (BOOL)encodeViewport:(CGRect)viewport
               texture:(id<MTLTexture>)texture
         commandBuffer:(id<MTLCommandBuffer>)commands;
- (NFIndependentFrameResult)prepareViewport:(CGRect)viewport
                                    texture:(id<MTLTexture>)texture
                              commandBuffer:(id<MTLCommandBuffer>)commands;
- (NFIndependentFrameResult)drawQuartzBackdropForViewport:(CGRect)viewport
                                                   texture:(id<MTLTexture>)texture
                                             commandBuffer:(id<MTLCommandBuffer>)commands;
// Prepare the exact camera's CPU backdrop before acquiring a drawable.
// Releasing an unsubmitted preparation returns its upload slot to the pool.
- (nullable NFPreparedBackdrop *)rasterizeBackdropForViewport:(CGRect)viewport
                                                        width:(NSUInteger)width
                                                       height:(NSUInteger)height
                                                       result:(NFIndependentFrameResult *)result;
// A not-yet-encoded backdrop may be reused only across an identical immutable background.
- (BOOL)canReusePreparedBackdrop:(NFPreparedBackdrop *)prepared;
- (NFIndependentFrameResult)encodePreparedBackdrop:(NFPreparedBackdrop *)prepared
                                           texture:(id<MTLTexture>)texture
                                     commandBuffer:(id<MTLCommandBuffer>)commands;
@end

NS_ASSUME_NONNULL_END
