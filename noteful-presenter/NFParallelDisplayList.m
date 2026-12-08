#import "NFParallelDisplayList.h"
#import <math.h>
#import <string.h>

@interface NFDisplayBand : NSObject
@property(nonatomic,strong) NFNativeDisplayList *list;
@property(nonatomic,assign) CGContextRef context;
@property(nonatomic,strong) NSMutableData *storage;
@property(nonatomic,strong) id<MTLBuffer> metalStorage;
@property(nonatomic) size_t bottom, top, rows, contentOffset;
@end

@implementation NFDisplayBand
- (void)dealloc {
    if (_context) CGContextRelease(_context);
}
@end

@implementation NFParallelDisplayList {
    NSMutableData *_storage;
    id<MTLDevice> _device;
    NSArray<NFDisplayBand *> *_bands;
    dispatch_queue_t _workers;
}

- (instancetype)initWithWidth:(size_t)width
                       height:(size_t)height
                   recordings:(NSArray<NFNativeDisplayList *> *)recordings {
    return [self initWithWidth:width height:height recordings:recordings metalDevice:nil];
}

- (instancetype)initWithWidth:(size_t)width
                       height:(size_t)height
                   recordings:(NSArray<NFNativeDisplayList *> *)recordings
                  metalDevice:(id<MTLDevice>)device {
    const NSUInteger count=recordings.count;
    if (!(self=[super init]) || !width || !height || width>8192 || height>8192 ||
        !count || count>8 || count>height || width*height>16*1024*1024) return nil;

    // Render a small margin around each band so edge antialiasing has
    // adjacent pixels even where the destination is sliced.
    const size_t margin=8;
    _width=width;
    _height=height;
    _bytesPerRow=(width*4+255)&~(size_t)255;
    _device=device;
    if (!device) _storage=[NSMutableData dataWithLength:_bytesPerRow*height];
    NSMutableArray<NFDisplayBand *> *bands=[NSMutableArray arrayWithCapacity:count];
    NSHashTable<NFNativeDisplayList *> *unique=
        [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    CGColorSpaceRef colorSpace=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!colorSpace) return nil;
    for (NSUInteger i=0;i<count;i++) {
        NFNativeDisplayList *list=recordings[i];
        if (!list.entryCount || [unique containsObject:list]) break;
        [unique addObject:list];
        size_t top=height*i/count, end=height*(i+1)/count;
        size_t paddedTop=top>margin?top-margin:0;
        size_t paddedEnd=MIN(height,end+margin);
        NFDisplayBand *band=[NFDisplayBand new];
        const size_t byteCount=_bytesPerRow*(paddedEnd-paddedTop);
        void *pixels;
        if (device) {
            band.metalStorage=[device newBufferWithLength:byteCount options:MTLResourceStorageModeShared];
            pixels=band.metalStorage.contents;
        } else {
            band.storage=[NSMutableData dataWithLength:byteCount];
            pixels=band.storage.mutableBytes;
        }
        if (!pixels) break;
        CGContextRef context=CGBitmapContextCreate(pixels,width,paddedEnd-paddedTop,
                                                  8,_bytesPerRow,colorSpace,
                                                  kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
        if (!context) break;
        band.list=list;
        band.context=context;
        band.bottom=height-paddedEnd;
        band.top=top;
        band.rows=end-top;
        band.contentOffset=(top-paddedTop)*_bytesPerRow;
        [bands addObject:band];
    }
    CGColorSpaceRelease(colorSpace);
    if (bands.count!=count) {
        [bands removeAllObjects];
        return nil;
    }
    _bands=[bands copy];
    _workers=dispatch_queue_create("noteful.display-list.replay", DISPATCH_QUEUE_CONCURRENT);
    return self;
}

- (void)dealloc {
    _bands=nil;
}

- (const void *)pixels {
    return _storage.bytes;
}

- (BOOL)renderViewport:(CGRect)viewport {
    return [self renderViewport:viewport modelYDown:NO clip:CGRectNull];
}

- (BOOL)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown clip:(CGRect)clip {
    return [self renderViewport:viewport modelYDown:yDown clip:clip background:NULL];
}

- (BOOL)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown clip:(CGRect)clip
             background:(CGColorRef)background {
    if (!isfinite(viewport.origin.x) || !isfinite(viewport.origin.y) ||
        !isfinite(viewport.size.width) || !isfinite(viewport.size.height) ||
        viewport.size.width<=0 || viewport.size.height<=0) return NO;

    CGFloat scaleX=_width/viewport.size.width, scaleY=_height/viewport.size.height;
    if (!isfinite(scaleX) || !isfinite(scaleY)) return NO;
    uint8_t *destination=_storage.mutableBytes;
    dispatch_apply(_bands.count,_workers,^(size_t i){
        NFDisplayBand *band=self->_bands[i];
        CGContextRef context=band.context;
        CGContextSaveGState(context);
        CGRect pixels=CGRectMake(0,0,self->_width,CGBitmapContextGetHeight(context));
        if (background) {
            CGContextSaveGState(context);
            CGContextSetBlendMode(context,kCGBlendModeCopy);
            CGContextSetFillColorWithColor(context,background);
            CGContextFillRect(context,pixels);
            CGContextRestoreGState(context);
        } else {
            CGContextClearRect(context,pixels);
        }
        CGContextTranslateCTM(context,0,-(CGFloat)band.bottom);
        if (yDown) CGContextTranslateCTM(context,0,(CGFloat)self->_height);
        CGContextScaleCTM(context,scaleX,yDown ? -scaleY : scaleY);
        CGContextTranslateCTM(context,-viewport.origin.x,-viewport.origin.y);
        if (!CGRectIsNull(clip)) CGContextClipToRect(context,clip);
        [band.list drawInContext:context];
        CGContextRestoreGState(context);
        if (destination) {
            const uint8_t *bandPixels=band.storage.bytes;
            memcpy(destination+band.top*self->_bytesPerRow,
                   bandPixels+band.contentOffset,band.rows*self->_bytesPerRow);
        }
    });
    return YES;
}

- (BOOL)encodeBlitToTexture:(id<MTLTexture>)texture
              commandBuffer:(id<MTLCommandBuffer>)commands {
    if (!_device || !commands || !texture || texture.framebufferOnly ||
        texture.device!=_device || commands.device!=_device ||
        texture.sampleCount!=1 || texture.textureType!=MTLTextureType2D ||
        texture.pixelFormat!=MTLPixelFormatBGRA8Unorm ||
        texture.width!=_width || texture.height!=_height) return NO;

    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) return NO;
    for (NFDisplayBand *band in _bands) {
        // The CGContext writes straight to a shared buffer. Blit only
        // the central rows; the overlap is present solely for antialiasing.
        [blit copyFromBuffer:band.metalStorage sourceOffset:band.contentOffset
           sourceBytesPerRow:_bytesPerRow sourceBytesPerImage:_bytesPerRow*band.rows
                  sourceSize:MTLSizeMake(_width,band.rows,1)
                   toTexture:texture destinationSlice:0 destinationLevel:0
           destinationOrigin:MTLOriginMake(0,band.top,0)];
    }
    [blit endEncoding];
    return YES;
}
@end
