#import "NFVectorDisplayList.h"
#import <dlfcn.h>
#import <math.h>
#import <stdint.h>
#import <string.h>
#if __has_feature(ptrauth_calls)
#import <ptrauth.h>
#endif

typedef struct {
    unsigned (*type)(const void *);
    BOOL (*hidden)(const void *);
    CGPathRef (*path)(const void *);
    CGAffineTransform (*transform)(const void *);
    unsigned (*mode)(const void *);
    CFDataRef (*copyRects)(const void *);
    CGAffineTransform (*rectTransform)(const void *);
    unsigned (*rectMode)(const void *);
    CGColorRef (*color)(const void *);
    CGFloat (*alpha)(const void *);
    unsigned (*blend)(const void *);
    const void *(*style)(const void *);
    const void *(*mask)(const void *);
    const void *(*clipStack)(const void *);
    bool (*infiniteClip)(const void *);
    CGRect (*clipBounds)(const void *);
    size_t (*clipCount)(const void *);
    const void *(*clipAt)(const void *,size_t);
    unsigned (*clipType)(const void *);
    unsigned pathType, normalMode, evenOddMode, normalBlend, multiplyBlend,rectClipType;
    unsigned rectType,rectFillMode;
    BOOL pathInRecordingSpace,embeddedClipRect,hasRectClipType,brokenClipGetter,verified;
    BOOL rectsVerified,rectsInRecordingSpace;
} NFEntryAPI;

static BOOL finiteRect(CGRect r) {
    return isfinite(r.origin.x)&&isfinite(r.origin.y)&&isfinite(r.size.width)&&isfinite(r.size.height)&&
        r.size.width>=0&&r.size.height>=0;
}

static BOOL rectNear(CGRect a,CGRect b) {
    return finiteRect(a)&&finiteRect(b)&&fabs(a.origin.x-b.origin.x)<.001&&fabs(a.origin.y-b.origin.y)<.001&&
        fabs(a.size.width-b.size.width)<.001&&fabs(a.size.height-b.size.height)<.001;
}

static BOOL unsupportedEntry(NFEntryAPI api,const void *entry) {
    return (api.hidden&&api.hidden(entry))||api.style(entry)||api.mask(entry);
}

static BOOL brokenClipAccessor(const void *symbol) {
#if defined(__arm64__)
    // This accessor returns NULL for a populated graphics state. The load
    // offsets are visible in the same routine, including the broken branch.
    static const uint32_t signature[]={0xb4000140,0xf9401808,0xb4000068,0xf9400508,
        0xb4000068,0xd2800000,0xd65f03c0,0x52800208,0xf9400100,0xd65f03c0};
#if __has_feature(ptrauth_calls)
    symbol=ptrauth_strip(symbol,ptrauth_key_function_pointer);
#endif
    return symbol&&!memcmp(symbol,signature,sizeof(signature));
#else
    (void)symbol;
    return NO;
#endif
}

static const void *pointerField(const void *object,size_t offset) {
    const void *value=NULL;
    if (object) memcpy(&value,(const uint8_t *)object+offset,sizeof(value));
    return value;
}

static const void *entryClipStack(NFEntryAPI api,const void *entry) {
    if (!api.brokenClipGetter) return api.clipStack(entry);
    const void *state=pointerField(entry,0x30);
    return pointerField(pointerField(state,8),0x10);
}

static BOOL rectangularClip(NFEntryAPI api,const void *stack,CGRect *rect) {
    size_t count=api.clipCount(stack);
    if (count>64||(!count&&!api.embeddedClipRect)||(count&&!api.hasRectClipType)) return NO;
    for (size_t i=0;i<count;i++) {
        const void *shape=api.clipAt(stack,i);
        if (!shape||api.clipType(shape)!=api.rectClipType) return NO;
    }
    *rect=api.clipBounds(stack);
    return finiteRect(*rect);
}

static void fillProbe(CGContextRef context,CGRect bounds,BOOL alternate) {
    CGPathRef path=CGPathCreateWithEllipseInRect(bounds,NULL);
    if (!path) return;
    CGContextAddPath(context,path);
    CGPathRelease(path);
    if (alternate) CGContextEOFillPath(context);
    else CGContextFillPath(context);
}

