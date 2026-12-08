#import "../NFDrawablePresenter.h"
#import <AppKit/AppKit.h>
#import <stdio.h>

int main(void) {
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
        [presenter hide];
        BOOL hidden=page.sublayers.count==1&&page.sublayers.firstObject==tiles;
        printf("submitted=%lu committed=%lu presented=%lu superseded=%lu unavailable=%lu hidden=%d\n",
               (unsigned long)submitted,(unsigned long)committed,(unsigned long)beforeHide,(unsigned long)stale,
               (unsigned long)unavailable,hidden);
        [window orderOut:nil];
        if (!hidden || !committed) return 1;
        if (!displayed) return 77;
        return displayed>=4&&last>previous ? 0 : 1;
    }
}
