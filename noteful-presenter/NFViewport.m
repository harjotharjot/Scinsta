#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <math.h>
#import <string.h>
#import <stdint.h>
#import <dlfcn.h>
#import <stdio.h>

// Noteful 1.5.3 V4 only. Native page draw ABI reconstructed from ARM64.
static uintptr_t slide;
static Class drawableClass;
static void *pageMetadata;
static BOOL enabled=YES;
static NSMapTable<CALayer *,id> *states;
static CFTimeInterval lastScan;
static CADisplayLink *displayLink;
static NSUInteger successes, failures;
// Main-thread instrumentation; bounded memory, no I/O in the rendering loop.
typedef struct { double t,a,b,c,d; uint64_t layer; uint32_t frame; uint16_t event; } NFEvent;
enum { NF_CAP=100000 };
static NFEvent events[NF_CAP];
static NSUInteger nEvents, dropped;
static uint32_t diagFrame;
static BOOL capturing, exporting;
static CFTimeInterval epoch;
static NSInteger initStatus;
static uint64_t counts[64];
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
 @"render_failed",@"no_layers",@"coverage_state",@"private_content_rect_invalid"
};
static void ev(unsigned code, CALayer *layer,double a,double b,double c,double d){
  if(code>=sizeof(counts)/sizeof(counts[0]))return;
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
} DrawPayload;
extern void NFDrawThunk(void);
extern void NFInvokePage(void *fn, void *storage, void *ctx, void *ctxWitness,
                         void *metadata, void *pageWitness, CGRect rect);
__asm__(".text\n"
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
  if(width<1||height<1||width>8192||height>8192||width*height>10000000){ev(38,nil,width,height,0,0);return nil;}
  CFTimeInterval drawStart=CACurrentMediaTime();ev(39,nil,width,height,sx,sy);
  // Render at actual output pixel dimensions. No low-resolution preview, queue wait or cache change.
  sx=width/rect.size.width;sy=height/rect.size.height;
  CGAffineTransform transform=CGAffineTransformMake(sx,0,0,sy,-rect.origin.x*sx,-rect.origin.y*sy);
  UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat preferredFormat];
  format.scale=1;format.opaque=NO;format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
  UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]initWithSize:CGSizeMake(width,height) format:format];
  payload->rect=rect;
  NativeContext make=(NativeContext)NFADDR(0x100a45190);
  UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
    make((__bridge void *)ctx,0,&transform,NFDrawThunk,payload,MAX(sx,sy));
  }];
  ev(41,nil,(CACurrentMediaTime()-drawStart)*1000,width,height,payload->called);
  if(!payload->called){ev(42,nil,0,0,0,0);return nil;}
  if(!opaqueImage(image.CGImage)){ev(43,nil,0,0,0,0);return nil;}
  return image;
}
@interface NFViewportState:NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,strong) CALayer *cover;
@property(nonatomic) CGFloat sx,sy;
@property(nonatomic) CGRect rect;
@property(nonatomic) CFTimeInterval changed,cooldown;
@property(nonatomic) uintptr_t page;
@end
@implementation NFViewportState
@end
static void clear(NFViewportState *s) {
  if(s.cover)ev(46,s.cover.superlayer,0,0,0,0);
  [s.cover removeFromSuperlayer];s.cover=nil;s.page=0;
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
      ev(45,l,p!=nil,p.contents!=nil,p.opacity,s.cover.superlayer==l);
    }
    ev(54,l,sx,sy,r.size.width,r.size.height);
    BOOL known=s.sx>0&&s.sy>0;
    BOOL scaleChanged=known&&(fabs(sx/s.sx-1)>0.0003||fabs(sy/s.sy-1)>0.0003);
    s.sx=sx;s.sy=sy;
    BOOL zoom=zoomFlag(l)||scaleChanged;
    if(zoom)s.changed=now;
    if(!zoom&&(!s.changed||now-s.changed>0.40)){ev(22,l,scaleChanged,zoomFlag(l),now-s.changed,0);clear(s);continue;}
    if(!zoom&&nativeCoverage(container,s.cover,r,sx,sy)){ev(23,l,0,0,0,0);clear(s);s.changed=0;continue;}
    DrawPayload payload={0};
    if(!payloadFor(l,&payload)){clear(s);continue;}
    if(s.cover&&s.cover.superlayer==l&&s.page==payload.storage[0]&&!scaleChanged&&sameRect(s.rect,r,sx,sy)){ev(35,l,0,0,0,0);continue;}
    if(now<s.cooldown||rendered>=2){ev(now<s.cooldown?36:37,l,s.cooldown-now,rendered,0,0);clear(s);continue;}
    CFTimeInterval start=CACurrentMediaTime();
    UIImage *image=nil;
    @autoreleasepool {image=renderPage(&payload,r,sx,sy);}
    rendered++;
    if(!image){ev(52,l,0,0,0,0);clear(s);failures++;continue;}
    // Install only a complete current-viewport image, above native tiles but below native live ink.
    CALayer *cover=s.cover?:[CALayer layer];
    [CATransaction begin];[CATransaction setDisableActions:YES];
    cover.name=@"NFCurrentViewport";cover.frame=r;cover.contents=(__bridge id)image.CGImage;
    cover.contentsScale=MAX(sx,sy);cover.contentsGravity=kCAGravityResize;
    cover.opaque=YES;cover.zPosition=container.zPosition;cover.masksToBounds=YES;
    if(cover.superlayer!=l)[l insertSublayer:cover above:container];
    [CATransaction commit];
    s.cover=cover;s.rect=r;s.page=payload.storage[0];successes++;
    ev(44,l,CGImageGetWidth(image.CGImage),CGImageGetHeight(image.CGImage),(CACurrentMediaTime()-start)*1000,cover.superlayer==l);
    // Avoid repeated long main-thread stalls on unusually complex documents.
    if(CACurrentMediaTime()-start>0.045)s.cooldown=CACurrentMediaTime()+0.30;
    if(successes==1)NSLog(@"[NFViewport] native current-viewport draw installed, %.0fx%.0f",r.size.width*sx,r.size.height*sy);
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
static uint64_t initialCounts[64];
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
  return [NSString stringWithFormat:@"Ready | draws %lu | layers %lu",(unsigned long)successes,(unsigned long)states.count];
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
  uint64_t summary[64];memcpy(summary,counts,sizeof(summary));
  NSMutableString *header=[NSMutableString stringWithFormat:@"# NFViewport diagnostic 2,init_status=%ld,events=%lu,dropped=%lu,successes_during=%lu,failures_during=%lu\n",(long)initStatus,(unsigned long)n,(unsigned long)lost,(unsigned long)(successes-startSuccess),(unsigned long)(failures-startFailure)];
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
      exporting=NO;[diagButton setTitle:@"Viewport trace 2" forState:UIControlStateNormal];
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