static void calibrateRectEntries(NFEntryAPI *result) {
    NFEntryAPI api=*result;
    if (!api.copyRects||!api.rectTransform||!api.rectMode) return;
    const CGRect first=CGRectMake(4,5,8,9), second=CGRectMake(19,18,12,7);
    const CGAffineTransform transform=CGAffineTransformMake(1.5,0,0,.75,13,8);
    NFNativeDisplayList *probe=[NFNativeDisplayList recordBounds:CGRectMake(0,0,120,120)
        draw:^BOOL(CGContextRef context) {
            const CGRect boxes[]={first,second};
            CGContextConcatCTM(context,transform);
            CGContextFillRects(context,boxes,2);
            return YES;
        }];
    if (probe.entryCount!=1) return;
    [probe enumerateEntries:^(const void *entry,__unused bool *stop) {
        unsigned kind=api.type(entry);
        if (kind==api.pathType||api.blend(entry)!=api.normalBlend) return;
        CFDataRef data=api.copyRects(entry);
        if (!data) return;
        if (CFGetTypeID(data)==CFDataGetTypeID()&&CFDataGetLength(data)==(CFIndex)(2*sizeof(CGRect))) {
            CGRect stored[2];
            memcpy(stored,CFDataGetBytePtr(data),sizeof(stored));
            CGRect expected0=CGRectApplyAffineTransform(first,transform);
            CGRect expected1=CGRectApplyAffineTransform(second,transform);
            CGAffineTransform recorded=api.rectTransform(entry);
            result->rectsInRecordingSpace=rectNear(stored[0],expected0)&&rectNear(stored[1],expected1);
            result->rectsVerified=result->rectsInRecordingSpace||
                (rectNear(CGRectApplyAffineTransform(stored[0],recorded),expected0)&&
                 rectNear(CGRectApplyAffineTransform(stored[1],recorded),expected1));
            result->rectType=kind;
            result->rectFillMode=api.rectMode(entry);
        }
        CFRelease(data);
    }];
}

static CGPathRef copyRectangleOutline(NFEntryAPI api,const void *entry) {
    CFDataRef data=api.copyRects(entry);
    if (!data) return NULL;
    CFIndex signedLength=CFDataGetLength(data);
    size_t length=signedLength>0?(size_t)signedLength:0;
    CGMutablePathRef outline=NULL;
    if (length>0&&length%sizeof(CGRect)==0&&length<=512*sizeof(CGRect)) {
        size_t count=(size_t)length/sizeof(CGRect);
        CGRect rects[512];
        memcpy(rects,CFDataGetBytePtr(data),(size_t)length);
        BOOL valid=YES;
        for (size_t i=0;i<count&&valid;i++) {
            valid=finiteRect(rects[i]);
            // Quartz can accumulate alpha when rectangles overlap. Keep
            // those entries in the original renderer until modeled exactly.
            for (size_t j=0;j<i&&valid;j++) valid=CGRectIsEmpty(CGRectIntersection(rects[i],rects[j]));
        }
        if (valid) {
            outline=CGPathCreateMutable();
            CGAffineTransform transform=api.rectsInRecordingSpace?CGAffineTransformIdentity:api.rectTransform(entry);
            if (outline) CGPathAddRects(outline,&transform,rects,count);
        }
    }
    CFRelease(data);
    return outline;
}

