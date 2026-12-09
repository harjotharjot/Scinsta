#import "NFSourcePageFidelity.h"
#import <math.h>

@implementation NFSourcePageSample {
    CGImageRef _image;
    CGRect _viewport;
}
- (instancetype)initWithImage:(CGImageRef)image viewport:(CGRect)viewport {
    if (!(self = [super init])) return nil;
    _image = CGImageRetain(image);
    _viewport = viewport;
    return self;
}
- (CGImageRef)image { return _image; }
- (CGRect)viewport { return _viewport; }
- (void)dealloc { CGImageRelease(_image); }
@end

BOOL NFSourceComparePage(NFIndependentPage *page, id<MTLDevice> device,
    NSArray<NFSourcePageSample *> *samples, NFSourceFidelityReport *report) {
    NFSourceFidelityReport result = {0};
    result.expectedSamples = samples.count;
    id<MTLCommandQueue> queue = [device newCommandQueue];
    for (NFSourcePageSample *sample in samples) {
        @autoreleasepool {
            CGImageRef image = sample.image;
            CGRect viewport = sample.viewport;
            size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
            if (!queue || !page || CGRectIsEmpty(viewport) || CGRectIsInfinite(viewport) ||
                !isfinite(viewport.origin.x) || !isfinite(viewport.origin.y) ||
                !isfinite(viewport.size.width) || !isfinite(viewport.size.height) ||
                w < 5 || h < 5 || w > 2048 || h > 2048 || w*h > 2000000) {
                ++result.rejectedSamples;
                continue;
            }
            MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                width:w height:h mipmapped:NO];
            descriptor.usage = MTLTextureUsageRenderTarget;
            descriptor.storageMode = MTLStorageModeShared;
            id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
            id<MTLCommandBuffer> command = [queue commandBuffer];
            if (!texture || !command ||
                ![page encodeViewport:viewport texture:texture commandBuffer:command]) {
                ++result.rejectedSamples;
                continue;
            }
            [command commit];
            [command waitUntilCompleted];
            if (command.status != MTLCommandBufferStatusCompleted) {
                ++result.rejectedSamples;
                continue;
            }
            NSMutableData *pixels = [NSMutableData dataWithLength:w*h*4];
            [texture getBytes:pixels.mutableBytes bytesPerRow:w*4
                fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
            NFNativeTileComparison c = NFCompareNativeTilePixels(image,pixels,w*4);
            if (!c.pixels) {
                ++result.rejectedSamples;
                continue;
            }
            ++result.comparedSamples;
            if (c.textured) ++result.texturedSamples;
            result.totals.pixels += c.pixels;
            result.totals.different += c.different;
            result.totals.interior += c.interior;
            result.totals.textured += c.textured;
            // Fail closed per tile. A large blank area cannot dilute a
            // smaller tile's mismatch. Any major interior error is rejected.
            if (c.interior || c.different*1000 > c.pixels*5)
                ++result.rejectedSamples;
        }
    }
    if (report) *report = result;
    return result.expectedSamples > 0 &&
        result.comparedSamples == result.expectedSamples &&
        result.texturedSamples > 0 && result.rejectedSamples == 0;
}
