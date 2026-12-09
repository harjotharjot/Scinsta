#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <math.h>
#import <string.h>
#import <stdint.h>
#import <dlfcn.h>
#import <stdio.h>
#import <os/lock.h>
#ifndef NF_ENABLE_INDEPENDENT_HANDOFF
#define NF_ENABLE_INDEPENDENT_HANDOFF 0
#endif
#if NF_ENABLE_INDEPENDENT_HANDOFF && (!NF_ENABLE_INDEPENDENT_LAYER || !NF_ENABLE_INDEPENDENT_COMPARE || !NF_ENABLE_DRAWABLE_REPLAY)
#error Independent handoff requires the existing independent comparison and layer presentation backends
#endif
#ifndef NF_ENABLE_INDEPENDENT_COMPARE
#define NF_ENABLE_INDEPENDENT_COMPARE 0
#endif
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE
#import "NFNativeDisplayList.h"
#if NF_ENABLE_DRAWABLE_REPLAY
#import "NFDrawablePresenter.h"
#import "NFNativeTileCheck.h"
#if NF_ENABLE_INDEPENDENT_COMPARE
#import "NFNativeTileCapture.h"
#import "vector/NFIndependentPage.h"
#import "vector/NFQuartzMetalSurface.h"
#import "vector/NFVectorDisplayList.h"
#if NF_ENABLE_INDEPENDENT_HANDOFF
#import "integration/NFSourcePageFidelity.h"
#endif
#endif
#endif
#endif

// Noteful 1.5.3 V4 only. Native page draw ABI reconstructed from ARM64.
static uintptr_t slide;
static Class drawableClass;
static void *pageMetadata;
static BOOL enabled=YES;
static NSMapTable<CALayer *,id> *states;
static CFTimeInterval lastScan;
static CADisplayLink *displayLink;
static NSUInteger successes, failures;
static BOOL jobInFlight;
static uint64_t jobNumber;
static double renderLatency=.035;
// Main-thread instrumentation; bounded memory, no I/O in the rendering loop.
typedef struct { double t,a,b,c,d; uint64_t layer; uint32_t frame; uint16_t event; } NFEvent;
enum { NF_CAP=100000, NF_EVENT_COUNT=99 };
static NFEvent events[NF_CAP];
static NSUInteger nEvents, dropped;
static uint32_t diagFrame;
static BOOL capturing, exporting;
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE
static BOOL captureRequested;
#endif
static CFTimeInterval epoch;
static NSInteger initStatus;
static uint64_t counts[NF_EVENT_COUNT];
static NSString *const eventNames[] = {
 @"unused",@"init_attempt",@"signature_mismatch",@"class_missing",@"metadata_missing",@"initialized",
 @"tick",@"scan",@"found_layer",@"container_missing",@"container_parent",@"dark_mode",
 @"window_or_parent",@"hidden_ancestor",@"not_in_window",@"content_rect",@"outside_viewport",
 @"axis_transform",@"container_transform",@"screen_scale",@"invalid_scale",@"aligned_rect",
 @"idle",@"native_coverage",@"payload_field",@"payload_metadata",@"payload_witness_range",
 @"payload_witness_target",@"payload_object",@"payload_isa",@"payload_not_opaque",
 @"renderer_missing",@"renderer_class",@"renderer_mismatch",@"renderer_flag",
 @"cover_reused",@"cooldown",@"frame_budget",@"image_size_limit",@"draw_begin",@"callback",
 @"draw_end",@"callback_missing",@"image_not_opaque",@"cover_installed",@"cover_presentation",
 @"cover_removed",@"frame_end",@"record_start",@"record_stop",@"layer_class_other",@"payload_ok",
 @"render_failed",@"no_layers",@"coverage_state",@"private_content_rect_invalid",@"queue_unavailable",@"async_submitted",@"async_busy",@"async_completed",@"async_stale",@"cover_retained",@"revision_changed",@"async_failed",@"mailbox_refresh",@"mailbox_used",@"content_token_missing",@"preview_revision_observed",@"mailbox_cancelled",@"native_list_recorded",
 @"drawable_submitted",@"drawable_busy",@"drawable_unavailable",
 @"drawable_superseded",@"drawable_presented",@"drawable_hidden",
 @"native_grid_checked",@"native_revision_reset",@"drawable_fallback",@"drawable_camera",@"drawable_committed",@"drawable_discarded",@"drawable_partial",@"drawable_gpu_completed",@"drawable_behind_native",@"drawable_acquired",
 @"independent_native_source",@"independent_native_pixels",@"native_producer_armed",@"native_producer_pixels",
 @"native_producer_gpu_pixels",@"native_producer_gpu_pixels_on_top",
 @"whole_page_reference",@"whole_page_verdict",@"revision_components",@"handoff_state",@"input_state",
 @"edit_transition",@"edit_recovery_presented"
};
_Static_assert(sizeof(eventNames)/sizeof(eventNames[0])==NF_EVENT_COUNT,"Viewport event table size");
static void ev(unsigned code, CALayer *layer,double a,double b,double c,double d){
  if(!NSThread.isMainThread||code>=sizeof(counts)/sizeof(counts[0]))return;
  counts[code]++;
  if(!capturing)return;
  if(nEvents>=NF_CAP){dropped++;return;}
  events[nEvents++]=(NFEvent){CACurrentMediaTime()-epoch,a,b,c,d,(uint64_t)(uintptr_t)(__bridge void *)layer,diagFrame,(uint16_t)code};
}
static BOOL reject(unsigned code,CALayer *l,double a,double b,double c,double d){ev(code,l,a,b,c,d);return NO;}
static void attachDiag(void);
static void start(void);
#define NFADDR(a) ((uintptr_t)(a)+slide)
typedef struct {
  uintptr_t storage[5];
  CGRect rect;
  unsigned char audio[17];
  BOOL called;
  double drawMs;
  int resultCode;
  uint64_t drawOptions;
} DrawPayload;
extern void NFDrawThunk(void);
extern void NFReadSnapshot(void *fn, void *box, void **result);
extern void NFInvokePage(void *fn, void *storage, void *ctx, void *ctxWitness,
                         void *metadata, void *pageWitness, CGRect rect, uint64_t options);
__asm__(".text\n"
".p2align 2\n"
".private_extern _NFReadSnapshot\n"
"_NFReadSnapshot:\n"
"stp x20,x30,[sp,#-16]!\n"
"mov x16,x0\n"
"mov x20,x1\n"
"mov x8,x2\n"
"blr x16\n"
"ldp x20,x30,[sp],#16\n"
"ret\n"
".p2align 2\n"
".private_extern _NFDrawThunk\n"
"_NFDrawThunk:\n"
"stp x20,x30,[sp,#-16]!\n"
"mov x2,x20\n"
"bl _NFDrawCallbackC\n"
"ldp x20,x30,[sp],#16\n"
"ret\n"
".p2align 2\n"
".private_extern _NFInvokePage\n"
"_NFInvokePage:\n"
"stp x20,x30,[sp,#-16]!\n"
"mov x16,x0\n"
"mov x20,x1\n"
"mov x0,x2\n"
"mov x1,x3\n"
"mov x2,x6\n"
"mov x3,#0\n"
"blr x16\n"
"ldp x20,x30,[sp],#16\n"
"ret\n");
__attribute__((used,noinline,visibility("hidden")))
void NFDrawCallbackC(void *ctx, void *ctxWitness, DrawPayload *p) {
  if(!ctx || !p || p->called)return;
  p->called=YES;
  ev(40,nil,0,0,0,0);
  memcpy((uint8_t *)ctx+0x18,p->audio,16);
  memcpy((uint8_t *)ctx+0x28,p->audio+16,1);
  NFInvokePage((void *)NFADDR(0x100a42388),p->storage,ctx,ctxWitness,
               (void *)p->storage[3],(void *)p->storage[4],p->rect,p->drawOptions);
}
typedef void (*NativeContext)(void *,uint64_t,const CGAffineTransform *,void (*)(void),void *,double);
static BOOL inImage(uintptr_t p){return p>=NFADDR(0x100000000)&&p<NFADDR(0x101c00000);}
static void *field(CALayer *obj,uintptr_t address,size_t bytes) {
  uint64_t off=*(const uint64_t *)NFADDR(address);
  size_t size=class_getInstanceSize(object_getClass(obj));
  if(off<8||off>size||bytes>size-off)return NULL;
  return (uint8_t *)(__bridge void *)obj+off;
}
static id objectField(CALayer *obj,uintptr_t address) {
  void *p=field(obj,address,8);
  if(!p)return nil;
  uintptr_t raw=0;memcpy(&raw,p,8);
  if(raw<4096 || (raw&7))return nil;
  return (__bridge id)(void *)raw;
}
static BOOL validRect(CGRect r) {
  return isfinite(r.origin.x)&&isfinite(r.origin.y)&&isfinite(r.size.width)&&isfinite(r.size.height)&&r.size.width>0&&r.size.height>0;
}
static BOOL payloadFor(CALayer *obj,DrawPayload *p) {
  void *raw=field(obj,0x101b64ce8,40);
  if(!raw)return reject(24,obj,0,0,0,0);
  memcpy(p->storage,raw,40);
  if(!pageMetadata || p->storage[3]!=(uintptr_t)pageMetadata)
    return reject(25,obj,(double)p->storage[3],(double)(uintptr_t)pageMetadata,0,0);
  if(!inImage(p->storage[4]) || p->storage[4]+16>=NFADDR(0x101c00000))
    return reject(26,obj,(double)p->storage[4],0,0,0);
  if(*(uintptr_t *)(p->storage[4]+8)!=NFADDR(0x100a42388))
    return reject(27,obj,(double)(*(uintptr_t *)(p->storage[4]+8)-slide),0,0,0);
  if(p->storage[0]<4096 || (p->storage[0]&7))return reject(28,obj,0,0,0,0);
  // Swift class existential is stored inline; the witness thunk dereferences x20.
  if(*(uintptr_t *)p->storage[0]!=(uintptr_t)pageMetadata &&
     object_getClass((__bridge id)(void *)p->storage[0])!=(__bridge Class)pageMetadata)return reject(29,obj,0,0,0,0);
  if(*(uint8_t *)(p->storage[0]+0x30)!=1)return reject(30,obj,*(uint8_t *)(p->storage[0]+0x30),0,0,0); // opaque native page only
  id renderer=objectField(obj,0x101b64cf0);
  if(!renderer||class_getInstanceSize(object_getClass(renderer))<0x49)return reject(31,obj,0,0,0,0);
  const char *name=class_getName(object_getClass(renderer));
  if(!name||!strstr(name,"DrawableTileRenderer"))return reject(32,obj,0,0,0,0);
  const uint8_t *rr=(const uint8_t *)(__bridge void *)renderer;
  uintptr_t current[5];memcpy(current,rr+0x10,40);
  if(current[0]!=p->storage[0]||current[3]!=p->storage[3]||current[4]!=p->storage[4])return reject(33,obj,current[0]==p->storage[0],current[3]==p->storage[3],current[4]==p->storage[4],0);
  memcpy(p->audio,rr+0x38,17);
  if(p->audio[16]>1)return reject(34,obj,p->audio[16],0,0,0);
  ev(51,obj,0,0,0,0);return YES;
}
static BOOL opaqueImage(CGImageRef image) {
  if(!image)return NO;
  CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
  if(!cs)return NO;
  uint8_t pixels[8*8*4]={0};
  CGContextRef c=CGBitmapContextCreate(pixels,8,8,8,32,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(cs);if(!c)return NO;
  CGContextDrawImage(c,CGRectMake(0,0,8,8),image);
  CGContextRelease(c);
  for(size_t i=3;i<sizeof(pixels);i+=4)if(pixels[i]<250)return NO;
  return YES;
}
static UIImage *renderPage(DrawPayload *payload,CGRect rect,CGFloat sx,CGFloat sy) {
  double width=ceil(rect.size.width*sx),height=ceil(rect.size.height*sy);
  if(width<1||height<1||width>8192||height>8192||width*height>10000000){payload->resultCode=38;return nil;}
  CFTimeInterval drawStart=CACurrentMediaTime();ev(39,nil,width,height,sx,sy);
  // Render at actual output pixel dimensions. No low-resolution preview, queue wait or cache change.
  sx=width/rect.size.width;sy=height/rect.size.height;
  CGAffineTransform transform=CGAffineTransformMake(sx,0,0,sy,-rect.origin.x*sx,-rect.origin.y*sy);
  UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat new];
  format.scale=1;format.opaque=NO;format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
  UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]initWithSize:CGSizeMake(width,height) format:format];
  payload->rect=rect;
  payload->drawOptions=1;
  NativeContext make=(NativeContext)NFADDR(0x100a45190);
  UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
    make((__bridge void *)ctx,0,&transform,NFDrawThunk,payload,MAX(sx,sy));
  }];
  payload->drawMs=(CACurrentMediaTime()-drawStart)*1000;
  if(!payload->called){payload->resultCode=42;return nil;}
  if(!opaqueImage(image.CGImage)){payload->resultCode=43;return nil;}
  payload->resultCode=0;return image;
}
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE
// 0x100a45190 sends the Objective-C CGContext getter to its first argument.
// Recording substitutes the underlying context while keeping the original
// page draw callback, native paint behavior and Swift witness table.
@interface NFRecordingContextProvider : NSObject
@property(nonatomic,assign) CGContextRef CGContext;
@end
@implementation NFRecordingContextProvider
@end