static NFEntryAPI loadEntryAPI(NSString **reason) {
    NFEntryAPI api={0};
    void *framework=dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",RTLD_LOCAL|RTLD_NOLOAD);
    if (!framework) {*reason=@"Core Graphics is unavailable";return api;}
    NSMutableArray<NSString *> *missing=[NSMutableArray array];
#define NF_ENTRY(field, symbol) api.field=dlsym(framework,symbol); if (!api.field) [missing addObject:@symbol]
    NF_ENTRY(type,"CGDisplayListEntryGetType");
    api.hidden=dlsym(framework,"CGDisplayListEntryIsHidden");
    NF_ENTRY(path,"CGDisplayListEntryPathGetPath");
    NF_ENTRY(transform,"CGDisplayListEntryPathGetCTM");
    NF_ENTRY(mode,"CGDisplayListEntryPathGetDrawingMode");
    api.copyRects=dlsym(framework,"CGDisplayListEntryRectsCopyRects");
    api.rectTransform=dlsym(framework,"CGDisplayListEntryRectsGetCTM");
    api.rectMode=dlsym(framework,"CGDisplayListEntryRectsGetDrawingMode");
    NF_ENTRY(color,"CGDisplayListEntryStateGetFillColor");
    NF_ENTRY(alpha,"CGDisplayListEntryStateGetAlpha");
    NF_ENTRY(blend,"CGDisplayListEntryStateGetCompositeOperation");
    NF_ENTRY(style,"CGDisplayListEntryStateGetStyle");
    NF_ENTRY(mask,"CGDisplayListEntryStateGetSoftMask");
    NF_ENTRY(clipStack,"CGDisplayListEntryStateGetClipStack");
    NF_ENTRY(infiniteClip,"CGClipStackIsInfinite");
    NF_ENTRY(clipBounds,"CGClipStackGetBounds");
    NF_ENTRY(clipCount,"CGClipStackGetCount");
    NF_ENTRY(clipAt,"CGClipStackGetClipAtIndex");
    NF_ENTRY(clipType,"CGClipGetType");
#undef NF_ENTRY
    if (missing.count) {
        *reason=[NSString stringWithFormat:@"Unavailable Core Graphics symbols %@",[missing componentsJoinedByString:@", "]];
        return api;
    }
    api.brokenClipGetter=brokenClipAccessor(dlsym(framework,"CGDisplayListEntryStateGetClipStack"));

    CGRect plain=CGRectMake(2,3,8,11),shape=CGRectMake(8,12,16,18),clippedShape=CGRectMake(13,13,12,12);
    // Both clips cut the painted outline. A recorder can omit a clip which
    // fully contains the draw, so an enclosing rectangle cannot probe it.
    CGRect clip=CGRectMake(24,18,42,39);
    CGRect page=CGRectMake(0,0,100,100);
    NFNativeDisplayList *probe=[NFNativeDisplayList recordBounds:page draw:^BOOL(CGContextRef context) {
        CGContextSetRGBFillColor(context,.1,.2,.3,1);
        fillProbe(context,plain,NO);
        CGContextSaveGState(context);
        CGContextClipToRect(context,clip);
        CGRect observed=CGContextGetClipBoundingBox(context);
        if (!rectNear(observed,clip)) return NO;
        CGContextSetAlpha(context,.625);
        CGContextSetBlendMode(context,kCGBlendModeMultiply);
        CGContextSetRGBFillColor(context,.7,.5,.1,.8);
        CGContextTranslateCTM(context,7,5);
        CGContextScaleCTM(context,1.5,.75);
        fillProbe(context,shape,YES);
        CGContextRestoreGState(context);
        CGContextAddEllipseInRect(context,CGRectMake(14,16,10,9));
        CGContextClip(context);
        fillProbe(context,clippedShape,NO);
        return YES;
    }];
    if (probe.entryCount!=3) {
        *reason=[NSString stringWithFormat:@"Core Graphics geometry probe recorded %zu entries",probe.entryCount];
        return api;
    }
    __block NFEntryAPI verified=api;
    __block unsigned index=0;
    __block BOOL valid=YES;
    __block NSString *failure=nil;
    [probe enumerateEntries:^(const void *entry,bool *stop) {
        unsigned visit=index++;
        if (visit>2||unsupportedEntry(api,entry)) valid=NO;
        else if (visit==0) verified.pathType=api.type(entry);
        else valid=api.type(entry)==verified.pathType;
        if (!valid) {
            failure=[NSString stringWithFormat:@"Unsupported geometry probe entry %u of type %u",visit,api.type(entry)];
            *stop=true;return;
        }
        CGPathRef path=api.path(entry);
        CGColorRef color=api.color(entry);
        const void *stack=entryClipStack(api,entry);
        if (!path||!color||CFGetTypeID(path)!=CGPathGetTypeID()||CFGetTypeID(color)!=CGColorGetTypeID()) {
            failure=[NSString stringWithFormat:@"Geometry probe entry %u lacks a path or color",visit];
            valid=NO;*stop=true;return;
        }
        CGRect stored=CGPathGetPathBoundingBox(path);
        CGRect transformed=CGRectApplyAffineTransform(stored,api.transform(entry));
        CGRect expected=visit==1?CGRectApplyAffineTransform(shape,CGAffineTransformMake(1.5,0,0,.75,7,5)):
            (visit==0?plain:clippedShape);
        // Core Graphics may store the path in recording coordinates and
        // preserve the original CTM for other drawing state such as dashes.
        if (visit==1) verified.pathInRecordingSpace=rectNear(stored,expected);
        CGRect actual=verified.pathInRecordingSpace?stored:transformed;
        if (!rectNear(actual,expected)) {
            failure=[NSString stringWithFormat:@"Geometry probe entry %u has bounds (%g,%g,%g,%g)",
                visit,actual.origin.x,actual.origin.y,actual.size.width,actual.size.height];
            valid=NO;*stop=true;return;
        }
        if (visit==0) {
            verified.normalMode=api.mode(entry);
            verified.normalBlend=api.blend(entry);
            valid=(!stack||api.infiniteClip(stack)||rectNear(api.clipBounds(stack),page))&&fabs(api.alpha(entry)-1)<.001;
        } else if (visit==1) {
            verified.evenOddMode=api.mode(entry);
            verified.multiplyBlend=api.blend(entry);
            size_t count=stack?api.clipCount(stack):0;
            const void *rectClip=count==1?api.clipAt(stack,0):NULL;
            verified.embeddedClipRect=stack&&count==0;
            if (rectClip) {
                verified.hasRectClipType=YES;
                verified.rectClipType=api.clipType(rectClip);
            }
            CGRect recorded;
            valid=stack&&!api.infiniteClip(stack)&&rectangularClip(verified,stack,&recorded)&&rectNear(recorded,clip)&&
                fabs(api.alpha(entry)-.625)<.001&&fabs(CGColorGetAlpha(color)-.8)<.001;
        } else {
            CGRect ignored;
            valid=stack&&!api.infiniteClip(stack)&&!rectangularClip(verified,stack,&ignored);
        }
        if (!valid) {
            CGRect sampled=stack?api.clipBounds(stack):CGRectNull;
            size_t clips=stack?api.clipCount(stack):0;
            const void *first=clips?api.clipAt(stack,0):NULL;
            failure=[NSString stringWithFormat:@"Geometry probe entry %u has alpha %g, color alpha %g, clip stack %@, %zu clips, first type %u, bounds (%g,%g,%g,%g)",
                visit,api.alpha(entry),CGColorGetAlpha(color),stack?@"present":@"absent",clips,first?api.clipType(first):0,
                sampled.origin.x,sampled.origin.y,sampled.size.width,sampled.size.height];
            *stop=true;
        }
    }];
    verified.verified=valid&&index==3&&verified.normalMode!=verified.evenOddMode&&
        verified.normalBlend!=verified.multiplyBlend;
    if (!verified.verified) *reason=failure?:@"Core Graphics collapsed the geometry probe modes";
    else calibrateRectEntries(&verified);
    return verified;
}

