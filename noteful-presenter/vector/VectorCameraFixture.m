#import "NFVectorCameraView.h"
#import <math.h>

@interface NFVectorFixtureApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end

@implementation NFVectorFixtureApp {
    NFVectorCameraView *_view;
    CADisplayLink *_link;
    CFTimeInterval _start;
    NSMutableArray<NSNumber *> *_presentations;
    NSUInteger _zeroTimestamps,_completedFrames,_failedCommands;
}

static CGColorRef fixtureColor(CGFloat r,CGFloat g,CGFloat b,CGFloat a) {
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorRef result=CGColorCreate(color,(CGFloat[]){r,g,b,a});
    CGColorSpaceRelease(color);
    return result;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;
    (void)options;
    CGRect frame=UIScreen.mainScreen.bounds;
    _window=[[UIWindow alloc] initWithFrame:frame];
    UIViewController *controller=[UIViewController new];
    _window.rootViewController=controller;
    _view=[[NFVectorCameraView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
    if (!_view) {
        [self writeReport:@{@"scene":@NO,@"reason":@"The simulator did not expose a Metal device"}];
        return YES;
    }
    _view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [controller.view addSubview:_view];
    [_window makeKeyAndVisible];

    NSMutableArray *paints=[NSMutableArray array];
    for (NSUInteger i=0;i<1600;i++) {
        CGFloat x=8+(i%32)*26,y=12+(i/32)*21;
        CGMutablePathRef path=CGPathCreateMutable();
        CGPathAddEllipseInRect(path,NULL,CGRectMake(x,y,21,12));
        if (!(i%7)) CGPathAddEllipseInRect(path,NULL,CGRectMake(x+5,y+4,8,4));
        BOOL highlighted=i%9==0;
        CGColorRef color=highlighted?fixtureColor(1,.64,.05,.65):fixtureColor(.16,.26,.54,1);
        NFVectorPaint *paint=[[NFVectorPaint alloc] initWithOutline:path color:color clip:CGRectNull
                                                            evenOdd:YES
                                                              blend:highlighted?NFVectorBlendMultiply:NFVectorBlendNormal];
        if (paint) [paints addObject:paint];
        CGPathRelease(path);
        CGColorRelease(color);
    }
    CGColorRef background=fixtureColor(.99,.97,.92,1);
    NSError *error=nil;
    _view.vectorScene=[[NFVectorScene alloc] initWithDevice:_view.device paints:paints
                                                 background:background error:&error];
    CGColorRelease(background);
    if (!_view.vectorScene) {
        [self writeReport:@{@"scene":@NO,@"reason":error.localizedDescription?:@"Scene compilation failed"}];
        return YES;
    }

    _presentations=[NSMutableArray array];
    __weak NFVectorFixtureApp *weakSelf=self;
    _view.didPresentFrame=^(CFTimeInterval time) {
        NFVectorFixtureApp *s=weakSelf;
        if (!s) return;
        if (time>0) [s->_presentations addObject:@(time)];
        else s->_zeroTimestamps++;
    };
    _view.didCompleteFrame=^(BOOL success) {
        NFVectorFixtureApp *s=weakSelf;
        if (!s) return;
        if (success) s->_completedFrames++;
        else s->_failedCommands++;
    };
    _link=[CADisplayLink displayLinkWithTarget:self selector:@selector(moveCamera:)];
    _link.preferredFramesPerSecond=60;
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return YES;
}

- (void)moveCamera:(CADisplayLink *)displayLink {
    if (!_start) _start=displayLink.timestamp;
    double elapsed=displayLink.timestamp-_start;
    if (elapsed>4) {
        [_link invalidate];
        _link=nil;
        _view.paused=YES;
        _view.didPresentFrame=nil;
        _view.didCompleteFrame=nil;
        NSTimeInterval span=_presentations.lastObject.doubleValue-_presentations.firstObject.doubleValue;
        NSMutableDictionary *report=[@{@"scene":@YES,@"shown":@(_presentations.count),
              @"zero_timestamps":@(_zeroTimestamps),@"completed_gpu_commands":@(_completedFrames),
              @"failed_gpu_commands":@(_failedCommands),@"geometry_bytes":@(_view.vectorScene.residentGeometryBytes)} mutableCopy];
        if (span>0) report[@"presented_fps"]=@((_presentations.count-1)/span);
        [self writeReport:report];
        return;
    }
    // Changes in magnitude and direction approximate rapid multi-gesture input.
    double zoom=fmax(.9,1.4+2.3*pow(fabs(sin(elapsed*4.2)),3)+
                           6.0*pow(fabs(sin(elapsed*1.7)),14));
    double w=840/zoom,h=1050/zoom;
    _view.viewport=CGRectMake((840-w)*(.50+.30*sin(elapsed*3)),
                              (1050-h)*(.50+.27*cos(elapsed*4)),w,h);
}

- (void)writeReport:(NSDictionary *)report {
    NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    NSData *json=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
    [json writeToURL:[documents URLByAppendingPathComponent:@"VectorCameraResults.json"] atomically:YES];
}
@end

int main(int argc,char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc,argv,nil,NSStringFromClass(NFVectorFixtureApp.class));
    }
}
