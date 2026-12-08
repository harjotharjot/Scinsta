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

// Noteful 1.5.3 V4 only. Native page draw ABI reconstructed from ARM64.
static uintptr_t slide;
static Class drawableClass;
static void *pageMetadata;
static BOOL enabled=YES;
static NSMapTable<CALayer *,id> *states;
static CFTimeInterval lastScan;
static CADisplayLink *displayLink;
static NSUInteger successes, failures;
// Main-thread ownership of all state; workers own immutable requests.
static unsigned activeBuilds, activeRenders;
static uint64_t editEpoch;
static BOOL penDown, directSession, directMulti, directMoved, directSuppressed;
static CGPoint directStart;
static CFTimeInterval editUntil;
static IMP originalSendEvent;
static dispatch_queue_t gpuWork;
extern id NFBuildHybridScene(NSData *,CGImageRef,CGRect,CGRect,double,NSString **);
extern BOOL NFCompareNativeImages(CGImageRef,CGImageRef,NSString **);
extern CGImageRef NFRenderHybridFrame(id,CGRect,CGRect,NSUInteger,NSUInteger,double *,double *) CF_RETURNS_RETAINED;
extern void NFHybridPurgeFreeBuffers(void);
// Main-thread instrumentation; bounded memory, no I/O in the rendering loop.
typedef struct { double t,a,b,c,d; uint64_t layer; uint32_t frame; uint16_t event; } NFEvent;
enum { NF_CAP=100000 };
static NFEvent events[NF_CAP];
static NSUInteger nEvents, dropped;
static uint32_t diagFrame;
static BOOL capturing, exporting;
static CFTimeInterval epoch;
static NSInteger initStatus;
static uint64_t counts[88];
static NSMutableArray<NSString *> *validationReports;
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
 @"render_failed",@"no_layers",@"coverage_state",@"private_content_rect_invalid",@"queue_unavailable",@"async_submitted",@"async_busy",@"async_completed",@"async_stale",@"cover_retained",@"revision_changed",@"async_failed",@"mailbox_refresh",@"mailbox_used",@"content_token_missing",@"preview_revision_observed",@"mailbox_cancelled",@"hybrid_build_begin",@"hybrid_bitmap_valid",@"hybrid_gpu_valid",@"hybrid_build_rejected",@"hybrid_frame_submitted",@"hybrid_frame_completed",@"hybrid_frame_installed",@"hybrid_frame_stale",@"hybrid_input_invalidated",@"hybrid_fallback",@"hybrid_snapshot_changed",@"native_grid_sample",@"native_pass_test",@"native_grid_gpu_test",@"native_grid_gate_failed",@"native_grid_gate_passed"
};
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
  uint64_t drawFlags;
  uint64_t drawMode; // 0: two contexts (1 then 14); otherwise one native option mask
  double drawMs;
  int resultCode;
} DrawPayload;
extern void NFDrawThunk(void);
extern void NFReadSnapshot(void *fn, void *box, void **result);
extern void NFInvokePage(void *fn, void *storage, void *ctx, void *ctxWitness,
                         void *metadata, void *pageWitness, CGRect rect, uint64_t flags);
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
               (void *)p->storage[3],(void *)p->storage[4],p->rect,p->drawFlags);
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
static BOOL getRect(CALayer *obj,uintptr_t addr,CGRect *out) {
  void *p=field(obj,addr,sizeof(*out));if(!p)return NO;
  memcpy(out,p,sizeof(*out));return validRect(*out);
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
  for(int i=3;i<sizeof(pixels);i+=4)if(pixels[i]<250)return NO;
  return YES;
}
static UIImage *renderPagePixels(DrawPayload *payload,CGRect rect,NSUInteger width,NSUInteger height) {
  if(!validRect(rect)||width<1||height<1||width>8192||height>8192||width*(double)height>10000000){payload->resultCode=38;return nil;}
  CFTimeInterval drawStart=CACurrentMediaTime();ev(39,nil,width,height,0,0);
  // Reproduce the native tile pixel grid without an extra ceil or resampling.
  CGFloat sx=(double)width/rect.size.width,sy=(double)height/rect.size.height;
  CGAffineTransform transform=CGAffineTransformMake(sx,0,0,sy,-rect.origin.x*sx,-rect.origin.y*sy);
  UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat new];
  format.scale=1;format.opaque=NO;format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
  UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]initWithSize:CGSizeMake(width,height) format:format];
  payload->rect=rect;
  NativeContext make=(NativeContext)NFADDR(0x100a45190);
  // Native tile rendering uses a flag-1 background pass at 0x100a40f0c
  // and a flag-14 object composition pass at 0x100a41450. Recreate
  // separate drawing contexts in that order. Never present until an
  // independent native-tile reference has accepted this adapter.
  __block BOOL complete=NO;
  UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
    payload->called=NO;payload->drawFlags=payload->drawMode?:1;
    CGContextSaveGState(ctx.CGContext);
    make((__bridge void *)ctx,0,&transform,NFDrawThunk,payload,MAX(sx,sy));
    CGContextRestoreGState(ctx.CGContext);
    BOOL background=payload->called;
    if(payload->drawMode){complete=background;return;}
    payload->called=NO;payload->drawFlags=14;
    CGContextSaveGState(ctx.CGContext);
    make((__bridge void *)ctx,0,&transform,NFDrawThunk,payload,MAX(sx,sy));
    CGContextRestoreGState(ctx.CGContext);
    complete=background&&payload->called;
  }];
  payload->called=complete;
  payload->drawMs=(CACurrentMediaTime()-drawStart)*1000;
  if(!payload->called){payload->resultCode=42;return nil;}
  if(!opaqueImage(image.CGImage)){payload->resultCode=43;return nil;}
  payload->resultCode=0;return image;
}
// This is the same lock-protected optional display-page-representation
// accessor used in the native page draw at 0x100a41ff4..0x100a42010.
// Returned Swift class reference is owned; keep it alive across each job
// and while the cover is visible, avoiding address-reuse false matches.
@interface NFContentToken:NSObject
@property(nonatomic) void *rep;
@property(nonatomic) void *objects;
@end
@implementation NFContentToken
-(void)dealloc {
  if(_rep)((void(*)(void *))NFADDR(0x10138e240))(_rep);
  if(_objects)((void(*)(void *))NFADDR(0x10138e240))(_objects);
}
@end
static BOOL sameToken(NFContentToken *a,NFContentToken *b){
  return a&&b&&a.rep==b.rep&&a.objects==b.objects;
}
static NFContentToken *contentToken(DrawPayload *p){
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
  // Native 0x100a42014..0x100a42030 reads a SECOND snapshot from
  // the display-page object (+0x28) and passes it into the object draw.
  // Retain the box around the accessor exactly as the native caller does.
  NFContentToken *token=[NFContentToken new];token.rep=snapshot;
  void *objectBox=*(void **)(p->storage[0]+0x28);
  if(!objectBox)return nil;
  ((void *(*)(void *))NFADDR(0x10138e258))(objectBox);
  void *objects=NULL;NFReadSnapshot((void *)NFADDR(0x10124676c),objectBox,&objects);
  ((void(*)(void *))NFADDR(0x10138e240))(objectBox);
  if(!objects)return nil;
  token.objects=objects;return token;
}
@interface NFViewportState:NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,weak) CALayer *nativeContainer;
@property(nonatomic,strong) CALayer *cover;
@property(nonatomic,strong) NFContentToken *token;
@property(nonatomic,strong) NSData *style;
@property(nonatomic,strong) id scene;
@property(nonatomic) uintptr_t page;
@property(nonatomic) CGRect rect,validatedRect,captureRect;
@property(nonatomic) CGFloat sx,sy,coverSX,coverSY;
@property(nonatomic) CFTimeInterval changed,lastSample,stableSince,lastScheduled,lastInstall;
@property(nonatomic) double logVelocity,renderLatency;
@property(nonatomic) NSUInteger gpuMisses;
@property(nonatomic) CFTimeInterval gpuRetryAfter;
@property(nonatomic) uint64_t generation,previewRevision,drawMode;
@property(nonatomic) CFTimeInterval nextValidation;
@property(nonatomic) BOOL pendingBuild,pendingRender,bitmapValidated,attempted;
@end
@implementation NFViewportState
@end
static void hideCover(NFViewportState *s){
  if(s.cover){ev(46,s.cover.superlayer,0,0,0,0);[CATransaction begin];[CATransaction setDisableActions:YES];[s.cover removeFromSuperlayer];[CATransaction commit];}
  s.cover=nil;s.rect=CGRectNull;s.coverSX=s.coverSY=0;
}
static void clear(NFViewportState *s){
  hideCover(s);s.generation++;s.token=nil;s.style=nil;s.scene=nil;s.page=0;
  s.bitmapValidated=s.attempted=NO;s.drawMode=0;s.nextValidation=0;s.gpuMisses=0;s.gpuRetryAfter=0;s.nativeContainer=nil;s.validatedRect=CGRectNull;s.captureRect=CGRectNull;s.stableSince=0;
  // Do not clear pending flags until the owning worker returns.
}
static BOOL editBlocked(void){return penDown||directSuppressed||CACurrentMediaTime()<editUntil;}
static void hideForInput(BOOL invalidate){
  for(NFViewportState*s in states.objectEnumerator.allObjects){
    if(invalidate)clear(s);else hideCover(s);
  }
}
static void beginEdit(void){
  ++editEpoch;editUntil=CACurrentMediaTime()+.45;hideForInput(YES);ev(77,nil,editEpoch,0,0,0);
}
static void nfSendEvent(UIWindow *self,SEL cmd,UIEvent *event){
  BOOL pageWindow=NO;
  if(NSThread.isMainThread)for(NFViewportState*s in states.objectEnumerator){if(s.window==self){pageWindow=YES;break;}}
  if(pageWindow&&[self.windowScene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]){
    if(event.type==UIEventTypePresses)beginEdit();
    if(event.type==UIEventTypeTouches){
      NSUInteger direct=0;BOOL pencil=NO,pencilBegan=NO,hadDirect=NO,includesPencil=NO;CGPoint point=CGPointZero;
      for(UITouch*t in event.allTouches){
        if(t.window!=self)continue;
        BOOL active=t.phase!=UITouchPhaseEnded&&t.phase!=UITouchPhaseCancelled;
        if(t.type==UITouchTypePencil){includesPencil=YES;if(active)pencil=YES;if(t.phase==UITouchPhaseBegan)pencilBegan=YES;}
        else if(t.type==UITouchTypeDirect){hadDirect=YES;if(active){direct++;point=[t locationInView:self];}}
      }
      if(pencilBegan||(!penDown&&pencil)){directSession=directMulti=directMoved=directSuppressed=NO;beginEdit();}
      if(includesPencil){if(penDown&&!pencil)editUntil=CACurrentMediaTime()+.45;penDown=pencil;}
      if(penDown)editUntil=CACurrentMediaTime()+.45;
      if(hadDirect&&!penDown){
        if(direct&&!directSession){directSession=YES;directMulti=direct>=2;directMoved=NO;directStart=point;}
        if(direct>=2){
          if(!directMulti&&directMoved)beginEdit();
          directMulti=YES;directSuppressed=NO;
        }else if(direct==1&&!directMulti){
          if(hypot(point.x-directStart.x,point.y-directStart.y)>2)directMoved=YES;
          if(!directSuppressed){directSuppressed=YES;hideForInput(NO);}
        }else if(!direct&&directSession){
          if(!directMulti)beginEdit();
          directSession=directMulti=directMoved=directSuppressed=NO;
        }
      }
    }
  }
  ((void(*)(id,SEL,UIEvent*))originalSendEvent)(self,cmd,event);
}
static void installInputGuard(void){
  if(originalSendEvent)return;
  Method m=class_getInstanceMethod(UIWindow.class,@selector(sendEvent:));
  if(m)originalSendEvent=method_setImplementation(m,(IMP)nfSendEvent);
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
static BOOL sameRect(CGRect a,CGRect b,CGFloat sx,CGFloat sy) {
  return validRect(a)&&validRect(b)&&fabs(a.origin.x-b.origin.x)*sx<0.25&&fabs(a.origin.y-b.origin.y)*sy<0.25&&fabs(a.size.width-b.size.width)*sx<0.25&&fabs(a.size.height-b.size.height)*sy<0.25;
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
// Copy independent reference inputs from the actual native tile layers, not
// from NFInvokePage. No UIKit/CALayer reads from a worker queue.
@interface NFNativeTile:NSObject
@property(nonatomic,strong) UIImage *image;
@property(nonatomic) CGRect frame;
@property(nonatomic) CGFloat z;
@property(nonatomic) NSUInteger order;
@end
@implementation NFNativeTile
@end
static BOOL nearlyContains(CGRect available,CGRect r,CGFloat sx,CGFloat sy){
  if(!validRect(available)||!validRect(r)||sx<=0||sy<=0)return NO;
  return CGRectContainsRect(CGRectInset(available,-.25/sx,-.25/sy),r);
}
static NSArray<NFNativeTile *> *nativeReferenceTiles(CALayer *container,CGRect rect,CGFloat sx,CGFloat sy){
  if(!nativeCoverage(container,nil,rect,sx,sy)||container.opacity<.999||
     container.mask||!CATransform3DIsIdentity(container.transform))return nil;
  NSMutableArray<NFNativeTile *> *items=[NSMutableArray array];NSUInteger order=0;
  for(CALayer *tile in container.sublayers){
    ++order;if(tile.hidden||tile.opacity<.001||!CGRectIntersectsRect(tile.frame,rect))continue;
    if(!validRect(tile.frame)||tile.opacity<.999||tile.mask||tile.cornerRadius!=0||
       !CATransform3DIsIdentity(tile.transform)||tile.sublayers.count||
       !CGRectEqualToRect(tile.contentsRect,CGRectMake(0,0,1,1))||
       ![tile.contentsGravity isEqualToString:kCAGravityResize]||
       !CGRectEqualToRect(tile.contentsCenter,CGRectMake(0,0,1,1)))return nil;
    id contents=tile.contents;if(!contents)return nil;
    const char *n=object_getClassName(contents);
    if(!n||(strcmp(n,"CGImage")&&strcmp(n,"__NSCFType")))return nil;
    CFTypeRef cf=(__bridge CFTypeRef)contents;
    if(CFGetTypeID(cf)!=CGImageGetTypeID())return nil;
    NFNativeTile *item=[NFNativeTile new];item.image=[UIImage imageWithCGImage:(CGImageRef)cf];
    item.frame=tile.frame;item.z=tile.zPosition;item.order=order;[items addObject:item];
  }
  if(!items.count||items.count>128)return nil;
  return [items sortedArrayUsingComparator:^NSComparisonResult(NFNativeTile *a,NFNativeTile *b){
    if(a.z<b.z)return NSOrderedAscending;if(a.z>b.z)return NSOrderedDescending;
    return a.order<b.order?NSOrderedAscending:a.order>b.order?NSOrderedDescending:NSOrderedSame;
  }];
}
@interface NFGridSample:NSObject
@property(nonatomic,strong) UIImage *image;
@property(nonatomic) CGRect rect;
@property(nonatomic) NSUInteger w,h;
@end
@implementation NFGridSample
@end
// Work from the real tile pixels rather than resampling a composite at
// the current pinch scale. Only topmost visible native tiles are sampled.
static NSArray<NFGridSample *> *gridSamples(NSArray<NFNativeTile *> *tiles,CGRect wanted,double sx,double sy,NSString **reason){
  NSMutableArray<NSValue *> *remaining=[NSMutableArray arrayWithObject:[NSValue valueWithCGRect:wanted]];
  NSMutableArray<NFGridSample *> *samples=[NSMutableArray array];double total=0;
  for(NFNativeTile *tile in tiles.reverseObjectEnumerator){
    CGImageRef image=tile.image.CGImage;NSUInteger iw=CGImageGetWidth(image),ih=CGImageGetHeight(image);
    double tx=iw/tile.frame.size.width,ty=ih/tile.frame.size.height;
    if(!iw||!ih||!isfinite(tx)||!isfinite(ty)||tx<=0||ty<=0){if(reason)*reason=@"invalid native tile grid";return nil;}
    NSMutableArray<NSValue *> *next=[NSMutableArray array];
    for(NSValue *v in remaining){
      CGRect r=v.CGRectValue,i=CGRectIntersection(r,tile.frame);
      if(!validRect(i)){[next addObject:v];continue;}
      if(tx<sx*.99||ty<sy*.99){if(reason)*reason=@"topmost visible native tile undersampled";return nil;}
      double x0=fmax(0,floor((CGRectGetMinX(i)-tile.frame.origin.x)*tx+1e-7));
      double y0=fmax(0,floor((CGRectGetMinY(i)-tile.frame.origin.y)*ty+1e-7));
      double x1=fmin(iw,ceil((CGRectGetMaxX(i)-tile.frame.origin.x)*tx-1e-7));
      double y1=fmin(ih,ceil((CGRectGetMaxY(i)-tile.frame.origin.y)*ty-1e-7));
      if(x1<=x0||y1<=y0){if(reason)*reason=@"empty native crop";return nil;}
      NSUInteger w=(NSUInteger)(x1-x0),h=(NSUInteger)(y1-y0);total+=w*(double)h;
      if(w>4096||h>4096||total>12000000||samples.count>=64){if(reason)*reason=@"native grid sample budget exceeded";return nil;}
      CGImageRef crop=CGImageCreateWithImageInRect(image,CGRectMake(x0,y0,w,h));
      if(!crop||CGImageGetWidth(crop)!=w||CGImageGetHeight(crop)!=h){if(crop)CGImageRelease(crop);if(reason)*reason=@"native crop failed";return nil;}
      NFGridSample *sample=[NFGridSample new];sample.image=[UIImage imageWithCGImage:crop];CGImageRelease(crop);
      sample.w=w;sample.h=h;sample.rect=CGRectMake(tile.frame.origin.x+x0/tx,tile.frame.origin.y+y0/ty,w/tx,h/ty);
      [samples addObject:sample];
      CGRect parts[]={CGRectMake(r.origin.x,r.origin.y,r.size.width,i.origin.y-r.origin.y),
        CGRectMake(r.origin.x,CGRectGetMaxY(i),r.size.width,CGRectGetMaxY(r)-CGRectGetMaxY(i)),
        CGRectMake(r.origin.x,i.origin.y,i.origin.x-r.origin.x,i.size.height),
        CGRectMake(CGRectGetMaxX(i),i.origin.y,CGRectGetMaxX(r)-CGRectGetMaxX(i),i.size.height)};
      for(unsigned j=0;j<4;j++)if(validRect(parts[j])&&parts[j].size.width*sx>.05&&parts[j].size.height*sy>.05)[next addObject:[NSValue valueWithCGRect:parts[j]]];
    }
    remaining=next;if(!remaining.count)break;if(remaining.count>128){if(reason)*reason=@"native coverage fragmented";return nil;}
  }
  if(remaining.count||!samples.count){if(reason)*reason=@"native grid incomplete";return nil;}
  return samples;
}
static void saveValidationReport(NSString *report){
  if(!report.length)return;
  if(!validationReports)validationReports=[NSMutableArray array];
  [validationReports addObject:report.length>24000?[report substringToIndex:24000]:report];
  if(validationReports.count>16)[validationReports removeObjectAtIndex:0];
}
static NSData *captureVectorPage(DrawPayload payload,CGRect rect,double scale){
  if(!validRect(rect)||rect.size.width>10000||rect.size.height>10000)return nil;
  UIGraphicsPDFRenderer *renderer=[[UIGraphicsPDFRenderer alloc]initWithBounds:CGRectMake(0,0,rect.size.width,rect.size.height)];
  DrawPayload *p=&payload;p->rect=rect;
  CGAffineTransform transform=CGAffineTransformMakeTranslation(-rect.origin.x,-rect.origin.y);
  NativeContext make=(NativeContext)NFADDR(0x100a45190);__block BOOL complete=NO;
  NSData *data=nil;
  @try{
    data=[renderer PDFDataWithActions:^(UIGraphicsPDFRendererContext *context){
      [context beginPage];p->called=NO;p->drawFlags=p->drawMode?:1;
      CGContextSaveGState(context.CGContext);
      make((__bridge void *)context,0,&transform,NFDrawThunk,p,scale);
      CGContextRestoreGState(context.CGContext);
      BOOL background=p->called;if(p->drawMode){complete=background;return;}p->called=NO;p->drawFlags=14;
      CGContextSaveGState(context.CGContext);
      make((__bridge void *)context,0,&transform,NFDrawThunk,p,scale);
      CGContextRestoreGState(context.CGContext);complete=background&&p->called;
    }];
  }@catch(__unused NSException *ex){return nil;}
  return complete?data:nil;
}
static BOOL currentIdentity(CALayer *l,NFViewportState*s,DrawPayload *p,NFContentToken *token,NSData *style,uintptr_t page,uint64_t generation,uint64_t epoch){
  if(!l||[states objectForKey:l]!=s||s.generation!=generation||editEpoch!=epoch||editBlocked()||
     !payloadFor(l,p)||p->storage[0]!=page||memcmp(p->audio,style.bytes,sizeof(p->audio)))return NO;
  return sameToken(contentToken(p),token);
}
static void installCover(NFViewportState *s,CALayer *l,CALayer *container,UIImage *image,CGRect rect){
  CALayer *cover=s.cover?:[CALayer layer];
  [CATransaction begin];[CATransaction setDisableActions:YES];
  cover.name=@"NFValidatedHybridViewport";cover.frame=rect;cover.contents=(__bridge id)image.CGImage;
  s.coverSX=(double)CGImageGetWidth(image.CGImage)/rect.size.width;
  s.coverSY=(double)CGImageGetHeight(image.CGImage)/rect.size.height;
  cover.contentsScale=MAX(s.coverSX,s.coverSY);cover.contentsGravity=kCAGravityResize;
  // Replace only the native tile stack, not sibling live-ink/overlay layers.
  cover.opaque=YES;cover.zPosition=0;cover.masksToBounds=YES;
  for(CALayer *child in container.sublayers)if(child!=cover)cover.zPosition=MAX(cover.zPosition,child.zPosition);
  if(cover.superlayer!=container)[container addSublayer:cover];
  [CATransaction commit];s.cover=cover;s.rect=rect;s.lastInstall=CACurrentMediaTime();successes++;
}
static void submitBuild(CALayer *l,NFViewportState *s,CALayer *container,DrawPayload payload,CGRect rect,double sx,double sy){
  if(activeBuilds||s.pendingBuild||s.pendingRender||s.attempted||editBlocked()||CACurrentMediaTime()<s.nextValidation)return;
  NSUInteger w=(NSUInteger)ceil(rect.size.width*sx),h=(NSUInteger)ceil(rect.size.height*sy);
  if(!w||!h||w>4096||h>4096||w*(double)h>6000000)return;
  NSArray<NFNativeTile *> *tiles=nativeReferenceTiles(container,rect,sx,sy);if(!tiles)return;
  dispatch_queue_t native=nativeQueue(l);if(!native)return;
  CGRect full=l.bounds;if(!validRect(full))return;
  NFContentToken *token=s.token;NSData *style=s.style;uintptr_t page=s.page;
  uint64_t generation=s.generation,epoch=editEpoch,preview=s.previewRevision;
  s.pendingBuild=YES;s.attempted=YES;activeBuilds++;
  ev(69,l,w,h,sx,sy);
  ((void *(*)(void *))NFADDR(0x10138e258))((void *)page);
  __weak CALayer *weakLayer=l;
  dispatch_async(native,^{
    @autoreleasepool{
      // Source CGImages are retained on main and never reconstructed from the
      // candidate draw adapter. Grid extraction and all comparisons are on
      // workers. Test the full option mask, original dual pass, and original
      // V4 tile pass independently; only a matching tile pass can replace
      // the native tile stack, with native sibling ink untouched.
      NSString *why=nil;
      NSArray<NFGridSample *> *samples=gridSamples(tiles,rect,sx,sy,&why);
      NSMutableString *report=[NSMutableString stringWithFormat:@"grid samples=%lu failure=%@\n",(unsigned long)samples.count,why?:@"none"];
      const uint64_t modes[]={15,0,1};
      uint64_t chosen=UINT64_MAX;NSUInteger passedTiles=0;
      CFTimeInterval buildStart=CACurrentMediaTime();
      for(unsigned j=0;samples.count&&j<sizeof(modes)/sizeof(modes[0]);j++){
        NSUInteger passed=0;
        for(NFGridSample *sample in samples){
          @autoreleasepool{
            DrawPayload p=payload;p.drawMode=modes[j];
            UIImage *bitmap=renderPagePixels(&p,sample.rect,sample.w,sample.h);
            NSString *detail=nil;
            BOOL ok=bitmap&&NFCompareNativeImages(bitmap.CGImage,sample.image.CGImage,&detail);
            [report appendFormat:@"mode=%llu tile=%lu size=%lux%lu result=%d native_code=%d %@\n",(unsigned long long)modes[j],(unsigned long)passed,(unsigned long)sample.w,(unsigned long)sample.h,ok,p.resultCode,detail?:@"no comparison"];
            if(!ok)break;passed++;
          }
        }
        passedTiles=MAX(passedTiles,passed);
        if(passed==samples.count){chosen=modes[j];break;}
      }
      BOOL bitmapOK=chosen!=UINT64_MAX;
      DrawPayload vectorPayload=payload;vectorPayload.drawMode=chosen;
      NSData *pdf=bitmapOK?captureVectorPage(vectorPayload,full,MAX(sx,sy)):nil;
      [report appendFormat:@"bitmap_ok=%d mode=%llu bitmap_ms=%.3f pdf_bytes=%lu\n",bitmapOK,(unsigned long long)chosen,(CACurrentMediaTime()-buildStart)*1000,(unsigned long)pdf.length];
      dispatch_async(gpuWork,^{
        @autoreleasepool{
          NSString *gpuReport=nil;NFGridSample *first=samples.firstObject;
          id scene=bitmapOK&&pdf&&first?NFBuildHybridScene(pdf,first.image.CGImage,first.rect,full,MAX(sx,sy),&gpuReport):nil;
          if(gpuReport)[report appendString:gpuReport];
          // A single sample does not authorize a full viewport. Every
          // native-grid region must independently accept the GPU scene.
          NSUInteger gpuPassed=0;
          if(scene){
            for(NFGridSample *sample in samples){
              @autoreleasepool{
                CGImageRef frame=NFRenderHybridFrame(scene,sample.rect,full,sample.w,sample.h,NULL,NULL);
                NSString *detail=nil;BOOL ok=frame&&NFCompareNativeImages(frame,sample.image.CGImage,&detail);
                if(frame)CGImageRelease(frame);
                [report appendFormat:@"gpu tile=%lu result=%d %@\n",(unsigned long)gpuPassed,ok,detail?:@"no comparison"];
                if(!ok){scene=nil;break;}gpuPassed++;
              }
            }
          }
          NSLog(@"[NFHybrid] %@",report);
          dispatch_async(dispatch_get_main_queue(),^{
            ((void(*)(void *))NFADDR(0x10138e240))((void *)page);
            activeBuilds--;s.pendingBuild=NO;
            CALayer *layer=weakLayer;DrawPayload current={0};
            saveValidationReport(report);
            ev(80,layer,samples.count,passedTiles,gpuPassed,0);
            if(!currentIdentity(layer,s,&current,token,style,page,generation,epoch)||!CGRectEqualToRect(layer.bounds,full)||
               objectField(layer,0x101b64ca8)!=s.nativeContainer||previewRevisionFor(layer)!=preview){
              if(s.generation==generation){s.attempted=NO;s.nextValidation=CACurrentMediaTime()+.2;}ev(76,layer,0,0,0,0);return;
            }
            if(!bitmapOK){s.attempted=NO;s.nextValidation=CACurrentMediaTime()+2;ev(72,layer,samples.count,passedTiles,0,0);ev(83,layer,samples.count,passedTiles,0,0);return;}
            s.bitmapValidated=YES;s.drawMode=chosen;s.validatedRect=rect;s.captureRect=full;s.scene=scene;
            ev(70,layer,w,h,chosen,0);if(scene)ev(71,layer,w,h,chosen,0);
            ev(84,layer,samples.count,gpuPassed,chosen,scene!=nil);
          });
        }
      });
    }
  });
}

static void submitFrame(CALayer *l,NFViewportState *s,DrawPayload payload,CGRect rect,double sx,double sy){
  if(activeRenders>=2||s.pendingRender||s.pendingBuild||!s.bitmapValidated||editBlocked())return;
  if(!nearlyContains(s.validatedRect,rect,sx,sy))return;
  id scene=CACurrentMediaTime()>=s.gpuRetryAfter?s.scene:nil;
  dispatch_queue_t q=scene?gpuWork:nativeQueue(l);if(!q)return;
  NSUInteger w=(NSUInteger)ceil(rect.size.width*sx),h=(NSUInteger)ceil(rect.size.height*sy);
  if(scene){w=(w+31)&~(NSUInteger)31;h=(h+31)&~(NSUInteger)31;}
  if(!w||!h||w>4096||h>4096||w*(double)h>8500000)return;
  const uint64_t generation=s.generation,epoch=editEpoch;const uintptr_t page=s.page;
  NFContentToken *token=s.token;NSData *style=s.style;CGRect full=s.captureRect;uint64_t mode=s.drawMode;
  s.pendingRender=YES;activeRenders++;s.lastScheduled=CACurrentMediaTime();CFTimeInterval submitted=s.lastScheduled;
  if(!scene)((void *(*)(void *))NFADDR(0x10138e258))((void *)page);
  ev(73,l,w,h,scene!=nil,0);__weak CALayer *weakLayer=l;
  dispatch_async(q,^{
    @autoreleasepool{
      CFTimeInterval started=CACurrentMediaTime();double gpuMs=0,wallMs=0;
      UIImage *image=nil;
      if(scene){
        CGImageRef cg=NFRenderHybridFrame(scene,rect,full,w,h,&gpuMs,&wallMs);
        if(cg){image=[UIImage imageWithCGImage:cg];CGImageRelease(cg);}
      }else{
        DrawPayload p=payload;p.drawMode=mode;image=renderPagePixels(&p,rect,w,h);
      }
      double elapsed=CACurrentMediaTime()-submitted;
      dispatch_async(dispatch_get_main_queue(),^{
        if(!scene)((void(*)(void *))NFADDR(0x10138e240))((void *)page);
        activeRenders--;s.pendingRender=NO;CALayer *layer=weakLayer;
        ev(74,layer,gpuMs,elapsed*1000,(started-submitted)*1000,scene!=nil);
        if(!image){failures++;if(s.generation==generation&&scene){s.gpuMisses++;s.gpuRetryAfter=CACurrentMediaTime()+fmin(2.0,.1*s.gpuMisses);}return;}
        if(s.generation==generation&&scene)s.gpuMisses=0;
        DrawPayload current={0};
        if(!currentIdentity(layer,s,&current,token,style,page,generation,epoch)||!CGRectEqualToRect(layer.bounds,full)){
          ev(76,layer,1,0,0,0);return;
        }
        id c=objectField(layer,0x101b64ca8);CALayer *container=[c isKindOfClass:CALayer.class]?c:nil;
        CGRect wanted;CGFloat cx,cy;
        if(!container||container!=s.nativeContainer||previewRevisionFor(layer)!=s.previewRevision||!actualViewport(layer,container,s.window,&wanted,&cx,&cy)){
          ev(76,layer,2,0,0,0);return;
        }
        double density=fmin(CGImageGetWidth(image.CGImage)/(rect.size.width*cx),CGImageGetHeight(image.CGImage)/(rect.size.height*cy));
        if(!nearlyContains(rect,wanted,cx,cy)||density<.999||!nearlyContains(s.validatedRect,wanted,cx,cy)){
          ev(76,layer,3,density,0,0);return;
        }
        if(!zoomFlag(layer)&&CACurrentMediaTime()-s.changed>.05&&nativeCoverage(container,s.cover,wanted,cx,cy)){
          hideCover(s);return;
        }
        s.renderLatency=fmax(.004,fmin(.12,.75*(s.renderLatency?:.02)+.25*elapsed));
        installCover(s,layer,container,image,rect);ev(75,layer,density,elapsed*1000,scene!=nil,0);
      });
    }
  });
}
@interface NFViewportController:NSObject
-(void)tick:(CADisplayLink *)link;
@end
@implementation NFViewportController
-(void)tick:(CADisplayLink *)link {
  if(!enabled||!drawableClass||!pageMetadata)return;
  CFTimeInterval now=CACurrentMediaTime();diagFrame++;
  ev(6,nil,link.timestamp,link.targetTimestamp,link.duration,states.count);
  if(now-lastScan>.15){
    lastScan=now;ev(7,nil,0,0,0,0);
    for(UIScene *sc in UIApplication.sharedApplication.connectedScenes){
      if(![sc isKindOfClass:UIWindowScene.class]||sc.activationState==UISceneActivationStateBackground||sc.activationState==UISceneActivationStateUnattached)continue;
      for(UIWindow*w in ((UIWindowScene *)sc).windows)if(!w.hidden){unsigned limit=6000;collect(w.layer,w,&limit);}
    }
  }
  NSArray<CALayer *> *layers=[states.keyEnumerator.allObjects sortedArrayUsingComparator:^NSComparisonResult(CALayer *a,CALayer *b){
    NFViewportState*x=[states objectForKey:a],*y=[states objectForKey:b];
    return x.lastScheduled<y.lastScheduled?NSOrderedAscending:x.lastScheduled>y.lastScheduled?NSOrderedDescending:NSOrderedSame;
  }];
  unsigned visibleScenes=0;
  for(CALayer*l in layers){
    NFViewportState*s=[states objectForKey:l];UIWindow*w=s.window;
    id candidate=objectField(l,0x101b64ca8);CALayer*container=[candidate isKindOfClass:CALayer.class]?candidate:nil;
    CGRect r;CGFloat sx,sy;
    if(!container||container.superlayer!=l||w.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark||!actualViewport(l,container,w,&r,&sx,&sy)){if(s.token||s.cover||s.scene)clear(s);continue;}
    if(editBlocked()){hideCover(s);continue;}
    ev(54,l,sx,sy,r.size.width,r.size.height);
    BOOL known=s.sx>0&&s.sy>0;double delta=known?log(sx/s.sx):0;
    BOOL scaleChanged=known&&(fabs(delta)>.0003||fabs(sy/s.sy-1)>.0003);
    if(known&&s.lastSample>0){double dt=fmax(.004,now-s.lastSample);s.logVelocity=.55*s.logVelocity+.45*fmax(-12,fmin(12,delta/dt));}
    s.lastSample=now;s.sx=sx;s.sy=sy;
    BOOL zoom=zoomFlag(l)||scaleChanged;
    if(zoom){s.changed=now;s.stableSince=0;}else if(!s.stableSince)s.stableSince=now;
    DrawPayload payload={0};if(!payloadFor(l,&payload)){if(s.token||s.cover)clear(s);continue;}
    NFContentToken *token=contentToken(&payload);if(!token){if(s.token||s.cover)clear(s);continue;}
    NSData *style=[NSData dataWithBytes:payload.audio length:sizeof(payload.audio)];
    uintptr_t page=payload.storage[0];uint64_t preview=previewRevisionFor(l);
    BOOL previewChanged=preview!=s.previewRevision;
    if(previewChanged){ev(67,l,s.previewRevision,preview,0,0);s.previewRevision=preview;}
    // Preview creation can also follow a zoom. Do not rebuild on every
    // scale-driven preview, but invalidate unexpected idle preview changes.
    BOOL idleUpdate=previewChanged&&!zoom&&now-s.changed>.25&&s.bitmapValidated;
    if(!sameToken(s.token,token)||s.page!=page||![s.style isEqual:style]||s.nativeContainer!=container||idleUpdate||
       (s.bitmapValidated&&!CGRectEqualToRect(s.captureRect,l.bounds))){
      ev(79,l,0,0,0,0);clear(s);s.token=token;s.style=style;s.page=page;s.nativeContainer=container;
      if(!zoom)s.stableSince=now;
    }
    if(s.scene&&++visibleScenes>2){s.scene=nil;} // bounded geometry residency
    if(s.cover){
      CALayer *p=s.cover.presentationLayer;
      ev(45,l,p!=nil,p.contents!=nil,p.opacity,s.cover.superlayer==container);
      double density=coverDensity(s,sx,sy);
      if(density<.999||!nearlyContains(s.rect,r,sx,sy))hideCover(s);
    }
    BOOL nativeSharp=!zoom&&nativeCoverage(container,s.cover,r,sx,sy);
    if(!zoom&&nativeSharp){hideCover(s);}
    // Rebuild only for changed content or a newly exposed unvalidated region.
    if(s.bitmapValidated&&!nearlyContains(s.validatedRect,r,sx,sy)){
      hideCover(s);
      if(!zoom&&!s.pendingRender&&!s.pendingBuild&&nativeSharp&&now-s.stableSince>.18){
        s.bitmapValidated=NO;s.scene=nil;s.attempted=NO;
      }
    }
    if(!s.bitmapValidated){
      ev(78,l,0,0,0,0);
      if(!zoom&&nativeSharp&&s.stableSince&&now-s.stableSince>.18)submitBuild(l,s,container,payload,r,sx,sy);
      continue;
    }
    if(!zoom&&nativeSharp)continue;
    if(s.cover&&nearlyContains(s.rect,r,sx,sy)&&coverDensity(s,sx,sy)>=1.10)continue;
    if(s.pendingRender||s.pendingBuild||activeRenders>=2)continue;
    if(CACurrentMediaTime()-now>.0035)continue; // leave main-thread frame budget to UIKit
    // Positive velocity oversamples within a bounded guard band. Sharp
    // frames are retained only while they cover the actual current viewport.
    double latency=s.renderLatency>0?s.renderLatency:(s.scene?.014:.045);
    double factor=fmax(1.06,fmin(1.28,exp(fmax(0,s.logVelocity)*fmin(.05,latency))));
    double margin=fmin(.12,.04+fmax(0,-s.logVelocity)*latency*.5);
    CGRect drawRect=CGRectIntersection(s.validatedRect,CGRectInset(r,-r.size.width*margin,-r.size.height*margin));
    if(!validRect(drawRect)||!nearlyContains(drawRect,r,sx,sy))drawRect=r;
    double dsx=sx*factor,dsy=sy*factor;
    if(ceil(drawRect.size.width*dsx)*ceil(drawRect.size.height*dsy)>7800000){drawRect=r;dsx=sx;dsy=sy;}
    submitFrame(l,s,payload,drawRect,dsx,dsy);
  }
  ev(47,nil,(CACurrentMediaTime()-now)*1000,activeRenders,successes,failures);
}
@end
static NFViewportController *controller;
static void start(void) {
  if(controller)return;
  ev(1,nil,0,0,0,0);initStatus=1;
  slide=(uintptr_t)_dyld_get_image_vmaddr_slide(0);
  if(*(uint32_t *)NFADDR(0x100a45190)!=0xd103c3ff||
     *(uint32_t *)NFADDR(0x100a42388)!=0xa9be4ff4||
     *(uint32_t *)NFADDR(0x100a41f68)!=0xd102c3ff||
     *(uint32_t *)NFADDR(0x100a42014)!=0xf9401734||
     *(uint32_t *)NFADDR(0x100a41450)!=0x528001c2||
     *(uint32_t *)NFADDR(0x100a40f08)!=0x52800028){initStatus=2;ev(2,nil,*(uint32_t *)NFADDR(0x100a45190),*(uint32_t *)NFADDR(0x100a42388),*(uint32_t *)NFADDR(0x100a41f68),0);return;}
  drawableClass=NSClassFromString(@"NotesKit.DrawableTiledLayer");
  if(!drawableClass)drawableClass=objc_lookUpClass("_TtC8NotesKit18DrawableTiledLayer");
  if(!drawableClass||![drawableClass isSubclassOfClass:CALayer.class]){initStatus=3;ev(3,nil,0,0,0,0);return;}
  pageMetadata=((void *(*)(void))NFADDR(0x100a42368))();
  if(!pageMetadata){initStatus=4;ev(4,nil,0,0,0,0);return;}
  states=[NSMapTable weakToStrongObjectsMapTable];
  gpuWork=dispatch_queue_create("NFHybrid.gpu",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT,QOS_CLASS_USER_INITIATED,0));
  installInputGuard();controller=[NFViewportController new];
  [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification*n){hideForInput(YES);NFHybridPurgeFreeBuffers();}];
  [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification*n){beginEdit();penDown=directSession=directMulti=directMoved=directSuppressed=NO;}];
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
static uint64_t initialCounts[88];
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
  return [NSString stringWithFormat:@"Hybrid 2 | frames %lu | pages %lu",(unsigned long)successes,(unsigned long)states.count];
}
@implementation NFViewportDiagControl
-(void)toggle:(UIButton *)sender {
  if(exporting)return;
  if(!capturing){
    nEvents=dropped=0;epoch=CACurrentMediaTime();diagFrame=0;
    startSuccess=successes;startFailure=failures;
    memcpy(initialCounts,counts,sizeof(counts));capturing=YES;
    ev(48,nil,initStatus,states.count,successes,failures);
    [sender setTitle:@"Stop + export" forState:UIControlStateNormal];
    return;
  }
  ev(49,nil,initStatus,states.count,successes,failures);
  capturing=NO;exporting=YES;
  [sender setTitle:@"Exporting..." forState:UIControlStateNormal];
  NSUInteger n=nEvents, lost=dropped;
  NSData *copy=[NSData dataWithBytes:events length:n*sizeof(NFEvent)];
  uint64_t summary[88];memcpy(summary,counts,sizeof(summary));
  NSMutableString *header=[NSMutableString stringWithFormat:@"# NFHybrid diagnostic 2 native grid,init_status=%ld,events=%lu,dropped=%lu,successes_during=%lu,failures_during=%lu\n",(long)initStatus,(unsigned long)n,(unsigned long)lost,(unsigned long)(successes-startSuccess),(unsigned long)(failures-startFailure)];
  for(unsigned i=1;i<sizeof(eventNames)/sizeof(eventNames[0]);i++)
    [header appendFormat:@"# %@,total=%llu,during=%llu\n",eventNames[i],(unsigned long long)summary[i],(unsigned long long)(summary[i]-initialCounts[i])];
  for(NSString *report in validationReports){
    [header appendString:@"# native_grid_validation_report\n"];
    for(NSString *line in [report componentsSeparatedByString:@"\n"])if(line.length)[header appendFormat:@"# validation %@\n",line];
  }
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
      exporting=NO;[diagButton setTitle:@"Hybrid trace" forState:UIControlStateNormal];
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
  [diagButton setTitle:capturing?@"Stop + export":@"Hybrid trace" forState:UIControlStateNormal];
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