NSArray<NFVectorPaint *> *NFImportVectorDisplayList(NFNativeDisplayList *list,CGRect bounds,NSString **reason) {
    if (reason) *reason=nil;
    static NFEntryAPI api;
    static NSString *calibrationFailure;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *failure=nil;
        api=loadEntryAPI(&failure);
        calibrationFailure=failure;
    });
    if (!api.verified||!list||!finiteRect(bounds)||CGRectIsEmpty(bounds)||list.entryCount>16000) {
        if (reason) *reason=api.verified?@"Invalid vector recording or entry count":calibrationFailure;
        return nil;
    }
    NSMutableArray<NFVectorPaint *> *paints=[NSMutableArray arrayWithCapacity:list.entryCount];
    __block NSString *failure=nil;
    __block NSUInteger visited=0;
    [list enumerateEntries:^(const void *entry,bool *stop) {
        visited++;
        unsigned kind=api.type(entry);
        BOOL rectangles=api.rectsVerified&&kind==api.rectType;
        if ((!rectangles&&kind!=api.pathType)||unsupportedEntry(api,entry)) {
            failure=@"The recording contains an unsupported native drawing operation";
            *stop=true;return;
        }
        unsigned mode=rectangles?api.rectMode(entry):api.mode(entry),operation=api.blend(entry);
        BOOL supportedMode=rectangles?mode==api.rectFillMode:(mode==api.normalMode||mode==api.evenOddMode);
        if (!supportedMode||
            (operation!=api.normalBlend&&operation!=api.multiplyBlend)) {
            failure=@"The recording uses an unsupported native fill or blend mode";
            *stop=true;return;
        }
        CGRect clip=bounds;
        const void *stack=entryClipStack(api,entry);
        if (stack&&!api.infiniteClip(stack)) {
            CGRect recorded;
            if (!rectangularClip(api,stack,&recorded)) {
                failure=@"The recording requires nonrectangular clipping";*stop=true;return;
            }
            clip=CGRectIntersection(clip,recorded);
        }
        if (CGRectIsEmpty(clip)) return;
        CGPathRef path=rectangles?NULL:api.path(entry);
        CGColorRef color=api.color(entry);
        CGFloat alpha=api.alpha(entry);
        if ((!rectangles&&!path)||!color||!isfinite(alpha)||alpha<0||alpha>1) {
            failure=@"The recording has an invalid native fill";
            *stop=true;return;
        }
        CGAffineTransform transform=rectangles||api.pathInRecordingSpace?CGAffineTransformIdentity:api.transform(entry);
        CGPathRef outline=rectangles?copyRectangleOutline(api,entry):CGPathCreateCopyByTransformingPath(path,&transform);
        CGColorRef adjusted=CGColorCreateCopyWithAlpha(color,CGColorGetAlpha(color)*alpha);
        if (!outline||!adjusted) failure=@"Unable to retain native fill geometry";
        else if (!CGPathIsEmpty(outline)) {
            NFVectorPaint *paint=[[NFVectorPaint alloc] initWithOutline:outline color:adjusted clip:clip
                evenOdd:!rectangles&&mode==api.evenOddMode blend:operation==api.multiplyBlend?NFVectorBlendMultiply:NFVectorBlendNormal];
            if (paint) [paints addObject:paint];
            else failure=@"The recording has invalid vector geometry";
        }
        if (outline) CGPathRelease(outline);
        if (adjusted) CGColorRelease(adjusted);
        if (failure) *stop=true;
    }];
    if (!failure&&visited!=list.entryCount) failure=@"The recording was incomplete";
    if (reason) *reason=failure;
    return failure?nil:[paints copy];
}
