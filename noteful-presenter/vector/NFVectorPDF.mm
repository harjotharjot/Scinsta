#import "NFVectorPDF.h"
#import <CoreText/CoreText.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

@interface NFVectorPDFFont : NSObject
@property(nonatomic,assign) CTFontRef font;
@property(nonatomic,assign) CGPDFArrayRef widths;
@property(nonatomic) NSInteger firstCharacter;
@property(nonatomic) CFStringEncoding encoding;
@end

@implementation NFVectorPDFFont
- (void)dealloc {
    if (_font) CFRelease(_font);
}
@end

namespace {
struct TextStyle {
    NFVectorPDFFont *__unsafe_unretained font=nil;
    CGFloat size=0,characterSpace=0,wordSpace=0,scale=1,leading=0,rise=0;
    NSUInteger mode=0;
};
struct PaintColor {
    CGFloat red=0,green=0,blue=0,alpha=1;
    size_t componentCount=1;
    CGColorSpaceRef profile=NULL;
};
struct GraphicsState {
    CGAffineTransform transform=CGAffineTransformIdentity;
    CGRect clip=CGRectNull;
    PaintColor fill,stroke;
    CGFloat width=1,miter=10;
    CGLineCap cap=kCGLineCapButt;
    CGLineJoin join=kCGLineJoinMiter;
    NFVectorBlend blend=NFVectorBlendNormal;
    TextStyle text;
};
struct ImportState {
    GraphicsState state;
    std::vector<GraphicsState> saved;
    std::vector<CGPDFStreamRef> formStack;
    CGPDFOperatorTableRef operators=NULL;
    NSUInteger *formCount=NULL;
    NSMutableArray<NFVectorPaint *> *__strong paints=[NSMutableArray array];
    NSString *__strong error=nil;
    NSMutableDictionary<NSString *,NFVectorPDFFont *> *__strong fonts=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSValue *,id> *__strong profiles=[NSMutableDictionary dictionary];
    CGMutablePathRef path=CGPathCreateMutable();
    CGRect singleRectangle=CGRectNull;
    CGAffineTransform textMatrix=CGAffineTransformIdentity,lineMatrix=CGAffineTransformIdentity;
    bool pendingClip=false,inText=false;
    ~ImportState() { CGPathRelease(path); }

    void setError(NSString *reason) {
        if (!error) error=reason;
    }
    void resetPath() {
        CGPathRelease(path);
        path=CGPathCreateMutable();
        singleRectangle=CGRectNull;
    }
};

static bool scanContent(CGPDFContentStreamRef stream,ImportState &state) {
    if (!stream) return false;
    CGPDFScannerRef scanner=CGPDFScannerCreate(stream,state.operators,&state);
    if (!scanner) return false;
    bool scanned=CGPDFScannerScan(scanner);
    CGPDFScannerRelease(scanner);
    return scanned&&!state.error&&!state.pendingClip&&!state.inText&&state.saved.empty();
}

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
    if (numbers(scanner,s,p,2)) {
        s.singleRectangle=CGRectNull;
        CGPathMoveToPoint(s.path,&s.state.transform,p[0],p[1]);
    }
}

static void line(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[2];
    if (numbers(scanner,s,p,2)) {
        s.singleRectangle=CGRectNull;
        CGPathAddLineToPoint(s.path,&s.state.transform,p[0],p[1]);
    }
}

static void curve(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[6];
    if (numbers(scanner,s,p,6)) {
        s.singleRectangle=CGRectNull;
        CGPathAddCurveToPoint(s.path,&s.state.transform,p[0],p[1],p[2],p[3],p[4],p[5]);
    }
}

template<bool implicitStart>
static void shorthandCurve(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat values[4];
    if (!numbers(scanner,s,values,4)) return;
    CGPoint control=CGPointApplyAffineTransform(CGPointMake(values[0],values[1]),s.state.transform);
    CGPoint end=CGPointApplyAffineTransform(CGPointMake(values[2],values[3]),s.state.transform);
    CGPoint first=implicitStart?CGPathGetCurrentPoint(s.path):control;
    CGPoint second=implicitStart?control:end;
    s.singleRectangle=CGRectNull;
    CGPathAddCurveToPoint(s.path,NULL,first.x,first.y,second.x,second.y,end.x,end.y);
}

