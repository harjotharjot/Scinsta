#import "../NFParallelDisplayList.h"
#import <QuartzCore/QuartzCore.h>
#import <stdlib.h>

static const CGRect page = {{0, 0}, {768, 1024}};

static void drawInk(CGContextRef context, NSUInteger count) {
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillRect(context, page);
    CGContextSetRGBFillColor(context, 0.08, 0.13, 0.38, 1);
    for (NSUInteger i = 0; i < count; ++i) {
        CGFloat x = (CGFloat)((i * 151) % 740), y = (CGFloat)((i * 77) % 1010);
        CGContextMoveToPoint(context, x, y);
        CGContextAddQuadCurveToPoint(context, x + 14, y - 9, x + 22, y + 2);
        CGContextAddLineToPoint(context, x + 21, y + 4);
        CGContextAddQuadCurveToPoint(context, x + 13, y - 6, x, y + 2);
        CGContextClosePath(context);
        CGContextFillPath(context);
    }
}

static int compareTimes(const void *left, const void *right) {
    double a = *(const double *)left, b = *(const double *)right;
    return (a > b) - (a < b);
}

int main(void) {
    @autoreleasepool {
        const size_t width = 2732, height = 2048;
        CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, colorSpace,
                                                      kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
        CGColorSpaceRelease(colorSpace);
        if (!context) return 1;

        const NSUInteger sceneSizes[] = {500, 2500, 10000};
        const CGFloat scales[] = {2.5, 7.25, 3.1, 20, 4.1, 40, 9.4, 16.8};
        for (size_t scene = 0; scene < sizeof(sceneSizes) / sizeof(sceneSizes[0]); ++scene) {
            const NSUInteger strokeCount = sceneSizes[scene];
            CFTimeInterval start = CACurrentMediaTime();
            NFNativeDisplayList *list = [NFNativeDisplayList recordBounds:page draw:^BOOL(CGContextRef recording) {
                drawInk(recording, strokeCount);
                return YES;
            }];
            double recordMs = (CACurrentMediaTime() - start) * 1000;
            CGRect region=CGRectMake(192,256,192,256);
            NFNativeDisplayList *clipped=[NFNativeDisplayList recordBounds:region clipRecording:YES
                                                                     draw:^BOOL(CGContextRef recording) {
                drawInk(recording,strokeCount);
                return YES;
            }];
            printf("full_entries=%zu quarter_width_quarter_height_entries=%zu\n",
                   list.entryCount,clipped.entryCount);
            if (!list.entryCount) {
                CGContextRelease(context);
                return 1;
            }

            NSMutableArray<NFNativeDisplayList *> *replicas=[NSMutableArray arrayWithObject:list];
            for (NSUInteger band=1;band<4;band++) {
                NFNativeDisplayList *copy=[list independentCopy];
                if (!copy) return 1;
                [replicas addObject:copy];
            }
            NFParallelDisplayList *parallel=[[NFParallelDisplayList alloc] initWithWidth:width height:height recordings:replicas];
            if (!parallel) return 1;

            enum { Trials = 48 };
            double replay[Trials], bandReplay[Trials];
            size_t misses = 0, bandMisses = 0;
            for (size_t i = 0; i < Trials; i++) {
                CGFloat scale = scales[i % (sizeof(scales) / sizeof(scales[0]))];
                CGFloat offsetX = (i * 59 % 330) * scale;
                CGFloat offsetY = (i * 101 % 430) * scale;
                start = CACurrentMediaTime();
                CGContextSaveGState(context);
                CGContextClearRect(context, CGRectMake(0, 0, width, height));
                CGContextTranslateCTM(context, -offsetX, -offsetY);
                CGContextScaleCTM(context, scale, scale);
                [list drawInContext:context];
                CGContextRestoreGState(context);
                replay[i] = (CACurrentMediaTime() - start) * 1000;
                misses += replay[i] > 1000.0 / 60.0;

                CGRect viewport=CGRectMake(offsetX/scale,offsetY/scale,width/scale,height/scale);
                start=CACurrentMediaTime();
                if (![parallel renderViewport:viewport]) return 1;
                bandReplay[i]=(CACurrentMediaTime()-start)*1000;
                bandMisses+=bandReplay[i]>1000.0/60.0;
            }
            qsort(replay, Trials, sizeof(replay[0]), compareTimes);
            printf("entries=%zu record_ms=%.3f replay_p50_ms=%.3f replay_p95_ms=%.3f "
                   "replay_max_ms=%.3f over_16_67_ms=%zu/%d\n",
                   list.entryCount, recordMs, replay[Trials/2], replay[(Trials*95)/100],
                   replay[Trials-1], misses, Trials);
            qsort(bandReplay,Trials,sizeof(bandReplay[0]),compareTimes);
            printf("entries=%zu bands=%zu replay_p50_ms=%.3f replay_p95_ms=%.3f "
                   "replay_max_ms=%.3f over_16_67_ms=%zu/%d\n",
                   list.entryCount,replicas.count,bandReplay[Trials/2],bandReplay[(Trials*95)/100],
                   bandReplay[Trials-1],bandMisses,Trials);
        }
        CGContextRelease(context);
    }
    return 0;
}
