#import "NFVectorPDF.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
struct PaintColor { CGFloat red=0,green=0,blue=0,alpha=1; };
struct GraphicsState {
    CGAffineTransform transform=CGAffineTransformIdentity;
    CGRect clip=CGRectNull;
    PaintColor fill,stroke;
    CGFloat width=1,miter=10;
    CGLineCap cap=kCGLineCapButt;
    CGLineJoin join=kCGLineJoinMiter;
    NFVectorBlend blend=NFVectorBlendNormal;
};
struct ImportState {
    GraphicsState state;
    std::vector<GraphicsState> saved;
    NSMutableArray<NFVectorPaint *> *__strong paints=[NSMutableArray array];
    NSString *__strong error=nil;
    CGMutablePathRef path=CGPathCreateMutable();
    bool pendingClip=false;
    ~ImportState() { CGPathRelease(path); }

    void setError(NSString *reason) {
        if (!error) error=reason;
    }
    void resetPath() {
        CGPathRelease(path);
        path=CGPathCreateMutable();
    }
};

static bool numbers(CGPDFScannerRef scanner,ImportState &s,CGFloat *values,size_t count) {
    if (s.error) return false;
    while (count) {
        CGPDFReal value;
        if (!CGPDFScannerPopNumber(scanner,&value)||!std::isfinite(value)||std::abs(value)>1e8) {
            s.setError(@"Invalid PDF numeric operand");
            return false;
        }
        values[--count]=value;
    }
    return true;
}

static void move(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[2];
    if (numbers(scanner,s,p,2)) CGPathMoveToPoint(s.path,&s.state.transform,p[0],p[1]);
}

static void line(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[2];
    if (numbers(scanner,s,p,2)) CGPathAddLineToPoint(s.path,&s.state.transform,p[0],p[1]);
}

static void curve(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[6];
    if (numbers(scanner,s,p,6))
        CGPathAddCurveToPoint(s.path,&s.state.transform,p[0],p[1],p[2],p[3],p[4],p[5]);
}

static void closePath(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (!s.error) CGPathCloseSubpath(s.path);
}

static void rect(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[4];
    if (numbers(scanner,s,p,4)) CGPathAddRect(s.path,&s.state.transform,CGRectMake(p[0],p[1],p[2],p[3]));
}

static void save(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.saved.size()>=64) s.setError(@"PDF graphics-state stack is too deep");
    if (!s.error) s.saved.push_back(s.state);
}

static void restore(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.saved.empty()) { s.setError(@"Unbalanced PDF restore state");return; }
    s.state=s.saved.back();
    s.saved.pop_back();
}

static void matrix(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[6];
    if (!numbers(scanner,s,p,6)) return;
    CGAffineTransform matrix=CGAffineTransformMake(p[0],p[1],p[2],p[3],p[4],p[5]);
    CGAffineTransform t=CGAffineTransformConcat(matrix,s.state.transform);
    if (std::abs(t.a*t.d-t.b*t.c)<1e-12) {
        s.setError(@"Singular PDF transform");
        return;
    }
    s.state.transform=t;
}

static void stage(ImportState &s,CGPathRef path,PaintColor c,BOOL evenOdd) {
    if (s.error || !path || CGPathIsEmpty(path) || CGRectIsEmpty(s.state.clip)) return;
    if (s.paints.count>=16000) { s.setError(@"PDF page object budget exceeded");return; }
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) { s.setError(@"PDF color space unavailable");return; }
    CGFloat components[]={c.red,c.green,c.blue,c.alpha};
    CGColorRef color=CGColorCreate(space,components);
    CGColorSpaceRelease(space);
    NFVectorPaint *paint=[[NFVectorPaint alloc] initWithOutline:path color:color clip:s.state.clip
                                                       evenOdd:evenOdd blend:s.state.blend];
    if (color) CGColorRelease(color);
    if (paint) [s.paints addObject:paint];
    else s.setError(@"Unsupported PDF path");
}

template<bool fill,bool stroke,bool evenOdd,bool close>
static void finish(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.error) return;
    if (close) CGPathCloseSubpath(s.path);
    if (fill) stage(s,s.path,s.state.fill,evenOdd);
    if (stroke && !CGPathIsEmpty(s.path)) {
        if (s.state.width<=0) { s.setError(@"Device-dependent PDF stroke width");return; }
        CGAffineTransform inverse=CGAffineTransformInvert(s.state.transform);
        CGPathRef local=CGPathCreateCopyByTransformingPath(s.path,&inverse);
        if (!local) { s.setError(@"PDF outline conversion failed");return; }
        CGPathRef outline=CGPathCreateCopyByStrokingPath(local,NULL,s.state.width,s.state.cap,
                                                      s.state.join,s.state.miter);
        CGPathRelease(local);
        if (!outline) { s.setError(@"PDF stroking failed");return; }
        CGPathRef placed=CGPathCreateCopyByTransformingPath(outline,&s.state.transform);
        CGPathRelease(outline);
        stage(s,placed,s.state.stroke,NO);
        if (placed) CGPathRelease(placed);
    }
    if (s.pendingClip) {
        CGRect clip;
        if (!CGPathIsRect(s.path,&clip)) s.setError(@"Nonrectangular PDF clipping requires stencil support");
        else s.state.clip=CGRectIntersection(s.state.clip,clip);
        s.pendingClip=false;
    }
    s.resetPath();
}

