#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <simd/simd.h>
#import <math.h>

// Opt-in native vector replay experiment. No document mutation or visible
// page replacement. PDF text, images, clipping and blend modes are audited,
// not silently treated as supported drawing operations.
@interface NFPathSample:NSObject
@property(nonatomic) CGPathRef path;
@property(nonatomic) BOOL evenOdd;
@property(nonatomic) NSUInteger curves;
@end
@implementation NFPathSample
-(void)dealloc{if(_path)CGPathRelease(_path);}
@end
@interface NFVectorAudit:NSObject
@property(nonatomic) CGMutablePathRef path;
@property(nonatomic) CGAffineTransform transform;
@property(nonatomic,strong) NSMutableArray<NSValue *> *stack;
@property(nonatomic,strong) NSMutableArray<NFPathSample *> *samples;
@property(nonatomic) NSUInteger fills,strokes,curves,lines,forms,images,text,clips,graphics,unknown,depth,ops;
@property(nonatomic) BOOL scanOK,truncated;
@end
@implementation NFVectorAudit
-(instancetype)init{if((self=[super init])){_path=CGPathCreateMutable();_transform=CGAffineTransformIdentity;_stack=[NSMutableArray array];_samples=[NSMutableArray array];_scanOK=YES;}return self;}
-(void)dealloc{if(_path)CGPathRelease(_path);}
@end
static NFVectorAudit *nfAudit(void *p){return (__bridge NFVectorAudit *)p;}
static void clearPath(NFVectorAudit *a){if(a.path)CGPathRelease(a.path);a.path=CGPathCreateMutable();}
static BOOL operands(CGPDFScannerRef s,CGPDFReal *v,unsigned n){
  for(unsigned i=n;i>0;i--)if(!CGPDFScannerPopNumber(s,&v[i-1])||!isfinite(v[i-1]))return NO;
  return YES;
}
static CGPoint pt(NFVectorAudit *a,double x,double y){return CGPointApplyAffineTransform(CGPointMake(x,y),a.transform);}
static void addMove(CGPDFScannerRef s,void *p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[2];if(!operands(s,v,2)){a.scanOK=NO;return;}CGPoint q=pt(a,v[0],v[1]);CGPathMoveToPoint(a.path,NULL,q.x,q.y);}
static void addLine(CGPDFScannerRef s,void *p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[2];if(!operands(s,v,2)){a.scanOK=NO;return;}CGPoint q=pt(a,v[0],v[1]);CGPathAddLineToPoint(a.path,NULL,q.x,q.y);a.lines++;}
static void addCubic(CGPDFScannerRef s,void *p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[6];if(!operands(s,v,6)){a.scanOK=NO;return;}CGPoint x=pt(a,v[0],v[1]),y=pt(a,v[2],v[3]),z=pt(a,v[4],v[5]);CGPathAddCurveToPoint(a.path,NULL,x.x,x.y,y.x,y.y,z.x,z.y);a.curves++;}
static void addV(CGPDFScannerRef s,void *p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[4];if(!operands(s,v,4)){a.scanOK=NO;return;}CGPoint x=CGPathGetCurrentPoint(a.path),y=pt(a,v[0],v[1]),z=pt(a,v[2],v[3]);CGPathAddCurveToPoint(a.path,NULL,x.x,x.y,y.x,y.y,z.x,z.y);a.curves++;}
static void addY(CGPDFScannerRef s,void *p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[4];if(!operands(s,v,4)){a.scanOK=NO;return;}CGPoint x=pt(a,v[0],v[1]),z=pt(a,v[2],v[3]);CGPathAddCurveToPoint(a.path,NULL,x.x,x.y,z.x,z.y,z.x,z.y);a.curves++;}
static void closePath(CGPDFScannerRef s,void*p){(void)s;CGPathCloseSubpath(nfAudit(p).path);}
static void rectangle(CGPDFScannerRef s,void*p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[4];if(!operands(s,v,4)){a.scanOK=NO;return;}CGRect r=CGRectMake(v[0],v[1],v[2],v[3]);CGPathAddRect(a.path,&(CGAffineTransform){a.transform.a,a.transform.b,a.transform.c,a.transform.d,a.transform.tx,a.transform.ty},r);}
static void countCurves(void *p,const CGPathElement*e){if(e->type==kCGPathElementAddQuadCurveToPoint||e->type==kCGPathElementAddCurveToPoint)(*(NSUInteger*)p)++;}
static void filled(NFVectorAudit*a,BOOL eo,BOOL stroke){
  a.fills++;if(stroke)a.strokes++;
  if(!CGPathIsEmpty(a.path)){
    CGRect b=CGPathGetPathBoundingBox(a.path);NSUInteger c=0;CGPathApply(a.path,&c,countCurves);
    if(c&&isfinite(b.size.width)&&isfinite(b.size.height)&&b.size.width>0.001&&b.size.height>0.001){
      // Keep representative curved contours. A bounding-box path alone is
      // not assumed to be ink; the report identifies these as PDF fill paths.
      if(a.samples.count<12){
        NFPathSample *sample=[NFPathSample new];sample.path=CGPathCreateCopy(a.path);sample.evenOdd=eo;sample.curves=c;[a.samples addObject:sample];
      }
    }
  }
  clearPath(a);
}
static void fill(CGPDFScannerRef s,void*p){(void)s;filled(nfAudit(p),NO,NO);}
static void fillEO(CGPDFScannerRef s,void*p){(void)s;filled(nfAudit(p),YES,NO);}
static void both(CGPDFScannerRef s,void*p){(void)s;filled(nfAudit(p),NO,YES);}
static void bothEO(CGPDFScannerRef s,void*p){(void)s;filled(nfAudit(p),YES,YES);}
static void closeBoth(CGPDFScannerRef s,void*p){closePath(s,p);both(s,p);}
static void closeBothEO(CGPDFScannerRef s,void*p){closePath(s,p);bothEO(s,p);}
static void stroke(CGPDFScannerRef s,void*p){(void)s;NFVectorAudit*a=nfAudit(p);a.strokes++;clearPath(a);}
static void endPath(CGPDFScannerRef s,void*p){(void)s;clearPath(nfAudit(p));}
static void save(CGPDFScannerRef s,void*p){(void)s;NFVectorAudit*a=nfAudit(p);if(a.stack.count>=128){a.scanOK=NO;return;}[a.stack addObject:[NSValue valueWithCGAffineTransform:a.transform]];}
static void restore(CGPDFScannerRef s,void*p){(void)s;NFVectorAudit*a=nfAudit(p);if(!a.stack.count){a.scanOK=NO;return;}a.transform=a.stack.lastObject.CGAffineTransformValue;[a.stack removeLastObject];}
static void matrix(CGPDFScannerRef s,void*p){NFVectorAudit*a=nfAudit(p);CGPDFReal v[6];if(!operands(s,v,6)){a.scanOK=NO;return;}a.transform=CGAffineTransformConcat(CGAffineTransformMake(v[0],v[1],v[2],v[3],v[4],v[5]),a.transform);}
static void clip(CGPDFScannerRef s,void*p){(void)s;nfAudit(p).clips++;}
static void drain(CGPDFScannerRef s){CGPDFObjectRef obj;for(unsigned i=0;i<512&&CGPDFScannerPopObject(s,&obj);i++){}}
static void textOp(CGPDFScannerRef s,void*p){nfAudit(p).text++;drain(s);}
static void imageOp(CGPDFScannerRef s,void*p){nfAudit(p).images++;drain(s);}
static void graphicsOp(CGPDFScannerRef s,void*p){nfAudit(p).graphics++;drain(s);}
static void ignoreOp(CGPDFScannerRef s,void*p){(void)p;drain(s);}
static CGPDFOperatorTableRef table(void);
static void scanStream(CGPDFContentStreamRef stream,NFVectorAudit*a){
  CGPDFOperatorTableRef t=table();CGPDFScannerRef s=CGPDFScannerCreate(stream,t,(__bridge void*)a);
  if(!s||!CGPDFScannerScan(s))a.scanOK=NO;
  if(s)CGPDFScannerRelease(s);CGPDFOperatorTableRelease(t);
}
static void xobject(CGPDFScannerRef s,void*p){
  NFVectorAudit*a=nfAudit(p);const char *name=NULL;if(!CGPDFScannerPopName(s,&name)){a.scanOK=NO;return;}
  CGPDFContentStreamRef parent=CGPDFScannerGetContentStream(s);
  CGPDFObjectRef object=CGPDFContentStreamGetResource(parent,"XObject",name);
  CGPDFStreamRef stream=NULL;
  if(!object||!CGPDFObjectGetValue(object,kCGPDFObjectTypeStream,&stream)||!stream){a.unknown++;return;}
  CGPDFDictionaryRef dict=CGPDFStreamGetDictionary(stream);
  const char *sub=NULL;CGPDFDictionaryGetName(dict,"Subtype",&sub);
  if(!sub||strcmp(sub,"Form")){a.images++;return;}
  a.forms++;
  if(a.depth>=4||a.forms>64){a.truncated=YES;return;}
  CGPDFDictionaryRef resources=NULL;CGPDFDictionaryGetDictionary(dict,"Resources",&resources);
  CGPDFContentStreamRef child=CGPDFContentStreamCreateWithStream(stream,resources,parent);
  if(!child){a.scanOK=NO;return;}
  CGAffineTransform old=a.transform;NSMutableArray*stack=a.stack;CGMutablePathRef oldPath=a.path;
  a.path=CGPathCreateMutable();a.stack=[NSMutableArray array];
  CGPDFArrayRef ar=NULL;CGPDFReal v[6];
  if(CGPDFDictionaryGetArray(dict,"Matrix",&ar)&&CGPDFArrayGetCount(ar)==6){
    BOOL ok=YES;for(unsigned i=0;i<6;i++)ok=ok&&CGPDFArrayGetNumber(ar,i,&v[i]);
    if(ok)a.transform=CGAffineTransformConcat(CGAffineTransformMake(v[0],v[1],v[2],v[3],v[4],v[5]),old);
  }
  a.depth++;scanStream(child,a);a.depth--;
  CGPDFContentStreamRelease(child);CGPathRelease(a.path);a.path=oldPath;a.stack=stack;a.transform=old;
}
static CGPDFOperatorTableRef table(void){
  CGPDFOperatorTableRef t=CGPDFOperatorTableCreate();
#define OP(n,f) CGPDFOperatorTableSetCallback(t,n,f)
  OP("m",addMove);OP("l",addLine);OP("c",addCubic);OP("v",addV);OP("y",addY);OP("h",closePath);OP("re",rectangle);
  OP("f",fill);OP("F",fill);OP("f*",fillEO);OP("B",both);OP("B*",bothEO);OP("b",closeBoth);OP("b*",closeBothEO);
  OP("S",stroke);OP("s",stroke);OP("n",endPath);OP("q",save);OP("Q",restore);OP("cm",matrix);
  OP("W",clip);OP("W*",clip);OP("Do",xobject);OP("BI",imageOp);OP("ID",imageOp);OP("EI",imageOp);
  const char *text[]={"BT","ET","Tc","Tw","Tz","TL","Tf","Tr","Ts","Td","TD","Tm","T*","Tj","TJ","'","\""};
  for(unsigned i=0;i<sizeof(text)/sizeof(*text);i++)OP(text[i],textOp);
  const char *g[]={"gs","sh","w","J","j","M","d","ri","i","CS","cs","SC","SCN","sc","scn","G","g","RG","rg","K","k"};
  for(unsigned i=0;i<sizeof(g)/sizeof(*g);i++)OP(g[i],graphicsOp);
  const char *misc[]={"MP","DP","BMC","BDC","EMC","BX","EX","d0","d1"};
  for(unsigned i=0;i<sizeof(misc)/sizeof(*misc);i++)OP(misc[i],ignoreOp);
#undef OP
  return t;
}

