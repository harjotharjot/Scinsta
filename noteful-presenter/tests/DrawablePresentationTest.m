#import "../NFDrawablePresenter.h"
#import "../NFPageCoverage.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <assert.h>
#import <math.h>
#import <stdio.h>

// Control for runner configurations where committing a drawable does not
// yield a physical presentation timestamp.
static CFTimeInterval controlPresentation(CALayer *root) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    CAMetalLayer *layer=[CAMetalLayer layer];
    layer.device=device;
    layer.pixelFormat=MTLPixelFormatBGRA8Unorm;
    layer.frame=CGRectMake(0,0,128,128);
    layer.drawableSize=CGSizeMake(128,128);
    [root addSublayer:layer];
    [CATransaction flush];
    id<CAMetalDrawable> drawable=[layer nextDrawable];
    if (!drawable) return 0;
    id<MTLCommandQueue> queue=[device newCommandQueue];
    id<MTLCommandBuffer> buffer=[queue commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=drawable.texture;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(.1,.3,.7,1);
    [[buffer renderCommandEncoderWithDescriptor:pass] endEncoding];
    [buffer presentDrawable:drawable];
    [buffer commit];
    [buffer waitUntilCompleted];
    CFTimeInterval end=CACurrentMediaTime()+1;
    while (CACurrentMediaTime()<end&&drawable.presentedTime<=0) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,.016,false);
    }
    CFTimeInterval observed=drawable.presentedTime;
    printf("control_gpu_status=%lu control_presented_time=%.6f\n",
           (unsigned long)buffer.status,observed);
    [layer removeFromSuperlayer];
    return observed;
}

static void testCoverage(void) {
    const CGRect page=CGRectMake(0,0,834,1079);
    const CGRect camera=CGRectMake(300,375,200,250);
    const CGRect border=CGRectInset(camera,-3,-3);
    CGFloat density;
    assert(NFSharpCoverage(border,camera,camera,page,&density)==1 && density==1);

    // These zoom-outs expose margins while the already-rendered content
    // is shrinking on screen. Keep that sharp overlap on both updates.
    for (NSUInteger i=0;i<2;i++) {
        CGFloat factor=i==0 ? 1.2082 : 1.652;
        CGRect expanded=CGRectInset(camera,-(factor-1)*100,-(factor-1)*125);
        CGFloat retained=NFSharpCoverage(border,camera,expanded,page,&density);
        assert(retained>.37 && retained<.75 && fabs(density-factor)<.00001);
    }

    // Coverage only counts the part of the window occupied by this page.
    CGRect nearEdge=CGRectMake(-40,-50,240,300);
    CGRect covered=CGRectIntersection(nearEdge,page);
    assert(NFSharpCoverage(covered,nearEdge,nearEdge,page,&density)==1);
    assert(NFSharpCoverage(border,camera,CGRectInset(camera,12,12),page,&density)==0 && density<1);
    assert(NFSharpCoverage(border,camera,CGRectOffset(camera,530,0),page,&density)==0);
    puts("Verified sharp overlap on fast zoom-outs and off-page clipping.");
}

