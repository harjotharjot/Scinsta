#import "../NFParallelDisplayList.h"
#import "../NFNativeTileCheck.h"
#import <assert.h>
#import <dlfcn.h>
#import <stdio.h>
#import <string.h>

static const CGRect page = {{0, 0}, {192, 128}};

static NSData *makePDF(void) {
    NSMutableData *bytes = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)bytes);
    CGContextRef context = CGPDFContextCreate(consumer, &page, NULL);
    assert(context);
    CGPDFContextBeginPage(context, NULL);
    CGContextSetRGBFillColor(context, 0, 0.1, 0.65, 1);
    CGContextFillRect(context, CGRectMake(10, 12, 152, 9));
    CGContextFillEllipseInRect(context, CGRectMake(40, 36, 104, 64));
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    return bytes;
}

static void drawPage(CGContextRef context, CGPDFPageRef pdf, BOOL erased) {
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillRect(context, page);
    CGContextDrawPDFPage(context, pdf);
    CGContextSaveGState(context);
    CGContextClipToRect(context, CGRectMake(12, 11, 170, 102));
    CGContextSetBlendMode(context, kCGBlendModeMultiply);
    CGContextSetAlpha(context, 0.65);
    CGContextSetRGBFillColor(context, 1, 0.82, 0.12, 1);
    CGContextFillRect(context, CGRectMake(38, 29, 128, 15));
    CGContextRestoreGState(context);

    CGMutablePathRef outline = CGPathCreateMutable();
    CGPathAddEllipseInRect(outline, NULL, CGRectMake(42, 33, 100, 29));
    if (erased) CGPathAddEllipseInRect(outline, NULL, CGRectMake(81, 38, 29, 20));
    CGContextSetRGBFillColor(context, 0.12, 0.03, 0.2, 1);
    CGContextAddPath(context, outline);
    CGContextEOFillPath(context);
    CGPathRelease(outline);
}

static NSData *raster(CGPoint origin, CGFloat scale, void (^draw)(CGContextRef)) {
    const size_t width = 384, height = 256, rowBytes = width * 4;
    NSMutableData *bytes = [NSMutableData dataWithLength:rowBytes * height];
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(bytes.mutableBytes, width, height, 8, rowBytes,
                                                 colorSpace, kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(colorSpace);
    assert(context);
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, -origin.x, -origin.y);
    draw(context);
    CGContextRelease(context);
    return bytes;
}