static void closePath(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (!s.error) CGPathCloseSubpath(s.path);
}

static void rect(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[4];
    if (!numbers(scanner,s,p,4)) return;
    CGRect rect=CGRectMake(p[0],p[1],p[2],p[3]);
    CGAffineTransform t=s.state.transform;
    BOOL axisAligned=(fabs(t.b)<1e-12&&fabs(t.c)<1e-12)||(fabs(t.a)<1e-12&&fabs(t.d)<1e-12);
    s.singleRectangle=CGPathIsEmpty(s.path)&&axisAligned?CGRectApplyAffineTransform(rect,t):CGRectNull;
    CGPathAddRect(s.path,&t,rect);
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
    CGColorSpaceRef space=c.profile?CGColorSpaceRetain(c.profile):CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) { s.setError(@"PDF color space unavailable");return; }
    CGFloat components[]={c.red,c.green,c.blue,c.alpha};
    CGFloat gray[]={c.red,c.alpha};
    CGColorRef color=CGColorCreate(space,c.profile&&c.componentCount==1?gray:components);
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
        CGRect clip=s.singleRectangle;
        if (CGRectIsNull(clip)&&!CGPathIsRect(s.path,&clip)) s.setError(@"Nonrectangular PDF clipping requires stencil support");
        else s.state.clip=CGRectIntersection(s.state.clip,clip);
        s.pendingClip=false;
    }
    s.resetPath();
}

template<bool stroke,bool gray>
static void rgb(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGPDFContentStreamRef stream=CGPDFScannerGetContentStream(scanner);
    if (CGPDFContentStreamGetResource(stream,"ColorSpace",gray?"DefaultGray":"DefaultRGB")) {
        s.setError(@"PDF overrides the default device color space");
        return;
    }
    CGFloat components[3];
    if (!numbers(scanner,s,components,gray?1:3)) return;
    if (gray) components[1]=components[2]=components[0];
    auto &c=stroke?s.state.stroke:s.state.fill;
    c.componentCount=gray?1:3;
    c.profile=NULL;
    c.red=std::clamp(components[0],0.,1.);
    c.green=std::clamp(components[1],0.,1.);
    c.blue=std::clamp(components[2],0.,1.);
}

static CGColorSpaceRef embeddedColorProfile(ImportState &s,CGPDFObjectRef object) {
    CGPDFArrayRef profile;
    const char *kind;
    CGPDFStreamRef bytes;
    if (!object||!CGPDFObjectGetValue(object,kCGPDFObjectTypeArray,&profile)||CGPDFArrayGetCount(profile)!=2||
        !CGPDFArrayGetName(profile,0,&kind)||strcmp(kind,"ICCBased")||!CGPDFArrayGetStream(profile,1,&bytes)) return NULL;
    NSValue *key=[NSValue valueWithPointer:bytes];
    id cached=s.profiles[key];
    if (cached) return (__bridge CGColorSpaceRef)cached;
    CGPDFDictionaryRef metadata=CGPDFStreamGetDictionary(bytes);
    CGPDFInteger count;
    if (s.profiles.count>=64||!CGPDFDictionaryGetInteger(metadata,"N",&count)||(count!=1&&count!=3)) return NULL;
    CGPDFObjectRef rangeObject;
    if (CGPDFDictionaryGetObject(metadata,"Range",&rangeObject)) {
        CGPDFArrayRef range;
        if (!CGPDFObjectGetValue(rangeObject,kCGPDFObjectTypeArray,&range)||CGPDFArrayGetCount(range)!=(size_t)count*2)
            return NULL;
        for (size_t i=0;i<(size_t)count*2;i++) {
            CGPDFReal component;
            if (!CGPDFArrayGetNumber(range,i,&component)||component!=(i%2)) return NULL;
        }
    }
    CGPDFDataFormat format;
    CFDataRef data=CGPDFStreamCopyData(bytes,&format);
    if (!data) return NULL;
    CGColorSpaceRef space=CFDataGetLength(data)<=2*1024*1024?CGColorSpaceCreateWithICCData(data):NULL;
    CFRelease(data);
    if (!space) return NULL;
    if (CGColorSpaceGetNumberOfComponents(space)!=(size_t)count||
        CGColorSpaceGetModel(space)!=(count==1?kCGColorSpaceModelMonochrome:kCGColorSpaceModelRGB)) {
        CGColorSpaceRelease(space);
        return NULL;
    }
    s.profiles[key]=CFBridgingRelease(space);
    return space;
}

