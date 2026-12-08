#import "NFStrokeGPU.h"
#include "NFBezierCore.hpp"
#import <simd/simd.h>
#include <vector>
#include <cmath>
#include <limits>
#include <cstddef>

struct GPUCurve{simd_float2 p0,p1,p2,p3;};
struct GPUUniform{simd_float4 rect;simd_float4 camera;simd_float4 color;simd_float4 scale;simd_uint4 counts;};
static_assert(sizeof(GPUCurve)==32,"GPU curve ABI");
static_assert(sizeof(nf::Bin)==8,"GPU bin ABI");
static_assert(sizeof(GPUUniform)==80,"GPU uniform ABI");

static NSString * const shader=@
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct Curve {float2 p0,p1,p2,p3;};\n"
"struct Bin {uint first,count;};\n"
"struct U {float4 rect,camera,color,scale;uint4 counts;};\n"
"struct V {float4 position [[position]];};\n"
"vertex V strokeVertex(uint id [[vertex_id]],constant U&u [[buffer(0)]]) {\n"
"  constexpr float2 c[6]={float2(0,0),float2(1,0),float2(0,1),float2(0,1),float2(1,0),float2(1,1)};\n"
"  float2 p=mix(u.rect.xy,u.rect.zw,c[id]); V v;v.position=float4(p.x*u.scale.z-1,1-p.y*u.scale.w,0,1);return v;\n"
"}\n"
"inline float2 cubic(const Curve c,float t){float2 a=mix(c.p0,c.p1,t),b=mix(c.p1,c.p2,t),d=mix(c.p2,c.p3,t);return mix(mix(a,b,t),mix(b,d,t),t);}\n"
"inline int crossY(const Curve c,float2 p){\n"
" float lo=min(c.p0.y,c.p3.y),hi=max(c.p0.y,c.p3.y);if(p.y<lo||p.y>=hi||lo==hi)return 0;\n"
" float lx=min(min(c.p0.x,c.p1.x),min(c.p2.x,c.p3.x)),hx=max(max(c.p0.x,c.p1.x),max(c.p2.x,c.p3.x));\n"
" bool up=c.p3.y>c.p0.y;int sign=up?1:-1;if(p.x>=hx)return 0;if(p.x<lx)return sign;\n"
" float a=0,b=1;for(uint i=0;i<22;i++){float t=(a+b)*0.5f; if((cubic(c,t).y>p.y)==up)b=t;else a=t;}\n"
" return cubic(c,(a+b)*0.5f).x>p.x?sign:0;\n"
"}\n"
"fragment float4 strokeCurveFragment(V v [[stage_in]],constant U&u [[buffer(0)]],const device Curve*cs [[buffer(1)]],const device Bin*bs [[buffer(2)]],const device uint*idx [[buffer(3)]]) {\n"
" constexpr float2 offsets[4]={float2(-0.25,-0.25),float2(0.25,-0.25),float2(-0.25,0.25),float2(0.25,0.25)};\n"
" float cov=0;for(uint k=0;k<4;k++){float2 p=(v.position.xy+offsets[k]-u.camera.xy)*u.scale.xy;\n"
" if(p.y<0||p.y>=u.camera.w)continue;uint row=min(u.counts.x-1,uint(p.y/u.camera.w*float(u.counts.x)));\n"
" Bin b=bs[row];int wind=0;for(uint j=0;j<b.count;j++)wind+=crossY(cs[idx[b.first+j]],p);\n"
" cov+=u.counts.y!=0?float((abs(wind)&1)!=0):float(wind!=0);}\n"
" float a=u.color.a*cov*0.25f;return float4(u.color.rgb*a,a);\n"
"}\n";

