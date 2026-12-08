#import "NFNativeInkInput.h"
#import "NFNativeStrokeModel.h"
#import "../NFInkOutline.h"
#include <cmath>
#include <cstring>
#include <vector>

namespace {
struct StoredStyle {
    double red,green,blue,alpha;
    uint8_t paint,dash;
};

static bool normalPenStyle(NSData *bytes,StoredStyle &style) {
    if (bytes.length!=34) return false;
    memcpy(&style.red,bytes.bytes,32);
    const uint8_t *raw=(const uint8_t *)bytes.bytes;
    style.paint=raw[32];
    style.dash=raw[33];
    for (double value:{style.red,style.green,style.blue,style.alpha}) {
        if (!std::isfinite(value)||value<0||value>1) return false;
    }
    return style.paint==0&&style.dash==0;
}

static bool strokeOpacity(NFNativeStroke *stroke,double &opacity) {
    opacity=stroke.baseOpacity;
    if (!std::isfinite(opacity)||opacity<0||opacity>1) return false;
    if (!stroke.opacity.length) return true;
    const double *samples=(const double *)stroke.opacity.bytes;
    size_t count=stroke.opacity.length/sizeof(*samples);
    if (count!=stroke.points.length/sizeof(CGPoint)) return false;
    opacity=samples[0];
    if (opacity<0||opacity>1) return false;
    for (size_t i=1;i<count;i++) if (samples[i]!=opacity) return false;
    return true;
}

static bool hasSegmentErasures(NFNativeStroke *stroke) {
    const double *ranges=(const double *)stroke.segmentErasures.bytes;
    for (size_t i=0;i<stroke.segmentErasures.length/sizeof(*ranges);i++)
        if (ranges[i]!=0) return true;
    return false;
}

static CGPathRef retainedOutline(NFNativeStroke *stroke,bool &valid) {
    valid=false;
    if (stroke.hasMask) {
        CGMutablePathRef pieces=CGPathCreateMutable();
        if (!pieces) return NULL;
        for (id path in stroke.maskPaths) CGPathAddPath(pieces,NULL,(__bridge CGPathRef)path);
        valid=true;
        return pieces;
    }
    if (hasSegmentErasures(stroke)) return NULL;
    size_t count=stroke.points.length/sizeof(CGPoint);
    if (!count||count>2048||stroke.points.length%sizeof(CGPoint) ||
        (stroke.thickness.length&&stroke.thickness.length!=count*sizeof(double))) return NULL;
    const CGPoint *locations=(const CGPoint *)stroke.points.bytes;
    const double *widths=(const double *)stroke.thickness.bytes;
    std::vector<NFInkSample> samples(count);
    for (size_t i=0;i<count;i++)
        samples[i]={locations[i],widths?widths[i]:stroke.baseThickness};
    CGPathRef outline=NFCreateInkOutline(samples.data(),samples.size(),NULL);
    valid=outline!=NULL;
    return outline;
}
}

NSArray<NFVectorPaint *> *NFReadNativeInkPaints(void *page,void *layers,CGRect bounds,NSString **reason) {
    NFNativePageGeometry *source=NFReadNativePageGeometry(page,layers,reason);
    if (!source) return nil;
    if (source.nonStrokeCount) {
        if (reason) *reason=@"The page contains non-ink objects that need their own document decoder.";
        return nil;
    }
    CGColorSpaceRef sRGB=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!sRGB) return nil;
    NSMutableArray<NFVectorPaint *> *result=[NSMutableArray arrayWithCapacity:source.strokes.count];
    NSString *error=nil;
    for (NFNativeStroke *stroke in source.strokes) {
        StoredStyle style;
        double opacity;
        if (!normalPenStyle(stroke.styleBytes,style)||!strokeOpacity(stroke,opacity)) {
            error=@"The page uses a paint style or opacity profile that is still unverified.";
            break;
        }
        bool valid;
        CGPathRef outline=retainedOutline(stroke,valid);
        if (!valid) {
            error=@"The page contains stroke geometry or segment erasures that are still unverified.";
            break;
        }
        if (CGPathIsEmpty(outline)) { CGPathRelease(outline);continue; }
        CGFloat components[]={style.red,style.green,style.blue,style.alpha*opacity};
        CGColorRef color=CGColorCreate(sRGB,components);
        NFVectorPaint *paint=[[NFVectorPaint alloc] initWithOutline:outline color:color clip:bounds
                                                          evenOdd:NO blend:NFVectorBlendNormal];
        if (color) CGColorRelease(color);
        CGPathRelease(outline);
        if (!paint) { error=@"Failed to prepare complete stroke geometry.";break; }
        [result addObject:paint];
    }
    CGColorSpaceRelease(sRGB);
    if (reason) *reason=error;
    return error?nil:[result copy];
}