template<bool stroke>
static void colorSpace(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.error) return;
    const char *name;
    if (!CGPDFScannerPopName(scanner,&name)) { s.setError(@"Invalid PDF color space");return; }
    CGPDFContentStreamRef stream=CGPDFScannerGetContentStream(scanner);
    CGPDFObjectRef resource=CGPDFContentStreamGetResource(stream,"ColorSpace",name);
    const char *alias;
    if (resource&&CGPDFObjectGetValue(resource,kCGPDFObjectTypeName,&alias)) name=alias;
    auto &current=stroke?s.state.stroke:s.state.fill;
    PaintColor next;
    next.alpha=current.alpha;
    BOOL gray=!strcmp(name,"DeviceGray"),rgb=!strcmp(name,"DeviceRGB");
    if (gray||rgb) {
        if (CGPDFContentStreamGetResource(stream,"ColorSpace",gray?"DefaultGray":"DefaultRGB")) {
            s.setError(@"PDF overrides the default device color space");
            return;
        }
        next.componentCount=gray?1:3;
    } else {
        next.profile=embeddedColorProfile(s,resource);
        if (!next.profile) {s.setError(@"PDF color space needs the system renderer");return;}
        next.componentCount=CGColorSpaceGetNumberOfComponents(next.profile);
    }
    current=next;
}

template<bool stroke>
static void colorComponents(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    auto &c=stroke?s.state.stroke:s.state.fill;
    CGFloat components[3];
    if (!numbers(scanner,s,components,c.componentCount)) return;
    c.red=std::clamp(components[0],0.,1.);
    c.green=c.componentCount==1?c.red:std::clamp(components[1],0.,1.);
    c.blue=c.componentCount==1?c.red:std::clamp(components[2],0.,1.);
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

static void readGraphicsState(const char *key,CGPDFObjectRef value,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.error) return;
    if (!strcmp(key,"ca")||!strcmp(key,"CA")) {
        CGPDFReal alpha;
        CGPDFInteger integer;
        BOOL numeric=CGPDFObjectGetValue(value,kCGPDFObjectTypeReal,&alpha);
        if (!numeric&&CGPDFObjectGetValue(value,kCGPDFObjectTypeInteger,&integer)) {
            alpha=(CGPDFReal)integer;
            numeric=YES;
        }
        if (numeric&&std::isfinite(alpha)&&alpha>=0&&alpha<=1) {
            (key[0]=='c'?s.state.fill:s.state.stroke).alpha=alpha;
            return;
        }
    } else if (!strcmp(key,"BM")||!strcmp(key,"Type")) {
        const char *name;
        if (CGPDFObjectGetValue(value,kCGPDFObjectTypeName,&name)) {
            if (!strcmp(key,"Type")&&!strcmp(name,"ExtGState")) return;
            if (!strcmp(key,"BM")) {
                const char *modes[]={"Normal","Multiply","Screen"};
                for (NSUInteger i=0;i<sizeof(modes)/sizeof(*modes);i++) {
                    if (!strcmp(name,modes[i])) { s.state.blend=(NFVectorBlend)i;return; }
                }
            }
        }
    }
    s.setError(@"PDF graphics state needs the system PDF renderer");
}

