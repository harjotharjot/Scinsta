#import "NFParallelDisplayList.h"
#import <math.h>

@interface NFDisplayBand : NSObject
@property(nonatomic,strong) NFNativeDisplayList *list;
@property(nonatomic,assign) CGContextRef context;
@property(nonatomic) size_t bottom;
@end

@implementation NFDisplayBand
- (void)dealloc {
    if (_context) CGContextRelease(_context);
}
@end

@implementation NFParallelDisplayList {
    NSMutableData *_storage;
    NSArray<NFDisplayBand *> *_bands;
    dispatch_queue_t _workers;
}

- (instancetype)initWithWidth:(size_t)width
                       height:(size_t)height
                   recordings:(NSArray<NFNativeDisplayList *> *)recordings {
    const NSUInteger count=recordings.count;
    if (!(self=[super init]) || !width || !height || width>8192 || height>8192 ||
        !count || count>8 || count>height || width*height>16*1024*1024) return nil;

    // Separate contexts write to disjoint rows in a persistent pixel buffer.
    // Align the row layout for the public Metal buffer-to-texture blit API.
    _width=width;
    _height=height;
    _bytesPerRow=(width*4+255)&~(size_t)255;
    _storage=[NSMutableData dataWithLength:_bytesPerRow*height];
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
        uint8_t *buffer=(uint8_t *)_storage.mutableBytes+top*_bytesPerRow;
        CGContextRef context=CGBitmapContextCreate(buffer,width,end-top,8,_bytesPerRow,colorSpace,
                                                   kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
        if (!context) break;
        NFDisplayBand *band=[NFDisplayBand new];
        band.list=list;
        band.context=context;
        band.bottom=height-end;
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
    if (!isfinite(viewport.origin.x) || !isfinite(viewport.origin.y) ||
        !isfinite(viewport.size.width) || !isfinite(viewport.size.height) ||
        viewport.size.width<=0 || viewport.size.height<=0) return NO;

    CGFloat scaleX=_width/viewport.size.width, scaleY=_height/viewport.size.height;
    if (!isfinite(scaleX) || !isfinite(scaleY)) return NO;
    dispatch_apply(_bands.count,_workers,^(size_t i){
        NFDisplayBand *band=self->_bands[i];
        CGContextRef context=band.context;
        CGContextSaveGState(context);
        CGContextClearRect(context,CGRectMake(0,0,self->_width,CGBitmapContextGetHeight(context)));
        CGContextTranslateCTM(context,0,-(CGFloat)band.bottom);
        CGContextScaleCTM(context,scaleX,scaleY);
        CGContextTranslateCTM(context,-viewport.origin.x,-viewport.origin.y);
        [band.list drawInContext:context];
        CGContextRestoreGState(context);
    });
    return YES;
}
@end
