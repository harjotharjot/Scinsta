#import "NFVectorScene.h"
#include "NFBezierCore.hpp"
#import <simd/simd.h>
#include <cmath>
#include <limits>
#include <vector>

@implementation NFVectorPaint
- (instancetype)initWithOutline:(CGPathRef)outline color:(CGColorRef)color
                            clip:(CGRect)clip evenOdd:(BOOL)evenOdd blend:(NFVectorBlend)blend {
    if (!outline || CGPathIsEmpty(outline) || !color || blend>NFVectorBlendScreen ||
        (!CGRectIsNull(clip) && (CGRectIsEmpty(clip) || CGRectIsInfinite(clip)))) return nil;
    if ((self=[super init])) {
        _outline=CGPathCreateCopy(outline);
        _color=CGColorRetain(color);
        _clip=clip;
        _evenOdd=evenOdd;
        _blend=blend;
    }
    return self;
}

- (void)dealloc {
    if (_outline) CGPathRelease(_outline);
    if (_color) CGColorRelease(_color);
}
@end

namespace {
struct Curve { simd_float2 p0,p1,p2,p3; };
struct Primitive {
    simd_float4 color;
    simd_float2 extent;
    uint32_t firstBin,binCount,evenOdd;
};
struct VisiblePaint {
    simd_float4 rect,clip;
    simd_float2 origin;
    uint32_t primitive;
};
struct Camera { simd_float2 inverseScale,clipScale; };
struct Reference { CGRect bounds,clip; NFVectorBlend blend; };
static_assert(sizeof(Curve)==32 && sizeof(Primitive)==48 && sizeof(VisiblePaint)==48);
static_assert(sizeof(nf::Bin)==8 && sizeof(Camera)==16);

struct Contours {
    std::vector<nf::C> curves;
    nf::P origin{},start{},last{};
    bool open=false,valid=true;

    nf::P local(CGPoint point) const { return {point.x-origin.x,point.y-origin.y}; }

    void add(nf::C curve) {
        for (const auto &point:curve.p) {
            if (!std::isfinite(point.x)||!std::isfinite(point.y)||
                std::abs(point.x)>1e7||std::abs(point.y)>1e7) {
                valid=false;
                return;
            }
        }
        if (curves.size()>=32768) { valid=false; return; }
        nf::monotone(curve,curves);
    }

    void close() {
        if (!open) return;
        if (last.x!=start.x || last.y!=start.y) add(nf::line(last,start));
        last=start;
    }
};

static void visitElement(void *info,const CGPathElement *element) {
    auto &c=*static_cast<Contours *>(info);
    if (!c.valid) return;
    const CGPoint *p=element->points;
    switch (element->type) {
        case kCGPathElementMoveToPoint:
            c.close();c.start=c.last=c.local(p[0]);c.open=true;break;
        case kCGPathElementAddLineToPoint:
            c.add(nf::line(c.last,c.local(p[0])));c.last=c.local(p[0]);break;
        case kCGPathElementAddQuadCurveToPoint:
            c.add(nf::quadratic(c.last,c.local(p[0]),c.local(p[1])));c.last=c.local(p[1]);break;
        case kCGPathElementAddCurveToPoint:
            c.add({{c.last,c.local(p[0]),c.local(p[1]),c.local(p[2])}});c.last=c.local(p[2]);break;
        case kCGPathElementCloseSubpath:
            c.close();break;
    }
}

static BOOL finiteRect(CGRect rect) {
    return isfinite(rect.origin.x)&&isfinite(rect.origin.y)&&isfinite(rect.size.width)&&
           isfinite(rect.size.height)&&rect.size.width>0&&rect.size.height>0;
}

static BOOL convertColor(CGColorRef source,simd_float4 *output) {
    if (!source) return NO;
    CGColorSpaceRef sRGB=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!sRGB) return NO;
    CGColorRef converted=CGColorCreateCopyByMatchingToColorSpace(
        sRGB,kCGRenderingIntentRelativeColorimetric,source,NULL);
    CGColorSpaceRelease(sRGB);
    if (!converted || CGColorGetNumberOfComponents(converted)!=4) {
        if (converted) CGColorRelease(converted);
        return NO;
    }
    const CGFloat *c=CGColorGetComponents(converted);
    for (size_t i=0;i<4;i++) {
        if (!isfinite(c[i])) { CGColorRelease(converted);return NO; }
        (*output)[i]=(float)std::clamp(c[i],0.,1.);
    }
    CGColorRelease(converted);
    return YES;
}

