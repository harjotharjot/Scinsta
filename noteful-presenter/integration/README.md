# Source-level application integration

This branch adds an opt-in coordinator for a host editor with authorized source access. It does not modify a compiled application, install a binary patch, or change the validated independent renderer.

## Fixed application baseline

Noteful 1.5.3 NativeViewport Async V4, commit `b92c91b96cf2b61d255edeac036f43dd5fbea348`. The independent renderer has a separate V5 architecture / V8 validation sequence. Do not substitute the later native-tile experiment builds as the application baseline.

## Host contract

The host must own the document model and all editing interactions. Supply a dedicated viewport container with an opaque, full-coverage native render-only view. Keep edit controls, live ink, selection handles, gesture recognizers and any unsupported composition layers outside this container, above both renderers. The native renderer must continue updating even when covered.

1. Create and retain NFSourceRenderCoordinator with the viewport container, native rendering view and Metal device.
2. Supply the host's existing camera rectangle in y-down model coordinates using updateViewport:. Do not install competing gesture handling.
3. Before each document change, page change, unsupported operation or viewport geometry change, call beginDocumentUpdate. Keep the returned token with the immutable snapshot.
4. Build an NFIndependentPage from complete, ordered and color-accurate host document data. The host must explicitly certify the revision's fidelity before calling installPage:updateToken:fidelityApproved:. A stale token, unsupported content or failed conversion stays native.
5. The coordinator keeps the native renderer on top until the first valid presentation for that renderer revision. Encoding failure, GPU failure or presentation timeout restores the native view. The editor remains authoritative; the coordinator never writes a document or implements undo/redo.
6. Call stop on the main thread before destroying the editor or coordinator.

`NFSourceComparePage` now implements the read-only native reference comparison. It rejects missing samples, failed encodes, untextured-only evidence, major interior differences and per-tile differences above 0.5%. It does not certify complete composition, and must run serially before the page is submitted for display. No full host fidelity certification is implemented here. Do not approve snapshots based solely on stroke geometry or approximate colors. PDF placement, all native compositing operations, erasure, opacity, blending, images, text, and live edit overlays must be represented or explicitly rejected.

## Integration release gate

- Compile this source against the iOS SDK.
- Attach to an authorized host source target using its supported view and document interfaces.
- Use real documents to compare native and independent output at rest and during rapid gestures.
- Verify color, ordering, erasures, PDF placement, selection, undo/redo, page switches, document persistence, and unsupported-content fallback.
- Measure actual presented frames during pinch and pan on the M3 iPad, including fallback duration; 60 FPS in the standalone fixture does not certify the integrated editor.
- Only package a signed, installable build after obtaining an authorized host target. No source target is supplied by the existing standalone fixtures.

## Limitations

The integration requires an opaque native rendering surface and compatible camera coordinates. Native occlusion can affect drawable presentation scheduling; this must be checked on the physical device. The 100 ms presentation watchdog is a fail-safe, not a performance target. A failure may conservatively reject a revision if an older asynchronous command fails. The coordinator is untested in the live editor.