int main(void) {
    testCoverage();
    @autoreleasepool {
        if (!CGDisplayIsActive(CGMainDisplayID()) || !MTLCreateSystemDefaultDevice()) {
            puts("No active hosted display or Metal device.");
            return 77;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];
        const CGRect bounds=CGRectMake(0,0,640,480);
        NSWindow *window=[[NSWindow alloc] initWithContentRect:bounds styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
        window.contentView.wantsLayer=YES;
        CALayer *page=window.contentView.layer, *tiles=[CALayer layer];
        tiles.frame=bounds;
        [page addSublayer:tiles];
        [window orderFrontRegardless];

        NFNativeDisplayList *list=[NFNativeDisplayList recordBounds:bounds draw:^BOOL(CGContextRef context) {
            CGContextSetRGBFillColor(context,1,1,1,1);
            CGContextFillRect(context,bounds);
            CGContextSetRGBFillColor(context,0,.3,.5,1);
            for (int i=0;i<400;i++) CGContextFillEllipseInRect(context,CGRectMake(i%20*30,i/20*20,25,9));
            return YES;
        }];
        if (!list || !page) return 1;
        NSMutableArray *copies=[NSMutableArray arrayWithObject:list];
        for (NSUInteger i=1;i<4;i++) {
            NFNativeDisplayList *copy=[list independentCopy];
            if (!copy) return 1;
            [copies addObject:copy];
        }
        __block NSUInteger displayed=0, submitted=0, committed=0, stale=0, unavailable=0;
        __block CFTimeInterval last=0, previous=0;
        NFDrawablePresenter *presenter=[[NFDrawablePresenter alloc] initWithRecordings:copies pageBounds:bounds
                                                                report:^(NFDrawableResult result,uint64_t frame,
                                                CFTimeInterval requested,CFTimeInterval presented,double detail) {
            if (result==NFDrawableSubmitted) submitted++;
            if (result==NFDrawableCommitted) committed++;
            if (result==NFDrawableSuperseded) stale++;
            if (result==NFDrawableUnavailable) unavailable++;
            if (result==NFDrawablePresented&&presented>0) {
                displayed++;
                previous=last;
                last=presented;
                printf("presented_frame=%llu latency_ms=%.3f replay_ms=%.3f\n",
                       (unsigned long long)frame,(presented-requested)*1000,detail);
            }
        }];
        if (!presenter) return 1;
        [presenter preparePixelWidth:640 pixelHeight:480];
        CFTimeInterval end=CACurrentMediaTime()+3.0;
        while (CACurrentMediaTime()<end && displayed<4) {
            @autoreleasepool {
                const CGRect camera=CGRectOffset(bounds,displayed*4,displayed);
                [presenter showInPage:page aboveTiles:tiles viewport:camera pixelWidth:640 pixelHeight:480
                             deadline:CACurrentMediaTime()+1.0/60 validContent:^BOOL {return YES;}];
                CFRunLoopRunInMode(kCFRunLoopDefaultMode,.008,false);
                NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast
                                                      inMode:NSDefaultRunLoopMode dequeue:YES];
                if (event) [NSApp sendEvent:event];
                [NSApp updateWindows];
            }
        }
        NSUInteger beforeHide=displayed;
        CALayer *replay=page.sublayers.lastObject;
        BOOL above=committed&&replay!=tiles&&
                   [page.sublayers indexOfObjectIdenticalTo:tiles]<
                   [page.sublayers indexOfObjectIdenticalTo:replay];
        [presenter showInPage:page aboveTiles:tiles viewport:CGRectInset(bounds,160,120)
                    pixelWidth:640 pixelHeight:480 deadline:CACurrentMediaTime()+1.0/60
                   validContent:^BOOL {return YES;}];
        BOOL behind=replay.superlayer==page&&!replay.hidden&&
                    [page.sublayers indexOfObjectIdenticalTo:replay]<
                    [page.sublayers indexOfObjectIdenticalTo:tiles];
        printf("replay_above_native=%d anchored_below_native_on_zoom_in=%d\n",above,behind);
        [presenter hide];
        BOOL hidden=page.sublayers.count==1&&page.sublayers.firstObject==tiles;
        printf("submitted=%lu committed=%lu presented=%lu superseded=%lu unavailable=%lu hidden=%d\n",
               (unsigned long)submitted,(unsigned long)committed,(unsigned long)beforeHide,(unsigned long)stale,
               (unsigned long)unavailable,hidden);
        CFTimeInterval control=displayed?0:controlPresentation(page);
        [window orderOut:nil];
        if (!hidden || !above || !behind) return 1;
        if (!displayed) return control>0?1:77;
        return displayed>=4&&last>previous ? 0 : 1;
    }
}