static NSString *const shader=@R"metal(
#include <metal_stdlib>
using namespace metal;
struct Curve { float2 p0,p1,p2,p3; };
struct Bin { uint first,count; };
struct Primitive { float4 color; float2 extent; uint firstBin,binCount,evenOdd; };
struct VisiblePaint { float4 rect,clip; float2 origin; uint primitive; };
struct Camera { float2 inverseScale,clipScale; };
struct RasterPoint { float4 position [[position]]; uint index [[flat]]; };
vertex RasterPoint vectorVertex(uint vertexIndex [[vertex_id]],uint index [[instance_id]],
                                device const VisiblePaint *visible [[buffer(0)]],
                                constant Camera &camera [[buffer(1)]]) {
    constexpr float2 points[]={ {0,0},{1,0},{0,1},{0,1},{1,0},{1,1} };
    float2 pixel=mix(visible[index].rect.xy,visible[index].rect.zw,points[vertexIndex]);
    return {float4(pixel.x*camera.clipScale.x-1,1-pixel.y*camera.clipScale.y,0,1),index};
}
inline float2 cubic(Curve c,float t) {
    float2 a=mix(c.p0,c.p1,t),b=mix(c.p1,c.p2,t),e=mix(c.p2,c.p3,t);
    return mix(mix(a,b,t),mix(b,e,t),t);
}
inline float crossingX(Curve c,float y) {
    bool upward=c.p3.y>c.p0.y;
    float a=0,b=1;
    for (uint i=0;i<22;i++) {
        float t=(a+b)*.5;
        if ((cubic(c,t).y>y)==upward) b=t;
        else a=t;
    }
    return cubic(c,(a+b)*.5).x;
}
inline bool inside(int winding,bool evenOdd) {
    return evenOdd?((abs(winding)&1)!=0):winding!=0;
}
// Certify constant winding over the entire clipped pixel, not just its
// center. Any uncertain boundary or partial-height crossing takes the
// existing four-row coverage path unchanged.
inline bool constantCoverage(float2 low,float2 high,bool evenOdd,Bin bin,
                             device const Curve *curves,device const uint *indices,
                             thread float &coverage) {
    int winding=0;
    for (uint i=0;i<bin.count;i++) {
        Curve c=curves[indices[bin.first+i]];
        float minY=min(c.p0.y,c.p3.y),maxY=max(c.p0.y,c.p3.y);
        if (maxY<=low.y||minY>=high.y) continue;
        float left=min(min(c.p0.x,c.p1.x),min(c.p2.x,c.p3.x));
        float right=max(max(c.p0.x,c.p1.x),max(c.p2.x,c.p3.x));
        if (right<=low.x) continue;
        if (left<high.x||minY>low.y||maxY<high.y) return false;
        winding+=c.p3.y>c.p0.y?1:-1;
    }
    coverage=inside(winding,evenOdd)?1.f:0.f;
    return true;
}
inline float rowCoverage(float low,float high,float y,bool evenOdd,Bin bin,
                         device const Curve *curves,device const uint *indices) {
    constexpr uint limit=12;
    float positions[limit];
    int directions[limit];
    uint count=0;
    int winding=0,sampleA=0,sampleB=0;
    float a=mix(low,high,.25),b=mix(low,high,.75);
    for (uint i=0;i<bin.count;i++) {
        Curve c=curves[indices[bin.first+i]];
        if (y<min(c.p0.y,c.p3.y)||y>=max(c.p0.y,c.p3.y)) continue;
        int direction=c.p3.y>c.p0.y?1:-1;
        float left=min(min(c.p0.x,c.p1.x),min(c.p2.x,c.p3.x));
        float right=max(max(c.p0.x,c.p1.x),max(c.p2.x,c.p3.x));
        if (right<=low) continue;
        float x=left>=high?high:(left==right?left:crossingX(c,y));
        sampleA+=x>a?direction:0;
        sampleB+=x>b?direction:0;
        if (x>=high) {
            winding+=direction;
        } else if (x>low && count<=limit) {
            if (count==limit) { count++;continue; }
            uint at=count++;
            while (at>0 && positions[at-1]<x) {
                positions[at]=positions[at-1];
                directions[at]=directions[at-1];
                at--;
            }
            positions[at]=x;
            directions[at]=direction;
        }
    }
    if (count>limit) return (high-low)*.5*(float(inside(sampleA,evenOdd))+float(inside(sampleB,evenOdd)));
    float end=high,covered=0;
    for (uint i=0;i<count;i++) {
        if (inside(winding,evenOdd)) covered+=end-positions[i];
        winding+=directions[i];
        end=positions[i];
    }
    return covered+(inside(winding,evenOdd)?end-low:0);
}
fragment float4 vectorFragment(RasterPoint point [[stage_in]],
                               device const VisiblePaint *visible [[buffer(0)]],
                               constant Camera &camera [[buffer(1)]],
                               device const Primitive *paints [[buffer(2)]],
                               device const Curve *curves [[buffer(3)]],
                               device const Bin *bins [[buffer(4)]],
                               device const uint *indices [[buffer(5)]]) {
    VisiblePaint instance=visible[point.index];
    Primitive paint=paints[instance.primitive];
    float2 sampleLow=max(point.position.xy-.5,instance.clip.xy);
    float2 sampleHigh=min(point.position.xy+.5,instance.clip.zw);
    if (paint.binCount==0) {
        // A rectangular fill covers exactly the overlap with this pixel.
        float2 extent=max(float2(0),sampleHigh-sampleLow);
        float alpha=paint.color.a*extent.x*extent.y;
        return float4(paint.color.rgb*alpha,alpha);
    }
    float2 low=(sampleLow-instance.origin)*camera.inverseScale;
    float2 high=(sampleHigh-instance.origin)*camera.inverseScale;
    low=max(low,float2(0));
    high=min(high,paint.extent);
    if (any(high<=low)) return float4(0);
#if NF_COVERAGE_FAST_PATH
    uint first=min(paint.binCount-1,uint(low.y/paint.extent.y*paint.binCount));
    uint last=min(paint.binCount-1,uint(high.y/paint.extent.y*paint.binCount));
    float uniformCoverage;
    if (first==last&&constantCoverage(low,high,paint.evenOdd!=0,bins[paint.firstBin+first],
                                      curves,indices,uniformCoverage)) {
        float2 extent=(high-low)/camera.inverseScale;
        float alpha=paint.color.a*clamp(uniformCoverage*extent.x*extent.y,0.f,1.f);
        return float4(paint.color.rgb*alpha,alpha);
    }
#endif
    float covered=0;
    for (uint s=0;s<4;s++) {
        float y=mix(low.y,high.y,(float(s)+.5)*.25);
        uint row=min(paint.binCount-1,uint(y/paint.extent.y*paint.binCount));
        Bin bin=bins[paint.firstBin+row];
        covered+=rowCoverage(low.x,high.x,y,paint.evenOdd!=0,bin,curves,indices);
    }
    float height=(high.y-low.y)/camera.inverseScale.y;
    float alpha=paint.color.a*clamp(covered*.25*height/camera.inverseScale.x,0.,1.);
    return float4(paint.color.rgb*alpha,alpha);
}
)metal";

