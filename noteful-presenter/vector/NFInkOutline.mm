#import "NFInkOutline.h"
#include <algorithm>
#include <cmath>

namespace {
static void disc(CGMutablePathRef outline,CGPoint p,CGFloat r) {
    if (r<=0) return;
    CGFloat a=.5522847498307936*r;
    CGPathMoveToPoint(outline,NULL,p.x+r,p.y);
    CGPathAddCurveToPoint(outline,NULL,p.x+r,p.y+a,p.x+a,p.y+r,p.x,p.y+r);
    CGPathAddCurveToPoint(outline,NULL,p.x-a,p.y+r,p.x-r,p.y+a,p.x-r,p.y);
    CGPathAddCurveToPoint(outline,NULL,p.x-r,p.y-a,p.x-a,p.y-r,p.x,p.y-r);
    CGPathAddCurveToPoint(outline,NULL,p.x+a,p.y-r,p.x+r,p.y-a,p.x+r,p.y);
    CGPathCloseSubpath(outline);
}

static double cubic(double a,double b,double c,double d,double t) {
    // Interpolate a pen sample and its local tangent in model coordinates.
    double m=(c-a)*.5,n=(d-b)*.5;
    return ((2*b-2*c+m+n)*t+3*c-3*b-2*m-n)*t*t+m*t+b;
}

static NFInkSample interpolate(NFInkSample a,NFInkSample b,NFInkSample c,NFInkSample d,double t) {
    return {
        {cubic(a.position.x,b.position.x,c.position.x,d.position.x,t),
         cubic(a.position.y,b.position.y,c.position.y,d.position.y,t)},
        b.diameter+(c.diameter-b.diameter)*t,
    };
}

static void connect(CGMutablePathRef path,NFInkSample a,NFInkSample b) {
    double x=b.position.x-a.position.x,y=b.position.y-a.position.y;
    double length=hypot(x,y);
    if (length<1e-7) return;
    double ar=a.diameter*.5,br=b.diameter*.5;
    double ux=x/length,uy=y/length;
    // Tangent offsets join unequal discs without bevelled pressure changes.
    double slope=(ar-br)/length;
    if (fabs(slope)>=1) return;
    double normal=sqrt(1-slope*slope);
    double nx1=slope*ux+normal*uy,ny1=slope*uy-normal*ux;
    double nx2=slope*ux-normal*uy,ny2=slope*uy+normal*ux;
    CGPathMoveToPoint(path,NULL,a.position.x+ar*nx1,a.position.y+ar*ny1);
    CGPathAddLineToPoint(path,NULL,b.position.x+br*nx1,b.position.y+br*ny1);
    CGPathAddLineToPoint(path,NULL,b.position.x+br*nx2,b.position.y+br*ny2);
    CGPathAddLineToPoint(path,NULL,a.position.x+ar*nx2,a.position.y+ar*ny2);
    CGPathCloseSubpath(path);
}
}

static CGPathRef createInkOutline(const NFInkSample *samples,size_t count,CGPathRef eraserFootprint,bool normalize) {
    if (!samples || !count || count>2048) return NULL;
    for (size_t i=0;i<count;i++) {
        NFInkSample p=samples[i];
        if (!isfinite(p.position.x)||!isfinite(p.position.y)||!isfinite(p.diameter)||
            fabs(p.position.x)>1e6||fabs(p.position.y)>1e6||p.diameter<0||p.diameter>5000) return NULL;
    }
    CGMutablePathRef path=CGPathCreateMutable();
    if (!path) return NULL;
    NFInkSample previous=samples[0];
    disc(path,previous.position,previous.diameter*.5);
    for (size_t i=1;i<count;i++) {
        NFInkSample a=samples[i>1?i-2:0],b=samples[i-1],c=samples[i],d=samples[std::min(count-1,i+1)];
        double length=hypot(c.position.x-b.position.x,c.position.y-b.position.y);
        double maxStep=std::max(.8,std::min(b.diameter,c.diameter)*.4);
        size_t steps=(size_t)std::clamp(ceil(length/maxStep),1.,12.);
        for (size_t step=1;step<=steps;step++) {
            NFInkSample next=step==steps?c:interpolate(a,b,c,d,(double)step/steps);
            connect(path,previous,next);
            disc(path,next.position,next.diameter*.5);
            previous=next;
        }
    }
    if (!normalize) return path;
    CGPathRef outline=NULL;
    if (!CGPathIsEmpty(path)) {
        outline=eraserFootprint?CGPathCreateCopyBySubtractingPath(path,eraserFootprint,false)
                               :CGPathCreateCopyByNormalizing(path,false);
    }
    CGPathRelease(path);
    return outline;
}

CGPathRef NFCreateInkOutline(const NFInkSample *samples,size_t count,CGPathRef eraserFootprint) {
    return createInkOutline(samples,count,eraserFootprint,true);
}
CGPathRef NFCreateWetInkOutline(const NFInkSample *samples,size_t count) {
    return createInkOutline(samples,count,NULL,false);
}