template<bool stroke,bool gray>
static void rgb(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat components[3];
    if (!numbers(scanner,s,components,gray?1:3)) return;
    if (gray) components[1]=components[2]=components[0];
    auto &c=stroke?s.state.stroke:s.state.fill;
    c.red=std::clamp(components[0],0.,1.);
    c.green=std::clamp(components[1],0.,1.);
    c.blue=std::clamp(components[2],0.,1.);
}

template<char kind>
static void strokeStyle(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat value;
    if (!numbers(scanner,s,&value,1)) return;
    if (kind=='w'&&value>=0) s.state.width=value;
    else if (kind=='M'&&value>=1) s.state.miter=value;
    else if ((kind=='j'||kind=='J')&&value>=0&&value<=2&&value==floor(value)) {
        if (kind=='j') s.state.join=(CGLineJoin)(int)value;
        else s.state.cap=(CGLineCap)(int)value;
    } else s.setError(@"Invalid PDF stroke style");
}

static void clip(CGPDFScannerRef,void *info) {
    static_cast<ImportState *>(info)->pendingClip=true;
}

static void unsupported(CGPDFScannerRef,void *info) {
    static_cast<ImportState *>(info)->setError(@"PDF page requires unsupported text, image, or paint operations");
}
}

NSArray<NFVectorPaint *> *NFReadVectorPDFPage(CGPDFPageRef page,CGRect *bounds,NSString **failure) {
    if (!page) return nil;
    CGRect box=CGPDFPageGetBoxRect(page,kCGPDFCropBox);
    int rotation=CGPDFPageGetRotationAngle(page)%180;
    CGSize size=rotation?CGSizeMake(box.size.height,box.size.width):box.size;
    if (size.width<=0||size.height<=0||!isfinite(size.width)||!isfinite(size.height)) return nil;
    CGRect target={CGPointZero,size};

    ImportState state;
    state.state.clip=target;
    state.state.transform=CGPDFPageGetDrawingTransform(page,kCGPDFCropBox,target,0,true);
    CGAffineTransform reflect=CGAffineTransformMake(1,0,0,-1,0,target.size.height);
    state.state.transform=CGAffineTransformConcat(state.state.transform,reflect);

    CGPDFOperatorTableRef table=CGPDFOperatorTableCreate();
    if (!table) return nil;
    const struct { const char *name; CGPDFOperatorCallback callback; } supported[]={
        {"m",move},{"l",line},{"c",curve},{"h",closePath},{"re",rect},
        {"q",save},{"Q",restore},{"cm",matrix},{"W",clip},{"W*",clip},
        {"f",finish<true,false,false,false>},{"F",finish<true,false,false,false>},
        {"f*",finish<true,false,true,false>},{"S",finish<false,true,false,false>},
        {"s",finish<false,true,false,true>},{"B",finish<true,true,false,false>},
        {"B*",finish<true,true,true,false>},{"b",finish<true,true,false,true>},
        {"b*",finish<true,true,true,true>},{"n",finish<false,false,false,false>},
        {"rg",rgb<false,false>},{"RG",rgb<true,false>},{"g",rgb<false,true>},{"G",rgb<true,true>},
        {"w",strokeStyle<'w'>},{"J",strokeStyle<'J'>},{"j",strokeStyle<'j'>},{"M",strokeStyle<'M'>},
    };
    for (auto op:supported) CGPDFOperatorTableSetCallback(table,op.name,op.callback);
    for (const char *op:{"BT","Do","sh","SC","SCN","sc","scn","cs","CS","gs","k","K","d","v","y","BI","ID","EI","BDC"})
        CGPDFOperatorTableSetCallback(table,op,unsupported);
    CGPDFContentStreamRef stream=CGPDFContentStreamCreateWithPage(page);
    CGPDFScannerRef scanner=stream?CGPDFScannerCreate(stream,table,&state):NULL;
    BOOL parsed=scanner&&CGPDFScannerScan(scanner);
    if (scanner) CGPDFScannerRelease(scanner);
    if (stream) CGPDFContentStreamRelease(stream);
    CGPDFOperatorTableRelease(table);
    if (!parsed||state.error||state.pendingClip||!state.saved.empty()) {
        if (failure) *failure=state.error?:@"Invalid or incomplete PDF drawing stream";
        return nil;
    }
    if (failure) *failure=nil;
    if (bounds) *bounds=target;
    return [state.paints copy];
}
