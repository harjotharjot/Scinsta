#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <stdio.h>
#import <string.h>
#import <math.h>

// Diagnostic only. No renderer policy changes, global swizzles, or waits.
// Main-thread-only sampling; background setter calls are counted, not inspected.
typedef struct {
  double t, target, scale, pw, ph, ratio;
  uint64_t layer;
  uint32_t frame, screen, kind, geom;
  int32_t iw, ih;
  int64_t best, zooming;
} Sample;
enum { CAP=65536, MAX_TILES=256, MAX_SCAN=4096 };
static Sample samples[CAP];
static NSUInteger count;
static BOOL active, exporting;
static atomic_uint droppedOffMain;
static uint32_t frameNo;
static CFTimeInterval startTime, lastScan;
static NSHashTable<CALayer *> *tiles;
static Class tileClass, drawableClass;
static IMP oldContents;
static CADisplayLink *traceDisplayLink;
static UIButton *button;
static __weak UIWindow *controlWindow;
static UIWindow *traceWindow;
static void resolveHooks(void);
@interface NFTraceWindow : UIWindow
@end
@implementation NFTraceWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:p withEvent:event];
    return (hit && (hit==button || [hit isDescendantOfView:button]))?hit:nil;
}
@end
static int64_t readInt(CALayer *l, const char *name, BOOL isBool) {
  Ivar iv=class_getInstanceVariable(object_getClass(l),name);
  if(!iv)return -1;
  const char *type=ivar_getTypeEncoding(iv);
  if(!type)return -1;
  ptrdiff_t off=ivar_getOffset(iv);
  size_t sz=isBool?1:8;
  if(off<8 || (size_t)off+sz>class_getInstanceSize(object_getClass(l)))return -1;
  if(isBool && strcmp(type,"B") && strcmp(type,"c") && strcmp(type,"C"))return -1;
  if(!isBool && strcmp(type,"q") && strcmp(type,"Q"))return -1;
  const unsigned char *p=(const unsigned char *)(__bridge const void *)l+off;
  if(isBool){unsigned char v;memcpy(&v,p,1);return v<=1?v:-1;}
  int64_t v;memcpy(&v,p,8);return v;
}
static void imageSize(id contents,int32_t *w,int32_t *h) {
  *w=*h=-1;
  if(!contents)return;
  const char *name=object_getClassName(contents);
  if(!name || (strcmp(name,"CGImage") && strcmp(name,"__NSCFType")))return;
  CFTypeRef cf=(__bridge CFTypeRef)contents;
  if(CFGetTypeID(cf)!=CGImageGetTypeID())return;
  CGImageRef img=(CGImageRef)cf;
  *w=(int32_t)CGImageGetWidth(img);*h=(int32_t)CGImageGetHeight(img);
}
static UIWindow *rootWindow(CALayer *l) {
  CALayer *r=l;
  for(int i=0;r && i<64;i++,r=r.superlayer){
    id delegate=r.delegate;
    if([delegate isKindOfClass:UIWindow.class])return delegate;
  }
  return nil;
}
static BOOL visible(CALayer *l) {
  CALayer *p=l;
  for(int i=0;p && i<64;i++,p=p.superlayer)
    if(p.hidden||p.opacity<0.01)return NO;
  return YES;
}
static void record(CALayer *l,uint32_t kind,CFTimeInterval target) {
  if(!active||count>=CAP)return;
  UIWindow *w=rootWindow(l);
  if(!w||!visible(l))return;
  UIScreen *screen=w.windowScene.screen ?: w.screen;
  CGFloat scale=screen.scale;
  CALayer *geom=l,*root=w.layer;
  uint32_t presentation=0;
  if(kind==2){
    CALayer *p=l.presentationLayer,*r=root.presentationLayer;
    if(p&&r){geom=p;root=r;presentation=1;}
  }
  CGRect b=[geom convertRect:geom.bounds toLayer:root];
  if(!isfinite(b.size.width)||!isfinite(b.size.height)||CGRectIsEmpty(b)||
     !CGRectIntersectsRect(b,root.bounds))return;
  Sample s={0};
  s.t=CACurrentMediaTime()-startTime;s.target=target?target-startTime:0;
  s.layer=(uint64_t)(uintptr_t)(__bridge void *)l;s.frame=frameNo;
  s.screen=(screen==UIScreen.mainScreen)?0:1;s.kind=kind;s.geom=presentation;
  s.scale=scale;s.pw=b.size.width*scale;s.ph=b.size.height*scale;
  imageSize(geom.contents,&s.iw,&s.ih);
  CGRect cr=geom.contentsRect;
  s.ratio=(s.iw>0&&s.ih>0&&s.pw>0&&s.ph>0)?
     fmin((double)s.iw*cr.size.width/s.pw,(double)s.ih*cr.size.height/s.ph):-1;
  s.best=s.zooming=-1;
  if(drawableClass)for(CALayer *p=l.superlayer;p;p=p.superlayer){
    if([p isKindOfClass:drawableClass]){
      s.best=readInt(p,"currentBestFitLevel",NO);
      s.zooming=readInt(p,"isZooming",YES);break;
    }
  }
  samples[count++]=s;
}
static void setContentsTrace(CALayer *l,SEL sel,id c){
  ((void(*)(id,SEL,id))oldContents)(l,sel,c);
  if(!NSThread.isMainThread){
    atomic_fetch_add_explicit(&droppedOffMain,1,memory_order_relaxed);return;
  }
  if(!active)return;
  if(tiles.count<MAX_TILES)[tiles addObject:l];
  record(l,1,0);
}
static void walk(CALayer *layer,NSUInteger *budget){
  if(!layer||!*budget||tiles.count>=MAX_TILES)return;
  --*budget;
  if(layer.hidden||layer.opacity<0.01)return;
  if(tileClass && [layer isKindOfClass:tileClass])[tiles addObject:layer];
  for(CALayer *s in layer.sublayers){walk(s,budget);if(!*budget||tiles.count>=MAX_TILES)break;}
}
static NSArray<UIWindow *> *allWindows(void){
  NSMutableArray *a=[NSMutableArray array];
  for(UIScene *scene in UIApplication.sharedApplication.connectedScenes)
    if([scene isKindOfClass:UIWindowScene.class])
      [a addObjectsFromArray:((UIWindowScene *)scene).windows];
  return a;
}
@interface NFTraceController:NSObject
- (void)tick:(CADisplayLink *)d;
- (void)toggle:(UIButton *)sender;
@end
static NFTraceController *controller;
static void exportTrace(void){
  if(exporting)return;
  exporting=YES;
  NSUInteger n=count;
  NSData *copy=[NSData dataWithBytes:samples length:n*sizeof(Sample)];
  unsigned skipped=atomic_load_explicit(&droppedOffMain,memory_order_relaxed);
  BOOL setter=oldContents!=NULL;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
    NSString *name=[NSString stringWithFormat:@"NFTrace-%lld.csv",(long long)NSDate.date.timeIntervalSince1970];
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    FILE *f=fopen(url.fileSystemRepresentation,"w");
    BOOL ok=f!=NULL;
    if(f){
      fprintf(f,"# setter_hook=%d,off_main_setter_calls=%u,samples=%lu,cap=%d\n",setter,skipped,(unsigned long)n,CAP);
      fprintf(f,"time_s,target_s,frame,screen,event,presentation_geometry,layer,screen_scale,projected_width_px,projected_height_px,image_width_px,image_height_px,estimated_density,best_fit_level,is_zooming\n");
      const Sample *p=copy.bytes;
      for(NSUInteger i=0;i<n;i++){
        const Sample *s=p+i;
        fprintf(f,"%.6f,%.6f,%u,%u,%u,%u,%llx,%.3f,%.2f,%.2f,%d,%d,%.5f,%lld,%lld\n",
          s->t,s->target,s->frame,s->screen,s->kind,s->geom,(unsigned long long)s->layer,s->scale,s->pw,s->ph,s->iw,s->ih,s->ratio,(long long)s->best,(long long)s->zooming);
      }
      ok=fclose(f)==0;
    }
    dispatch_async(dispatch_get_main_queue(),^{
      exporting=NO;[button setTitle:@"Trace v2" forState:UIControlStateNormal];
      UIViewController *vc=controlWindow.rootViewController;
      while(vc.presentedViewController)vc=vc.presentedViewController;
      if(ok&&vc){
        UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
        share.popoverPresentationController.sourceView=vc.view;
        share.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(vc.view.bounds),CGRectGetMaxY(vc.view.bounds)-50,1,1);
        [vc presentViewController:share animated:YES completion:nil];
      } else NSLog(@"[NFTrace] export failed");
    });
  });
}
@implementation NFTraceController
- (void)tick:(CADisplayLink *)d {
  if(!active)return;
  if(count>=CAP){active=NO;[traceDisplayLink invalidate];traceDisplayLink=nil;exportTrace();return;}
  frameNo++;
  if(d.timestamp-lastScan>.35){
    lastScan=d.timestamp;[tiles removeAllObjects];
    NSUInteger budget=MAX_SCAN;
    for(UIWindow *w in allWindows())if(!w.hidden)walk(w.layer,&budget);
  }
  // Snapshot weak references on the main thread, no retained tile cache.
  for(CALayer *l in tiles.allObjects)record(l,2,d.targetTimestamp);
}
- (void)toggle:(UIButton *)sender {
  if(exporting)return;
  if(active){active=NO;[traceDisplayLink invalidate];traceDisplayLink=nil;[sender setTitle:@"Export..." forState:UIControlStateNormal];exportTrace();return;}
  resolveHooks();
  if(!tileClass){[sender setTitle:@"No tile class" forState:UIControlStateNormal];return;}
  count=0;frameNo=0;lastScan=-1000;atomic_store(&droppedOffMain,0);
  [tiles removeAllObjects];startTime=CACurrentMediaTime();active=YES;
  [sender setTitle:@"Stop trace" forState:UIControlStateNormal];
  traceDisplayLink=[CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
  traceDisplayLink.preferredFramesPerSecond=60;
  [traceDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
@end
static Class layerClass(NSString *swiftName,const char *mangled) {
  Class c=NSClassFromString(swiftName);
  if(!c)c=objc_lookUpClass(mangled);
  return c && [c isSubclassOfClass:CALayer.class]?c:Nil;
}
static void resolveHooks(void) {
  if(!drawableClass)drawableClass=layerClass(@"NotesKit.DrawableTiledLayer","_TtC8NotesKit18DrawableTiledLayer");
  if(!tileClass)tileClass=layerClass(@"NotesKit.TileLayer","_TtC8NotesKit9TileLayer");
  if(!tileClass||oldContents)return;
  SEL sel=@selector(setContents:);Method m=class_getInstanceMethod(tileClass,sel);
  if(!m)return;
  IMP prior=method_getImplementation(m);
  if(prior==(IMP)setContentsTrace)return;
  oldContents=prior;
  if(!class_addMethod(tileClass,sel,(IMP)setContentsTrace,method_getTypeEncoding(m))){
    unsigned int n=0;Method *own=class_copyMethodList(tileClass,&n);BOOL found=NO;
    for(unsigned int i=0;i<n;i++)if(method_getName(own[i])==sel){found=YES;break;}
    free(own);
    if(found)method_setImplementation(m,(IMP)setContentsTrace);else oldContents=NULL;
  }
}
static void attachControl(void){
  UIWindow *w=nil; UIWindowScene *scene=nil;
  for(UIScene *candidate in UIApplication.sharedApplication.connectedScenes){
    if(![candidate isKindOfClass:UIWindowScene.class] ||
      ![candidate.session.role isEqualToString:UIWindowSceneSessionRoleApplication] ||
      candidate.activationState==UISceneActivationStateUnattached ||
      candidate.activationState==UISceneActivationStateBackground)continue;
    UIWindowScene *ws=(UIWindowScene *)candidate;
    for(UIWindow *cw in ws.windows){
      if(cw==traceWindow||cw.hidden||!cw.rootViewController||cw.alpha<0.01)continue;
      if(!w || cw.isKeyWindow){w=cw;scene=ws;}
      if(cw.isKeyWindow)break;
    }
    if(w.isKeyWindow)break;
  }
  if(!w||!scene)return;
  controlWindow=w;
  if(traceWindow.windowScene==scene&&!traceWindow.hidden)return;
  traceWindow.hidden=YES;
  NFTraceWindow *overlay=[[NFTraceWindow alloc] initWithWindowScene:scene];
  overlay.frame=scene.coordinateSpace.bounds;
  overlay.backgroundColor=UIColor.clearColor;
  overlay.windowLevel=UIWindowLevelStatusBar+10;
  UIViewController *vc=[UIViewController new];
  vc.view.backgroundColor=UIColor.clearColor;
  overlay.rootViewController=vc;
  button=[UIButton buttonWithType:UIButtonTypeSystem];
  button.translatesAutoresizingMaskIntoConstraints=NO;
  button.backgroundColor=[UIColor colorWithRed:0.10 green:0.16 blue:0.25 alpha:0.95];
  button.layer.cornerRadius=9;
  [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  button.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
  [button setTitle:active?@"Stop trace":@"Trace v2" forState:UIControlStateNormal];
  [button addTarget:controller action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];
  [vc.view addSubview:button];
  [NSLayoutConstraint activateConstraints:@[
    [button.trailingAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.trailingAnchor constant:-18],
    [button.bottomAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.bottomAnchor constant:-100],
    [button.widthAnchor constraintEqualToConstant:114],
    [button.heightAnchor constraintEqualToConstant:42]
  ]];
  traceWindow=overlay;overlay.hidden=NO;
  NSLog(@"[NFTrace v2] control installed; tile=%@ setter=%d",tileClass,oldContents!=NULL);
}
__attribute__((constructor))static void installTrace(void){
  dispatch_async(dispatch_get_main_queue(),^{
    controller=[NFTraceController new];
    tiles=[NSHashTable weakObjectsHashTable];
    // UI creation is not contingent on resolving any private class.
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for(NSString *notification in @[UIApplicationDidBecomeActiveNotification,UISceneDidActivateNotification,UIWindowDidBecomeKeyNotification])
      [nc addObserverForName:notification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){
        resolveHooks();attachControl();
      }];
    resolveHooks();attachControl();
    // Retry when SideStore/UIKit starts the scene after the dylib constructor.
    NSTimer *timer=[NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *timer){
      if(!tileClass||!oldContents||!drawableClass)resolveHooks();
      attachControl();
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  });
}