namespace {
struct PathCollector{
 std::vector<nf::C> curves;
 nf::P origin{},start{},last{};
 bool have=false,valid=true;
 void push(nf::C c){
  for(auto &p:c.p)if(!std::isfinite(p.x)||!std::isfinite(p.y)||std::abs(p.x)>1e7||std::abs(p.y)>1e7){valid=false;return;}
  if(curves.size()>=65536){valid=false;return;}
  nf::monotone(c,curves);
 }
 nf::P local(CGPoint p){return {p.x-origin.x,p.y-origin.y};}
 void finish(){if(have){push(nf::line(last,start));have=false;}}
};
static void pathElement(void *info,const CGPathElement *e){
 auto&c=*static_cast<PathCollector*>(info);if(!c.valid)return;
 switch(e->type){
 case kCGPathElementMoveToPoint:c.finish();c.start=c.last=c.local(e->points[0]);c.have=true;break;
 case kCGPathElementAddLineToPoint:if(!c.have){c.valid=false;break;}c.push(nf::line(c.last,c.local(e->points[0])));c.last=c.local(e->points[0]);break;
 case kCGPathElementAddQuadCurveToPoint:if(!c.have){c.valid=false;break;}c.push(nf::quadratic(c.last,c.local(e->points[0]),c.local(e->points[1])));c.last=c.local(e->points[1]);break;
 case kCGPathElementAddCurveToPoint:if(!c.have){c.valid=false;break;}c.push({{c.last,c.local(e->points[0]),c.local(e->points[1]),c.local(e->points[2])}});c.last=c.local(e->points[2]);break;
 case kCGPathElementCloseSubpath:if(c.have){c.push(nf::line(c.last,c.start));c.last=c.start;}break;
 }
}
}