// Model-space geometry. Adaptive subdivision happens ONCE at a tolerance
// appropriate for the maximum test scale; the same Metal buffer is reused.
typedef struct { __unsafe_unretained NSMutableData *vertices; CGPoint start,last; BOOL open,overflow; } Mesh;
static void edge(Mesh*m,CGPoint b){
  if(m->vertices.length>=sizeof(vector_float2)*90000){m->overflow=YES;return;}
  CGPoint a=m->last;vector_float2 q[3]={{0,0},{(float)a.x,(float)a.y},{(float)b.x,(float)b.y}};
  [m->vertices appendBytes:q length:sizeof(q)];m->last=b;
}
static CGPoint mid(CGPoint a,CGPoint b){return CGPointMake((a.x+b.x)*.5,(a.y+b.y)*.5);}
static double dist(CGPoint p,CGPoint a,CGPoint b){
  double x=b.x-a.x,y=b.y-a.y,len=x*x+y*y;
  if(len<1e-20)return hypot(p.x-a.x,p.y-a.y);
  double t=fmax(0,fmin(1,((p.x-a.x)*x+(p.y-a.y)*y)/len));return hypot(p.x-a.x-t*x,p.y-a.y-t*y);
}
static void cubic(Mesh*m,CGPoint a,CGPoint b,CGPoint c,CGPoint d,unsigned depth){
  if(m->overflow)return;
  if(depth>=15||fmax(dist(b,a,d),dist(c,a,d))<=1.0/4096.0){edge(m,d);return;}
  CGPoint ab=mid(a,b),bc=mid(b,c),cd=mid(c,d),abc=mid(ab,bc),bcd=mid(bc,cd),z=mid(abc,bcd);
  cubic(m,a,ab,abc,z,depth+1);cubic(m,z,bcd,cd,d,depth+1);
}
static void finishContour(Mesh*m){if(m->open){edge(m,m->start);m->open=NO;}}
static void pathElement(void*p,const CGPathElement*e){
  Mesh*m=p;if(m->overflow)return;
  const CGPoint*q=e->points;
  switch(e->type){
    case kCGPathElementMoveToPoint:finishContour(m);m->start=m->last=q[0];m->open=YES;break;
    case kCGPathElementAddLineToPoint:edge(m,q[0]);break;
    case kCGPathElementAddQuadCurveToPoint:{CGPoint a=m->last,b=CGPointMake(a.x+(q[0].x-a.x)*2/3,a.y+(q[0].y-a.y)*2/3),c=CGPointMake(q[1].x+(q[0].x-q[1].x)*2/3,q[1].y+(q[0].y-q[1].y)*2/3);cubic(m,a,b,c,q[1],0);break;}
    case kCGPathElementAddCurveToPoint:cubic(m,m->last,q[0],q[1],q[2],0);break;
    case kCGPathElementCloseSubpath:finishContour(m);break;
  }
}
@interface NFMetalPathEngine:NSObject
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) id<MTLCommandQueue> queue;
@property(nonatomic,strong) id<MTLRenderPipelineState> windingPipeline,coverPipeline;
@property(nonatomic,strong) id<MTLDepthStencilState> windingState,parityState,coverState;
@property(nonatomic) NSUInteger samples;
@end
@implementation NFMetalPathEngine
@end
static MTLStencilDescriptor *stencil(MTLCompareFunction compare,MTLStencilOperation op){
  MTLStencilDescriptor*d=[MTLStencilDescriptor new];d.stencilCompareFunction=compare;
  d.stencilFailureOperation=MTLStencilOperationKeep;d.depthFailureOperation=MTLStencilOperationKeep;d.depthStencilPassOperation=op;d.readMask=255;d.writeMask=255;return d;
}
static id<MTLDepthStencilState> stencilState(id<MTLDevice> device,MTLStencilDescriptor*front,MTLStencilDescriptor*back){
  MTLDepthStencilDescriptor*d=[MTLDepthStencilDescriptor new];d.frontFaceStencil=front;d.backFaceStencil=back;return [device newDepthStencilStateWithDescriptor:d];
}
static NFMetalPathEngine *engine(NSMutableString *report){
  NFMetalPathEngine*e=[NFMetalPathEngine new];e.device=MTLCreateSystemDefaultDevice();
  if(!e.device){[report appendString:@"metal_device=unavailable\n"];return nil;}
  e.queue=[e.device newCommandQueue];e.samples=[e.device supportsTextureSampleCount:4]?4:1;
  NSString *source=@"#include <metal_stdlib>\nusing namespace metal;\nstruct NFOut { float4 position [[position]]; };\nvertex NFOut nf_vertex(uint i [[vertex_id]],const device float2 *p [[buffer(0)]],constant float4 &t [[buffer(1)]]){NFOut o; o.position=float4(p[i]*t.xy+t.zw,0,1);return o;}\nfragment half4 nf_fragment(){return half4(1);}\n";
  NSError*error=nil;id<MTLLibrary>lib=[e.device newLibraryWithSource:source options:nil error:&error];
  if(!lib){[report appendFormat:@"metal_library_error=%@\n",error.localizedDescription];return nil;}
  MTLRenderPipelineDescriptor*d=[MTLRenderPipelineDescriptor new];
  d.vertexFunction=[lib newFunctionWithName:@"nf_vertex"];d.fragmentFunction=[lib newFunctionWithName:@"nf_fragment"];
  d.rasterSampleCount=e.samples;d.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;d.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;
  d.colorAttachments[0].writeMask=MTLColorWriteMaskNone;
  e.windingPipeline=[e.device newRenderPipelineStateWithDescriptor:d error:&error];
  if(!e.windingPipeline){[report appendFormat:@"winding_pipeline_error=%@\n",error.localizedDescription];return nil;}
  d.colorAttachments[0].writeMask=MTLColorWriteMaskAll;e.coverPipeline=[e.device newRenderPipelineStateWithDescriptor:d error:&error];
  if(!e.coverPipeline){[report appendFormat:@"cover_pipeline_error=%@\n",error.localizedDescription];return nil;}
  e.windingState=stencilState(e.device,stencil(MTLCompareFunctionAlways,MTLStencilOperationIncrementWrap),stencil(MTLCompareFunctionAlways,MTLStencilOperationDecrementWrap));
  e.parityState=stencilState(e.device,stencil(MTLCompareFunctionAlways,MTLStencilOperationInvert),stencil(MTLCompareFunctionAlways,MTLStencilOperationInvert));
  e.coverState=stencilState(e.device,stencil(MTLCompareFunctionNotEqual,MTLStencilOperationKeep),stencil(MTLCompareFunctionNotEqual,MTLStencilOperationKeep));
  if(!e.queue||!e.windingState||!e.parityState||!e.coverState)return nil;
  [report appendFormat:@"metal_device=%@\nmsaa=%lu\n",e.device.name,(unsigned long)e.samples];return e;
}
static id<MTLTexture> texture(NFMetalPathEngine*e,MTLPixelFormat format,NSUInteger size,NSUInteger samples,MTLStorageMode storage){
  MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:size height:size mipmapped:NO];
  d.sampleCount=samples;d.textureType=samples>1?MTLTextureType2DMultisample:MTLTextureType2D;d.storageMode=storage;d.usage=MTLTextureUsageRenderTarget;return [e.device newTextureWithDescriptor:d];
}
static void testMask(NFMetalPathEngine*e,id<MTLBuffer>mesh,NSUInteger vertices,CGPathRef normalized,BOOL eo,NSUInteger n,NSUInteger index,NSMutableString*report){
  id<MTLTexture>out=texture(e,MTLPixelFormatBGRA8Unorm,n,1,MTLStorageModeShared);
  id<MTLTexture>color=e.samples>1?texture(e,MTLPixelFormatBGRA8Unorm,n,e.samples,MTLStorageModePrivate):out;
  id<MTLTexture>st=texture(e,MTLPixelFormatStencil8,n,e.samples,MTLStorageModePrivate);
  if(!out||!color||!st){[report appendFormat:@"texture_failure,%lu,%lu\n",(unsigned long)index,(unsigned long)n];return;}
  MTLRenderPassDescriptor*r=[MTLRenderPassDescriptor renderPassDescriptor];r.colorAttachments[0].texture=color;
  r.colorAttachments[0].loadAction=MTLLoadActionClear;r.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
  r.colorAttachments[0].storeAction=e.samples>1?MTLStoreActionMultisampleResolve:MTLStoreActionStore;
  if(e.samples>1)r.colorAttachments[0].resolveTexture=out;
  r.stencilAttachment.texture=st;r.stencilAttachment.loadAction=MTLLoadActionClear;r.stencilAttachment.clearStencil=0;r.stencilAttachment.storeAction=MTLStoreActionDontCare;
  id<MTLCommandBuffer>cmd=[e.queue commandBuffer];id<MTLRenderCommandEncoder>enc=[cmd renderCommandEncoderWithDescriptor:r];
  if(!enc){[report appendString:@"encoder_failure\n"];return;}
  [enc setCullMode:MTLCullModeNone];[enc setFrontFacingWinding:MTLWindingCounterClockwise];[enc setStencilReferenceValue:0];
  vector_float4 tr={1.8,1.8,-.9,-.9};
  [enc setRenderPipelineState:e.windingPipeline];[enc setDepthStencilState:eo?e.parityState:e.windingState];
  [enc setVertexBuffer:mesh offset:0 atIndex:0];[enc setVertexBytes:&tr length:sizeof(tr) atIndex:1];
  [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:vertices];
  const vector_float2 quad[]={{-1,-1},{1,-1},{-1,1},{-1,1},{1,-1},{1,1}};
  vector_float4 identity={1,1,0,0};
  [enc setRenderPipelineState:e.coverPipeline];[enc setDepthStencilState:e.coverState];
  [enc setVertexBytes:quad length:sizeof(quad) atIndex:0];[enc setVertexBytes:&identity length:sizeof(identity) atIndex:1];
  [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];[enc endEncoding];
  CFTimeInterval begin=CACurrentMediaTime();[cmd commit];[cmd waitUntilCompleted]; // Diagnostic worker only; never normal page composition.
  double wall=(CACurrentMediaTime()-begin)*1000;
  if(cmd.status!=MTLCommandBufferStatusCompleted){[report appendFormat:@"gpu_error,%lu,%@\n",(unsigned long)index,cmd.error.localizedDescription];return;}
  NSMutableData*gpu=[NSMutableData dataWithLength:n*n*4];[out getBytes:gpu.mutableBytes bytesPerRow:n*4 fromRegion:MTLRegionMake2D(0,0,n,n) mipmapLevel:0];
  NSMutableData*cpu=[NSMutableData dataWithLength:n*n];CGColorSpaceRef cs=CGColorSpaceCreateDeviceGray();
  CGContextRef c=CGBitmapContextCreate(cpu.mutableBytes,n,n,8,n,cs,kCGImageAlphaNone);CGColorSpaceRelease(cs);if(!c)return;
  CGContextSetGrayFillColor(c,1,1);CGContextTranslateCTM(c,n*.05,n*.05);CGContextScaleCTM(c,n*.90,n*.90);
  CGContextAddPath(c,normalized);if(eo)CGContextEOFillPath(c);else CGContextFillPath(c);CGContextRelease(c);
  const uint8_t*g=gpu.bytes,*ref=cpu.bytes;double error[2]={0,0},denom[2]={0,0};uint64_t both[2]={0,0},either[2]={0,0};
  for(NSUInteger y=0;y<n;y++)for(NSUInteger x=0;x<n;x++)for(int flip=0;flip<2;flip++){
    unsigned a=g[(y*n+x)*4],b=ref[((flip?n-1-y:y)*n)+x];
    error[flip]+=abs((int)a-(int)b);denom[flip]+=MAX(a,b);both[flip]+=(a>=128&&b>=128);either[flip]+=(a>=128||b>=128);
  }
  int flip=error[1]<error[0]?1:0;double err=denom[flip]?error[flip]/denom[flip]:1;
  double iou=either[flip]?(double)both[flip]/either[flip]:0;
  double gpuMs=(cmd.GPUEndTime>cmd.GPUStartTime)?(cmd.GPUEndTime-cmd.GPUStartTime)*1000:-1;
  [report appendFormat:@"mask,%lu,%lu,%lu,%.4f,%.4f,%.6f,%.6f,%d\n",(unsigned long)index,(unsigned long)n,(unsigned long)vertices,gpuMs,wall,err,iou,flip];
}
// Standalone entry point called by the existing, opt-in viewport worker.
NSString *NFMetalProbePDF(NSData *pdf){
  NSMutableString *report=[NSMutableString stringWithString:@"NF Metal native vector replay probe 1\n"];
  [report appendFormat:@"pdf_bytes=%lu\n",(unsigned long)pdf.length];
  if(!pdf.length||pdf.length>32*1024*1024){[report appendString:@"capture_missing_or_too_large\n"];return report;}
  CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)pdf);
  CGPDFDocumentRef doc=provider?CGPDFDocumentCreateWithProvider(provider):NULL;if(provider)CGDataProviderRelease(provider);
  if(!doc){[report appendString:@"pdf_parse_failed\n"];return report;}
  CGPDFPageRef page=CGPDFDocumentGetPage(doc,1);CGPDFContentStreamRef stream=page?CGPDFContentStreamCreateWithPage(page):NULL;
  if(!stream){CGPDFDocumentRelease(doc);[report appendString:@"no_page_stream\n"];return report;}
  NFVectorAudit*a=[NFVectorAudit new];CFTimeInterval begin=CACurrentMediaTime();
  scanStream(stream,a);CGPDFContentStreamRelease(stream);CGPDFDocumentRelease(doc);
  [report appendFormat:@"scan_ok=%d\nscan_ms=%.3f\nfills=%lu\nstrokes=%lu\ncubic_ops=%lu\nline_ops=%lu\nforms=%lu\nimages=%lu\ntext_ops=%lu\nclips=%lu\ngraphics_state_ops=%lu\nunknown_xobjects=%lu\ntruncated=%d\ncurved_fill_samples=%lu\n",a.scanOK,(CACurrentMediaTime()-begin)*1000,(unsigned long)a.fills,(unsigned long)a.strokes,(unsigned long)a.curves,(unsigned long)a.lines,(unsigned long)a.forms,(unsigned long)a.images,(unsigned long)a.text,(unsigned long)a.clips,(unsigned long)a.graphics,(unsigned long)a.unknown,a.truncated,(unsigned long)a.samples.count];
  [report appendString:@"Scope: isolated fill silhouettes only; no claim of full page, color, clipping, text, PDF image, or blend equivalence.\n"];
  NFMetalPathEngine*e=engine(report);if(!e)return report;
  [report appendString:@"mask,index,pixels,vertices,gpu_ms,command_wall_ms,normalized_mask_error,threshold_iou,reference_y_flipped\n"];
  NSUInteger index=0;
  for(NFPathSample*sample in a.samples){
    @autoreleasepool{
      if(index>=8)break;index++;
      CGRect b=CGPathGetPathBoundingBox(sample.path);double side=MAX(b.size.width,b.size.height);if(!isfinite(side)||side<=0)continue;
      CGAffineTransform tr=CGAffineTransformMake(1/side,0,0,1/side,.5-CGRectGetMidX(b)/side,.5-CGRectGetMidY(b)/side);
      CGPathRef normalized=CGPathCreateCopyByTransformingPath(sample.path,&tr);if(!normalized)continue;
      NSMutableData*vertices=[NSMutableData data];Mesh mesh={.vertices=vertices};CFTimeInterval t=CACurrentMediaTime();
      CGPathApply(normalized,&mesh,pathElement);finishContour(&mesh);
      double buildMs=(CACurrentMediaTime()-t)*1000;
      [report appendFormat:@"geometry,%lu,curves,%lu,vertices,%lu,build_ms,%.4f,even_odd,%d\n",(unsigned long)index,(unsigned long)sample.curves,(unsigned long)(vertices.length/sizeof(vector_float2)),buildMs,sample.evenOdd];
      if(!mesh.overflow&&vertices.length>=sizeof(vector_float2)*3){
        id<MTLBuffer>buffer=[e.device newBufferWithBytes:vertices.bytes length:vertices.length options:MTLResourceStorageModeShared];
        if(buffer)for(NSUInteger n=256;n<=768;n*=3)testMask(e,buffer,vertices.length/sizeof(vector_float2),normalized,sample.evenOdd,n,index,report);
      }else [report appendFormat:@"geometry_skipped,%lu\n",(unsigned long)index];
      CGPathRelease(normalized);
    }
  }
  if(!a.samples.count)[report appendString:@"No curved fill paths extracted; GPU scene integration not justified on this page.\n"];
  return report;
}
