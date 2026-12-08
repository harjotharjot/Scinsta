#import "NFVectorScene.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger,NFIndependentFrameResult) {
    NFIndependentFrameEncoded,
    NFIndependentFrameInvalidTarget,
    NFIndependentFramePDFSlotsBusy,
    NFIndependentFramePDFTargetAllocationFailed,
    NFIndependentFramePDFDrawingFailed,
    NFIndependentFramePDFTransferFailed,
    NFIndependentFrameInkEncodingFailed,
};

@interface NFPreparedPDFFrame : NSObject
@property(nonatomic,readonly) CGRect viewport;
@property(nonatomic,readonly) NSUInteger width,height;
- (instancetype)init NS_UNAVAILABLE;
@end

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
// Preserve the background and its prepared resources across an ink edit.
- (nullable NFIndependentPage *)pageByReplacingInk:(NSArray<NFVectorPaint *> *)ink error:(NSError **)error;
@property(nonatomic,readonly) CGRect bounds;
@property(nonatomic,readonly) BOOL requiresPDFRasterization;
@property(nonatomic,readonly) NSUInteger residentGeometryBytes;
// Return NO if the frame cannot be completed. Commit commands only after a
// successful call. Calls for the same page must be serialized by the driver.
- (BOOL)encodeViewport:(CGRect)viewport
               texture:(id<MTLTexture>)texture
         commandBuffer:(id<MTLCommandBuffer>)commands;
- (NFIndependentFrameResult)prepareViewport:(CGRect)viewport
                                    texture:(id<MTLTexture>)texture
                              commandBuffer:(id<MTLCommandBuffer>)commands;
// Prepare a PDF camera without reserving a display drawable. A prepared
// frame is single-use and releases its slot if the caller discards it.
- (nullable NFPreparedPDFFrame *)rasterizePDFViewport:(CGRect)viewport
                                               width:(NSUInteger)width height:(NSUInteger)height
                                              result:(NFIndependentFrameResult *)result;
- (NFIndependentFrameResult)encodePreparedPDF:(NFPreparedPDFFrame *)prepared
                                        texture:(id<MTLTexture>)texture
                                  commandBuffer:(id<MTLCommandBuffer>)commands;
@end

NS_ASSUME_NONNULL_END