@interface NFStrokeGPUEntry : NSObject
@property(nonatomic) CGPathRef path;
@property(nonatomic) CGRect bounds;
@property(nonatomic) simd_float4 color;
@property(nonatomic) BOOL evenOdd;
@property(nonatomic) NSUInteger binCount, bytes;
@property(nonatomic,strong) id<MTLBuffer> curves,bins,indices;
@end
@implementation NFStrokeGPUEntry
-(void)dealloc{if(_path)CGPathRelease(_path);}
@end
@interface NFStrokeGPU ()
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) id<MTLRenderPipelineState> pipeline;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NFStrokeGPUEntry *> *entries;
@property(nonatomic,readwrite) NSUInteger residentBytes,rebuildCount;
@end
@implementation NFStrokeGPU
-(instancetype)initWithDevice:(id<MTLDevice>)device pixelFormat:(MTLPixelFormat)format error:(NSError **)error{
 if(!device)return nil;
 if((self=[super init])){
  _device=device;_entries=[NSMutableDictionary dictionary];
  MTLCompileOptions *opt=[MTLCompileOptions new];opt.fastMathEnabled=NO;
  id<MTLLibrary> lib=[device newLibraryWithSource:shader options:opt error:error];if(!lib)return nil;
  MTLRenderPipelineDescriptor *desc=[MTLRenderPipelineDescriptor new];
  desc.vertexFunction=[lib newFunctionWithName:@"strokeVertex"];desc.fragmentFunction=[lib newFunctionWithName:@"strokeCurveFragment"];
  desc.colorAttachments[0].pixelFormat=format;desc.sampleCount=1;
  desc.colorAttachments[0].blendingEnabled=YES;
  desc.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorOne;
  desc.colorAttachments[0].destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
  desc.colorAttachments[0].sourceAlphaBlendFactor=MTLBlendFactorOne;
  desc.colorAttachments[0].destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
  _pipeline=[device newRenderPipelineStateWithDescriptor:desc error:error];if(!_pipeline)return nil;
 }
 return self;
}
-(BOOL)stageOutline:(CGPathRef)path key:(NSString *)key red:(double)r green:(double)g blue:(double)b alpha:(double)a evenOdd:(BOOL)evenOdd{
 if(!path||!key.length||CGPathIsEmpty(path)||!std::isfinite(r)||!std::isfinite(g)||!std::isfinite(b)||!std::isfinite(a)||r<0||r>1||g<0||g>1||b<0||b>1||a<0||a>1)return NO;
 simd_float4 color={(float)r,(float)g,(float)b,(float)a};
 NFStrokeGPUEntry *prior=_entries[key];
 if(prior&&CGPathEqualToPath(prior.path,path)){prior.color=color;prior.evenOdd=evenOdd;return YES;}
 CGRect bounds=CGPathGetBoundingBox(path);
 if(CGRectIsNull(bounds)||CGRectIsInfinite(bounds)||bounds.size.width<=0||bounds.size.height<=0||bounds.size.width>1e7||bounds.size.height>1e7)return NO;
 PathCollector c;c.origin={bounds.origin.x,bounds.origin.y};CGPathApply(path,&c,pathElement);c.finish();
 if(!c.valid||c.curves.empty()||c.curves.size()>65536)return NO;
 // Use an origin local to each outline; camera-relative transforms are
 // computed in double on CPU, so high zoom does not subtract large floats.
 // Bins include neighboring rows and are independent of camera scale.
 nf::Bins bins;uint32_t n=(uint32_t)std::min<size_t>(128,std::max<size_t>(4,c.curves.size()/8));
 // Allow one ulp of conservative outward slack for de Casteljau rounding.
 double high=std::nextafter(bounds.size.height,std::numeric_limits<double>::infinity());
 if(!nf::buildBins(c.curves,-1e-10,high,n,1000000,bins)||bins.indices.empty())return NO;
 std::vector<GPUCurve> gcurves;gcurves.reserve(c.curves.size());
 for(const auto&v:c.curves)gcurves.push_back({{(float)v.p[0].x,(float)v.p[0].y},{(float)v.p[1].x,(float)v.p[1].y},{(float)v.p[2].x,(float)v.p[2].y},{(float)v.p[3].x,(float)v.p[3].y}});
 NSUInteger bytes=gcurves.size()*sizeof(GPUCurve)+bins.bins.size()*sizeof(nf::Bin)+bins.indices.size()*sizeof(uint32_t);
 constexpr NSUInteger budget=64u*1024u*1024u;
 if(bytes>budget||_residentBytes-(prior?prior.bytes:0)>budget-bytes)return NO;
 NFStrokeGPUEntry *e=[NFStrokeGPUEntry new];e.path=CGPathCreateCopy(path);e.bounds=bounds;e.color=color;e.evenOdd=evenOdd;e.binCount=n;e.bytes=bytes;
 e.curves=[_device newBufferWithBytes:gcurves.data() length:gcurves.size()*sizeof(GPUCurve) options:MTLResourceStorageModeShared];
 e.bins=[_device newBufferWithBytes:bins.bins.data() length:bins.bins.size()*sizeof(nf::Bin) options:MTLResourceStorageModeShared];
 e.indices=[_device newBufferWithBytes:bins.indices.data() length:bins.indices.size()*sizeof(uint32_t) options:MTLResourceStorageModeShared];
 if(!e.curves||!e.bins||!e.indices||!e.path)return NO;
 _residentBytes=_residentBytes-(prior?prior.bytes:0)+bytes;_entries[key]=e;_rebuildCount++;return YES;
}
-(void)removeKey:(NSString *)key{NFStrokeGPUEntry *e=_entries[key];if(e){_residentBytes-=e.bytes;[_entries removeObjectForKey:key];}}
-(void)removeAll{[_entries removeAllObjects];_residentBytes=0;}
-(BOOL)encodeKeys:(NSArray<NSString *> *)keys encoder:(id<MTLRenderCommandEncoder>)encoder viewport:(CGRect)modelRect pixelWidth:(NSUInteger)width pixelHeight:(NSUInteger)height{
 if(!encoder||!width||!height||width>16384||height>16384||!std::isfinite(modelRect.origin.x)||!std::isfinite(modelRect.origin.y)||!std::isfinite(modelRect.size.width)||!std::isfinite(modelRect.size.height)||modelRect.size.width<=0||modelRect.size.height<=0)return NO;
 double sx=width/modelRect.size.width,sy=height/modelRect.size.height;if(!std::isfinite(sx)||!std::isfinite(sy)||sx>1e5||sy>1e5)return NO;
 // Validate all keys before encoding any drawing, avoiding partial scenes.
 for(NSString *key in keys)if(!_entries[key])return NO;
 [encoder setRenderPipelineState:_pipeline];[encoder setCullMode:MTLCullModeNone];
 for(NSString *key in keys){
  NFStrokeGPUEntry *e=_entries[key];CGRect b=e.bounds;
  if(!CGRectIntersectsRect(CGRectInset(modelRect,-1/sx,-1/sy),b))continue;
  double x=(b.origin.x-modelRect.origin.x)*sx,y=(b.origin.y-modelRect.origin.y)*sy;
  double x2=x+b.size.width*sx,y2=y+b.size.height*sy;
  GPUUniform u={{(float)std::max(0.,x-1),(float)std::max(0.,y-1),(float)std::min((double)width,x2+1),(float)std::min((double)height,y2+1)},
   {(float)x,(float)y,(float)b.size.width,(float)b.size.height},e.color,
   {(float)(1/sx),(float)(1/sy),(float)(2./width),(float)(2./height)},
   {(uint32_t)e.binCount,(uint32_t)e.evenOdd,0,0}};
  [encoder setVertexBytes:&u length:sizeof(u) atIndex:0];[encoder setFragmentBytes:&u length:sizeof(u) atIndex:0];
  [encoder setFragmentBuffer:e.curves offset:0 atIndex:1];[encoder setFragmentBuffer:e.bins offset:0 atIndex:2];[encoder setFragmentBuffer:e.indices offset:0 atIndex:3];
  [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
 }
 return YES;
}
@end
