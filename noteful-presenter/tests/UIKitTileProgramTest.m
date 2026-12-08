#import "../NFNativeTileProgram.h"
#import <UIKit/UIKit.h>

static void drawTile(CGContextRef context,BOOL topObject) {
    CGContextSetRGBFillColor(context,.92,.88,.79,1);
    CGContextFillRect(context,CGRectMake(0,0,142,96));

    CGMutablePathRef outline=CGPathCreateMutable();
    CGPathAddRect(outline,NULL,CGRectMake(7,9,112,46));
    CGPathAddRect(outline,NULL,CGRectMake(32,22,37,13));
    CGContextSetRGBFillColor(context,.14,.38,.67,1);
    CGContextAddPath(context,outline);
    CGContextEOFillPath(context);
    CGPathRelease(outline);

    CGContextSetBlendMode(context,kCGBlendModeMultiply);
    CGContextSetRGBFillColor(context,.93,.73,.11,.51);
    CGContextFillRect(context,CGRectMake(0,16,136,28));
    CGContextSetBlendMode(context,kCGBlendModeNormal);
    if (topObject) {
        CGContextSetRGBFillColor(context,.79,.11,.32,.82);
        CGContextFillRect(context,CGRectMake(28,25,43,18));
    }
}

@interface NFTileTestAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end

@implementation NFTileTestAppDelegate
- (BOOL)application:(UIApplication *)application
        didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application;
    (void)launchOptions;
    _window=[[UIWindow alloc] initWithFrame:CGRectMake(0,0,820,1024)];
    _window.rootViewController=[UIViewController new];
    [_window makeKeyAndVisible];

    NSMutableArray *outcomes=[NSMutableArray array];
    for (NSUInteger opaque=0;opaque<=1;opaque++) {
        UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat new];
        format.opaque=opaque!=0;
        format.scale=2;
        format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
        UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]
            initWithSize:CGSizeMake(142,96) format:format];
        __block NFNativeTileProgram *program;
        UIImage *native=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            program=[NFNativeTileProgram recordInBitmap:context.CGContext operation:^(CGContextRef recorded) {
                drawTile(recorded,YES);
            }];
            drawTile(context.CGContext,YES);
        }];
        UIImage *edited=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            drawTile(context.CGContext,NO);
        }];
        [outcomes addObject:@{
            @"opaque": @(opaque),
            @"recorded": @(program!=nil),
            @"exact_match": @([program matchesNativeImage:native.CGImage]),
            @"rejected_missing_object": @(program && ![program matchesNativeImage:edited.CGImage])
        }];
    }
    NSData *report=[NSJSONSerialization dataWithJSONObject:outcomes
                                                    options:NSJSONWritingPrettyPrinted error:NULL];
    NSURL *documents=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    [report writeToURL:[documents URLByAppendingPathComponent:@"TileProgramResults.json"] atomically:YES];
    return YES;
}
@end

int main(int argc,char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc,argv,nil,NSStringFromClass(NFTileTestAppDelegate.class));
    }
}