typedef NS_OPTIONS(NSUInteger, NFPagePass) {
  NFPagePassPaper=1u<<0,
  NFPagePassObjects=1u<<1,
};

static NFNativeDisplayList *recordPagePasses(DrawPayload payload, CGRect bounds, CGFloat scale, NFPagePass selection) {
  if (!validRect(bounds) || bounds.size.width>10000 || bounds.size.height>10000 ||
      !isfinite(scale) || scale<=0) return nil;

  DrawPayload *request=&payload;
  request->rect=bounds;
  // Native tiles use flag 1 for their background and flag 14 for their
  // objects. Preserve that order and the separate CGContext states.
  return [NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
    const uint64_t passes[]={1,14};
    NFRecordingContextProvider *provider=[NFRecordingContextProvider new];
    provider.CGContext=context;
    CGAffineTransform identity=CGAffineTransformIdentity;
    NativeContext make=(NativeContext)NFADDR(0x100a45190);
    for (size_t i=0;i<sizeof(passes)/sizeof(*passes);i++) {
      if (!(selection&(1u<<i))) continue;
      request->drawOptions=passes[i];
      request->called=NO;
      CGContextSaveGState(context);
      make((__bridge void *)provider,0,&identity,NFDrawThunk,request,scale);
      CGContextRestoreGState(context);
      if (!request->called) return NO;
    }
    return YES;
  }];
}

static NFNativeDisplayList *recordPageCommands(DrawPayload payload, CGRect bounds, CGFloat scale) {
  return recordPagePasses(payload,bounds,scale,NFPagePassPaper|NFPagePassObjects);
}
#endif