static void extendedGraphicsState(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.error) return;
    const char *name;
    CGPDFDictionaryRef state;
    if (CGPDFScannerPopName(scanner,&name)) {
        CGPDFContentStreamRef stream=CGPDFScannerGetContentStream(scanner);
        CGPDFObjectRef resource=CGPDFContentStreamGetResource(stream,"ExtGState",name);
        if (resource&&CGPDFObjectGetValue(resource,kCGPDFObjectTypeDictionary,&state)) {
            CGPDFDictionaryApplyFunction(state,readGraphicsState,&s);
            return;
        }
    }
    s.setError(@"Invalid PDF graphics state resource");
}

static bool arrayNumbers(CGPDFDictionaryRef dictionary,const char *key,CGFloat *out,size_t count) {
    CGPDFArrayRef array;
    if (!CGPDFDictionaryGetArray(dictionary,key,&array)||CGPDFArrayGetCount(array)!=count) return false;
    for (size_t i=0;i<count;i++) {
        CGPDFReal value;
        if (!CGPDFArrayGetNumber(array,i,&value)||!std::isfinite(value)||std::abs(value)>1e8) return false;
        out[i]=value;
    }
    return true;
}

static void drawForm(CGPDFScannerRef scanner,void *info) {
    auto &parent=*static_cast<ImportState *>(info);
    if (parent.error) return;
    const char *name=NULL;
    CGPDFContentStreamRef outer=CGPDFScannerGetContentStream(scanner);
    CGPDFStreamRef form=NULL;
    if (CGPDFScannerPopName(scanner,&name)) {
        CGPDFObjectRef resource=CGPDFContentStreamGetResource(outer,"XObject",name);
        if (resource) CGPDFObjectGetValue(resource,kCGPDFObjectTypeStream,&form);
    }
    CGPDFDictionaryRef dictionary=form?CGPDFStreamGetDictionary(form):NULL;
    const char *subtype=NULL;
    CGPDFObjectRef property;
    if (!dictionary||!CGPDFDictionaryGetName(dictionary,"Subtype",&subtype)||strcmp(subtype,"Form")||
        CGPDFDictionaryGetObject(dictionary,"Group",&property)||
        CGPDFDictionaryGetObject(dictionary,"Ref",&property)||
        CGPDFDictionaryGetObject(dictionary,"OC",&property)||parent.inText||parent.pendingClip) {
        parent.setError(@"PDF external object needs the system PDF renderer");
        return;
    }
    if (parent.formStack.size()>=8||++*parent.formCount>2048||
        std::find(parent.formStack.begin(),parent.formStack.end(),form)!=parent.formStack.end()) {
        parent.setError(@"PDF form nesting exceeds the vector importer budget");
        return;
    }
    CGFloat box[4];
    if (!arrayNumbers(dictionary,"BBox",box,4)||box[2]<=box[0]||box[3]<=box[1]) {
        parent.setError(@"Invalid PDF form bounds");
        return;
    }
    CGAffineTransform transform=parent.state.transform;
    if (CGPDFDictionaryGetObject(dictionary,"Matrix",&property)) {
        CGFloat m[6];
        if (!arrayNumbers(dictionary,"Matrix",m,6)) {
            parent.setError(@"Invalid PDF form matrix");
            return;
        }
        transform=CGAffineTransformConcat(CGAffineTransformMake(m[0],m[1],m[2],m[3],m[4],m[5]),transform);
    }
    double determinant=transform.a*transform.d-transform.b*transform.c;
    BOOL rectangular=(fabs(transform.b)<1e-12&&fabs(transform.c)<1e-12)||
                     (fabs(transform.a)<1e-12&&fabs(transform.d)<1e-12);
    if (!rectangular||!std::isfinite(determinant)||std::abs(determinant)<1e-12||
        !std::isfinite(transform.tx)||!std::isfinite(transform.ty)) {
        parent.setError(@"PDF form clip requires nonrectangular clipping");
        return;
    }
    CGRect bounds=CGRectApplyAffineTransform(CGRectMake(box[0],box[1],box[2]-box[0],box[3]-box[1]),transform);
    CGRect clip=CGRectIntersection(parent.state.clip,bounds);
    if (CGRectIsEmpty(clip)) return;
    CGPDFDictionaryRef resources=NULL;
    if (CGPDFDictionaryGetObject(dictionary,"Resources",&property)&&
        !CGPDFObjectGetValue(property,kCGPDFObjectTypeDictionary,&resources)) {
        parent.setError(@"Invalid PDF form resources");
        return;
    }
    // Form graphics state is inherited, but paints and resources inside
    // the form must leave the enclosing cursor and graphics state intact.
    ImportState nested;
    nested.state=parent.state;
    nested.state.transform=transform;
    nested.state.clip=clip;
    nested.formStack=parent.formStack;
    nested.formStack.push_back(form);
    nested.operators=parent.operators;
    nested.formCount=parent.formCount;
    nested.paints=parent.paints;
    CGPDFContentStreamRef stream=CGPDFContentStreamCreateWithStream(form,resources,resources?NULL:outer);
    bool parsed=scanContent(stream,nested);
    if (stream) CGPDFContentStreamRelease(stream);
    if (!parsed) parent.setError(nested.error?:@"Invalid or incomplete PDF form");
}

