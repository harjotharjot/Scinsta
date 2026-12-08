#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <math.h>
#import <float.h>
#import <string.h>
#import <stdint.h>
#import <dlfcn.h>
#import <stdio.h>
#import "NFNativeTileCache.h"

// Noteful 1.5.3 V4 native presentation diagnostics.
static uintptr_t slide;
static Class drawableClass;
static BOOL enabled=YES;
static NSMapTable<CALayer *,id> *states;
static CFTimeInterval lastScan,lastCacheSample;
static BOOL memoryWarning;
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
 @"render_failed",@"no_layers",@"coverage_state",@"private_content_rect_invalid",@"queue_unavailable",@"async_submitted",@"async_busy",@"async_completed",@"async_stale",@"cover_retained",@"revision_changed",@"async_failed",@"mailbox_refresh",@"mailbox_used",@"content_token_missing",@"preview_revision_observed",@"mailbox_cancelled",@"native_camera",@"native_density_grid",@"native_tile_identity",@"native_snapshot",@"sample_unavailable",@"native_cache_budget",@"native_cache_lookups"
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
@interface NFViewportState:NSObject
@property(nonatomic,weak) UIWindow *window;
@end
@implementation NFViewportState
@end
static void collect(CALayer *l,UIWindow *window,unsigned *limit) {
  if(!l||!*limit||l.hidden||l.opacity<0.01)return;
  --*limit;
  if([l isKindOfClass:drawableClass]){
    NFViewportState *s=[states objectForKey:l];
    if(!s){s=[NFViewportState new];[states setObject:s forKey:l];}
    s.window=window;ev(8,l,l.bounds.size.width,l.bounds.size.height,0,0);return;
  }
  for(CALayer *child in l.sublayers){collect(child,window,limit);if(!*limit)break;}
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
@interface NFViewportController:NSObject
-(void)tick:(CADisplayLink *)link;
@end
@implementation NFViewportController
-(void)tick:(CADisplayLink *)link {
  if(!enabled||!drawableClass||!capturing)return;
  CFTimeInterval now=CACurrentMediaTime();diagFrame++;
  ev(6,nil,link.timestamp,link.targetTimestamp,link.duration,states.count);
  if(lastCacheSample==0||now-lastCacheSample>=.25){
    lastCacheSample=now;
    NFNativeTileCacheStats cache=NFReadNativeTileCacheStats();
    ev(74,nil,cache.originalLimit,cache.limit,cache.cost,cache.headroom);
    ev(75,nil,cache.hits,cache.misses,cache.instrumented,0);
  }
  if(now-lastScan>.15){
    lastScan=now;
    for(UIScene *sc in UIApplication.sharedApplication.connectedScenes){
      if(![sc isKindOfClass:UIWindowScene.class]||sc.activationState==UISceneActivationStateBackground||sc.activationState==UISceneActivationStateUnattached)continue;
      for(UIWindow *w in ((UIWindowScene *)sc).windows)if(!w.hidden){unsigned limit=6000;collect(w.layer,w,&limit);}
    }
  }
  for(CALayer *l in states.keyEnumerator.allObjects){
    NFViewportState *s=[states objectForKey:l]; UIWindow *w=s.window;
    id c=objectField(l,0x101b64ca8);
    CALayer *container=[c isKindOfClass:CALayer.class]?c:nil;
    if(!container)continue;
    CGRect r; CGFloat sx,sy;
    if(!actualViewport(l,container,w,&r,&sx,&sy))continue;
    CALayer *p=l.presentationLayer,*root=w.layer.presentationLayer,*pc=container.presentationLayer;
    if(!p||!root||!pc){ev(73,l,0,0,0,0);continue;}
    CGPoint o=[p convertPoint:CGPointZero toLayer:root], x=[p convertPoint:CGPointMake(1,0) toLayer:root], y=[p convertPoint:CGPointMake(0,1) toLayer:root];
    CGFloat screen=w.windowScene.screen.scale;
    if(fabs(x.y-o.y)>1e-4||fabs(y.x-o.x)>1e-4||x.x<=o.x||y.y<=o.y){ev(73,l,1,0,0,0);continue;}
    sx=(x.x-o.x)*screen;sy=(y.y-o.y)*screen;
    if(!isfinite(sx)||!isfinite(sy)||sx<=0||sy<=0)continue;
    r=CGRectIntersection(p.bounds,[p convertRect:root.bounds fromLayer:root]);
    if(!validRect(r))continue;
    const unsigned G=8;
    double densities[64]={0},z[64];for(unsigned i=0;i<G*G;i++)z[i]=-DBL_MAX;
    NSUInteger tiles=0,limit=256;uint64_t fingerprint=1469598103934665603ULL;
    for(CALayer *tile in pc.sublayers){
      if(!limit--)break;
      if(tile.hidden||tile.opacity<.99||!tile.contents)continue;
      id contents=tile.contents;const char *name=object_getClassName(contents);
      if(!name||(strcmp(name,"CGImage")&&strcmp(name,"__NSCFType")))continue;
      CFTypeRef cf=(__bridge CFTypeRef)contents;
      if(CFGetTypeID(cf)!=CGImageGetTypeID())continue;
      CGImageRef image=(CGImageRef)cf;
      CGRect t=[p convertRect:tile.bounds fromLayer:tile];
      if(!validRect(t)||!CGRectIntersectsRect(r,t))continue;
      double d=fmin(CGImageGetWidth(image)*tile.contentsRect.size.width/(t.size.width*sx),CGImageGetHeight(image)*tile.contentsRect.size.height/(t.size.height*sy));
      if(!isfinite(d)||d<=0)continue;
      tiles++;
      fingerprint^=(uint64_t)(uintptr_t)cf;fingerprint*=1099511628211ULL;
      for(unsigned i=0;i<G*G;i++){
        CGPoint pt=CGPointMake(r.origin.x+((i%G)+.5)*r.size.width/G,r.origin.y+((i/G)+.5)*r.size.height/G);
        if(CGRectContainsPoint(t,pt)&&tile.zPosition>=z[i]){z[i]=tile.zPosition;densities[i]=d;}
      }
    }
    unsigned sharp=0,covered=0;double minimum=DBL_MAX;
    for(unsigned i=0;i<G*G;i++){if(densities[i]>0){covered++;minimum=fmin(minimum,densities[i]);}if(densities[i]>=.99)sharp++;}
    int64_t best=-1;uint8_t rendering=0;
    void *b=field(l,0x101b64d30,8);if(b)memcpy(&best,b,8);
    void *rr=field(l,0x101b64d50,1);if(rr)memcpy(&rendering,rr,1);
    uint64_t preview=previewRevisionFor(l);
    ev(69,l,sx,sy,zoomFlag(l),best);
    ev(70,l,sharp/(double)(G*G),covered/(double)(G*G),covered?minimum:0,tiles);
    ev(71,l,(double)(fingerprint>>32),(double)(fingerprint&0xffffffff),rendering,(double)preview);
    if(pc.sublayers.count>256)ev(73,l,2,0,0,0);
    if(CACurrentMediaTime()-now>.003)break;
  }
  ev(47,nil,(CACurrentMediaTime()-now)*1000,0,0,0);
}
@end
static NFViewportController *controller;
static void start(void) {
  if(controller)return;
  ev(1,nil,0,0,0,0);initStatus=1;
  slide=(uintptr_t)_dyld_get_image_vmaddr_slide(0);
  if(!NFNativeTileCacheSupported()){initStatus=2;ev(2,nil,0,0,0,0);return;}
  drawableClass=NSClassFromString(@"NotesKit.DrawableTiledLayer");
  if(!drawableClass)drawableClass=objc_lookUpClass("_TtC8NotesKit18DrawableTiledLayer");
  if(!drawableClass||![drawableClass isSubclassOfClass:CALayer.class]){initStatus=3;ev(3,nil,0,0,0,0);return;}
  states=[NSMapTable weakToStrongObjectsMapTable];controller=[NFViewportController new];
  displayLink=[CADisplayLink displayLinkWithTarget:controller selector:@selector(tick:)];
  displayLink.preferredFrameRateRange=CAFrameRateRangeMake(60,120,120);
  displayLink.paused=YES;
  [displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  initStatus=5;ev(5,nil,0,0,0,0);
  NSLog(@"[NFViewport] native tile cache enabled");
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
  if(initStatus!=5)return @"Renderer not initialized";
  NFNativeTileCacheStats cache=NFReadNativeTileCacheStats();
  if(!cache.originalLimit)return @"Waiting for native tiles";
  return [NSString stringWithFormat:@"Native cache %lu / %lu",(unsigned long)cache.cost,(unsigned long)cache.limit];
}
@implementation NFViewportDiagControl
-(void)toggle:(UIButton *)sender {
  if(exporting)return;
  if(!capturing){
    nEvents=dropped=0;epoch=CACurrentMediaTime();diagFrame=0;
    lastScan=lastCacheSample=0;
    NFSetNativeTileCacheTracing(YES);
    displayLink.paused=NO;
    startSuccess=successes;startFailure=failures;
    memcpy(initialCounts,counts,sizeof(counts));capturing=YES;
    ev(48,nil,initStatus,states.count,successes,failures);
    [sender setTitle:@"Stop + export" forState:UIControlStateNormal];
    return;
  }
  ev(49,nil,initStatus,states.count,successes,failures);
  capturing=NO;exporting=YES;
  displayLink.paused=YES;
  NFSetNativeTileCacheTracing(NO);
  [sender setTitle:@"Exporting..." forState:UIControlStateNormal];
  NSUInteger n=nEvents, lost=dropped;
  NSData *copy=[NSData dataWithBytes:events length:n*sizeof(NFEvent)];
  uint64_t summary[80];memcpy(summary,counts,sizeof(summary));
  NSMutableString *header=[NSMutableString stringWithFormat:@"# NF native tile cache diagnostic 1,init_status=%ld,events=%lu,dropped=%lu,successes_during=%lu,failures_during=%lu\n",(long)initStatus,(unsigned long)n,(unsigned long)lost,(unsigned long)(successes-startSuccess),(unsigned long)(failures-startFailure)];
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
      exporting=NO;[diagButton setTitle:@"Native tile trace" forState:UIControlStateNormal];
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
  [diagButton setTitle:capturing?@"Stop + export":@"Native tile trace" forState:UIControlStateNormal];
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
    [nc addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){
      memoryWarning=YES;
      NFUpdateNativeTileCache(YES);
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){
      NFUpdateNativeTileCache(YES);
    }];
    start();attachDiag();
    NSTimer *timer=[NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *t){if(initStatus!=2)start();
      NFUpdateNativeTileCache(memoryWarning||UIApplication.sharedApplication.applicationState==UIApplicationStateBackground);
      attachDiag();}];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  });
}