static id<MTLRenderPipelineState> makePipeline(id<MTLDevice> device,id<MTLLibrary> library,
                                               NFVectorBlend blend,NSError **error) {
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.vertexFunction=[library newFunctionWithName:@"vectorVertex"];
    d.fragmentFunction=[library newFunctionWithName:@"vectorFragment"];
    MTLRenderPipelineColorAttachmentDescriptor *attachment=d.colorAttachments[0];
    attachment.pixelFormat=MTLPixelFormatBGRA8Unorm;
    attachment.blendingEnabled=YES;
    attachment.sourceRGBBlendFactor=blend==NFVectorBlendMultiply?MTLBlendFactorDestinationColor:MTLBlendFactorOne;
    // The fragment emits premultiplied color. Screen on the opaque page is
    // source + destination * (1 - source), with coverage included in source.
    attachment.destinationRGBBlendFactor=blend==NFVectorBlendScreen?
        MTLBlendFactorOneMinusSourceColor:MTLBlendFactorOneMinusSourceAlpha;
    attachment.sourceAlphaBlendFactor=MTLBlendFactorOne;
    attachment.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    return [device newRenderPipelineStateWithDescriptor:d error:error];
}
}

@interface NFVectorPipelines : NSObject
@property(nonatomic,copy) NSArray<id<MTLRenderPipelineState>> *states;
@end
@implementation NFVectorPipelines
@end

