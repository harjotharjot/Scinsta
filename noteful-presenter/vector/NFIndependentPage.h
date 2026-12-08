#import "NFVectorScene.h"

NS_ASSUME_NONNULL_BEGIN

// One immutable document revision, including its paper, PDF and ordered ink.
// A frame is encoded for one camera; the PDF and ink are submitted together.
@interface NFIndependentPage : NSObject
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                                 bounds:(CGRect)bounds
                                  paper:(CGColorRef)paper
                                PDFPage:(nullable CGPDFPageRef)pdfPage
                                    ink:(NSArray<NFVectorPaint *> *)ink
                                  error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic,readonly) CGRect bounds;
@property(nonatomic,readonly) BOOL requiresPDFRasterization;
@property(nonatomic,readonly) NSUInteger residentGeometryBytes;
// Return NO if the frame cannot be completed. Commit commands only after a
// successful call. Calls for the same page must be serialized by the driver.
- (BOOL)encodeViewport:(CGRect)viewport
               texture:(id<MTLTexture>)texture
         commandBuffer:(id<MTLCommandBuffer>)commands;
@end

NS_ASSUME_NONNULL_END
