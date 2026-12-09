#import "NFQuartzMetalSurface.h"
#import <dlfcn.h>

typedef struct {
    CGContextRef (*create)(id<MTLTexture>,size_t,size_t,size_t,size_t,CGColorSpaceRef,CGBitmapInfo);
    id<MTLTexture> (*texture)(CGContextRef);
    size_t (*width)(CGContextRef);
    size_t (*height)(CGContextRef);
    void (*synchronize)(CGContextRef);
} NFQuartzMetalAPI;

static NFQuartzMetalAPI quartzMetalAPI(void) {
    static NFQuartzMetalAPI api;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        void *framework=dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",RTLD_LOCAL|RTLD_NOLOAD);
        if (!framework) return;
        api.create=dlsym(framework,"CGMetalContextCreate");
        api.texture=dlsym(framework,"CGMetalContextGetTexture");
        api.width=dlsym(framework,"CGMetalContextGetWidth");
        api.height=dlsym(framework,"CGMetalContextGetHeight");
        api.synchronize=dlsym(framework,"CGContextSynchronize");
    });
    return api;
}

static id<MTLTexture> makeTexture(id<MTLDevice> device,NSUInteger width,NSUInteger height) {
    MTLTextureDescriptor *format=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:width height:height mipmapped:NO];
    format.storageMode=MTLStorageModeShared;
    format.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    return [device newTextureWithDescriptor:format];
}

static CGContextRef createQuartzContext(id<MTLTexture> texture) {
    NFQuartzMetalAPI api=quartzMetalAPI();
    if (!texture||!api.create||!api.texture||!api.width||!api.height||!api.synchronize) return NULL;
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) return NULL;
    CGContextRef context=api.create(texture,texture.width,texture.height,8,32,space,
        kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    if (api.texture(context)==texture&&api.width(context)==texture.width&&api.height(context)==texture.height)
        return context;
    CGContextRelease(context);
    return NULL;
}

static void finishQuartzDrawing(CGContextRef context) {
    CGContextFlush(context);
    quartzMetalAPI().synchronize(context);
}

static BOOL probeDevice(id<MTLDevice> device) {
    const size_t width=16,height=16,stride=256;
    id<MTLTexture> texture=makeTexture(device,width,height);
    CGContextRef context=createQuartzContext(texture);
    if (!context) return NO;
    id<MTLCommandQueue> queue=[device newCommandQueue];
    id<MTLBuffer> buffer=[device newBufferWithLength:height*stride options:MTLResourceStorageModeShared];
    BOOL exact=queue&&buffer;
    for (int flipped=0;exact&&flipped<2;flipped++) {
        CGContextSetBlendMode(context,kCGBlendModeCopy);
        CGContextSetRGBFillColor(context,1-flipped,0,flipped,1);
        CGContextFillRect(context,CGRectMake(0,0,width,height));
        CGContextSetRGBFillColor(context,0,1,0,1);
        CGContextFillRect(context,CGRectMake(0,height/2,width,height/2));
        finishQuartzDrawing(context);
        id<MTLCommandBuffer> command=[queue commandBuffer];
        id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
        [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                   sourceSize:MTLSizeMake(width,height,1) toBuffer:buffer destinationOffset:0
           destinationBytesPerRow:stride destinationBytesPerImage:height*stride];
        [blit endEncoding];
        [command commit];
        [command waitUntilCompleted];
        const uint8_t *pixels=buffer.contents;
        const uint8_t *top=pixels+stride*2+8,*bottom=pixels+stride*(height-3)+8;
        exact=command.status==MTLCommandBufferStatusCompleted&&top[0]==0&&top[1]==255&&top[2]==0&&top[3]==255&&
            bottom[0]==255*flipped&&bottom[1]==0&&bottom[2]==255*(1-flipped)&&bottom[3]==255;
    }
    CGContextRelease(context);
    return exact;
}

static BOOL canUseQuartzMetal(id<MTLDevice> device) {
    static NSMapTable<id<MTLDevice>,NSNumber *> *probes;
    static dispatch_once_t once;
    dispatch_once(&once,^{probes=[NSMapTable weakToStrongObjectsMapTable];});
    @synchronized (probes) {
        NSNumber *result=[probes objectForKey:device];
        if (!result) {
            result=@(probeDevice(device));
            [probes setObject:result forKey:device];
        }
        return result.boolValue;
    }
}

@implementation NFQuartzMetalSurface {
    NFNativeDisplayList *_recording;
    CGContextRef _context;
}

+ (BOOL)supportsDevice:(id<MTLDevice>)device {
    return device&&canUseQuartzMetal(device);
}

- (instancetype)initWithDevice:(id<MTLDevice>)device width:(NSUInteger)width height:(NSUInteger)height
                       recording:(NFNativeDisplayList *)recording {
    if (!device||!recording||!width||!height||width>8192||height>8192||
        width*height>16*1024*1024||!canUseQuartzMetal(device)) return nil;
    return [self initWithTexture:makeTexture(device,width,height) recording:recording];
}

- (instancetype)initWithTexture:(id<MTLTexture>)texture recording:(NFNativeDisplayList *)recording {
    if (!(self=[super init])||!recording||!texture||texture.framebufferOnly||texture.sampleCount!=1||
        texture.textureType!=MTLTextureType2D||texture.pixelFormat!=MTLPixelFormatBGRA8Unorm||
        !(texture.usage&MTLTextureUsageRenderTarget)||!canUseQuartzMetal(texture.device)) return nil;
    _texture=texture;
    _context=createQuartzContext(_texture);
    if (!_context) return nil;
    _recording=recording;
    return self;
}

- (void)dealloc {
    if (_context) CGContextRelease(_context);
}

- (void)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown
                  clip:(CGRect)clip background:(CGColorRef)background {
    const CGRect output=CGRectMake(0,0,_texture.width,_texture.height);
    CGContextSaveGState(_context);
    if (background) {
        CGContextSetBlendMode(_context,kCGBlendModeCopy);
        CGContextSetFillColorWithColor(_context,background);
        CGContextFillRect(_context,output);
    } else CGContextClearRect(_context,output);
    CGContextSetBlendMode(_context,kCGBlendModeNormal);
    if (yDown) CGContextTranslateCTM(_context,0,output.size.height);
    CGFloat sy=output.size.height/viewport.size.height;
    CGContextScaleCTM(_context,output.size.width/viewport.size.width,yDown?-sy:sy);
    CGContextTranslateCTM(_context,-viewport.origin.x,-viewport.origin.y);
    CGContextClipToRect(_context,clip);
    [_recording drawInContext:_context];
    CGContextRestoreGState(_context);
    finishQuartzDrawing(_context);
}

@end
