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
static BOOL jobInFlight;
static uint64_t jobNumber;
static double renderLatency=.035;
// Main-thread instrumentation; bounded memory, no I/O in the rendering loop.
typedef struct { double t,a,b,c,d; uint64_t layer; uint32_t frame; uint16_t event; } NFEvent;
enum { NF_CAP=100000 };
static NFEvent events[NF_CAP];
static NSUInteger nEvents, dropped;
static uint32_t diagFrame;
static BOOL capturing, exporting;
static CFTimeInterval epoch;
static NSInteger initStatus;
static uint64_t counts[80];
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
 @"render_failed",@"no_layers",@"coverage_state",@"private_content_rect_invalid",@"queue_unavailable",@"async_submitted",@"async_busy",@"async_completed",@"async_stale",@"cover_retained",@"revision_changed",@"async_failed",@"mailbox_refresh",@"mailbox_used",@"content_token_missing",@"preview_revision_observed",@"mailbox_cancelled",@"composition_quality",@"partial_install",@"surface_evicted",@"content_style_changed"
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
  double drawMs;
  int resultCode;
} DrawPayload;
extern void NFDrawThunk(void);
extern void NFReadSnapshot(void *fn, void *box, void **result);
extern void NFInvokePage(void *fn, void *storage, void *ctx, void *ctxWitness,
                         void *metadata, void *pageWitness, CGRect rect);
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
"mov x2,#1\n"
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
               (void *)p->storage[3],(void *)p->storage[4],p->rect);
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
  NativeContext make=(NativeContext)NFADDR(0x100a45190);
  UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
    make((__bridge void *)ctx,0,&transform,NFDrawThunk,payload,MAX(sx,sy));
  }];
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
@end
@implementation NFContentToken
-(void)dealloc { if(_rep)((void(*)(void *))NFADDR(0x10138e240))(_rep); }
@end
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
  NFContentToken *token=[NFContentToken new];token.rep=snapshot;return token;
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
@interface NFViewportSurface:NSObject
@property(nonatomic,strong) CALayer *layer;
@property(nonatomic) CGRect rect;
@property(nonatomic) CGFloat sx,sy;
@property(nonatomic) NSUInteger pixels;
@end
@implementation NFViewportSurface
@end
@interface NFViewportState:NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,strong) CALayer *cover;
@property(nonatomic,strong) NSArray<NFViewportSurface *> *surfaces;
@property(nonatomic,strong) NSData *coverStyle,*pendingStyle;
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
@end
@implementation NFViewportState
@end
static void clear(NFViewportState *s) {
  if(s.cover)ev(46,s.cover.superlayer,0,0,0,0);
  if(s.pending)cancelMailbox(s.pendingNumber);
  if(s.cover||s.pending){s.generation++;}
  [s.cover removeFromSuperlayer];s.cover=nil;s.surfaces=nil;s.coverStyle=nil;s.coverToken=nil;s.page=0;s.coverSX=s.coverSY=0;s.changed=0;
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
// Exact area-weighted score over the rectangular arrangement of at most
// three candidate surfaces. Overlap is scored once, at the highest density.
typedef struct { double score, sharp, covered; } NFQuality;
static double area(CGRect r){return validRect(r)?r.size.width*r.size.height:0;}
static double surfaceDensity(NFViewportSurface *s,CGFloat sx,CGFloat sy){
  return fmin(s.sx/sx,s.sy/sy);
}
static void sortEdges(double *v,unsigned n){
  for(unsigned i=1;i<n;i++){double x=v[i];unsigned j=i;while(j&&v[j-1]>x){v[j]=v[j-1];j--;}v[j]=x;}
}
static NFQuality measure(NSArray<NFViewportSurface *> *surfaces,CGRect wanted,CGFloat sx,CGFloat sy){
  NFQuality out={0};double total=area(wanted);if(total<=0)return out;
  double xs[10]={CGRectGetMinX(wanted),CGRectGetMaxX(wanted)};
  double ys[10]={CGRectGetMinY(wanted),CGRectGetMaxY(wanted)};
  unsigned nx=2,ny=2;
  for(NFViewportSurface *s in surfaces){
    CGRect i=CGRectIntersection(s.rect,wanted);if(!validRect(i)||nx+2>10)continue;
    xs[nx++]=CGRectGetMinX(i);xs[nx++]=CGRectGetMaxX(i);
    ys[ny++]=CGRectGetMinY(i);ys[ny++]=CGRectGetMaxY(i);
  }
  sortEdges(xs,nx);sortEdges(ys,ny);
  for(unsigned x=1;x<nx;x++)for(unsigned y=1;y<ny;y++){
    double a=(xs[x]-xs[x-1])*(ys[y]-ys[y-1])/total;if(a<=0)continue;
    CGPoint p=CGPointMake((xs[x]+xs[x-1])*.5,(ys[y]+ys[y-1])*.5);
    double density=0;
    for(NFViewportSurface *s in surfaces)if(CGRectContainsPoint(s.rect,p))
      density=fmax(density,surfaceDensity(s,sx,sy));
    // Favor full display density, without giving unlimited credit for oversampling.
    if(density>0){out.covered+=a;out.score+=a*fmin(1.05,density);if(density>=.995)out.sharp+=a;}
  }
  return out;
}
static void resetSurfaces(NFViewportState *s){
  [s.cover removeFromSuperlayer];s.cover=nil;s.surfaces=nil;s.coverToken=nil;s.coverStyle=nil;s.page=0;
}
static void applySurfaces(NFViewportState *s,CALayer *l,CALayer *container,NSArray<NFViewportSurface *> *next,CGFloat sx,CGFloat sy){
  [CATransaction begin];[CATransaction setDisableActions:YES];
  if(!next.count){resetSurfaces(s);[CATransaction commit];return;}
  CALayer *group=s.cover?:[CALayer layer];
  group.name=@"NFViewportComposition";group.frame=l.bounds;group.bounds=l.bounds;
  group.zPosition=container.zPosition;group.masksToBounds=YES;
  for(NFViewportSurface *old in s.surfaces)if(![next containsObject:old])[old.layer removeFromSuperlayer];
  NSArray *ordered=[next sortedArrayUsingComparator:^NSComparisonResult(NFViewportSurface *a,NFViewportSurface *b){
    double x=surfaceDensity(a,sx,sy),y=surfaceDensity(b,sx,sy);
    return x<y?NSOrderedAscending:x>y?NSOrderedDescending:NSOrderedSame;
  }];
  NSUInteger i=0;
  for(NFViewportSurface *v in ordered){v.layer.zPosition=(CGFloat)i++;if(v.layer.superlayer!=group)[group addSublayer:v.layer];}
  if(group.superlayer!=l)[l insertSublayer:group above:container];
  s.cover=group;s.surfaces=next;
  [CATransaction commit];
}
static BOOL installCover(NFViewportState *s,CALayer *l,CALayer *container,UIImage *image,CGRect rect,uintptr_t page,NFContentToken *token,NSData *style,CGRect wanted,CGFloat sx,CGFloat sy){
  NFViewportSurface *candidate=[NFViewportSurface new];
  candidate.rect=rect;candidate.sx=(double)CGImageGetWidth(image.CGImage)/rect.size.width;
  candidate.sy=(double)CGImageGetHeight(image.CGImage)/rect.size.height;
  candidate.pixels=CGImageGetWidth(image.CGImage)*CGImageGetHeight(image.CGImage);
  if(surfaceDensity(candidate,sx,sy)<.70||coverageFraction(rect,wanted)<.05)return NO;
  NSArray *old=s.surfaces?:@[];
  NFQuality before=measure(old,wanted,sx,sy),best=before;
  NSArray *bestSet=nil;
  // Keep at most two surfaces and 16M retained pixels (64 MB at 4 bytes/pixel).
  // Enumerate candidate alone and candidate + one previous surface.
  for(NSUInteger i=0;i<=old.count;i++){
    NFViewportSurface *carry=i<old.count?old[i]:nil;
    if(carry&&candidate.pixels+carry.pixels>16000000)continue;
    NSArray *trial=carry?@[carry,candidate]:@[candidate];
    NFQuality q=measure(trial,wanted,sx,sy);
    if(q.score>best.score+.0005 || (q.score>=best.score-.00005&&q.sharp>best.sharp+.002)){
      best=q;bestSet=trial;
    }
  }
  if(!bestSet)return NO;
  CALayer *layer=[CALayer layer];layer.name=@"NFViewportSurface";layer.frame=rect;
  layer.contents=(__bridge id)image.CGImage;layer.contentsScale=MAX(candidate.sx,candidate.sy);
  layer.contentsGravity=kCAGravityResize;layer.opaque=YES;layer.masksToBounds=YES;candidate.layer=layer;
  applySurfaces(s,l,container,bestSet,sx,sy);
  s.page=page;s.coverToken=token;s.coverStyle=style;s.installed=CACurrentMediaTime();successes++;
  ev(69,l,best.covered,best.sharp,best.score,bestSet.count);
  if(coverageFraction(rect,wanted)<.90)ev(70,l,coverageFraction(rect,wanted),surfaceDensity(candidate,sx,sy),before.score,best.score);
  return YES;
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
  NSData *style=[NSData dataWithBytes:payload.audio length:sizeof(payload.audio)];
  s.pending=YES;s.requestedPage=page;s.pendingToken=token;s.pendingStyle=style;s.pendingNumber=number;jobInFlight=YES;
  CFTimeInterval submitted=CACurrentMediaTime();
  // Worker cannot have begun this job yet: publish once before dispatch.
  os_unfair_lock_lock(&mailboxLock);
  mailbox=(ViewportMailbox){rect,sx,sy,submitted,number,YES,NO};
  os_unfair_lock_unlock(&mailboxLock);
  ev(57,l,number,rect.size.width*sx,rect.size.height*sy,previewRevisionFor(l));
  __weak CALayer *weakLayer=l;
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
      dispatch_async(dispatch_get_main_queue(),^{
        jobInFlight=NO;s.pending=NO;s.pendingToken=nil;s.pendingStyle=nil;
        ((ReleaseFn)NFADDR(0x10138e240))(object);
        CALayer *layer=weakLayer;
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
        NFContentToken *currentToken=contentToken(&current);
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
        if(!zoomFlag(layer)&&nativeCoverage(container,s.cover,wanted,cx,cy)&&CACurrentMediaTime()-s.changed>.05){
          ev(60,layer,5,number,fraction,density);return;
        }
        CFTimeInterval installStart=CACurrentMediaTime();
        if(!installCover(s,layer,container,image,drawRect,page,token,style,wanted,cx,cy)){ev(60,layer,4,number,fraction,density);return;}
        ev(44,layer,CGImageGetWidth(image.CGImage),CGImageGetHeight(image.CGImage),(CACurrentMediaTime()-installStart)*1000,density);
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
      BOOL hasImage=NO;for(CALayer *child in p.sublayers)if(child.contents){hasImage=YES;break;}
      ev(45,l,p!=nil,hasImage,p.opacity,s.cover.superlayer==l);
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
    if(!zoom&&(!s.changed||now-s.changed>.40)){ev(22,l,scaleChanged,zoomFlag(l),now-s.changed,0);clear(s);continue;}
    if(!zoom&&nativeCoverage(container,s.cover,r,sx,sy)){
      ev(23,l,0,0,0,0);clear(s);continue;
    }
    DrawPayload payload={0};
    if(!payloadFor(l,&payload)){clear(s);continue;}
    uint64_t preview=previewRevisionFor(l);
    if(preview!=s.previewRevision){ev(67,l,s.previewRevision,preview,0,0);s.previewRevision=preview;}
    NFContentToken *token=contentToken(&payload);
    if(!token){ev(66,l,0,0,0,0);clear(s);continue;}
    NSData *style=[NSData dataWithBytes:payload.audio length:sizeof(payload.audio)];
    if((s.cover&&(s.page!=payload.storage[0]||s.coverToken.rep!=token.rep||![s.coverStyle isEqual:style]))||
       (s.pending&&s.pendingToken&&(s.requestedPage!=payload.storage[0]||s.pendingToken.rep!=token.rep||![s.pendingStyle isEqual:style]))){
      ev(62,l,0,0,0,0);
      if(s.pending){cancelMailbox(s.pendingNumber);s.pendingToken=nil;}
      resetSurfaces(s);s.generation++;
    }
    // Retain independently sharp regions during continuous zoom. Their
    // content identity is checked above; no fixed per-image expiration.
    if(s.cover){
      NSMutableArray *keep=[NSMutableArray array];
      for(NFViewportSurface *v in s.surfaces){
        double fraction=coverageFraction(v.rect,r),density=surfaceDensity(v,sx,sy);
        if(fraction>=.025&&density>=.60)[keep addObject:v];
        else ev(71,l,fraction,density,0,0);
      }
      if(keep.count!=s.surfaces.count)applySurfaces(s,l,container,keep,sx,sy);
      if(s.cover){
        NFQuality q=measure(s.surfaces,r,sx,sy);
        ev(69,l,q.covered,q.sharp,q.score,s.surfaces.count);
        if(q.sharp>=.995){ev(35,l,q.covered,q.score,0,0);continue;}
        ev(61,l,q.covered,q.score,0,0);
      }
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
static uint64_t initialCounts[80];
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
  return [NSString stringWithFormat:@"V5 | draws %lu | layers %lu",(unsigned long)successes,(unsigned long)states.count];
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
  uint64_t summary[80];memcpy(summary,counts,sizeof(summary));
  NSMutableString *header=[NSMutableString stringWithFormat:@"# NFViewport diagnostic 5 partial composition,init_status=%ld,events=%lu,dropped=%lu,successes_during=%lu,failures_during=%lu\n",(long)initStatus,(unsigned long)n,(unsigned long)lost,(unsigned long)(successes-startSuccess),(unsigned long)(failures-startFailure)];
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
      exporting=NO;[diagButton setTitle:@"Viewport trace 5" forState:UIControlStateNormal];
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