// This is the same lock-protected optional display-page-representation
// accessor used in the native page draw at 0x100a41ff4..0x100a42010.
// Returned Swift class reference is owned; keep it alive across each job
// and while the cover is visible, avoiding address-reuse false matches.
@interface NFContentToken:NSObject
@property(nonatomic) void *rep;
#if NF_ENABLE_DRAWABLE_REPLAY
@property(nonatomic) void *objects;
#endif
@end
@implementation NFContentToken
-(void)dealloc {
  if(_rep)((void(*)(void *))NFADDR(0x10138e240))(_rep);
#if NF_ENABLE_DRAWABLE_REPLAY
  if(_objects)((void(*)(void *))NFADDR(0x10138e240))(_objects);
#endif
}
@end
static NFContentToken *contentToken(DrawPayload *p,BOOL includeObjects){
  if(!p||!p->storage[0]||*(uint32_t *)NFADDR(0x10124676c)!=0xd100c3ff)return nil;
  void *page=*(void **)(p->storage[0]+0x10);
  if(!page)return nil;
  void *box=*(void **)((uintptr_t)page+0x48);
  if(!box)return nil;
  void *snapshot=NULL;
  NFReadSnapshot((void *)NFADDR(0x10124676c),box,&snapshot);
  if(!snapshot){
    snapshot=*(void **)((uintptr_t)page+0x30);
    if(snapshot)((void *(*)(void *))NFADDR(0x10138e258))(snapshot);
  }
  if(!snapshot)return nil;
  NFContentToken *token=[NFContentToken new];token.rep=snapshot;
#if NF_ENABLE_DRAWABLE_REPLAY
  // This is the additional retained object snapshot used by the native
  // pass at 0x100a42014. Each snapshot describes a distinct set of changes.
  if (includeObjects) {
    void *objectBox=*(void **)(p->storage[0]+0x28);
    if (!objectBox) return nil;
    ((void *(*)(void *))NFADDR(0x10138e258))(objectBox);
    void *objects=NULL;
    NFReadSnapshot((void *)NFADDR(0x10124676c),objectBox,&objects);
    ((void(*)(void *))NFADDR(0x10138e240))(objectBox);
    if (!objects) return nil;
    token.objects=objects;
  }
#else
  (void)includeObjects;
#endif
  return token;
}
typedef struct {
  CGRect rect;
  CGFloat sx,sy;
  CFTimeInterval requested;
  uint64_t number;
  BOOL queued,cancelled;
} ViewportMailbox;
static os_unfair_lock mailboxLock=OS_UNFAIR_LOCK_INIT;
static ViewportMailbox mailbox;
static BOOL updateMailbox(uint64_t number,CGRect rect,CGFloat sx,CGFloat sy){
  if(!os_unfair_lock_trylock(&mailboxLock))return NO;
  BOOL ok=mailbox.queued&&!mailbox.cancelled&&mailbox.number==number;
  if(ok){mailbox.rect=rect;mailbox.sx=sx;mailbox.sy=sy;mailbox.requested=CACurrentMediaTime();}
  os_unfair_lock_unlock(&mailboxLock);return ok;
}
static void cancelMailbox(uint64_t number){
  if(!os_unfair_lock_trylock(&mailboxLock))return;
  if(mailbox.number==number&&mailbox.queued)mailbox.cancelled=YES;
  os_unfair_lock_unlock(&mailboxLock);
}
@interface NFViewportState:NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,strong) CALayer *cover;
@property(nonatomic) CGFloat sx,sy;
@property(nonatomic) CGRect rect;
@property(nonatomic) CFTimeInterval changed,cooldown;
@property(nonatomic) uintptr_t page;
@property(nonatomic) uint64_t revision, generation;
@property(nonatomic) CGFloat coverSX,coverSY;
@property(nonatomic) CFTimeInterval installed, lastSample;
@property(nonatomic) double logVelocity;
@property(nonatomic) BOOL pending;
@property(nonatomic) uintptr_t requestedPage;
@property(nonatomic) uint64_t requestedRevision, pendingNumber;
@property(nonatomic,strong) NFContentToken *coverToken,*pendingToken;
@property(nonatomic) uint64_t previewRevision;
#if NF_ENABLE_DRAWABLE_REPLAY
@property(nonatomic,strong) NFContentToken *replayToken;
@property(nonatomic,strong) NFDrawablePresenter *presenter;
@property(nonatomic,strong) NSData *replayStyle;
@property(nonatomic,weak) CALayer *replayContainer;
@property(nonatomic) CGRect replayBounds;
@property(nonatomic) CFTimeInterval replayStableSince,replayRetry;
@property(nonatomic) uint64_t replaySerial,replayPreview;
@property(nonatomic) uintptr_t replayPage;
#if NF_ENABLE_INDEPENDENT_HANDOFF
@property(nonatomic) BOOL completePageVerified;
@property(nonatomic) CFTimeInterval lastEditEnd;
#endif
#endif
@end
@implementation NFViewportState
@end
#if NF_ENABLE_DRAWABLE_REPLAY
static void resetReplay(NFViewportState *s) {
  [s.presenter hide];
  s.presenter=nil;
  s.replayToken=nil;
  s.replayStyle=nil;
  s.replayContainer=nil;
  s.replayPage=0;
  s.replayStableSince=0;
  s.replayRetry=0;
  s.replaySerial++;
#if NF_ENABLE_INDEPENDENT_HANDOFF
  s.completePageVerified=NO;
#endif
}
#endif
static void clear(NFViewportState *s) {
#if NF_ENABLE_INDEPENDENT_HANDOFF
  [s.presenter hide];
#endif
#if NF_ENABLE_DRAWABLE_REPLAY && !NF_ENABLE_INDEPENDENT_COMPARE
  if (s.replayToken) resetReplay(s);
#endif
  if(s.cover)ev(46,s.cover.superlayer,0,0,0,0);
  if(s.pending)cancelMailbox(s.pendingNumber);
  if(s.cover||s.pending){s.generation++;}
  [s.cover removeFromSuperlayer];s.cover=nil;s.coverToken=nil;s.page=0;s.coverSX=s.coverSY=0;s.changed=0;
}
static void collect(CALayer *l,UIWindow *window,unsigned *limit) {
  if(!l||!*limit||l.hidden||l.opacity<0.01)return;
  --*limit;
  if([l isKindOfClass:drawableClass]){
    NFViewportState *s=[states objectForKey:l];
    if(!s){s=[NFViewportState new];s.rect=CGRectNull;[states setObject:s forKey:l];}
    s.window=window;ev(8,l,l.bounds.size.width,l.bounds.size.height,0,0);return;
  }
  for(CALayer *child in l.sublayers){collect(child,window,limit);if(!*limit)break;}
}
// Verified renderQueue field load at 0x100a4b47c/480, retained at 0x100a4b4a4
// and passed to the native tile job configuration at 0x100a4b4c0.
static dispatch_queue_t nativeQueue(CALayer *l){
  id q=objectField(l,0x101b64cc0);
  if(!q)return nil;
  Class c=object_getClass(q);
  BOOL isQueue=NO;
  for(Class p=c;p;p=class_getSuperclass(p)){
    const char *n=class_getName(p);
    if(n && (!strncmp(n,"OS_dispatch_queue",17)||!strncmp(n,"_OS_dispatch_queue",18))){isQueue=YES;break;}
  }
  if(!isQueue||q==(id)dispatch_get_main_queue())return nil;
  return (dispatch_queue_t)q;
}
static uint64_t previewRevisionFor(CALayer *l){
  uint64_t r=0;void *p=field(l,0x101b64cd0,8);if(p)memcpy(&r,p,8);return r;
}
static BOOL zoomFlag(CALayer *l) {
  uint8_t *b=field(l,0x101b64d40,1);
  return b&&*b==1;
}
#if NF_ENABLE_DRAWABLE_REPLAY
static BOOL inVisibleTree(CALayer *layer,CALayer *root) {
  for (CALayer *ancestor=layer;ancestor;ancestor=ancestor.superlayer) {
    if (ancestor.hidden||ancestor.opacity<.01) return NO;
    if (ancestor==root) return YES;
  }
  return NO;
}
#endif
static BOOL actualViewport(CALayer *l, CALayer *container, UIWindow *w,CGRect *r,CGFloat *sx,CGFloat *sy) {
  if(!w||w.hidden||!l.superlayer||l.hidden||container.superlayer!=l)return reject(12,l,0,0,0,0);
  CALayer *root=w.layer;
  CALayer *ancestor=l;while(ancestor&&ancestor!=root){if(ancestor.hidden||ancestor.opacity<0.01)return reject(13,l,0,0,0,0);ancestor=ancestor.superlayer;}
  if(ancestor!=root)return reject(14,l,0,0,0,0);
  // The trace showed this private rectangle unavailable even for a visible page.
  // CALayer bounds are in the page's own coordinate system, unlike frame.
  CGRect content=l.bounds;
  if(!validRect(content))return reject(15,l,content.origin.x,content.origin.y,content.size.width,content.size.height);
  CGRect privateContent=CGRectNull;
  void *rawContent=field(l,0x101b64c90,sizeof(CGRect));
  if(rawContent)memcpy(&privateContent,rawContent,sizeof(CGRect));
  if(validRect(privateContent)){
    CGRect overlap=CGRectIntersection(content,privateContent);
    if(validRect(overlap))content=overlap;
  }else{
    ev(55,l,privateContent.origin.x,privateContent.origin.y,privateContent.size.width,privateContent.size.height);
  }
  // Restrict to the page and actual destination window, not full magnified page.
  CGRect projected=[l convertRect:root.bounds fromLayer:root];
  CGRect rect=CGRectIntersection(content,projected);
  if(!validRect(rect))return reject(16,l,projected.origin.x,projected.origin.y,projected.size.width,projected.size.height);
  CGPoint p=[l convertPoint:CGPointZero toLayer:root];
  CGPoint x=[l convertPoint:CGPointMake(1,0) toLayer:root];
  CGPoint y=[l convertPoint:CGPointMake(0,1) toLayer:root];
  if(fabs(x.y-p.y)>1e-4||fabs(y.x-p.x)>1e-4||x.x<=p.x||y.y<=p.y)return reject(17,l,x.x-p.x,x.y-p.y,y.x-p.x,y.y-p.y);
  CGPoint cp=[l convertPoint:CGPointZero toLayer:container];
  CGPoint cx=[l convertPoint:CGPointMake(1,1) toLayer:container];
  if(fabs(cp.x)>0.01||fabs(cp.y)>0.01||fabs(cx.x-1)>0.01||fabs(cx.y-1)>0.01)return reject(18,l,cp.x,cp.y,cx.x,cx.y);
  CGFloat screenScale=w.windowScene.screen.scale;
  if(screenScale<=0)return reject(19,l,screenScale,0,0,0);
  *sx=(x.x-p.x)*screenScale;*sy=(y.y-p.y)*screenScale;
  if(!isfinite(*sx)||!isfinite(*sy)||*sx<=0||*sy<=0)return reject(20,l,*sx,*sy,0,0);
  // Pixel-align outward in model coordinates.
  double minx=floor(CGRectGetMinX(rect)**sx)/ *sx;
  double miny=floor(CGRectGetMinY(rect)**sy)/ *sy;
  double maxx=ceil(CGRectGetMaxX(rect)**sx)/ *sx;
  double maxy=ceil(CGRectGetMaxY(rect)**sy)/ *sy;
  *r=CGRectIntersection(content,CGRectMake(minx,miny,maxx-minx,maxy-miny));
  if(!validRect(*r))return reject(21,l,0,0,0,0);return YES;
}
static BOOL nativeCoverage(CALayer *container,CALayer *cover,CGRect wanted,CGFloat sx,CGFloat sy) {
  NSMutableArray<NSValue *> *uncovered=[NSMutableArray arrayWithObject:[NSValue valueWithCGRect:wanted]];
  for(CALayer *tile in container.sublayers){
    if(tile==cover||tile.hidden||tile.opacity<0.99||!tile.contents)continue;
    id contents=tile.contents;
    const char *n=object_getClassName(contents);
    if(!n||(strcmp(n,"CGImage")&&strcmp(n,"__NSCFType")))continue;
    CFTypeRef cf=(__bridge CFTypeRef)contents;
    if(CFGetTypeID(cf)!=CGImageGetTypeID())continue;
    CGImageRef image=(CGImageRef)cf;
    CGRect frame=tile.frame;
    if(!validRect(frame)||CGImageGetWidth(image)*tile.contentsRect.size.width<frame.size.width*sx*0.99||
       CGImageGetHeight(image)*tile.contentsRect.size.height<frame.size.height*sy*0.99)continue;
    NSMutableArray *next=[NSMutableArray array];
    for(NSValue *v in uncovered){
      CGRect r=v.CGRectValue,i=CGRectIntersection(r,frame);
      if(!validRect(i)){[next addObject:v];continue;}
      CGRect parts[]={CGRectMake(r.origin.x,r.origin.y,r.size.width,i.origin.y-r.origin.y),
        CGRectMake(r.origin.x,CGRectGetMaxY(i),r.size.width,CGRectGetMaxY(r)-CGRectGetMaxY(i)),
        CGRectMake(r.origin.x,i.origin.y,i.origin.x-r.origin.x,i.size.height),
        CGRectMake(CGRectGetMaxX(i),i.origin.y,CGRectGetMaxX(r)-CGRectGetMaxX(i),i.size.height)};
      for(int j=0;j<4;j++)if(validRect(parts[j])&&parts[j].size.width*sx>0.5&&parts[j].size.height*sy>0.5)[next addObject:[NSValue valueWithCGRect:parts[j]]];
    }
    uncovered=next;
    if(!uncovered.count)return YES;
    if(uncovered.count>128)return NO;
  }
  return !uncovered.count;
}
static double coverageFraction(CGRect available,CGRect target){
  CGRect i=CGRectIntersection(available,target);
  if(!validRect(i)||!validRect(target))return 0;
  return fmin(1,(i.size.width*i.size.height)/(target.size.width*target.size.height));
}
static double coverDensity(NFViewportState *s,CGFloat sx,CGFloat sy){
  return s.cover?fmin(s.coverSX/sx,s.coverSY/sy):0;
}
static void installCover(NFViewportState *s,CALayer *l,CALayer *container,UIImage *image,CGRect rect,uintptr_t page,NFContentToken *token){
  CALayer *cover=s.cover?:[CALayer layer];
  [CATransaction begin];[CATransaction setDisableActions:YES];
  cover.name=@"NFCurrentViewport";cover.frame=rect;cover.contents=(__bridge id)image.CGImage;
  s.coverSX=(double)CGImageGetWidth(image.CGImage)/rect.size.width;
  s.coverSY=(double)CGImageGetHeight(image.CGImage)/rect.size.height;
  cover.contentsScale=MAX(s.coverSX,s.coverSY);cover.contentsGravity=kCAGravityResize;
  cover.opaque=YES;cover.zPosition=container.zPosition;cover.masksToBounds=YES;
  if(cover.superlayer!=l)[l insertSublayer:cover above:container];
  [CATransaction commit];
  s.cover=cover;s.rect=rect;s.page=page;s.coverToken=token;s.installed=CACurrentMediaTime();successes++;
}
static void submitViewport(CALayer *l,NFViewportState *s,DrawPayload payload,CGRect rect,CGFloat sx,CGFloat sy,dispatch_queue_t queue,NFContentToken *token){
  // The page is a native Swift class existential. Retain its object explicitly
  // until completion; metadata and witness table are image-static.
  typedef void *(*RetainFn)(void *);
  typedef void (*ReleaseFn)(void *);
  void *object=(void *)payload.storage[0];
  ((RetainFn)NFADDR(0x10138e258))(object);
  uint64_t generation=s.generation,number=++jobNumber;
  uintptr_t page=payload.storage[0];
  s.pending=YES;s.requestedPage=page;s.pendingToken=token;s.pendingNumber=number;jobInFlight=YES;
  CFTimeInterval submitted=CACurrentMediaTime();
  // Worker cannot have begun this job yet: publish once before dispatch.
  os_unfair_lock_lock(&mailboxLock);
  mailbox=(ViewportMailbox){rect,sx,sy,submitted,number,YES,NO};
  os_unfair_lock_unlock(&mailboxLock);
  ev(57,l,number,rect.size.width*sx,rect.size.height*sy,previewRevisionFor(l));
  __weak CALayer *weakLayer=l;
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE
  BOOL compareNativeList=capturing&&captureRequested;
  CGRect pageBounds=l.bounds;
  if (compareNativeList) captureRequested=NO;
#endif
  dispatch_async(queue,^{
    @autoreleasepool {
      // No layer/UI hierarchy reads on the worker. Use the exact same native
      // drawing callback and retained page payload as the proven V2 path.
      DrawPayload p=payload;
      CFTimeInterval started=CACurrentMediaTime();
      os_unfair_lock_lock(&mailboxLock);
      ViewportMailbox request=mailbox;
      mailbox.queued=NO;
      os_unfair_lock_unlock(&mailboxLock);
      BOOL cancelled=request.cancelled||request.number!=number;
      CGRect drawRect=request.rect;
      UIImage *image=cancelled?nil:renderPage(&p,drawRect,request.sx,request.sy);
      double work=CACurrentMediaTime()-started;
      double wait=started-submitted;
      BOOL called=p.called;
      int result=p.resultCode;
      double drawMs=p.drawMs;
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE
      size_t recordedEntries=0;
      double recordMs=0;
      if (!cancelled&&compareNativeList) {
        CFTimeInterval recordStart=CACurrentMediaTime();
        NFNativeDisplayList *displayList=recordPageCommands(payload,pageBounds,MAX(request.sx,request.sy));
        recordedEntries=displayList.entryCount;
        recordMs=(CACurrentMediaTime()-recordStart)*1000;
      }
#endif
      dispatch_async(dispatch_get_main_queue(),^{
        jobInFlight=NO;s.pending=NO;s.pendingToken=nil;
        ((ReleaseFn)NFADDR(0x10138e240))(object);
        CALayer *layer=weakLayer;
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE
        if (compareNativeList) ev(69,layer,recordedEntries,recordMs,0,0);
#endif
        ev(59,layer,number,wait*1000,work*1000,(CACurrentMediaTime()-submitted)*1000);
        ev(65,layer,number,(started-request.requested)*1000,request.sx,request.sy);
        if(cancelled){ev(68,layer,number,0,0,0);return;}
        if(called)ev(40,layer,0,0,0,0);
        ev(41,layer,drawMs,image?CGImageGetWidth(image.CGImage):0,image?CGImageGetHeight(image.CGImage):0,called);
        renderLatency=fmax(.012,fmin(.15,.8*renderLatency+.2*(work+fmax(0,started-request.requested))));
        if(!image){
          failures++;ev(63,layer,result,number,0,0);
          if(result)ev(result,layer,0,0,0,0);
          return;
        }
        if(!layer||generation!=s.generation||[states objectForKey:layer]!=s||
           !s.changed||CACurrentMediaTime()-s.changed>.40||
           CACurrentMediaTime()-request.requested>.25){
          ev(60,layer,1,number,0,0);return;
        }
        DrawPayload current={0};
        if(!payloadFor(layer,&current)||current.storage[0]!=page||
           memcmp(current.audio,payload.audio,sizeof(payload.audio))){
          ev(60,layer,2,number,0,0);return;
        }
        NFContentToken *currentToken=contentToken(&current,NO);
        if(!currentToken||currentToken.rep!=token.rep){ev(62,layer,0,0,number,0);return;}
        id c=objectField(layer,0x101b64ca8);
        CALayer *container=[c isKindOfClass:CALayer.class]?c:nil;
        CGRect wanted;CGFloat cx,cy;
        if(!container||s.window.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark||
           !actualViewport(layer,container,s.window,&wanted,&cx,&cy)){
          ev(60,layer,3,number,0,0);return;
        }
        // Reject obsolete work rather than blindly replacing the current frame.
        // An earlier viewport is usable if it still substantially covers the
        // live viewport and remains sharper than the previous accepted cover.
        double fraction=coverageFraction(drawRect,wanted);
        double density=fmin(CGImageGetWidth(image.CGImage)/(drawRect.size.width*cx),
                            CGImageGetHeight(image.CGImage)/(drawRect.size.height*cy));
        double oldFraction=s.cover?coverageFraction(s.rect,wanted):0;
        double oldDensity=coverDensity(s,cx,cy);
        if(fraction<.90||density<.70||
           (oldFraction>=.98 && oldDensity>=.98 && (fraction<.98||density<.98))||
           (oldFraction>=fraction-.005&&oldDensity>density*1.03)){
          ev(60,layer,4,number,fraction,density);return;
        }
        if(!zoomFlag(layer)&&nativeCoverage(container,s.cover,wanted,cx,cy)&&CACurrentMediaTime()-s.changed>.05){
          ev(60,layer,5,number,fraction,density);return;
        }
        CFTimeInterval installStart=CACurrentMediaTime();
        installCover(s,layer,container,image,drawRect,page,token);
        ev(44,layer,CGImageGetWidth(image.CGImage),CGImageGetHeight(image.CGImage),(CACurrentMediaTime()-installStart)*1000,density);
      });
    }
  });
}
#if NF_ENABLE_DRAWABLE_REPLAY
static BOOL replayBuildPending;
// Production handoff is independent of trace recording. Comparison-only
// configurations remain opt-in.
static BOOL replayEnabled(void) {
#if NF_ENABLE_INDEPENDENT_HANDOFF
  return YES;
#else
  return capturing;
#endif
}
static CFTimeInterval editUntil;
static BOOL pencilDown, singleTouch, pinchTouch;
static IMP nativeSendEvent;

