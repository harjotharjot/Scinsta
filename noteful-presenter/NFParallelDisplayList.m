#import "NFParallelDisplayList.h"
#import <math.h>
#import <string.h>

@interface NFDisplayBand : NSObject
@property(nonatomic,strong) NFNativeDisplayList *list;
@property(nonatomic,assign) CGContextRef context;
@property(nonatomic,strong) NSMutableData *storage;
@property(nonatomic) size_t bottom, top, rows, contentOffset;
@end

@implementation NFDisplayBand
- (void)dealloc {
    if (_context) CGContextRelease(_context);
}
@end

@implementation NFParallelDisplayList {
    NSMutableData *_storage;
    id<MTLBuffer> _metalStorage;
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
    if (device) {
        _metalStorage=[device newBufferWithLength:_bytesPerRow*height
                                           options:MTLResourceStorageModeShared];
        if (!_metalStorage.contents) return nil;
    } else {
        _storage=[NSMutableData dataWithLength:_bytesPerRow*height];
    }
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
        NSMutableData *storage=[NSMutableData dataWithLength:_bytesPerRow*(paddedEnd-paddedTop)];
        CGContextRef context=CGBitmapContextCreate(storage.mutableBytes,width,paddedEnd-paddedTop,
                                                   8,_bytesPerRow,colorSpace,
                                                   kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
        if (!context) break;
        NFDisplayBand *band=[NFDisplayBand new];
        band.list=list;
        band.context=context;
        band.storage=storage;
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
    return _metalStorage ? _metalStorage.contents : _storage.bytes;
}

- (BOOL)renderViewport:(CGRect)viewport {
    return [self renderViewport:viewport modelYDown:NO clip:CGRectNull];
}

- (BOOL)renderViewport:(CGRect)viewport modelYDown:(BOOL)yDown clip:(CGRect)clip {
    if (!isfinite(viewport.origin.x) || !isfinite(viewport.origin.y) ||
        !isfinite(viewport.size.width) || !isfinite(viewport.size.height) ||
        viewport.size.width<=0 || viewport.size.height<=0) return NO;

    CGFloat scaleX=_width/viewport.size.width, scaleY=_height/viewport.size.height;
    if (!isfinite(scaleX) || !isfinite(scaleY)) return NO;
    uint8_t *destination=_metalStorage ? _metalStorage.contents : _storage.mutableBytes;
    dispatch_apply(_bands.count,_workers,^(size_t i){
        NFDisplayBand *band=self->_bands[i];
        CGContextRef context=band.context;
        CGContextSaveGState(context);
        CGContextClearRect(context,CGRectMake(0,0,self->_width,CGBitmapContextGetHeight(context)));
        CGContextTranslateCTM(context,0,-(CGFloat)band.bottom);
        if (yDown) CGContextTranslateCTM(context,0,(CGFloat)self->_height);
        CGContextScaleCTM(context,scaleX,yDown ? -scaleY : scaleY);
        CGContextTranslateCTM(context,-viewport.origin.x,-viewport.origin.y);
        if (!CGRectIsNull(clip)) CGContextClipToRect(context,clip);
        [band.list drawInContext:context];
        CGContextRestoreGState(context);
        const uint8_t *bandPixels=band.storage.bytes;
        memcpy(destination+band.top*self->_bytesPerRow,
               bandPixels+band.contentOffset,band.rows*self->_bytesPerRow);
    });
    return YES;
}

- (BOOL)encodeBlitToTexture:(id<MTLTexture>)texture
              commandBuffer:(id<MTLCommandBuffer>)commands {
    if (!_metalStorage || !commands || !texture || texture.framebufferOnly ||
        texture.device!=_metalStorage.device || commands.device!=_metalStorage.device ||
        texture.sampleCount!=1 || texture.textureType!=MTLTextureType2D ||
        texture.pixelFormat!=MTLPixelFormatBGRA8Unorm ||
        texture.width!=_width || texture.height!=_height) return NO;

    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) return NO;
    [blit copyFromBuffer:_metalStorage sourceOffset:0
       sourceBytesPerRow:_bytesPerRow sourceBytesPerImage:_bytesPerRow*_height
              sourceSize:MTLSizeMake(_width,_height,1)
               toTexture:texture destinationSlice:0 destinationLevel:0
       destinationOrigin:MTLOriginMake(0,0,0)];
    [blit endEncoding];
    return YES;
}
@end
