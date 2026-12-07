#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <math.h>
#import <string.h>
#import <stdint.h>
#import <dlfcn.h>

// Noteful 1.5.3 V4 only. Native page draw ABI reconstructed from ARM64.
static uintptr_t slide;
static Class drawableClass;
static void *pageMetadata;
static BOOL enabled=YES;
static NSMapTable<CALayer *,id> *states;
static CFTimeInterval lastScan;
static CADisplayLink *displayLink;
static NSUInteger successes, failures;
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
  if(!raw)return NO;
  memcpy(p->storage,raw,40);
  if(!pageMetadata || p->storage[3]!=(uintptr_t)pageMetadata ||
     !inImage(p->storage[4]) || p->storage[4]+16>=NFADDR(0x101c00000) ||
     *(uintptr_t *)(p->storage[4]+8)!=NFADDR(0x100a42388) ||
     p->storage[0]<4096 || (p->storage[0]&7))return NO;
  // Swift class existential is stored inline; the witness thunk dereferences x20.
  if(*(uintptr_t *)p->storage[0]!=(uintptr_t)pageMetadata &&
     object_getClass((__bridge id)(void *)p->storage[0])!=(__bridge Class)pageMetadata)return NO;
  if(*(uint8_t *)(p->storage[0]+0x30)!=1)return NO; // opaque native page only
  id renderer=objectField(obj,0x101b64cf0);
  if(!renderer||class_getInstanceSize(object_getClass(renderer))<0x49)return NO;
  const char *name=class_getName(object_getClass(renderer));
  if(!name||!strstr(name,"DrawableTileRenderer"))return NO;
  const uint8_t *rr=(const uint8_t *)(__bridge void *)renderer;
  uintptr_t current[5];memcpy(current,rr+0x10,40);
  if(current[0]!=p->storage[0]||current[3]!=p->storage[3]||current[4]!=p->storage[4])return NO;
  memcpy(p->audio,rr+0x38,17);
  if(p->audio[16]>1)return NO;
  return YES;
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
  if(width<1||height<1||width>8192||height>8192||width*height>10000000)return nil;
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
  return payload->called&&opaqueImage(image.CGImage)?image:nil;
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
  [s.cover removeFromSuperlayer];s.cover=nil;s.page=0;
}
static void collect(CALayer *l,UIWindow *window,unsigned *limit) {
  if(!l||!*limit||l.hidden||l.opacity<0.01)return;
  --*limit;
  if([l isKindOfClass:drawableClass]){
    NFViewportState *s=[states objectForKey:l];
    if(!s){s=[NFViewportState new];s.rect=CGRectNull;[states setObject:s forKey:l];}
    s.window=window;return;
  }
  for(CALayer *child in l.sublayers){collect(child,window,limit);if(!*limit)break;}
}
static BOOL zoomFlag(CALayer *l) {
  uint8_t *b=field(l,0x101b64d40,1);
  return b&&*b==1;
}
static BOOL actualViewport(CALayer *l, CALayer *container, UIWindow *w,CGRect *r,CGFloat *sx,CGFloat *sy) {
  if(!w||w.hidden||!l.superlayer||l.hidden||container.superlayer!=l)return NO;
  CALayer *root=w.layer;
  CALayer *ancestor=l;while(ancestor&&ancestor!=root){if(ancestor.hidden||ancestor.opacity<0.01)return NO;ancestor=ancestor.superlayer;}
  if(ancestor!=root)return NO;
  CGRect content;if(!getRect(l,0x101b64c90,&content))return NO;
  // Restrict to the page and actual destination window, not full magnified page.
  CGRect projected=[l convertRect:root.bounds fromLayer:root];
  CGRect rect=CGRectIntersection(content,projected);
  if(!validRect(rect))return NO;
  CGPoint p=[l convertPoint:CGPointZero toLayer:root];
  CGPoint x=[l convertPoint:CGPointMake(1,0) toLayer:root];
  CGPoint y=[l convertPoint:CGPointMake(0,1) toLayer:root];
  if(fabs(x.y-p.y)>1e-4||fabs(y.x-p.x)>1e-4||x.x<=p.x||y.y<=p.y)return NO;
  CGPoint cp=[l convertPoint:CGPointZero toLayer:container];
  CGPoint cx=[l convertPoint:CGPointMake(1,1) toLayer:container];
  if(fabs(cp.x)>0.01||fabs(cp.y)>0.01||fabs(cx.x-1)>0.01||fabs(cx.y-1)>0.01)return NO;
  CGFloat screenScale=w.windowScene.screen.scale;
  if(screenScale<=0)return NO;
  *sx=(x.x-p.x)*screenScale;*sy=(y.y-p.y)*screenScale;
  if(!isfinite(*sx)||!isfinite(*sy)||*sx<=0||*sy<=0)return NO;
  // Pixel-align outward in model coordinates.
  double minx=floor(CGRectGetMinX(rect)**sx)/ *sx;
  double miny=floor(CGRectGetMinY(rect)**sy)/ *sy;
  double maxx=ceil(CGRectGetMaxX(rect)**sx)/ *sx;
  double maxy=ceil(CGRectGetMaxY(rect)**sy)/ *sy;
  *r=CGRectIntersection(content,CGRectMake(minx,miny,maxx-minx,maxy-miny));
  return validRect(*r);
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
  CFTimeInterval now=CACurrentMediaTime();
  if(now-lastScan>.12){
    lastScan=now;
    for(UIScene *sc in UIApplication.sharedApplication.connectedScenes){
      if(![sc isKindOfClass:UIWindowScene.class]||sc.activationState==UISceneActivationStateBackground||sc.activationState==UISceneActivationStateUnattached)continue;
      for(UIWindow *w in ((UIWindowScene *)sc).windows)if(!w.hidden){
        unsigned limit=6000;collect(w.layer,w,&limit);
      }
    }
  }
  unsigned rendered=0;
  for(CALayer *l in states.keyEnumerator.allObjects){
    NFViewportState *s=[states objectForKey:l];
    UIWindow *w=s.window;
    id candidate=objectField(l,0x101b64ca8);
    CALayer *container=[candidate isKindOfClass:CALayer.class]?candidate:nil;
    CGRect r;CGFloat sx,sy;
    if(!container||container.superlayer!=l||w.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark||
       !actualViewport(l,container,w,&r,&sx,&sy)){clear(s);continue;}
    BOOL known=s.sx>0&&s.sy>0;
    BOOL scaleChanged=known&&(fabs(sx/s.sx-1)>0.0003||fabs(sy/s.sy-1)>0.0003);
    s.sx=sx;s.sy=sy;
    BOOL zoom=zoomFlag(l)||scaleChanged;
    if(zoom)s.changed=now;
    if(!zoom&&(!s.changed||now-s.changed>0.40)){clear(s);continue;}
    if(!zoom&&nativeCoverage(container,s.cover,r,sx,sy)){clear(s);s.changed=0;continue;}
    DrawPayload payload={0};
    if(!payloadFor(l,&payload)){clear(s);continue;}
    if(s.cover&&s.cover.superlayer==l&&s.page==payload.storage[0]&&!scaleChanged&&sameRect(s.rect,r,sx,sy))continue;
    if(now<s.cooldown||rendered>=2){clear(s);continue;}
    CFTimeInterval start=CACurrentMediaTime();
    UIImage *image=nil;
    @autoreleasepool {image=renderPage(&payload,r,sx,sy);}
    rendered++;
    if(!image){clear(s);failures++;continue;}
    // Install only a complete current-viewport image, above native tiles but below native live ink.
    CALayer *cover=s.cover?:[CALayer layer];
    [CATransaction begin];[CATransaction setDisableActions:YES];
    cover.name=@"NFCurrentViewport";cover.frame=r;cover.contents=(__bridge id)image.CGImage;
    cover.contentsScale=MAX(sx,sy);cover.contentsGravity=kCAGravityResize;
    cover.opaque=YES;cover.zPosition=container.zPosition;cover.masksToBounds=YES;
    if(cover.superlayer!=l)[l insertSublayer:cover above:container];
    [CATransaction commit];
    s.cover=cover;s.rect=r;s.page=payload.storage[0];successes++;
    // Avoid repeated long main-thread stalls on unusually complex documents.
    if(CACurrentMediaTime()-start>0.045)s.cooldown=CACurrentMediaTime()+0.30;
    if(successes==1)NSLog(@"[NFViewport] native current-viewport draw installed, %.0fx%.0f",r.size.width*sx,r.size.height*sy);
  }
  (void)link;
}
@end
static NFViewportController *controller;
static void start(void) {
  if(controller)return;
  slide=(uintptr_t)_dyld_get_image_vmaddr_slide(0);
  if(*(uint32_t *)NFADDR(0x100a45190)!=0xd103c3ff||
     *(uint32_t *)NFADDR(0x100a42388)!=0xa9be4ff4||
     *(uint32_t *)NFADDR(0x100a41f68)!=0xd102c3ff)return;
  drawableClass=NSClassFromString(@"NotesKit.DrawableTiledLayer");
  if(!drawableClass)drawableClass=objc_lookUpClass("_TtC8NotesKit18DrawableTiledLayer");
  if(!drawableClass||![drawableClass isSubclassOfClass:CALayer.class])return;
  pageMetadata=((void *(*)(void))NFADDR(0x100a42368))();
  if(!pageMetadata)return;
  states=[NSMapTable weakToStrongObjectsMapTable];controller=[NFViewportController new];
  displayLink=[CADisplayLink displayLinkWithTarget:controller selector:@selector(tick:)];
  displayLink.preferredFrameRateRange=CAFrameRateRangeMake(60,120,120);
  [displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  NSLog(@"[NFViewport] direct page rendering enabled");
}
__attribute__((constructor))static void initialize(void){
  dispatch_async(dispatch_get_main_queue(),^{
    start();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){start();}];
  });
}