static NFVectorPDFFont *loadFont(CGPDFScannerRef scanner,const char *name) {
    CGPDFContentStreamRef stream=CGPDFScannerGetContentStream(scanner);
    CGPDFObjectRef resource=CGPDFContentStreamGetResource(stream,"Font",name);
    CGPDFDictionaryRef fontData=NULL;
    if (!resource || !CGPDFObjectGetValue(resource,kCGPDFObjectTypeDictionary,&fontData)) return nil;
    const char *type=NULL,*fontName=NULL,*encoding=NULL;
    CGPDFDictionaryGetName(fontData,"Subtype",&type);
    CGPDFDictionaryGetName(fontData,"BaseFont",&fontName);
    BOOL namesEncoding=CGPDFDictionaryGetName(fontData,"Encoding",&encoding);
    CGPDFDictionaryRef specialEncoding=NULL;
    if (!type || !fontName || (strcmp(type,"Type1")&&strcmp(type,"TrueType")) ||
        CGPDFDictionaryGetDictionary(fontData,"Encoding",&specialEncoding)) return nil;
    CFStringEncoding textEncoding=kCFStringEncodingASCII;
    if (namesEncoding) {
        if (!strcmp(encoding,"WinAnsiEncoding")) textEncoding=kCFStringEncodingWindowsLatin1;
        else if (!strcmp(encoding,"MacRomanEncoding")) textEncoding=kCFStringEncodingMacRoman;
        else if (strcmp(encoding,"StandardEncoding")) return nil;
    }
    CGPDFDictionaryRef descriptor=NULL;
    CGPDFDictionaryGetDictionary(fontData,"FontDescriptor",&descriptor);
    CGPDFStreamRef fontFile=NULL;
    CGFontRef graphicsFont=NULL;
    if (descriptor&&CGPDFDictionaryGetStream(descriptor,"FontFile2",&fontFile)) {
        CGPDFDataFormat format;
        CFDataRef data=CGPDFStreamCopyData(fontFile,&format);
        if (!data) return nil;
        if (CFDataGetLength(data)<=8*1024*1024) {
            CGDataProviderRef provider=CGDataProviderCreateWithCFData(data);
            if (provider) {
                graphicsFont=CGFontCreateWithDataProvider(provider);
                CGDataProviderRelease(provider);
            }
        }
        CFRelease(data);
    } else {
        // Resolve only known standard families without an embedded file.
        static const char *standard[]={"Helvetica","Helvetica-Bold","Helvetica-Oblique","Helvetica-BoldOblique",
            "Times-Roman","Times-Bold","Times-Italic","Times-BoldItalic",
            "Courier","Courier-Bold","Courier-Oblique","Courier-BoldOblique"};
        BOOL known=NO;
        for (const char *candidate:standard) known|=!strcmp(candidate,fontName);
        if (known) {
            NSString *postScriptName=[NSString stringWithUTF8String:fontName];
            graphicsFont=CGFontCreateWithFontName((__bridge CFStringRef)postScriptName);
        }
    }
    if (!graphicsFont) return nil;
    CTFontRef font=CTFontCreateWithGraphicsFont(graphicsFont,1,NULL,NULL);
    CGFontRelease(graphicsFont);
    if (!font) return nil;
    NFVectorPDFFont *entry=[NFVectorPDFFont new];
    entry.font=font;
    entry.encoding=textEncoding;
    CGPDFArrayRef widths=NULL;
    CGPDFInteger first=0;
    CGPDFDictionaryGetArray(fontData,"Widths",&widths);
    CGPDFDictionaryGetInteger(fontData,"FirstChar",&first);
    entry.widths=widths;
    entry.firstCharacter=first;
    return entry;
}