static BOOL sameReplayToken(NFContentToken *a,NFContentToken *b) {
  return a&&b&&a.rep==b.rep&&a.objects==b.objects;
}
static BOOL inputBlocksReplay(void) {
  return pencilDown||singleTouch||CACurrentMediaTime()<editUntil;
}
static void invalidateReplayForWindow(UIWindow *window) {
  for (NFViewportState *state in states.objectEnumerator) {
    if (state.window==window&&state.replayToken) resetReplay(state);
  }
}
static void replaySendEvent(UIWindow *window,SEL selector,UIEvent *event) {
  if ([window.windowScene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) {
    BOOL edited=event.type==UIEventTypePresses;
#if NF_ENABLE_INDEPENDENT_HANDOFF
    BOOL editEnded=edited;
    BOOL previousPencil=pencilDown, previousSingle=singleTouch;
#endif
    if (event.type==UIEventTypeTouches) {
      BOOL directSample=NO,pencilSample=NO,pencilActive=NO;
      NSUInteger fingers=0;
      for (UITouch *touch in event.allTouches) {
        if (touch.window!=window) continue;
        BOOL active=touch.phase!=UITouchPhaseEnded&&touch.phase!=UITouchPhaseCancelled;
        if (touch.type==UITouchTypePencil) {
          pencilSample=YES;pencilActive|=active;
        } else if (touch.type==UITouchTypeDirect||touch.type==UITouchTypeIndirectPointer) {
          directSample=YES;fingers+=active;
        }
      }
      if (pencilSample) {pencilDown=pencilActive;edited=YES;}
      if (directSample) {
        if (fingers>=2) pinchTouch=YES;
        BOOL wasSingle=singleTouch;
        singleTouch=fingers==1&&!pinchTouch;
        if (!fingers) {edited|=wasSingle;pinchTouch=NO;}
        else if (singleTouch&&!wasSingle) {
          // Hide before UIKit delivers an input that might start an edit.
          // An actual edit also updates the native content snapshots.
          for (NFViewportState *state in states.objectEnumerator) {
            if (state.window==window) [state.presenter hide];
          }
        }
      }
    }
#if NF_ENABLE_INDEPENDENT_HANDOFF
    editEnded|=(previousPencil&&!pencilDown)||(previousSingle&&!singleTouch&&!pinchTouch);
    if (previousPencil!=pencilDown||previousSingle!=singleTouch||editEnded) {
      ev(97,window.layer,pencilDown,singleTouch,pinchTouch,editEnded);
    }
    if (editEnded) {
      CFTimeInterval ended=CACurrentMediaTime();
      for (NFViewportState *state in states.objectEnumerator) {
        if (state.window==window) state.lastEditEnd=ended;
      }
    }
#endif
    if (edited) {
      editUntil=CACurrentMediaTime()+.20;
      invalidateReplayForWindow(window);
    }
  }
  ((void(*)(UIWindow *,SEL,UIEvent *))nativeSendEvent)(window,selector,event);
}

@interface NFReplayGrid : NSObject
@property(nonatomic,strong) UIImage *image;
@property(nonatomic) CGRect rect;
@end
@implementation NFReplayGrid
@end

#if !NF_ENABLE_INDEPENDENT_HANDOFF
static NSArray<NFReplayGrid *> *tileGrids(CALayer *container,CGRect visible,CGFloat sx,CGFloat sy) {
  NSMutableArray<NFReplayGrid *> *samples=[NSMutableArray array];
  if (container.mask||container.opacity<.999||!CATransform3DIsIdentity(container.transform)) return samples;
  for (CALayer *tile in container.sublayers.reverseObjectEnumerator) {
    if (tile.hidden||tile.mask||tile.opacity<.999||tile.sublayers.count||
        !CATransform3DIsIdentity(tile.transform)||
        !CGRectEqualToRect(tile.contentsRect,CGRectMake(0,0,1,1))||
        !CGRectEqualToRect(tile.contentsCenter,CGRectMake(0,0,1,1))||
        ![tile.contentsGravity isEqualToString:kCAGravityResize]) continue;
    CGRect frame=tile.frame, overlap=CGRectIntersection(frame,visible);
    if (!validRect(overlap)||!validRect(frame)) continue;
    id contents=tile.contents;
    if (!contents) continue;
    const char *className=object_getClassName(contents);
    if (!className||(strcmp(className,"CGImage")&&strcmp(className,"__NSCFType"))) continue;
    CGImageRef image=(__bridge CGImageRef)contents;
    if (CFGetTypeID(image)!=CGImageGetTypeID()) continue;
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
    CGFloat xScale=w/frame.size.width,yScale=h/frame.size.height;
    // For a reference comparison, the actual native pixel grid is the
    // reference; it need not already match the current display density.
#if !NF_ENABLE_INDEPENDENT_HANDOFF
    if (xScale<sx*.98||yScale<sy*.98) continue;
#else
    (void)sx; (void)sy;
#endif
#if NF_ENABLE_INDEPENDENT_HANDOFF
    // One-time full-page reference capture. Compare the actual native image,
    // including its boundary pixels; never use cropped tile interiors as a
    // proxy for whole-page coverage. These images are not presentation inputs.
    // Accept native premultiplied images that actually contain opaque
    // pixels. Full-resolution comparison still checks all alpha channels.
    // Split large references without resampling; cover each native pixel.
    if (w<5||h<5||!opaqueImage(image)) continue;
    const size_t step=1024;
    for (size_t y=0;y<h && samples.count<64;y+=step) {
      size_t bottom=MIN(y+step,h);
      if (h-bottom<5) bottom=h;
      for (size_t x=0;x<w && samples.count<64;x+=step) {
        size_t right=MIN(x+step,w);
        if (w-right<5) right=w;
        CGImageRef crop=CGImageCreateWithImageInRect(image,CGRectMake(x,y,right-x,bottom-y));
        if (!crop) continue;
        NFReplayGrid *grid=[NFReplayGrid new];
        grid.image=[UIImage imageWithCGImage:crop];
        grid.rect=CGRectMake(frame.origin.x+x/xScale,frame.origin.y+y/yScale,
                             (right-x)/xScale,(bottom-y)/yScale);
        CGImageRelease(crop);
        [samples addObject:grid];
        if (right==w) break;
      }
      if (bottom==h) break;
    }
    if (samples.count==64) break;
#else
    CGRect inImage=CGRectMake((overlap.origin.x-frame.origin.x)*xScale,
                             (overlap.origin.y-frame.origin.y)*yScale,
                             overlap.size.width*xScale,overlap.size.height*yScale);
    // Compare an unresampled tile crop inset by two native pixels at
    // the edge. Include enough of the tile to exercise composed content.
    CGFloat x0=ceil(CGRectGetMinX(inImage))+2,y0=ceil(CGRectGetMinY(inImage))+2;
    CGFloat width=floor(CGRectGetMaxX(inImage))-2-x0;
    CGFloat height=floor(CGRectGetMaxY(inImage))-2-y0;
    if (width<32||height<32||width>2048||height>2048||width*height>1000000) continue;
    CGImageRef crop=CGImageCreateWithImageInRect(image,CGRectMake(x0,y0,width,height));
    if (!crop) continue;
    NFReplayGrid *grid=[NFReplayGrid new];
    grid.image=[UIImage imageWithCGImage:crop];
    grid.rect=CGRectMake(frame.origin.x+x0/xScale,frame.origin.y+y0/yScale,width/xScale,height/yScale);
    CGImageRelease(crop);
    [samples addObject:grid];
    if (samples.count==4) break;
#endif
  }
  return samples;
}
#endif
#if NF_ENABLE_INDEPENDENT_HANDOFF
// Draw the complete committed page directly into a bounded reference image.
// This runs on the native drawing queue only during page preparation. The
// reference is never used as the independent renderer\'s presentation texture.
static NFReplayGrid *directPageReference(DrawPayload payload, CGRect bounds, CGFloat scale) {
  if (!validRect(bounds) || !isfinite(scale) || scale<=0) return nil;
  const CGFloat area=bounds.size.width*bounds.size.height;
  CGFloat sampleScale=MIN(2.0,MIN(scale,MIN(1600.0/MAX(bounds.size.width,bounds.size.height),sqrt(1500000.0/area))));
  size_t w=(size_t)ceil(bounds.size.width*sampleScale),h=(size_t)ceil(bounds.size.height*sampleScale);
  if (w<5||h<5||w>2048||h>2048||w*h>2000000) return nil;
  CGFloat sx=w/bounds.size.width,sy=h/bounds.size.height;
  CGAffineTransform transform=CGAffineTransformMake(sx,0,0,sy,-bounds.origin.x*sx,-bounds.origin.y*sy);
  UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat new];
  format.scale=1;format.opaque=NO;format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
  UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w,h) format:format];
  DrawPayload *request=&payload;
  request->rect=bounds;
  __block BOOL complete=YES;
  NativeContext make=(NativeContext)NFADDR(0x100a45190);
  UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
    const uint64_t passes[]={1,14};
    for (size_t i=0;i<sizeof(passes)/sizeof(*passes);i++) {
      request->drawOptions=passes[i];request->called=NO;
      CGContextSaveGState(ctx.CGContext);
      make((__bridge void *)ctx,0,&transform,NFDrawThunk,request,MAX(sx,sy));
      CGContextRestoreGState(ctx.CGContext);
      if (!request->called) {complete=NO;break;}
    }
  }];
  if (!complete||!opaqueImage(image.CGImage)) return nil;
  NFReplayGrid *grid=[NFReplayGrid new];grid.image=image;grid.rect=bounds;
  return grid;
}
#endif
static BOOL replayRevisionMatches(CALayer *page,NFViewportState *state) {
  DrawPayload live={0};
  return page&&page.superlayer&&state.replayContainer.superlayer==page&&
#if NF_ENABLE_INDEPENDENT_COMPARE
#if NF_ENABLE_INDEPENDENT_HANDOFF
    // Camera activity advances native preview work without necessarily
    // changing the document. Input/edit invalidation and both retained
    // snapshot identities remain mandatory, including during a pinch.
    (previewRevisionFor(page)==state.replayPreview ||
     (!inputBlocksReplay() && (zoomFlag(page)||pinchTouch||
      (state.changed>0 && CACurrentMediaTime()-state.changed<.20))))&&
#else
    previewRevisionFor(page)==state.replayPreview&&
#endif
#endif
    objectField(page,0x101b64ca8)==state.replayContainer&&
    CGRectEqualToRect(page.bounds,state.replayBounds)&&payloadFor(page,&live)&&
    live.storage[0]==state.replayPage&&
    [state.replayStyle isEqualToData:[NSData dataWithBytes:live.audio length:sizeof(live.audio)]]&&
    sameReplayToken(contentToken(&live,YES),state.replayToken);
}
static CGSize replayPixelSize(UIWindow *window) {
  CGFloat scale=window.windowScene.screen.scale;
  return CGSizeMake(ceil(window.bounds.size.width*scale),ceil(window.bounds.size.height*scale));
}
#if NF_ENABLE_INDEPENDENT_COMPARE
#if !NF_ENABLE_INDEPENDENT_HANDOFF
static NFNativeTileComparison compareIndependentTiles(NSArray<NFVectorPaint *> *paints,
    NFNativeDisplayList *background,NSArray<NFReplayGrid *> *grids,CGRect bounds) {
  NFNativeTileComparison total={0};
  if (!background||!paints) return total;
  id<MTLDevice> device=MTLCreateSystemDefaultDevice();
  if (!device) return total;
  id<MTLCommandQueue> queue=[device newCommandQueue];
  CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  if (!queue||!rgb) {
    if (rgb) CGColorSpaceRelease(rgb);
    return total;
  }
  CGColorRef white=CGColorCreate(rgb,(CGFloat[]){1,1,1,1});
  CGColorSpaceRelease(rgb);
  if (!white) return total;
  NFIndependentPage *scene=[[NFIndependentPage alloc] initWithDevice:device bounds:bounds
      paper:white paperRecording:background ink:paints error:NULL];
  CGColorRelease(white);
  if (!scene) return total;
  for (NFReplayGrid *grid in grids) {
    CGImageRef image=grid.image.CGImage;
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    MTLTextureDescriptor *spec=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                          width:width height:height mipmapped:NO];
    spec.usage=MTLTextureUsageRenderTarget;
    spec.storageMode=MTLStorageModeShared;
    id<MTLTexture> texture=[device newTextureWithDescriptor:spec];
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    if (!texture||!commands||![scene encodeViewport:grid.rect texture:texture commandBuffer:commands]) continue;
    [commands commit];
    [commands waitUntilCompleted];
    if (commands.status!=MTLCommandBufferStatusCompleted) continue;
    NSMutableData *pixels=[NSMutableData dataWithLength:width*height*4];
    [texture getBytes:pixels.mutableBytes bytesPerRow:width*4 fromRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0];
    NFNativeTileComparison result=NFCompareNativeTilePixels(image,pixels,width*4);
    total.pixels+=result.pixels;
    total.different+=result.different;
    total.interior+=result.interior;
    total.textured+=result.textured;
  }
  return total;
}
#endif