static NFVectorPipelines *devicePipelines(id<MTLDevice> device,NSError **error) {
    static NSMapTable<id<MTLDevice>,NFVectorPipelines *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        cache=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                  valueOptions:NSPointerFunctionsStrongMemory];
    });
    @synchronized (cache) {
        NFVectorPipelines *cached=[cache objectForKey:device];
        if (cached) return cached;
        BOOL fastPath=YES;
#if defined(NF_COVERAGE_AB_TEST) && NF_COVERAGE_AB_TEST
        // Only the standalone test binary reads this option. Each variant
        // runs in a fresh process so the pipeline cache cannot mix them.
        fastPath=![[NSProcessInfo.processInfo.environment objectForKey:@"NF_COVERAGE_FAST_PATH"] isEqualToString:@"0"];
#endif
        NSString *source=[NSString stringWithFormat:@"#define NF_COVERAGE_FAST_PATH %d\n%@",fastPath?1:0,shader];
        id<MTLLibrary> library=[device newLibraryWithSource:source options:nil error:error];
        if (!library) return nil;
        NFVectorPipelines *compiled=[NFVectorPipelines new];
        NSMutableArray<id<MTLRenderPipelineState>> *states=[NSMutableArray array];
        for (NSUInteger blend=NFVectorBlendNormal;blend<=NFVectorBlendScreen;blend++) {
            id<MTLRenderPipelineState> state=makePipeline(device,library,(NFVectorBlend)blend,error);
            if (!state) return nil;
            [states addObject:state];
        }
        compiled.states=states;
        [cache setObject:compiled forKey:device];
        return compiled;
    }
}

@implementation NFVectorScene {
    id<MTLDevice> _device;
    NFVectorPipelines *_pipelines;
    id<MTLBuffer> _primitives,_curves,_bins,_indices;
    std::vector<Reference> _references;
    MTLClearColor _background;
    NSArray<NFVectorScene *> *_chunks;
    CGRect _coverage;
}

// Cache immutable geometry blocks, not pixels. Complete blocks survive edits.
static NSCache *geometryBlocks(id<MTLDevice> device) {
    static NSMapTable *devices; static dispatch_once_t once;
    dispatch_once(&once, ^{ devices=[NSMapTable weakToStrongObjectsMapTable]; });
    @synchronized(devices) {
        NSCache *cache=[devices objectForKey:device];
        if (!cache) { cache=[NSCache new]; cache.totalCostLimit=96*1024*1024; cache.countLimit=512; [devices setObject:cache forKey:device]; }
        return cache;
    }
}

