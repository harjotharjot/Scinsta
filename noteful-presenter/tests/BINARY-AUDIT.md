# V4 renderer binary audit (2026-12-07)

Inputs from the supplied Library: Noteful 1.5.3 original, NativeViewport Async V4, Goodnotes 6.7.21, V4 diagnostic CSV, Live Metal V3 report. No executable or document data is committed here.

## Binary identity and package preservation
Original Noteful executable SHA-256: 999b9d67bdb4320541e0a3c396b4f530748ffe94b44afadb66992e24e64ef524
V4 executable SHA-256: bd737351d0995a7e8bfffc3b60e42f0995a8a42b061a833e464403367ad2f8bf
Original LC_UUID A925C899-7C7B-3CAC-9FA6-64A37C3AFE8D.
Archive entry CRC comparison reports only the executable and two added dylibs (NFPresenter, NFViewport) as different. Executable byte comparison: 70 differing bytes, including load commands and prior patch instructions. This does not prove purchase/authentication behavior; no auth-related changes are made by this audit.

## Native draw ABI (static evidence)
0x100a42388 loads x20=[x20] and calls 0x100a41f68. The latter saves x2 in x19, tests bit 0 at 0x100a42038, and passes x19 in x7 to 0x1009590e4 at 0x100a42140. The downstream routine saves x7 in x19 and branches on bit 1 at 0x100959158 and 0x1009591ac. Bit 1 clear returns without the subsequent object traversal. Bit 0 gates a distinct earlier draw at 0x100958884. Do not equate either bit with a fully proven named pass. Flags 14 are passed at 0x100a5affc and 0x100a5b90c; flag 3 at 0x100ae8f8c. The first flag-14 call obtains a UIKit image, demonstrating a native bitmap-producing context. A replacement flag of 14 removes bit 0, so cannot be considered a complete page draw simply because it enables bit 1. Bits 2/3 and the complete context contract remain unproven.
Swift field descriptors: DrawOptions(includeOptions,layerOptions), IncludeOptions(rawValue), LayerOptions(normal,showDeleted). The existence of these names does not by itself prove that the x2 argument is the IncludeOptions type.

Original and V4 first 16 bytes match at 0x100a45190, 0x100a42388, 0x100a41f68, 0x10124676c, 0x100a4b878, 0x100a4ba18, 0x100a4c448, 0x1009590e4. The sequence at 0x100a4b9e8 differs due to a V4 instruction modification at 0x100a4b9f4. The original has a conditional branch at 0x100a4b92c also modified in V4. Treat 0x100a4b9e8 as an interior instruction, not a callable function entry. Other addresses' functional labels remain provisional except for the traced drawing chain.

## Native model and rendering evidence
Swift type descriptor fields (not inferred from free strings):
- MetalRenderer: device, commandQueue, pencilTexture, particleShader, samplerState.
- MetalDrawingContext: commandBuffer, renderEncoder, viewSize, drawableSize, contentScaleFactor, renderer, transformStack, currentTransform, particleColor, invertColorStyle, lastSetParticleColor.
- InkEngineLiveStrokeView: strokeLayer, metalView.
- InkEngineLiveStrokeMetalView: strokePath, shapePath, color, random.
- InkEngineLiveStrokeCALayer: stripPatternLayer, strokeLayer, arrowHeadLayer, tapeState.
- StrokeData: points, thickness, opacity.
- PageRep: rep, sortingLock, cachedSortedObjects, sortedObjectsCache.
- PageRepUpdate: rep, isNew, isDeleted, dirtyRect, newStrokes, newElements, updatedElements, affectedLayers, isPinChange, hasStrokeSetChanges, hasTagChanges, hasTemplateChanges, isCollectionChange.
- ModifyStrokeSetCommand: pageID, newStrokes, replacedStrokes, deletedStrokeIDs, newElements, replacedElements, deletedElementIDs, originDeletedStrokes, originReplacedStrokes, originDeletedElements, originReplacedElements, actionGroup.
- DrawableTiledLayer: lowResTilesContainer, tilesContainer, overlay, contentLayers, renderQueue, livePagePreview, nextLivePagePreviewRevision, currentBestFitLevel, currentLevels, isZooming, wasZooming, isRendering, buildLayerSeq (among other fields).
- StrokeSetRep: id, nodeID, state, _lock.
- StrokeSetCore: boundsIndexLock, _boundsIndex, rep, attachments.

These are candidates for native geometry, dirty-region invalidation, live-ink preservation, and tile handoff. Field names do not establish ABI, thread ownership, complete representation, or safe invocation.

## Goodnotes comparison
Actual Swift field descriptors in Goodnotes 6.7.21:
- PageStrokesCache: gpuDataStorage, rasterizerStrokeInfos, rasterizerSegments, currentOffsetDuringCacheUpdate, lastAddedStrokeRasterizerId, dataToAdd, dataToUpdate.
- AtlasRasterizerData: regionSetsForScale, lastUsedRegionSetIndexForClient, regionSetCount.
- RegionSet: id, lastUsedFrameTimestamp, contentTimestamp, pixelFromModelScale, regions, isTheLastRegionSetForRasterizer.
- JobPlanner: targetTimestamp, frameDuration, asyncJobs, cpuContextPool, maxSyncJobCount, maxAsyncJobCount, maxSyncJobsExecutionDuration, stashedJobsForKey, availableRasterizerPixelsForJobsScheduling (among other fields).
- SyncRasterizerJob: cpuDraw, targetCPUContext, targetPixelOrigin.
- RendererEngine: gpuContext, jobPlanner, atlas, strokesCache, rendererTimer, rendererStatus, isRenderingFrame (among other fields).
- PagingViewTileUpdater: zLayer, oldTileZLayer, tileLength, overlays, tileImages, didDisplayMutable, REMOVE_TILE_DELAY.
This is strong evidence of cached GPU stroke resources, scale-indexed atlas regions, CPU fallback rasterization and deadline-driven jobs, not proof of direct vector rendering every frame.

## Recorded V4 timings
929 CADisplayLink callbacks over 15.48 s, approximately 60 callbacks/s, not actual displayed frames.
110 async jobs, 77 cover installs, 32 stale rejections, 194 busy events.
Queue wait median 26.59 ms; worker median 31.78 ms; total median 57.48 ms, p95 94.12 ms, max 116.51 ms.
Installed cover density min 0.707, median 1.063.
141 preview revision observations but zero content-token revision changes. These observations are not necessarily handwriting events; do not infer edit semantics from them.
Live Metal V3 report: 10 repeated captures with 24 fills/19 glyphs/2432 curves and two captures with 4 fills/0 glyphs/0 curves. Reported 12 edit epochs, zero reason-coded content/style/geometry invalidations, 6 busy misses, 181 Metal zoom ticks, 144 fallback zoom ticks. Together with the user's reported disappearing ink, this supports, but does not prove, missing committed ink in capture.

## Architecture decision gate
No visible replacement until the native commit path and exact draw options are proven. Preserve V4 unchanged. Investigate per-page PageRepUpdate observation, immutable committed geometry, native live stroke composition, separately revisioned PDF tiles and a fixed physical-size asynchronous GPU drawable. Never show a candidate without revision/viewport/coverage agreement and independent native-reference fidelity. Prefer retaining native presentation instead of overlaying an incomplete opaque scene. A future device diagnostic should compare actual native pre/post-edit pixels and native pass state in the same session; no claims of display quality from offscreen output alone.
