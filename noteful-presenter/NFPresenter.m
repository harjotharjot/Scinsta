#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
static BOOL busy;
static __weak UIView *presenterRoot;
static IMP ml,ma,md,el,tl;
static char scaleKey,toastKey;
static id field(id o,const char *name,Class cls){
  Ivar v=class_getInstanceVariable(object_getClass(o),name);
  if(!v)return nil;
  const char *t=ivar_getTypeEncoding(v);
  if(!t||t[0]!='@')return nil;
  id x=object_getIvar(o,v);return [x isKindOfClass:cls]?x:nil;
}
static UIScreen *screenFor(UIView *v){return v.window.windowScene.screen ?: v.window.screen;}
static BOOL external(UIView *v){UIScreen *s=screenFor(v);return s&&s!=UIScreen.mainScreen;}
static BOOL fit(NSString *s){
  if(![s isKindOfClass:NSString.class])return NO;
  s=[[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
  return [@[@"fit",@"fit width",@"fit page",@"zoom to fit",@"zoom to fit width",@"fit to width",@"fit to page"] containsObject:s];
}
static BOOL isFit(UIView *v){
  return ([v isKindOfClass:UILabel.class]&&fit(((UILabel*)v).text))||([v isKindOfClass:UIButton.class]&&fit(((UIButton*)v).currentTitle));
}
static BOOL containsFit(UIView *v,int depth){
  if(!v||depth>6||v.hidden)return NO;
  if(isFit(v))return YES;
  for(UIView *x in v.subviews)if(containsFit(x,depth+1))return YES;
  return NO;
}
static void hideFit(UIView *v,int depth){
  if(!v||depth>8||v.hidden)return;
  if(isFit(v)){v.hidden=YES;return;}
  for(UIView *x in v.subviews)hideFit(x,depth+1);
}
static void configure(UIView *v){
  UIScreen *s=screenFor(v);
  if(!s||s==UIScreen.mainScreen)return;
  if([s respondsToSelector:@selector(setOverscanCompensation:)]&&s.overscanCompensation!=UIScreenOverscanCompensationNone){
    s.overscanCompensation=UIScreenOverscanCompensationNone;
  }
}
static void cadence(UIViewController *c){
  const char *names[]={"interactiveDisplayLink","trackingLink"};
  for(int i=0;i<2;i++){
    CADisplayLink *l=field(c,names[i],CADisplayLink.class);
    NSInteger hz=MIN(60,MAX(1,screenFor(c.view).maximumFramesPerSecond));
    if(l&&l.preferredFramesPerSecond>0&&l.preferredFramesPerSecond<hz)l.preferredFramesPerSecond=hz;
  }
}
static void fill(UIViewController *c){
  UIView *r=c.viewIfLoaded,*s=field(c,"snapshotView",UIView.class);
  if(!s||!s.superview||![s isDescendantOfView:r])return;
  CGRect b=r.bounds;
  if(b.size.height<=0||b.size.width/b.size.height<1.6)return;
  NSNumber *p=objc_getAssociatedObject(s,&scaleKey);
  CGFloat prev=p?p.doubleValue:1;
  CGAffineTransform old=s.transform;
  if(fabs(old.a-prev)>.001||fabs(old.d-prev)>.001||fabs(old.b)>.001||fabs(old.c)>.001||fabs(old.tx)>.001||fabs(old.ty)>.001){
    if(!CGAffineTransformIsIdentity(old))return;prev=1;
  }
  CGRect box=[s convertRect:s.bounds toView:r]; CGFloat w=box.size.width/prev;
  if(w<b.size.width*.55||w>b.size.width*1.05||fabs(CGRectGetMidX(box)-CGRectGetMidX(b))>b.size.width*.12)return;
  CGFloat f=MAX(1,MIN(1.6,b.size.width/w));
  if(fabs(f-prev)<.005)return;
  [CATransaction begin];[CATransaction setDisableActions:YES];
  s.transform=CGAffineTransformMakeScale(f,f);r.clipsToBounds=YES;
  [CATransaction commit];
  objc_setAssociatedObject(s,&scaleKey,@(f),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void update(UIViewController *c,BOOL mirror){
  if(busy||!c.viewIfLoaded||!external(c.view))return;
  busy=YES;
  configure(c.view);
  if(mirror){presenterRoot=c.view;cadence(c);fill(c);}
  hideFit(c.view,0);
  busy=NO;
}
static void mLayout(id o,SEL s){((void(*)(id,SEL))ml)(o,s);update(o,YES);}
static void mAppear(id o,SEL s,BOOL a){((void(*)(id,SEL,BOOL))ma)(o,s,a);update(o,YES);}
static void mDisappear(id o,SEL s,BOOL a){((void(*)(id,SEL,BOOL))md)(o,s,a);if(presenterRoot==[o viewIfLoaded])presenterRoot=nil;}
static void eLayout(id o,SEL s){((void(*)(id,SEL))el)(o,s);update(o,NO);}
static void tLayout(UIView *v,SEL s){
  ((void(*)(id,SEL))tl)(v,s);
  if((external(presenterRoot)||external(v))&&containsFit(v,0)){
    if(!objc_getAssociatedObject(v,&toastKey))objc_setAssociatedObject(v,&toastKey,@(v.alpha),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    v.alpha=0;
  }else{
    NSNumber *p=objc_getAssociatedObject(v,&toastKey);
    if(p){v.alpha=p.doubleValue;objc_setAssociatedObject(v,&toastKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
  }
}
static IMP hook(Class c,SEL s,IMP i){
  if(!c)return NULL;Method m=class_getInstanceMethod(c,s);if(!m)return NULL;
  IMP p=method_getImplementation(m);if(p==i)return NULL;
  if(!class_addMethod(c,s,i,method_getTypeEncoding(m)))method_setImplementation(m,i);
  return p;
}
__attribute__((constructor))static void start(void){
  dispatch_async(dispatch_get_main_queue(),^{
    Class m=NSClassFromString(@"Noteful.MirroredDocumentViewController");
    Class e=NSClassFromString(@"NotesKit.ExternalDisplayViewController");
    Class t=NSClassFromString(@"NotesKit.ToastView");
    ml=hook(m,@selector(viewDidLayoutSubviews),(IMP)mLayout);
    ma=hook(m,@selector(viewDidAppear:),(IMP)mAppear);
    md=hook(m,@selector(viewDidDisappear:),(IMP)mDisappear);
    el=hook(e,@selector(viewDidLayoutSubviews),(IMP)eLayout);
    tl=hook(t,@selector(layoutSubviews),(IMP)tLayout);
    NSLog(@"[NFPresenter] mirror=%d external=%d toast=%d",ml!=NULL,el!=NULL,tl!=NULL);
  });
}