- (instancetype)initWithDevice:(id<MTLDevice>)device paints:(NSArray<NFVectorPaint *> *)paints
                      background:(CGColorRef)background error:(NSError **)error {
    if (!(self=[super init]) || !device || paints.count>16000) return nil;
    simd_float4 clear;
    if (!convertColor(background,&clear)||clear.a!=1) return nil;
    _background=MTLClearColorMake(clear.r,clear.g,clear.b,1);
    _device=device;
    _coverage=CGRectNull;
    // Preserve paint order and compositing; never rescale a cached bitmap.
    const NSUInteger blockSize=64;
    if (paints.count>blockSize) {
        NSMutableArray *parts=[NSMutableArray array];
        NSCache *cache=geometryBlocks(device);
        for(NSUInteger i=0;i<paints.count;i+=blockSize) {
            NSUInteger n=MIN(blockSize,paints.count-i);
            NSArray *part=[paints subarrayWithRange:NSMakeRange(i,n)];
            // Background is part of the key: the first block may clear the target.
            NSArray *key=@[part,@(clear.r),@(clear.g),@(clear.b)];
            NFVectorScene *chunk=n==blockSize?[cache objectForKey:key]:nil;
            if (!chunk) {
                chunk=[[NFVectorScene alloc] initWithDevice:device paints:part background:background error:error];
                if (!chunk) return nil;
                if(n==blockSize) [cache setObject:chunk forKey:key cost:chunk.residentGeometryBytes];
            }
            [parts addObject:chunk]; _coverage=CGRectUnion(_coverage,chunk->_coverage);
        }
        _chunks=[parts copy];return self;
    }
    std::vector<Primitive> primitives;
    std::vector<Curve> curves;
    std::vector<nf::Bin> bins;
    std::vector<uint32_t> indices;
    for (NFVectorPaint *paint in paints) {
        CGRect bounds=CGPathGetBoundingBox(paint.outline);
        if (!finiteRect(bounds)) return nil;
        CGRect clip=CGRectIsNull(paint.clip)?bounds:CGRectIntersection(paint.clip,bounds);
        if (CGRectIsEmpty(clip)) continue;
        _coverage=CGRectUnion(_coverage,clip);
        simd_float4 color;
        if (!convertColor(paint.color,&color)) return nil;
        if (CGPathIsRect(paint.outline,NULL)) {
            primitives.push_back({color,{(float)bounds.size.width,(float)bounds.size.height},0,0,0});
            _references.push_back({bounds,clip,paint.blend});
            continue;
        }
        Contours geometry;
        geometry.origin={bounds.origin.x,bounds.origin.y};
        CGPathApply(paint.outline,&geometry,visitElement);
        geometry.close();
        if (!geometry.valid || geometry.curves.empty()) return nil;
        nf::Bins local;
        uint32_t count=(uint32_t)std::clamp<size_t>(geometry.curves.size()/8,4,128);
        double maxY=std::nextafter(bounds.size.height,std::numeric_limits<double>::infinity());
        if (!nf::buildBins(geometry.curves,-1e-10,maxY,count,1000000,local)) return nil;
        if (curves.size()+geometry.curves.size()>750000 || indices.size()+local.indices.size()>7000000)
            return nil;
        uint32_t firstCurve=(uint32_t)curves.size(),firstBin=(uint32_t)bins.size();
        for (const auto &c:geometry.curves)
            curves.push_back({{(float)c.p[0].x,(float)c.p[0].y},{(float)c.p[1].x,(float)c.p[1].y},
                              {(float)c.p[2].x,(float)c.p[2].y},{(float)c.p[3].x,(float)c.p[3].y}});
        for (auto b:local.bins) bins.push_back({b.first+(uint32_t)indices.size(),b.count});
        for (auto i:local.indices) indices.push_back(firstCurve+i);
        primitives.push_back({color,{(float)bounds.size.width,(float)bounds.size.height},
                              firstBin,count,(uint32_t)paint.evenOdd});
        _references.push_back({bounds,clip,paint.blend});
    }
    if (primitives.empty()) return self;
    if (indices.empty()) {
        if (!curves.empty()) return nil;
        // Metal still requires bound buffers for the fragment arguments of
        // the curve branch when every primitive is a rectangle.
        curves.emplace_back();
        bins.emplace_back();
        indices.push_back(0);
    }
    _primitives=[device newBufferWithBytes:primitives.data() length:primitives.size()*sizeof(Primitive) options:MTLResourceStorageModeShared];
    _curves=[device newBufferWithBytes:curves.data() length:curves.size()*sizeof(Curve) options:MTLResourceStorageModeShared];
    _bins=[device newBufferWithBytes:bins.data() length:bins.size()*sizeof(nf::Bin) options:MTLResourceStorageModeShared];
    _indices=[device newBufferWithBytes:indices.data() length:indices.size()*sizeof(uint32_t) options:MTLResourceStorageModeShared];
    if (!_primitives || !_curves || !_bins || !_indices) return nil;
    _pipelines=devicePipelines(device,error);
    return _pipelines?self:nil;
}

- (NSUInteger)residentGeometryBytes {
    NSUInteger bytes=_primitives.length+_curves.length+_bins.length+_indices.length;
    for(NFVectorScene *chunk in _chunks) bytes+=chunk.residentGeometryBytes;
    return bytes;
}

- (BOOL)encodeViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
          commandBuffer:(id<MTLCommandBuffer>)commands {
    return [self encodeViewport:viewport texture:texture commandBuffer:commands loadBackground:NO];
}

