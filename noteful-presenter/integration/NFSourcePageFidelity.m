#import "NFSourcePageFidelity.h"
#import "../vector/NFVectorDisplayList.h"
#import <math.h>
#import <UIKit/UIKit.h>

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
            NFNativeTileComparison c = NFCompareNativeTilePixelsFull(image,pixels,w*4);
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

NFIndependentPage *NFSourceBuildPage(id<MTLDevice> device, CGRect bounds,
    CGColorRef paperColor, NFNativeDisplayList *paper, NFNativeDisplayList *objects,
    NSString **reason) {
    if (reason) *reason = nil;
    if (!device || !paperColor || !paper || !objects || CGRectIsEmpty(bounds) ||
        CGRectIsInfinite(bounds) || !isfinite(bounds.origin.x) ||
        !isfinite(bounds.origin.y) || !isfinite(bounds.size.width) ||
        !isfinite(bounds.size.height)) {
        if (reason) *reason = @"Missing or invalid native page inputs";
        return nil;
    }
    NSArray<NFVectorPaint *> *paints = NFImportVectorDisplayList(objects,bounds,reason);
    if (!paints) return nil;
    NSError *error = nil;
    NFIndependentPage *page = [[NFIndependentPage alloc] initWithDevice:device
        bounds:bounds paper:paperColor paperRecording:paper ink:paints error:&error];
    if (!page && reason) *reason = error.localizedDescription ?: @"Independent page creation failed";
    return page;
}

static BOOL NFSourceValidRect(CGRect r) {
    return !CGRectIsEmpty(r) && !CGRectIsInfinite(r) &&
        isfinite(CGRectGetMinX(r)) && isfinite(CGRectGetMaxX(r)) &&
        isfinite(CGRectGetMinY(r)) && isfinite(CGRectGetMaxY(r));
}

BOOL NFSourceRegionsCoverRect(NSArray<NSValue *> *regions, CGRect target) {
    if (!NFSourceValidRect(target) || regions.count == 0 || regions.count > 64) return NO;
    // Partition the target into x slabs at every clipped rectangle edge.
    // Within each slab, require continuous y coverage from top to bottom.
    NSMutableArray<NSValue *> *clipped = [NSMutableArray array];
    NSMutableArray<NSNumber *> *edges = [NSMutableArray arrayWithArray:
        @[@(CGRectGetMinX(target)), @(CGRectGetMaxX(target))]];
    for (NSValue *value in regions) {
        CGRect r = CGRectIntersection(value.CGRectValue,target);
        if (!NFSourceValidRect(r)) continue;
        [clipped addObject:[NSValue valueWithCGRect:r]];
        [edges addObject:@(CGRectGetMinX(r))];
        [edges addObject:@(CGRectGetMaxX(r))];
    }
    [edges sortUsingSelector:@selector(compare:)];
    for (NSUInteger i=1;i<edges.count;++i) {
        CGFloat left=edges[i-1].doubleValue, right=edges[i].doubleValue;
        if (right<=left) continue;
        CGFloat y=CGRectGetMinY(target), bottom=CGRectGetMaxY(target);
        while (y<bottom) {
            CGFloat furthest=y;
            for (NSValue *value in clipped) {
                CGRect r=value.CGRectValue;
                if (CGRectGetMinX(r)<=left && CGRectGetMaxX(r)>=right &&
                    CGRectGetMinY(r)<=y && CGRectGetMaxY(r)>furthest)
                    furthest=CGRectGetMaxY(r);
            }
            if (furthest<=y) return NO;
            y=furthest;
        }
    }
    return clipped.count>0;
}

BOOL NFSourceCompareWholePage(NFIndependentPage *page, id<MTLDevice> device,
    NSArray<NFSourcePageSample *> *samples, NFSourceFidelityReport *report) {
    NFSourceFidelityReport failure={0};
    failure.expectedSamples=samples.count;
    if (!page || !device || !samples.count || samples.count>64) {
        if (report) *report=failure;
        return NO;
    }
    NSMutableArray<NSValue *> *regions=[NSMutableArray arrayWithCapacity:samples.count];
    for (NFSourcePageSample *sample in samples) {
        if (!sample.image || !NFSourceValidRect(sample.viewport)) {
            if (report) *report=failure;
            return NO;
        }
        [regions addObject:[NSValue valueWithCGRect:sample.viewport]];
    }
    if (!NFSourceRegionsCoverRect(regions,page.bounds)) {
        if (report) *report=failure;
        return NO;
    }
    NFSourceFidelityReport result={0};
    BOOL match=NFSourceComparePage(page,device,samples,&result);
    // A genuinely blank page is legitimate if the complete reference
    // agrees everywhere to within the ordinary comparison tolerance.
    BOOL blankMatch=result.expectedSamples>0 &&
        result.comparedSamples==result.expectedSamples &&
        result.rejectedSamples==0 && result.totals.pixels>0 &&
        result.texturedSamples==0 && result.totals.different==0;
    if (report) *report=result;
    return match||blankMatch;
}