int main(void) {
    BOOL allInteriorsMatch = YES;
    @autoreleasepool {
        NSData *pdfBytes = makePDF();
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pdfBytes);
        CGPDFDocumentRef document = CGPDFDocumentCreateWithProvider(provider);
        CGDataProviderRelease(provider);
        assert(document);

        CGPDFPageRef pdf = CGPDFDocumentGetPage(document, 1);
        assert(pdf);
        id<MTLDevice> metalDevice = MTLCreateSystemDefaultDevice();
        if (!metalDevice) printf("Metal pixel comparison skipped: runner exposes no Metal device.\n");
        id<MTLCommandQueue> commandQueue=[metalDevice newCommandQueue];
        if (metalDevice) assert(commandQueue);
        const CGFloat scales[] = {1, 1.7, 2, 7.125, 16, 36};
        const CGPoint origins[] = {{0, 0}, {1.25, 3.75}, {0, 0}, {30, 22}, {80, 36}, {99.2, 38}};
        unsigned (*entryType)(const void *) = dlsym(RTLD_DEFAULT, "CGDisplayListEntryGetType");
        assert(entryType);
        for (unsigned erased = 0; erased <= 1; erased++) {
            NFNativeDisplayList *list = [NFNativeDisplayList recordBounds:page draw:^BOOL(CGContextRef context) {
                drawPage(context, pdf, erased != 0);
                return YES;
            }];
            assert(list && list.entryCount);
            __block size_t entries = 0;
            NSMutableDictionary<NSNumber *, NSNumber *> *types = [NSMutableDictionary dictionary];
            [list enumerateEntries:^(const void *entry, bool *stop) {
                assert(entry && stop);
                entries++;
                NSNumber *kind = @(entryType(entry));
                types[kind] = @([types[kind] unsignedIntValue] + 1);
            }];
            assert(entries == list.entryCount);
            NSMutableArray<NFNativeDisplayList *> *replicas=[NSMutableArray arrayWithObject:list];
            for (NSUInteger band=1;band<4;band++) {
                NFNativeDisplayList *copy=[list independentCopy];
                assert(copy);
                [replicas addObject:copy];
            }
            NFParallelDisplayList *parallel=[[NFParallelDisplayList alloc] initWithWidth:384 height:256 recordings:replicas];
            assert(parallel);
            // UIKit uses model y-down. Compare an asymmetric live-grid
            // fixture and verify a wrong model observation is rejected.
            const CGRect bounds=CGRectMake(0,0,192,128);
            assert([parallel renderViewport:bounds modelYDown:YES clip:bounds]);
            CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef gridContext=CGBitmapContextCreate(NULL,384,256,8,384*4,space,
                                       kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
            CGColorSpaceRelease(space);
            assert(gridContext);
            CGContextTranslateCTM(gridContext,0,256);
            CGContextScaleCTM(gridContext,2,-2);
            drawPage(gridContext,pdf,erased!=0);
            CGImageRef gridImage=CGBitmapContextCreateImage(gridContext);
            assert(gridImage);
            NFNativeTileComparison grid=NFCompareNativeTile(list,gridImage,bounds);
            NFNativeTileComparison offset=NFCompareNativeTile(list,gridImage,CGRectOffset(bounds,0,6));
            const uint8_t *nativeBytes=CGBitmapContextGetData(gridContext);
            const uint8_t *flipped=parallel.pixels;
            size_t differentRows=0, differentPixels=0, flatDifferences=0;
            for (size_t row=0;row<256;row++) {
                if (memcmp(nativeBytes+row*384*4,flipped+row*parallel.bytesPerRow,384*4)!=0) {
                    differentRows++;
                    for (size_t x=1;x<383&&row>0&&row<255;x++) {
                        const uint8_t *a=nativeBytes+(row*384+x)*4;
                        const uint8_t *b=flipped+row*parallel.bytesPerRow+x*4;
                        if (memcmp(a,b,4)==0) continue;
                        differentPixels++;
                        if (memcmp(a,a-4,4)==0&&memcmp(a,a+4,4)==0&&
                            memcmp(a,a-384*4,4)==0&&memcmp(a,a+384*4,4)==0) flatDifferences++;
                    }
                }
            }
            printf("y_down=%u tile_pixels=%zu different=%zu interior=%zu textured=%zu offset_interior=%zu different_rows=%zu edge_differences=%zu interior_differences=%zu\n",
                   erased,grid.pixels,grid.different,grid.interior,grid.textured,offset.interior,differentRows,differentPixels,flatDifferences);
            allInteriorsMatch &= grid.pixels>0 && grid.interior==0 && grid.different==0 &&
                                 grid.textured>0 && offset.interior>100 && flatDifferences==0 && differentPixels<32;
            CGImageRelease(gridImage);
            CGContextRelease(gridContext);
            printf("erase=%u entries=%zu kinds=%s\n", erased, entries, types.description.UTF8String);
            fflush(stdout);
            for (size_t i = 0; i < sizeof(scales) / sizeof(scales[0]); i++) {
                CGFloat scale = scales[i];
                NSData *reference = raster(origins[i], scale, ^(CGContextRef context) {
                    drawPage(context, pdf, erased != 0);
                });
                NSData *replay = raster(origins[i], scale, ^(CGContextRef context) {
                    [list drawInContext:context];
                });
                const uint8_t *a = reference.bytes, *b = replay.bytes;
                unsigned maxDifference = 0;
                size_t pixelsChanged = 0, pixelsOverTolerance = 0, interiorDifferences = 0;
                for (size_t j = 0; j < reference.length; j += 4) {
                    unsigned difference = 0;
                    for (size_t c = 0; c < 4; c++) {
                        unsigned delta = (unsigned)abs(a[j+c] - b[j+c]);
                        if (delta > difference) difference = delta;
                    }
                    pixelsChanged += difference != 0;
                    pixelsOverTolerance += difference > 2;
                    if (difference > 2) {
                        const size_t pixel = j / 4;
                        const size_t x = pixel % 384, y = pixel / 384;
                        if (x > 0 && x < 383 && y > 0 && y < 255) {
                            bool flat = true;
                            for (int dy = -1; dy <= 1 && flat; dy++) {
                                for (int dx = -1; dx <= 1 && flat; dx++) {
                                    const ptrdiff_t adjacent = (ptrdiff_t)j + 4 * (384 * dy + dx);
                                    for (size_t c = 0; c < 4; c++) {
                                        if (abs(a[adjacent+c] - a[j+c]) > 2) flat = false;
                                    }
                                }
                            }
                            if (flat) interiorDifferences++;
                        }
                    }
                    if (difference > maxDifference) maxDifference = difference;
                }
                printf("scale=%5.3f differing_pixels=%zu over_2=%zu interior=%zu max_delta=%u\n",
                       scale, pixelsChanged, pixelsOverTolerance, interiorDifferences, maxDifference);
                fflush(stdout);
                allInteriorsMatch &= (interiorDifferences == 0);
                if (i == 0) allInteriorsMatch &= (pixelsOverTolerance == 0);
                CGRect viewport=CGRectMake(origins[i].x,origins[i].y,384.0/scale,256.0/scale);
                assert([parallel renderViewport:viewport]);
                const uint8_t *bands=parallel.pixels;
                size_t bandDifferences=0;
                for (size_t row=0;row<256;row++) {
                    const uint8_t *src=b+row*384*4, *dst=bands+row*parallel.bytesPerRow;
                    if (memcmp(src,dst,384*4)!=0) bandDifferences++;
                }
                printf("band_replay_differing_rows=%zu\n",bandDifferences);
                allInteriorsMatch &= (bandDifferences==0);
                if (metalDevice && i == 0) {
                    MTLTextureDescriptor *descriptor =
                        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                          width:384 height:256 mipmapped:NO];
                    descriptor.storageMode = MTLStorageModeShared;
                    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
                    id<MTLTexture> texture = [metalDevice newTextureWithDescriptor:descriptor];
                    NFParallelDisplayList *gpuTarget=[[NFParallelDisplayList alloc]
                        initWithWidth:384 height:256 recordings:replicas metalDevice:metalDevice];
                    assert(gpuTarget && texture);
                    assert([gpuTarget renderViewport:viewport]);
                    id<MTLCommandBuffer> commands=[commandQueue commandBuffer];
                    assert([gpuTarget encodeBlitToTexture:texture commandBuffer:commands]);
                    [commands commit];
                    [commands waitUntilCompleted];
                    assert(commands.status==MTLCommandBufferStatusCompleted);
                    NSMutableData *pixels=[NSMutableData dataWithLength:reference.length];
                    [texture getBytes:pixels.mutableBytes bytesPerRow:384*4
                           fromRegion:MTLRegionMake2D(0,0,384,256) mipmapLevel:0];
                    BOOL match=[pixels isEqualToData:reference];
                    printf("Metal pixel transport erase=%u exact_match=%d\n", erased, match);
                    allInteriorsMatch &= match;
                }
            }
        }
        CGPDFDocumentRelease(document);
    }
    return allInteriorsMatch ? 0 : 1;
}
