#import <Foundation/Foundation.h>

typedef struct {
    NSUInteger originalLimit;
    NSUInteger limit;
    NSUInteger cost;
    NSUInteger hits;
    NSUInteger misses;
    NSUInteger headroom;
    BOOL instrumented;
} NFNativeTileCacheStats;

BOOL NFNativeTileCacheSupported(void);
void NFUpdateNativeTileCache(BOOL suspended);
void NFSetNativeTileCacheTracing(BOOL tracing);
NFNativeTileCacheStats NFReadNativeTileCacheStats(void);