static void selectFont(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.error) return;
    CGPDFReal size;
    const char *name;
    if (!CGPDFScannerPopNumber(scanner,&size)||!CGPDFScannerPopName(scanner,&name)||
        !std::isfinite(size)||size<=0||size>10000) { s.setError(@"Invalid PDF font selection");return; }
    NSString *key=[NSString stringWithUTF8String:name];
    NFVectorPDFFont *font=s.fonts[key];
    if (!font) {
        font=loadFont(scanner,name);
        if (!font || !key.length) { s.setError(@"PDF font encoding or format requires another importer");return; }
        s.fonts[key]=font;
    }
    s.state.text.font=font;
    s.state.text.size=size;
}

static void textBegin(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (s.inText) { s.setError(@"Nested PDF text objects");return; }
    s.inText=true;
    s.textMatrix=s.lineMatrix=CGAffineTransformIdentity;
}

static void textEnd(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    if (!s.inText) s.setError(@"Unbalanced PDF text object");
    s.inText=false;
}

template<char parameter>
static void textStyle(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat f;
    if (!numbers(scanner,s,&f,1)) return;
    if (parameter=='c') s.state.text.characterSpace=f;
    if (parameter=='w') s.state.text.wordSpace=f;
    if (parameter=='z') s.state.text.scale=f/100;
    if (parameter=='l') s.state.text.leading=f;
    if (parameter=='s') s.state.text.rise=f;
    if (parameter=='r') {
        if (f==0||f==3) s.state.text.mode=(NSUInteger)f;
        else s.setError(@"Unsupported PDF text stroke or clipping mode");
    }
}

static void setTextMatrix(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[6];
    if (numbers(scanner,s,p,6))
        s.textMatrix=s.lineMatrix=CGAffineTransformMake(p[0],p[1],p[2],p[3],p[4],p[5]);
}

template<bool leading>
static void moveText(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGFloat p[2];
    if (!numbers(scanner,s,p,2)) return;
    if (leading) s.state.text.leading=-p[1];
    s.lineMatrix=CGAffineTransformTranslate(s.lineMatrix,p[0],p[1]);
    s.textMatrix=s.lineMatrix;
}

static void nextTextLine(CGPDFScannerRef,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    s.lineMatrix=CGAffineTransformTranslate(s.lineMatrix,0,-s.state.text.leading);
    s.textMatrix=s.lineMatrix;
}

