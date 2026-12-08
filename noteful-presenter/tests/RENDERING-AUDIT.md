# Noteful rapid-zoom rendering audit

## Inputs and reproduction

| Input | Verified identity |
|---|---|
| Noteful NativeViewport Async V4 | Git commit `b92c91b96cf2b61d255edeac036f43dd5fbea348`, IPA SHA-256 `60111c84b4d504dde97b55d1d8fa0ecfa0476ca772998d9075810312a9dd3d92` |
| Original Noteful 1.5.3 | IPA SHA-256 `0b6031468b49ab589d1e7328941f2f37bb5a6a7af41ca81a956093f655475e95` |
| Goodnotes 6.7.21 | IPA SHA-256 `c353b6f8f08b88d1dd7ac21b08110036a264d5173b3adde80def1002ff09375e`, exact match to Drive file metadata after reassembly |
| Reported failure | `NFViewportDiag-1796694674.csv`, header `NFHybrid diagnostic 2 native grid` |

Both Noteful archives and the reassembled Goodnotes archive passed a ZIP member integrity check. The V4 renderer dylib matched the corresponding GitHub Actions artifact byte for byte. A packaging smoke test with an earlier compiled renderer verified that the renderer dylib was the only changed archive member. That package served as a packaging test.

## Recorded hybrid failure

The 8.88 s recording contains 533 display-link ticks, 365 fallback events, six build attempts, zero accelerated frame submissions, and zero installs. Four attempts were discarded on identity or revision checks after validation. Two failed the bitmap comparison. The six attempts took approximately 37–180 ms from start to grid result. The event schema does not distinguish all causes grouped under a stale validation result.

Some attempts matched the native tile pixels in the Core Graphics stage. Two then recorded GPU tile failures with zero measured interior error. Other attempts reported interior errors as high as 0.525 in the bitmap stage. Relaxing the GPU comparison alone cannot address early identity failures or large native bitmap mismatches. Callback cadence and accumulated counts outside the recording window do not measure presented frames.

## Noteful native rendering

Addresses below are unslid ARM64 virtual addresses for the verified V4 executable. The starting point retains its native presenter changes.

| Evidence | What the executable does |
|---|---|
| `0x100a42038` and `0x100959158` | Different draw flags gate an earlier background draw and a later page-object traversal. The traversal also runs its own layer selection and object intersection tests. |
| `0x100959344` and `0x100959694` | The native page renderer obtains sorted objects and traverses a 16-byte object-and-witness representation. |
| `0x10095f248–0x10095f304` | The stroke draw takes a separate path for a native mask. For the unmasked route it prepares its native stroke data and calls the outline builder at `0x100a1342c`. |
| `0x100a1345c`, `0x10095f3d0`, `0x10095f3f8` | The builder creates a mutable CGPath. The caller adds the resulting path to the native Core Graphics context and fills it. |
| `0x10095ee58` | A masked paint path calls native path subtraction. Color, alpha, masks, blend ordering, and non-stroke objects need equivalent treatment before replacing native composition. |
| `0x100a4b4c0` and `0x100a4c890` | Native tile jobs use an app-owned render queue and are submitted by the tile layout path. |
| `default.metallib` | Actual entry points include particle rendering with a sampled texture and color inversion kernels. The committed ink path above uses Core Graphics. |

The geometry branch copies raw points, opacity, and thickness, and exposes mask presence and erasure count. The path submission API requires a CGPath and has no call site in that branch. Its four fixed subpixel samples can assign zero coverage to a line covering 40 percent of a pixel. The portable tests pass for cubic splitting, winding, holes, bins, and budgets. They exercise neither the shader coverage case nor native editing semantics.

## Goodnotes renderer evidence

Addresses below are unslid ARM64 virtual addresses from Goodnotes 6.7.21.

| Evidence | What the executable or shader does |
|---|---|
| `0x1033676c4–0x1033676f4` | It reads both `CADisplayLink.targetTimestamp` and `duration` and forwards them to the renderer callback. |
| `0x10338a870–0x10338a964` | It constructs and installs a job planner and acquires the atlas metadata in the same initialization function. The planner's Swift fields include a target timestamp, synchronous job time limit, asynchronous job count, and available rasterizer pixel budget. |
| `0x1033bc850–0x1033bc940` | The renderer binds two vertex buffers, passes camera data separately, and issues an instanced draw with four vertices per instance. |
| Renderer V2 Metal library | The stroke fragment inputs include segment geometry, normalized position, start-circle data, and flags for straight-line and dot cases. The library also implements textured rectangle draws and texture repacking. |
| `0x1033b94c4` and `0x1033b9f70` | GPU texture-copy operations are referenced in the renderer. Swift atlas fields record content timestamp, model-to-pixel scale, and per-client residency. |
| `0x1032ab38c–0x1032ab3e0` | A path transforms a PDF page into context coordinates and calls `CGContextDrawPDFPage`. Static inspection leaves open which atlas levels are resident at a particular instant during a pinch. |
| `0x103322224` and `0x10331c83c` | The renderer code acquires a drawable, checks texture dimensions, and has a drawable presentation path. |

The evidence supports retaining reusable stroke geometry and scale-indexed raster resources across camera updates. It gives no device measurement of atlas hit rate, presentation FPS, or PDF sharpness.

## Capture measurement

`recording_audit.py` analyzes the timestamped frames themselves. Select a fixed page-only crop and an active gesture interval, then calibrate the two pixel thresholds against stationary capture noise.

```text
python recording_audit.py pinch.mkv --crop 48 64 896 640 --start 2.0 --end 5.0 --pixel-delta 4 --changed-pixels 200
```

The command reports the sample rate, changed-frame rate, and longest observed gap. A lossless 120-sample/s fixture with 60 changed frames per second returned 60 changed frames per second. A stationary fixture at the same sample rate returned zero. A fixture that froze near the end of the measurement interval still sampled at 120 Hz, and the audit reported a 467 ms gap with no visible change. Camera noise, recording rate, compression, and timestamp resolution affect the result. Compare matched-view screenshots independently for ink and PDF sharpness, and compare before/after edits against native captures for content fidelity.

No modified renderer was installed or measured on an iPad during this audit.
