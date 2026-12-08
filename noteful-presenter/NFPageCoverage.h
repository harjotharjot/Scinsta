#pragma once

#import <CoreGraphics/CoreGraphics.h>

// The previous image is fixed to its page-space rectangle. A zoom-out
// shrinks those pixels, so the overlapping part remains sharp even when
// the window reveals regions outside that rectangle.
static inline CGFloat NFSharpCoverage(CGRect rendered,CGRect renderedCamera,
                             CGRect camera,CGRect pageBounds,CGFloat *density) {
    *density=0;
    if (CGRectIsNull(rendered)||CGRectIsNull(renderedCamera)||CGRectIsNull(camera)) return 0;
    CGRect visible=CGRectIntersection(camera,pageBounds);
    CGRect overlap=CGRectIntersection(rendered,visible);
    if (CGRectIsEmpty(overlap)) return 0;
    *density=MIN(camera.size.width/renderedCamera.size.width,
                 camera.size.height/renderedCamera.size.height);
    if (*density<.98) return 0;
    return (overlap.size.width/visible.size.width)*(overlap.size.height/visible.size.height);
}