static void showString(ImportState &s,CGPDFStringRef string) {
    NFVectorPDFFont *font=s.state.text.font;
    if (s.error) return;
    if (!s.inText||!font) { s.setError(@"PDF text has no current font");return; }
    const unsigned char *bytes=CGPDFStringGetBytePtr(string);
    size_t len=CGPDFStringGetLength(string);
    if (len>20000 || s.paints.count+len>16000) { s.setError(@"PDF glyph budget exceeded");return; }
    const TextStyle &t=s.state.text;
    for (size_t i=0;i<len;i++) {
        unsigned char byte=bytes[i];
        UniChar ch=byte;
        if (font.encoding==kCFStringEncodingASCII) {
            if (byte<32||byte>126) { s.setError(@"Unsupported StandardEncoding glyph");return; }
            if (byte==39) ch=0x2019;
            if (byte==96) ch=0x2018;
        } else if (byte>=128) {
            CFStringRef decoded=CFStringCreateWithBytes(kCFAllocatorDefault,&byte,1,font.encoding,false);
            if (!decoded || CFStringGetLength(decoded)!=1) {
                if (decoded) CFRelease(decoded);
                s.setError(@"Missing PDF glyph character");
                return;
            }
            ch=CFStringGetCharacterAtIndex(decoded,0);
            CFRelease(decoded);
        }
        CGGlyph glyph=0;
        if (!CTFontGetGlyphsForCharacters(font.font,&ch,&glyph,1)) {
            s.setError(@"PDF glyph unavailable in the selected font");
            return;
        }
        CGPDFReal width;
        CGFloat advance;
        NSInteger index=(NSInteger)byte-font.firstCharacter;
        if (font.widths && index>=0 && CGPDFArrayGetNumber(font.widths,(size_t)index,&width))
            advance=width/1000;
        else {
            CGSize metrics=CGSizeZero;
            CTFontGetAdvancesForGlyphs(font.font,kCTFontOrientationHorizontal,&glyph,&metrics,1);
            advance=metrics.width;
        }
        if (t.mode==0) {
            CGAffineTransform transform=CGAffineTransformMake(t.size*t.scale,0,0,t.size,0,t.rise);
            transform=CGAffineTransformConcat(CGAffineTransformConcat(transform,s.textMatrix),s.state.transform);
            CGPathRef path=CTFontCreatePathForGlyph(font.font,glyph,&transform);
            if (path) { stage(s,path,s.state.fill,NO);CGPathRelease(path); }
        }
        CGFloat spacing=t.characterSpace+(byte==32?t.wordSpace:0);
        s.textMatrix=CGAffineTransformTranslate(s.textMatrix,(advance*t.size+spacing)*t.scale,0);
    }
}

static void showText(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGPDFStringRef string;
    if (CGPDFScannerPopString(scanner,&string)) showString(s,string);
    else s.setError(@"Malformed PDF text string");
}

static void showSpacedText(CGPDFScannerRef scanner,void *info) {
    auto &s=*static_cast<ImportState *>(info);
    CGPDFArrayRef parts;
    if (!CGPDFScannerPopArray(scanner,&parts)) { s.setError(@"Malformed PDF text array");return; }
    for (size_t i=0;i<CGPDFArrayGetCount(parts)&&!s.error;i++) {
        CGPDFStringRef string;
        CGPDFReal adjustment;
        if (CGPDFArrayGetString(parts,i,&string)) showString(s,string);
        else if (CGPDFArrayGetNumber(parts,i,&adjustment)&&std::isfinite(adjustment)) {
            CGFloat dx=-adjustment/1000*s.state.text.size*s.state.text.scale;
            s.textMatrix=CGAffineTransformTranslate(s.textMatrix,dx,0);
        } else s.setError(@"Malformed PDF text spacing");
    }
}

static void showNextLine(CGPDFScannerRef scanner,void *info) {
    nextTextLine(scanner,info);
    showText(scanner,info);
}

static void unsupported(CGPDFScannerRef,void *info) {
    static_cast<ImportState *>(info)->setError(@"PDF page requires unsupported text, image, or paint operations");
}
}

CGAffineTransform NFPDFTransformToBounds(CGPDFPageRef page,CGRect bounds) {
    CGAffineTransform placement=CGPDFPageGetDrawingTransform(page,kCGPDFCropBox,bounds,0,true);
    CGAffineTransform reflect=CGAffineTransformMake(1,0,0,-1,0,CGRectGetMinY(bounds)+CGRectGetMaxY(bounds));
    return CGAffineTransformConcat(placement,reflect);
}