- (BOOL)encodeViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
          commandBuffer:(id<MTLCommandBuffer>)commands loadBackground:(BOOL)loadBackground {
    if (!finiteRect(viewport) || !texture || !commands || texture.device!=_device ||
        commands.device!=_device || texture.pixelFormat!=MTLPixelFormatBGRA8Unorm ||
        texture.sampleCount!=1 || !(texture.usage&MTLTextureUsageRenderTarget)) return NO;
    double sx=texture.width/viewport.size.width,sy=texture.height/viewport.size.height;
    if (!isfinite(sx)||!isfinite(sy)||sx>1e5||sy>1e5) return NO;
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=texture;
    pass.colorAttachments[0].loadAction=loadBackground?MTLLoadActionLoad:MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=_background;
    id<MTLRenderCommandEncoder> encoder=[commands renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    BOOL ok=[self encodePaintsForViewport:viewport texture:texture encoder:encoder];
    [encoder endEncoding];
    return ok;
}

- (BOOL)encodePaintsForViewport:(CGRect)viewport texture:(id<MTLTexture>)texture
                       encoder:(id<MTLRenderCommandEncoder>)encoder {
    double sx=texture.width/viewport.size.width,sy=texture.height/viewport.size.height;
    if (_chunks) {
        CGRect expanded=CGRectInset(viewport,-1/sx,-1/sy);
        for(NFVectorScene *chunk in _chunks) {
            if (!CGRectIntersectsRect(chunk->_coverage,expanded)) continue;
            if (![chunk encodePaintsForViewport:viewport texture:texture encoder:encoder]) return NO;
        }
        return YES;
    }
    Camera camera={{(float)(1/sx),(float)(1/sy)},{(float)(2./texture.width),(float)(2./texture.height)}};
    std::vector<VisiblePaint> visible;
    std::vector<std::pair<uint32_t,NFVectorBlend>> groups;
    CGRect expanded=CGRectInset(viewport,-1/sx,-1/sy);
    for (size_t i=0;i<_references.size();i++) {
        const auto &p=_references[i];
        CGRect onScreen=CGRectIntersection(p.clip,expanded);
        if (CGRectIsEmpty(onScreen)) continue;
        if (groups.empty()||groups.back().second!=p.blend)
            groups.push_back({(uint32_t)visible.size(),p.blend});
        double left=(CGRectGetMinX(onScreen)-viewport.origin.x)*sx;
        double top=(CGRectGetMinY(onScreen)-viewport.origin.y)*sy;
        double right=(CGRectGetMaxX(onScreen)-viewport.origin.x)*sx;
        double bottom=(CGRectGetMaxY(onScreen)-viewport.origin.y)*sy;
        visible.push_back({{(float)std::max(0.,std::floor(left)),(float)std::max(0.,std::floor(top)),
                            (float)std::min<double>(texture.width,std::ceil(right)),(float)std::min<double>(texture.height,std::ceil(bottom))},
                           {(float)left,(float)top,(float)right,(float)bottom},
                           {(float)((p.bounds.origin.x-viewport.origin.x)*sx),
                            (float)((p.bounds.origin.y-viewport.origin.y)*sy)},(uint32_t)i});
    }

    id<MTLBuffer> encoded=nil;
    if (!visible.empty()) {
        encoded=[_device newBufferWithBytes:visible.data() length:visible.size()*sizeof(VisiblePaint) options:MTLResourceStorageModeShared];
        if (!encoded) return NO;
    }
    if (encoded) {
        [encoder setVertexBuffer:encoded offset:0 atIndex:0];
        [encoder setVertexBytes:&camera length:sizeof(camera) atIndex:1];
        [encoder setFragmentBuffer:encoded offset:0 atIndex:0];
        [encoder setFragmentBytes:&camera length:sizeof(camera) atIndex:1];
        [encoder setFragmentBuffer:_primitives offset:0 atIndex:2];
        [encoder setFragmentBuffer:_curves offset:0 atIndex:3];
        [encoder setFragmentBuffer:_bins offset:0 atIndex:4];
        [encoder setFragmentBuffer:_indices offset:0 atIndex:5];
        for (size_t i=0;i<groups.size();i++) {
            NSUInteger first=groups[i].first,last=i+1<groups.size()?groups[i+1].first:visible.size();
            [encoder setRenderPipelineState:_pipelines.states[groups[i].second]];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:last-first baseInstance:first];
        }
    }
    return YES;
}
@end