static void compareIndependentPage(CALayer *layer,NFViewportState *state,DrawPayload payload,
    NFContentToken *token,NSArray<NFReplayGrid *> *grids,CGFloat scale) {
  dispatch_queue_t renderQueue=nativeQueue(layer);
  if (!renderQueue||replayBuildPending) return;
#if NF_ENABLE_INDEPENDENT_HANDOFF
  (void)grids; // Live integration no longer depends on resident native tiles.
#else
  if (!grids.count) return;
#endif
  replayBuildPending=YES;
  // Verify once per retained snapshot, away from active gestures.
  state.replayRetry=INFINITY;
  uint64_t serial=++state.replaySerial;
  CGRect bounds=state.replayBounds;
  void *page=(void *)payload.storage[0];
  ((void *(*)(void *))NFADDR(0x10138e258))(page);
  __weak CALayer *weakLayer=layer;
  dispatch_async(renderQueue,^{
    @autoreleasepool {
      CFTimeInterval started=CACurrentMediaTime();
      NSString *reason=nil;
      DrawPayload livePayload=payload;
      NFNativeDisplayList *objects=sameReplayToken(contentToken(&livePayload,YES),token)?
        recordPagePasses(payload,bounds,scale,NFPagePassObjects):nil;
      NSArray<NFVectorPaint *> *paints=objects?NFImportVectorDisplayList(objects,bounds,&reason):nil;
      NFNativeDisplayList *paper=paints?recordPagePasses(payload,bounds,scale,NFPagePassPaper):nil;
#if NF_ENABLE_INDEPENDENT_HANDOFF
      // Independently draw both native passes, not a replay of the converted
      // vector scene. A changed snapshot invalidates the entire preparation.
      NFReplayGrid *reference=paper&&sameReplayToken(contentToken(&livePayload,YES),token)?
          directPageReference(payload,bounds,scale):nil;
      BOOL referenceCurrent=reference&&sameReplayToken(contentToken(&livePayload,YES),token);
      NSArray<NFReplayGrid *> *referenceGrids=referenceCurrent?@[reference]:@[];
#endif
      ((void(*)(void *))NFADDR(0x10138e240))(page);
      double decodeMs=(CACurrentMediaTime()-started)*1000;
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
#if NF_ENABLE_INDEPENDENT_HANDOFF
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGColorRef white=rgb?CGColorCreate(rgb,(CGFloat[]){1,1,1,1}):NULL;
        if (rgb) CGColorSpaceRelease(rgb);
        NFIndependentPage *scene=white&&device&&paper&&paints?
          [[NFIndependentPage alloc] initWithDevice:device bounds:bounds paper:white paperRecording:paper ink:paints error:NULL]:nil;
        if (white) CGColorRelease(white);
        NSMutableArray<NFSourcePageSample *> *samples=[NSMutableArray array];
        for (NFReplayGrid *grid in referenceGrids) {
          CGImageRef image=grid.image.CGImage;
          if (!image) continue;
          [samples addObject:[[NFSourcePageSample alloc] initWithImage:image viewport:grid.rect]];
        }
        NFSourceFidelityReport report={0};
        BOOL matched=scene&&samples.count==referenceGrids.count&&NFSourceCompareWholePage(scene,device,samples,&report);
        NFNativeTileComparison result=report.totals;
#else
        NFNativeTileComparison result=compareIndependentTiles(paints,paper,grids,bounds);
#endif
        dispatch_async(dispatch_get_main_queue(),^{
          replayBuildPending=NO;
          CALayer *live=weakLayer;
          if (!replayEnabled()||serial!=state.replaySerial) return;
          if (!replayRevisionMatches(live,state)) {state.replayRetry=CACurrentMediaTime()+.5;return;}
#if NF_ENABLE_INDEPENDENT_HANDOFF
          ev(92,live,referenceGrids.count,referenceCurrent,bounds.size.width,bounds.size.height);
#endif
          ev(86,live,paints!=nil,paints.count,paper.entryCount,decodeMs);
          ev(87,live,result.pixels,result.different,result.interior,result.textured);
          if (reason) NSLog(@"[NFViewport] Independent comparison unavailable: %@",reason);
#if NF_ENABLE_INDEPENDENT_HANDOFF
          ev(93,live,matched,report.comparedSamples,report.rejectedSamples,report.texturedSamples);
          if (!matched||inputBlocksReplay()) {
            state.replayRetry=CACurrentMediaTime()+.5;
            return;
          }
          state.completePageVerified=YES;
          __weak NFViewportState *weakState=state;
          state.presenter=[[NFDrawablePresenter alloc] initWithIndependentPage:scene device:device
              report:^(NFDrawableResult value,uint64_t frame,CFTimeInterval request,CFTimeInterval presented,double detail) {
                if (!capturing||request<epoch) return;
                unsigned event=value>=NFDrawableCommitted?
                    80+(unsigned)(value-NFDrawableCommitted):70+(unsigned)value;
                ev(event,weakLayer,frame,request,presented,detail);
                if (value==NFDrawablePresented&&presented>0) {
                  successes++;
                  NFViewportState *current=weakState;
                  if (current&&current.replaySerial==serial&&current.lastEditEnd>0&&
                      request>=current.lastEditEnd&&presented>=current.lastEditEnd) {
                    ev(98,weakLayer,(presented-current.lastEditEnd)*1000,frame,serial,detail);
                    current.lastEditEnd=0;
                  }
                }
                if (value==NFDrawableUnavailable||value==NFDrawableSuperseded) failures++;
              }];
#endif
        });
      });
    }
  });
}
#else
static void buildReplay(CALayer *l,NFViewportState *s,DrawPayload payload,
                        NSArray<NFReplayGrid *> *grids,CGFloat scale) {
  dispatch_queue_t queue=nativeQueue(l);
  if (!queue||replayBuildPending||!grids.count) return;
  replayBuildPending=YES;
  s.replayRetry=CACurrentMediaTime()+2;
  uint64_t serial=++s.replaySerial;
  CGRect bounds=s.replayBounds;
  uintptr_t page=payload.storage[0];
  ((void *(*)(void *))NFADDR(0x10138e258))((void *)page);
  __weak CALayer *weakLayer=l;
  dispatch_async(queue,^{
    @autoreleasepool {
      CFTimeInterval started=CACurrentMediaTime();
      NFNativeDisplayList *list=recordPageCommands(payload,bounds,scale);
      ((void(*)(void *))NFADDR(0x10138e240))((void *)page);
      NFNativeTileComparison combined={0};
      BOOL valid=list!=nil;
      for (NFReplayGrid *grid in grids) {
        NFNativeTileComparison result=NFCompareNativeTile(list,grid.image.CGImage,grid.rect);
        combined.pixels+=result.pixels;combined.different+=result.different;
        combined.interior+=result.interior;combined.textured+=result.textured;
        valid&=result.pixels>0&&result.interior*10000<=result.pixels&&
               result.different*1000<=5*result.pixels;
      }
      NSMutableArray<NFNativeDisplayList *> *copies=[NSMutableArray array];
      if (valid) {
        [copies addObject:list];
        for (NSUInteger i=1;i<4;i++) {
          NFNativeDisplayList *copy=[list independentCopy];
          if (!copy) break;
          [copies addObject:copy];
        }
      }
      double elapsed=(CACurrentMediaTime()-started)*1000;
      dispatch_async(dispatch_get_main_queue(),^{
        replayBuildPending=NO;
        CALayer *layer=weakLayer;
        ev(69,layer,list.entryCount,elapsed,grids.count,copies.count);
        ev(76,layer,combined.pixels,combined.different,combined.interior,combined.textured);
        if (copies.count!=4||serial!=s.replaySerial||inputBlocksReplay()||
            !replayRevisionMatches(layer,s)) return;
        s.presenter=[[NFDrawablePresenter alloc] initWithRecordings:copies pageBounds:bounds
                                                           report:^(NFDrawableResult result,uint64_t frame,
                                                         CFTimeInterval request,CFTimeInterval presented,double detail) {
          if (!capturing||request<epoch) return;
          unsigned event=result>=NFDrawableCommitted?
                          80+(unsigned)(result-NFDrawableCommitted):70+(unsigned)result;
          ev(event,weakLayer,frame,request,presented,detail);
          if (result==NFDrawablePresented&&presented>0) successes++;
          if (result==NFDrawableUnavailable||result==NFDrawableSuperseded) failures++;
        }];
        CGSize size=replayPixelSize(s.window);
        [s.presenter preparePixelWidth:(NSUInteger)size.width pixelHeight:(NSUInteger)size.height];
      });
    }
  });
}
#endif
static void tickReplay(CALayer *l,NFViewportState *s,CALayer *container,CGRect visible,
                       CGFloat sx,CGFloat sy,BOOL zoom,CADisplayLink *link,BOOL primary) {
  if (!primary||!replayEnabled()||![s.window.windowScene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) {
    [s.presenter hide];return;
  }
  if (inputBlocksReplay()) {ev(78,l,1,0,0,0);[s.presenter hide];
#if NF_ENABLE_INDEPENDENT_HANDOFF
    ev(96,l,pencilDown,singleTouch,pinchTouch,MAX(0,editUntil-CACurrentMediaTime()));
#endif
    return;}
  DrawPayload payload={0};
  if (!payloadFor(l,&payload)) {resetReplay(s);ev(78,l,2,0,0,0);return;}
  NFContentToken *token=contentToken(&payload,YES);
  if (!token) {resetReplay(s);ev(78,l,3,0,0,0);return;}
  NSData *style=[NSData dataWithBytes:payload.audio length:sizeof(payload.audio)];
  uint64_t preview=previewRevisionFor(l);
  CFTimeInterval now=CACurrentMediaTime();
  BOOL snapshotChanged=!sameReplayToken(token,s.replayToken)||s.replayPage!=payload.storage[0]||
      ![s.replayStyle isEqualToData:style]||s.replayContainer!=container||!CGRectEqualToRect(s.replayBounds,l.bounds);
  BOOL previewChanged=preview!=s.replayPreview;
#if NF_ENABLE_INDEPENDENT_HANDOFF
  if (!snapshotChanged && !inputBlocksReplay() && (zoom||pinchTouch||
      (s.changed>0 && now-s.changed<.20))) previewChanged=NO;
#elif !NF_ENABLE_INDEPENDENT_COMPARE
  previewChanged=previewChanged&&!zoom&&(!s.changed||now-s.changed>.45);
#endif
  s.replayPreview=preview;
  if (snapshotChanged||previewChanged) {
#if NF_ENABLE_INDEPENDENT_HANDOFF
    unsigned changedMask=(!s.replayToken||token.rep!=s.replayToken.rep?1:0)|
        (!s.replayToken||token.objects!=s.replayToken.objects?2:0)|
        (s.replayPage!=payload.storage[0]?4:0)|
        (![s.replayStyle isEqualToData:style]?8:0)|
        (s.replayContainer!=container?16:0)|
        (!CGRectEqualToRect(s.replayBounds,l.bounds)?32:0);
    ev(94,l,changedMask,previewChanged,zoom,s.completePageVerified);
#endif
    resetReplay(s);
    s.replayToken=token;s.replayPage=payload.storage[0];s.replayStyle=style;s.replayContainer=container;s.replayBounds=l.bounds;
    ev(77,l,snapshotChanged,previewChanged,preview,0);
  }
  if (zoom) s.replayStableSince=0;
  else if (!s.replayStableSince) s.replayStableSince=now;

  if (!s.presenter) {
    ev(78,l,replayBuildPending?4:5,0,0,0);
    if (!zoom&&now-s.replayStableSince>.15&&now>=s.replayRetry&&
        !replayBuildPending) {
#if NF_ENABLE_INDEPENDENT_HANDOFF
      (void)visible;
      compareIndependentPage(l,s,payload,token,@[],MAX(sx,sy));
#else
      NSArray<NFReplayGrid *> *grids=tileGrids(container,visible,sx,sy);
      if (grids.count) {
#if NF_ENABLE_INDEPENDENT_COMPARE
        compareIndependentPage(l,s,payload,token,grids,MAX(sx,sy));
#else
        buildReplay(l,s,payload,grids,MAX(sx,sy));
#endif
      }
      else {s.replayRetry=now+.5;ev(78,l,6,0,0,0);}
#endif
    }
    return;
  }
  #if !NF_ENABLE_INDEPENDENT_HANDOFF
  if (!zoom&&(!s.changed||now-s.changed>.20)) {[s.presenter hide];return;}
  #endif
  CALayer *window=s.window.layer;
  CGRect viewport=[l convertRect:window.bounds fromLayer:window];
  CGSize size=replayPixelSize(s.window);
#if NF_ENABLE_INDEPENDENT_HANDOFF
  ev(95,l,s.completePageVerified,s.presenter!=nil,zoom,pinchTouch);
  if (!s.completePageVerified) {[s.presenter hide];return;}
  // From this point on, the entire immutable page is available to the
  // independent encoder. Camera movement never requests reference tiles.
#endif
  ev(79,l,link.targetTimestamp,sx,sy,zoom);
  __weak CALayer *weakLayer=l;
  __weak NFViewportState *weakState=s;
  uint64_t serial=s.replaySerial;
  [s.presenter showInPage:l aboveTiles:container viewport:viewport pixelWidth:(NSUInteger)size.width
              pixelHeight:(NSUInteger)size.height deadline:link.targetTimestamp validContent:^BOOL{
    NFViewportState *state=weakState;
    return state&&replayEnabled()&&serial==state.replaySerial&&!inputBlocksReplay()&&
           replayRevisionMatches(weakLayer,state);
  }];
}
#endif

@interface NFViewportController:NSObject
-(void)tick:(CADisplayLink *)link;
@end
@implementation NFViewportController
-(void)tick:(CADisplayLink *)link {
  if(!enabled||!drawableClass||!pageMetadata)return;
#if NF_ENABLE_DRAWABLE_REPLAY && !NF_ENABLE_INDEPENDENT_COMPARE
  if (!capturing) return;
#endif
  CFTimeInterval now=CACurrentMediaTime();diagFrame++;
  ev(6,nil,link.timestamp,link.targetTimestamp,link.duration,states.count);
  if(now-lastScan>.12){
    lastScan=now;ev(7,nil,0,0,0,0);
    for(UIScene *sc in UIApplication.sharedApplication.connectedScenes){
      if(![sc isKindOfClass:UIWindowScene.class]||sc.activationState==UISceneActivationStateBackground||sc.activationState==UISceneActivationStateUnattached)continue;
      for(UIWindow *w in ((UIWindowScene *)sc).windows)if(!w.hidden){
        unsigned limit=6000;collect(w.layer,w,&limit);
      }
    }
  }
  unsigned rendered=0;
#if NF_ENABLE_DRAWABLE_REPLAY
  CALayer *primary=nil;
  if (replayEnabled()) {
    CGFloat largest=0;
    for (CALayer *candidate in states.keyEnumerator) {
      NFViewportState *state=[states objectForKey:candidate];
      UIWindow *window=state.window;
      if (!window||![window.windowScene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]||
          !inVisibleTree(candidate,window.layer)) continue;
      CGRect overlap=CGRectIntersection(window.bounds,[window.layer convertRect:candidate.bounds fromLayer:candidate]);
      CGFloat area=validRect(overlap)?overlap.size.width*overlap.size.height:0;
      if (area>largest) {primary=candidate;largest=area;}
    }
  }
#endif
  if(!states.count)ev(53,nil,0,0,0,0);
  for(CALayer *l in states.keyEnumerator.allObjects){
    NFViewportState *s=[states objectForKey:l];
    UIWindow *w=s.window;
    id candidate=objectField(l,0x101b64ca8);
    CALayer *container=[candidate isKindOfClass:CALayer.class]?candidate:nil;
    CGRect r;CGFloat sx,sy;
    if(!container){ev(9,l,0,0,0,0);clear(s);continue;}
    if(container.superlayer!=l){ev(10,l,0,0,0,0);clear(s);continue;}
    if(w.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark){ev(11,l,0,0,0,0);clear(s);continue;}
    if(!actualViewport(l,container,w,&r,&sx,&sy)){clear(s);continue;}
    if(s.cover){
      CALayer *p=s.cover.presentationLayer;
      ev(45,l,p!=nil,p.contents!=nil,p.opacity,s.cover.superlayer==l);
    }
    ev(54,l,sx,sy,r.size.width,r.size.height);
    BOOL known=s.sx>0&&s.sy>0;
    double delta=known?log(sx/s.sx):0;
    BOOL scaleChanged=known&&(fabs(delta)>.0003||fabs(sy/s.sy-1)>.0003);
    if(known&&s.lastSample>0){
      double dt=fmax(.004,now-s.lastSample);
      s.logVelocity=.55*s.logVelocity+.45*fmax(-8,fmin(8,delta/dt));
    }
    s.lastSample=now;s.sx=sx;s.sy=sy;
    BOOL zoom=zoomFlag(l)||scaleChanged;
    if(zoom)s.changed=now;
#if NF_ENABLE_DRAWABLE_REPLAY
    if (replayEnabled()) {
#if NF_ENABLE_INDEPENDENT_HANDOFF
      if (s.cover||s.pending) clear(s);
#endif
      tickReplay(l,s,container,r,sx,sy,zoom,link,l==primary);
    }
#if NF_ENABLE_INDEPENDENT_HANDOFF
    // Keep the stock tile path underneath the independent presenter. Avoid
    // simultaneous legacy viewport covers during production handoff.
    if (replayEnabled()) continue;
#endif
#if !NF_ENABLE_INDEPENDENT_COMPARE
    continue;
#endif
#endif
    if(!zoom&&(!s.changed||now-s.changed>.40)){ev(22,l,scaleChanged,zoomFlag(l),now-s.changed,0);clear(s);continue;}
    if(!zoom&&nativeCoverage(container,s.cover,r,sx,sy)){
      ev(23,l,0,0,0,0);clear(s);continue;
    }
    DrawPayload payload={0};
    if(!payloadFor(l,&payload)){clear(s);continue;}
    uint64_t preview=previewRevisionFor(l);
    if(preview!=s.previewRevision){ev(67,l,s.previewRevision,preview,0,0);s.previewRevision=preview;}
    NFContentToken *token=contentToken(&payload,NO);
    if(!token){ev(66,l,0,0,0,0);clear(s);continue;}
    if((s.cover&&(s.page!=payload.storage[0]||s.coverToken.rep!=token.rep))||
       (s.pending&&s.pendingToken&&(s.requestedPage!=payload.storage[0]||s.pendingToken.rep!=token.rep))){
      ev(62,l,0,0,0,0);
      if(s.pending){cancelMailbox(s.pendingNumber);s.pendingToken=nil;}
      [s.cover removeFromSuperlayer];s.cover=nil;s.coverToken=nil;s.page=0;s.generation++;
    }
    // Retain usable, page-aligned coverage during in-flight work; no fixed
    // 300ms cooldown. Remove only if it is obsolete, too stale or offscreen.
    if(s.cover){
      double fraction=coverageFraction(s.rect,r),density=coverDensity(s,sx,sy);
      if(fraction<.10||density<.45||now-s.installed>.30){
        [s.cover removeFromSuperlayer];s.cover=nil;s.coverToken=nil;s.page=0;ev(46,l,fraction,density,0,0);
      }else if(fraction>=.995&&density>=.995){
        ev(35,l,fraction,density,0,0);continue;
      }else ev(61,l,fraction,density,0,0);
    }
    
    // A bounded, latency-aware overscan covers geometry drift during ONE
    // in-flight draw. This is not a tile-cache or multi-resolution expansion.
    double factor=exp(fmax(0,s.logVelocity)*fmin(.05,renderLatency));
    factor=fmax(1,fmin(1.18,factor));
    double margin=fmax(.025,fmin(.12,fmax(0,-s.logVelocity)*fmin(.05,renderLatency)*.5+.025));
    CGRect drawRect=CGRectIntersection(l.bounds,CGRectInset(r,-r.size.width*margin,-r.size.height*margin));
    if(!validRect(drawRect))drawRect=r;
    double dsx=sx*factor,dsy=sy*factor;
    if(ceil(drawRect.size.width*dsx)*ceil(drawRect.size.height*dsy)>10000000){drawRect=r;dsx=sx;dsy=sy;}
    if(jobInFlight){
      if(s.pending&&s.pendingToken.rep==token.rep&&s.requestedPage==payload.storage[0]&&updateMailbox(s.pendingNumber,drawRect,dsx,dsy))
        ev(64,l,s.pendingNumber,dsx,dsy,0);
      else ev(58,l,0,0,0,0);
      continue;
    }
    dispatch_queue_t queue=nativeQueue(l);
    if(!queue){ev(56,l,0,0,0,0);continue;}
    ev(39,l,drawRect.size.width*dsx,drawRect.size.height*dsy,dsx,dsy);
    submitViewport(l,s,payload,drawRect,dsx,dsy,queue,token);
    rendered++;
  }
  ev(47,nil,(CACurrentMediaTime()-now)*1000,rendered,successes,failures);
}
@end
static NFViewportController *controller;
static void start(void) {
  if(controller)return;
  ev(1,nil,0,0,0,0);initStatus=1;
  slide=(uintptr_t)_dyld_get_image_vmaddr_slide(0);
  if(*(uint32_t *)NFADDR(0x100a45190)!=0xd103c3ff||
     *(uint32_t *)NFADDR(0x100a42388)!=0xa9be4ff4||
     *(uint32_t *)NFADDR(0x100a41f68)!=0xd102c3ff){initStatus=2;ev(2,nil,*(uint32_t *)NFADDR(0x100a45190),*(uint32_t *)NFADDR(0x100a42388),*(uint32_t *)NFADDR(0x100a41f68),0);return;}
  drawableClass=NSClassFromString(@"NotesKit.DrawableTiledLayer");
  if(!drawableClass)drawableClass=objc_lookUpClass("_TtC8NotesKit18DrawableTiledLayer");
  if(!drawableClass||![drawableClass isSubclassOfClass:CALayer.class]){initStatus=3;ev(3,nil,0,0,0,0);return;}
  pageMetadata=((void *(*)(void))NFADDR(0x100a42368))();
  if(!pageMetadata){initStatus=4;ev(4,nil,0,0,0,0);return;}
  states=[NSMapTable weakToStrongObjectsMapTable];controller=[NFViewportController new];
#if NF_ENABLE_DRAWABLE_REPLAY
  if (!NF_ENABLE_INDEPENDENT_COMPARE || NF_ENABLE_INDEPENDENT_HANDOFF) {
    Method sendEvent=class_getInstanceMethod(UIWindow.class,@selector(sendEvent:));
    if (sendEvent) nativeSendEvent=method_setImplementation(sendEvent,(IMP)replaySendEvent);
  }
#endif
  displayLink=[CADisplayLink displayLinkWithTarget:controller selector:@selector(tick:)];
  displayLink.preferredFrameRateRange=CAFrameRateRangeMake(60,120,120);
  [displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  initStatus=5;ev(5,nil,0,0,0,0);
  NSLog(@"[NFViewport] direct page rendering enabled");
}

static UIWindow *diagWindow;
static __weak UIWindow *hostWindow;
static UIButton *diagButton;
static UILabel *diagLabel;
static NSUInteger startSuccess, startFailure;
static uint64_t initialCounts[NF_EVENT_COUNT];
#if NF_ENABLE_INDEPENDENT_COMPARE
static NFNativeTileComparison compareQuartzProducer(NFNativeTileProgram *program,CGImageRef image) {
  NFNativeTileComparison none={0};
  size_t width=program.width,height=program.height;
  if (!image||width<5||height<5||width*height>2000000) return none;
  id<MTLDevice> device=MTLCreateSystemDefaultDevice();
  NFQuartzMetalSurface *surface=[[NFQuartzMetalSurface alloc] initWithDevice:device width:width height:height
                                                                  recording:program.commands];
  id<MTLCommandQueue> queue=[device newCommandQueue];
  if (!surface||!queue) return none;
  size_t stride=(width*4+255)&~(size_t)255;
  __attribute__((objc_precise_lifetime)) id<MTLBuffer> pixels=
      [device newBufferWithLength:stride*height options:MTLResourceStorageModeShared];
  if (!pixels) return none;
  CGRect grid=CGRectMake(0,0,width,height);
  CGColorRef background=program.opaqueTarget?CGColorGetConstantColor(kCGColorBlack):NULL;
  [surface renderViewport:grid modelYDown:NO clip:grid background:background];
  id<MTLCommandBuffer> command=[queue commandBuffer];
  id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
  if (!blit) return none;
  [blit copyFromTexture:surface.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
             sourceSize:MTLSizeMake(width,height,1) toBuffer:pixels destinationOffset:0
     destinationBytesPerRow:stride destinationBytesPerImage:stride*height];
  [blit endEncoding];
  [command commit];
  [command waitUntilCompleted];
  if (command.status!=MTLCommandBufferStatusCompleted) return none;
  NSData *data=[NSData dataWithBytesNoCopy:pixels.contents length:stride*height freeWhenDone:NO];
  return NFCompareNativeTilePixels(image,data,stride);
}

static void armNativeProducerCheck(CFTimeInterval session,BOOL requireObjectOnTop) {
  BOOL armed=initStatus==5&&NFRequestNativeTileComparison(requireObjectOnTop,
      ^(CGImageRef image,NFNativeTileProgram *program,BOOL exact,BOOL hasOnTop) {
        if (!capturing||epoch!=session) return;
        double pixels=image?(double)CGImageGetWidth(image)*CGImageGetHeight(image):0;
        ev(89,nil,pixels,exact,hasOnTop,program.commands.entryCount);
        if (exact && image && program) {
          UIImage *source=[UIImage imageWithCGImage:image];
          dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            NFNativeTileComparison gpu=compareQuartzProducer(program,source.CGImage);
            dispatch_async(dispatch_get_main_queue(),^{
              if (capturing&&epoch==session) ev(hasOnTop?91:90,nil,gpu.pixels,gpu.different,gpu.interior,gpu.textured);
            });
          });
        }
        if (!hasOnTop&&!requireObjectOnTop) armNativeProducerCheck(session,YES);
      });
  ev(88,nil,armed,requireObjectOnTop,0,0);
}
#endif
@interface NFViewportDiagWindow:UIWindow
@end
@implementation NFViewportDiagWindow
-(UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
  UIView *v=[super hitTest:p withEvent:event];
  return v && (v==diagButton || [v isDescendantOfView:diagButton])?v:nil;
}
@end
@interface NFViewportDiagControl:NSObject
-(void)toggle:(UIButton *)sender;
@end
static NFViewportDiagControl *diagControl;
static NSString *statusText(void){
  if(initStatus==2)return @"ABI signature mismatch";
  if(initStatus==3)return @"Layer class not found";
  if(initStatus==4)return @"Page metadata missing";
  if(initStatus!=5)return @"Renderer not initialized";
  #if NF_ENABLE_INDEPENDENT_HANDOFF
  for (NFViewportState *state in states.objectEnumerator) {
    if (state.completePageVerified && state.presenter) return @"Independent page prepared";
  }
  return @"Waiting for a verified page";
  #elif NF_ENABLE_INDEPENDENT_COMPARE
  return capturing?@"Comparing independent ink":@"Start vector comparison";
  #elif NF_ENABLE_DRAWABLE_REPLAY
  if (!capturing) return @"Tap to start native replay";
  for (NFViewportState *state in states.objectEnumerator) {
    if (state.presenter) return [NSString stringWithFormat:@"Ready | %lu presented",(unsigned long)(successes-startSuccess)];
  }
  return @"Waiting for a verified page";
#else
  return [NSString stringWithFormat:@"V4 | draws %lu | layers %lu",(unsigned long)successes,(unsigned long)states.count];
#endif
}
@implementation NFViewportDiagControl
-(void)toggle:(UIButton *)sender {
  if(exporting)return;
  if(!capturing){
    nEvents=dropped=0;epoch=CACurrentMediaTime();diagFrame=0;
    startSuccess=successes;startFailure=failures;
    memcpy(initialCounts,counts,sizeof(counts));capturing=YES;
#if NF_ENABLE_DRAWABLE_REPLAY
    lastScan=0;
#if !NF_ENABLE_INDEPENDENT_HANDOFF
    pencilDown=singleTouch=pinchTouch=NO;
    editUntil=0;
#endif
#endif
#if NF_ENABLE_NATIVE_DISPLAY_CAPTURE && !NF_ENABLE_INDEPENDENT_COMPARE
    captureRequested=YES;
#endif
    ev(48,nil,initStatus,states.count,successes,failures);
#if NF_ENABLE_INDEPENDENT_COMPARE
    armNativeProducerCheck(epoch,NO);
#endif
    [sender setTitle:@"Stop + export" forState:UIControlStateNormal];
    return;
  }
  ev(49,nil,initStatus,states.count,successes,failures);
  capturing=NO;exporting=YES;
#if NF_ENABLE_INDEPENDENT_COMPARE
  NFCancelNativeTileComparison();
#endif
#if NF_ENABLE_DRAWABLE_REPLAY && !NF_ENABLE_INDEPENDENT_HANDOFF
  for (NFViewportState *state in states.objectEnumerator) resetReplay(state);
#endif
  [sender setTitle:@"Exporting..." forState:UIControlStateNormal];
  NSUInteger n=nEvents, lost=dropped;
  NSData *copy=[NSData dataWithBytes:events length:n*sizeof(NFEvent)];
  uint64_t summary[NF_EVENT_COUNT];memcpy(summary,counts,sizeof(summary));
  NSMutableString *header=[NSMutableString stringWithFormat:@"# NFViewport diagnostic,init_status=%ld,events=%lu,dropped=%lu,successes_during=%lu,failures_during=%lu\n",(long)initStatus,(unsigned long)n,(unsigned long)lost,(unsigned long)(successes-startSuccess),(unsigned long)(failures-startFailure)];
  for(unsigned i=1;i<sizeof(eventNames)/sizeof(eventNames[0]);i++)
    [header appendFormat:@"# %@,total=%llu,during=%llu\n",eventNames[i],(unsigned long long)summary[i],(unsigned long long)(summary[i]-initialCounts[i])];
  [header appendString:@"time_s,frame,event,layer,a,b,c,d\n"];
  NSString *prefix=[header copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
    NSString *name=[NSString stringWithFormat:@"NFViewportDiag-%lld.csv",(long long)NSDate.date.timeIntervalSince1970];
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    FILE *file=fopen(url.fileSystemRepresentation,"w");BOOL ok=file!=NULL;
    if(file){
      fputs(prefix.UTF8String,file);
      const NFEvent *p=copy.bytes;
      for(NSUInteger i=0;i<n;i++)
        fprintf(file,"%.6f,%u,%s,%llx,%.12g,%.12g,%.12g,%.12g\n",p[i].t,p[i].frame,eventNames[p[i].event].UTF8String,(unsigned long long)p[i].layer,p[i].a,p[i].b,p[i].c,p[i].d);
      ok=fclose(file)==0;
    }
    dispatch_async(dispatch_get_main_queue(),^{
      exporting=NO;[diagButton setTitle:@"Viewport trace 4" forState:UIControlStateNormal];
      if(!ok){diagLabel.text=@"Export failed";return;}
      UIViewController *vc=hostWindow.rootViewController;
      while(vc.presentedViewController)vc=vc.presentedViewController;
      if(!vc)return;
      UIActivityViewController *share=[[UIActivityViewController alloc]initWithActivityItems:@[url] applicationActivities:nil];
      share.popoverPresentationController.sourceView=vc.view;
      share.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(vc.view.bounds),CGRectGetMaxY(vc.view.bounds)-50,1,1);
      [vc presentViewController:share animated:YES completion:nil];
    });
  });
}
@end
static void attachDiag(void){
  UIWindow *w=nil;UIWindowScene *scene=nil;
  for(UIScene *sc in UIApplication.sharedApplication.connectedScenes){
    if(![sc isKindOfClass:UIWindowScene.class]||![sc.session.role isEqualToString:UIWindowSceneSessionRoleApplication]||sc.activationState==UISceneActivationStateBackground||sc.activationState==UISceneActivationStateUnattached)continue;
    for(UIWindow *candidate in ((UIWindowScene *)sc).windows){
      if(candidate==diagWindow||candidate.hidden||!candidate.rootViewController||candidate.alpha<.01)continue;
      if(!w||candidate.isKeyWindow){w=candidate;scene=(UIWindowScene *)sc;}
      if(candidate.isKeyWindow)break;
    }
    if(w.isKeyWindow)break;
  }
  if(!w||!scene)return;
  hostWindow=w;
  if(diagWindow.windowScene==scene&&!diagWindow.hidden){diagLabel.text=statusText();return;}
  diagWindow.hidden=YES;
  NFViewportDiagWindow *overlay=[[NFViewportDiagWindow alloc]initWithWindowScene:scene];
  overlay.frame=scene.coordinateSpace.bounds;overlay.backgroundColor=UIColor.clearColor;
  overlay.windowLevel=UIWindowLevelStatusBar+10;
  UIViewController *vc=[UIViewController new];vc.view.backgroundColor=UIColor.clearColor;
  overlay.rootViewController=vc;
  diagButton=[UIButton buttonWithType:UIButtonTypeSystem];
  diagButton.translatesAutoresizingMaskIntoConstraints=NO;
  diagButton.backgroundColor=[UIColor colorWithRed:.10 green:.16 blue:.25 alpha:.96];diagButton.layer.cornerRadius=9;
  diagButton.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
  [diagButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  [diagButton setTitle:capturing?@"Stop + export":@"Viewport trace" forState:UIControlStateNormal];
  [diagButton addTarget:diagControl action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];
  diagLabel=[UILabel new];diagLabel.translatesAutoresizingMaskIntoConstraints=NO;
  diagLabel.text=statusText();diagLabel.textColor=UIColor.whiteColor;diagLabel.backgroundColor=[UIColor colorWithWhite:.12 alpha:.88];
  diagLabel.textAlignment=NSTextAlignmentCenter;diagLabel.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
  diagLabel.adjustsFontSizeToFitWidth=YES;diagLabel.minimumScaleFactor=.65;diagLabel.layer.cornerRadius=5;diagLabel.clipsToBounds=YES;
  [vc.view addSubview:diagButton];[vc.view addSubview:diagLabel];
  [NSLayoutConstraint activateConstraints:@[
    [diagButton.trailingAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.trailingAnchor constant:-18],
    [diagButton.bottomAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.bottomAnchor constant:-100],
    [diagButton.widthAnchor constraintEqualToConstant:132],[diagButton.heightAnchor constraintEqualToConstant:42],
    [diagLabel.trailingAnchor constraintEqualToAnchor:diagButton.trailingAnchor],
    [diagLabel.bottomAnchor constraintEqualToAnchor:diagButton.topAnchor constant:-4],
    [diagLabel.widthAnchor constraintEqualToConstant:210],[diagLabel.heightAnchor constraintEqualToConstant:22]
  ]];
  diagWindow=overlay;overlay.hidden=NO;
}
__attribute__((constructor))static void initialize(void){
  dispatch_async(dispatch_get_main_queue(),^{
    diagControl=[NFViewportDiagControl new];
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for(NSString *notification in @[UIApplicationDidBecomeActiveNotification,UISceneDidActivateNotification,UIWindowDidBecomeKeyNotification])
      [nc addObserverForName:notification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){start();attachDiag();}];
    start();attachDiag();
    NSTimer *timer=[NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *t){if(initStatus!=2)start();attachDiag();}];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  });
}