NSArray<NFVectorPaint *> *NFReadVectorPDFPage(CGPDFPageRef page,CGRect *bounds,NSString **failure) {
    if (!page) return nil;
    CGPDFObjectRef group;
    if (CGPDFDictionaryGetObject(CGPDFPageGetDictionary(page),"Group",&group)) {
        if (failure) *failure=@"PDF page transparency groups require page-level composition";
        return nil;
    }
    CGRect box=CGPDFPageGetBoxRect(page,kCGPDFCropBox);
    int rotation=CGPDFPageGetRotationAngle(page)%180;
    CGSize size=rotation?CGSizeMake(box.size.height,box.size.width):box.size;
    if (size.width<=0||size.height<=0||!isfinite(size.width)||!isfinite(size.height)) return nil;
    CGRect target={CGPointZero,size};

    ImportState state;
    NSUInteger formCount=0;
    state.formCount=&formCount;
    state.state.clip=target;
    state.state.transform=NFPDFTransformToBounds(page,target);

    CGPDFOperatorTableRef table=CGPDFOperatorTableCreate();
    if (!table) return nil;
    state.operators=table;
    const struct { const char *name; CGPDFOperatorCallback callback; } supported[]={
        {"m",move},{"l",line},{"c",curve},{"v",shorthandCurve<true>},{"y",shorthandCurve<false>},
        {"h",closePath},{"re",rect},{"q",save},{"Q",restore},{"cm",matrix},{"W",clip},{"W*",clip},
        {"gs",extendedGraphicsState},{"Do",drawForm},
        {"f",finish<true,false,false,false>},{"F",finish<true,false,false,false>},
        {"f*",finish<true,false,true,false>},{"S",finish<false,true,false,false>},
        {"s",finish<false,true,false,true>},{"B",finish<true,true,false,false>},
        {"B*",finish<true,true,true,false>},{"b",finish<true,true,false,true>},
        {"b*",finish<true,true,true,true>},{"n",finish<false,false,false,false>},
        {"rg",rgb<false,false>},{"RG",rgb<true,false>},{"g",rgb<false,true>},{"G",rgb<true,true>},
        {"cs",colorSpace<false>},{"CS",colorSpace<true>},{"sc",colorComponents<false>},{"SC",colorComponents<true>},
        {"scn",colorComponents<false>},{"SCN",colorComponents<true>},
        {"w",strokeStyle<'w'>},{"J",strokeStyle<'J'>},{"j",strokeStyle<'j'>},{"M",strokeStyle<'M'>},
        {"BT",textBegin},{"ET",textEnd},{"Tf",selectFont},{"Tm",setTextMatrix},
        {"Td",moveText<false>},{"TD",moveText<true>},{"T*",nextTextLine},
        {"Tc",textStyle<'c'>},{"Tw",textStyle<'w'>},{"Tz",textStyle<'z'>},
        {"TL",textStyle<'l'>},{"Ts",textStyle<'s'>},{"Tr",textStyle<'r'>},
        {"Tj",showText},{"TJ",showSpacedText},{"'",showNextLine},
    };
    for (auto op:supported) CGPDFOperatorTableSetCallback(table,op.name,op.callback);
    for (const char *op:{"sh","k","K","d","BI","ID","EI","BDC","\""})
        CGPDFOperatorTableSetCallback(table,op,unsupported);
    CGPDFContentStreamRef stream=CGPDFContentStreamCreateWithPage(page);
    bool parsed=scanContent(stream,state);
    if (stream) CGPDFContentStreamRelease(stream);
    CGPDFOperatorTableRelease(table);
    if (!parsed) {
        if (failure) *failure=state.error?:@"Invalid or incomplete PDF drawing stream";
        return nil;
    }
    if (failure) *failure=nil;
    if (bounds) *bounds=target;
    return [state.paints copy];
}
