#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// Read-only, build-specific bridge. Call on the native page render queue
// with owned snapshots. Never use these values as a visibility decision.
@interface NFNativeStroke : NSObject
@property(nonatomic,readonly) int64_t strokeID, timestamp, zPosition;
@property(nonatomic,readonly) CGRect bounds;
@property(nonatomic,readonly) NSData *points; // packed pairs of native doubles
@property(nonatomic,readonly) NSData *thickness, *opacity; // optional doubles
@property(nonatomic,readonly) double baseThickness, baseOpacity;
@property(nonatomic,readonly) NSData *styleBytes; // exact 34-byte native style
@property(nonatomic,readonly) NSUInteger erasureCount;
@property(nonatomic,readonly) BOOL hasMask;
// The mask is a list of drawable paths, including the erasures already
// applied in the editor. An empty present mask has no visible ink.
@property(nonatomic,readonly) NSArray *maskPaths;
@property(nonatomic,readonly) NSData *segmentErasures;
@end
@interface NFNativePageGeometry : NSObject
@property(nonatomic,readonly) NSArray<NFNativeStroke *> *strokes;
@property(nonatomic,readonly) NSUInteger nonStrokeCount;
@end
// pageRep and layersRep must be retained native PageRep and DrawingLayersRep
// snapshots, obtained under their existing native synchronization contract.
// No automatic hooking, document writes, or visibility changes.
FOUNDATION_EXPORT NFNativePageGeometry * _Nullable NFReadNativePageGeometry(void *pageRep, void *layersRep, NSString * _Nullable * _Nullable reason);

NS_ASSUME_NONNULL_END
