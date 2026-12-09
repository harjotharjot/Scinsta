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

## Whole-page architecture (V4 experiment)

The independent renderer owns the immutable complete page in model coordinates. Its output is a newly encoded viewport at the device's pixel resolution, not a set of scaled native tile images. Once the page is approved, pan and zoom change the camera only. The V4 experimental handoff now requires complete reference coverage at initial page preparation, compares all reference pixels including edges, and retains the approved page across camera movements; it no longer gates each camera by a sampled tile region or intentionally hides at gesture end. Native reference images are verification inputs only, never independent presentation inputs.

This is not a complete application release. The V4 producer may supply operation-specific drawing elements absent from a page recording, so pixel agreement on an initial reference is not proof of all document semantics. The V4 preview revision counter can also advance for non-edit preview work. Its conservative invalidation remains enabled until a reliable document-only revision signal is established. Rejecting incomplete or changed content is required for fidelity, but any native fallback during a pinch is a failure of the final performance/visual acceptance gate.

## Integration release gate

- Compile this source against the iOS SDK.
- Attach to an authorized host source target using its supported view and document interfaces.
- Use real documents to compare native and independent output at rest and during rapid gestures.
- Verify color, ordering, erasures, PDF placement, selection, undo/redo, page switches, document persistence, and unsupported-content fallback.
- Measure actual presented frames during pinch and pan on the M3 iPad, including fallback duration; 60 FPS in the standalone fixture does not certify the integrated editor.
- Only package a signed, installable build after obtaining an authorized host target. No source target is supplied by the existing standalone fixtures.

## Limitations

The integration requires an opaque native rendering surface and compatible camera coordinates. Native occlusion can affect drawable presentation scheduling; this must be checked on the physical device. The 100 ms presentation watchdog is a fail-safe, not a performance target. A failure may conservatively reject a revision if an older asynchronous command fails. The coordinator is untested in the live editor.

## Targeted live diagnostic session

Use a normal representative document on the M3 iPad. Capture one continuous trace including opening the page at fit-to-page scale, a brief stationary interval, repeated rapid pinch-in/out, panning, then draw several strokes in two colors, erase part of a stroke, undo and redo, and immediately pinch after each committed edit. Check that live ink follows the pencil, committed ink remains visible and correctly colored, erased segments stay absent, and the native and independent views do not duplicate ink. Save and reopen the page to verify persistence. Do not substitute the independent fixture. The V4 opt-in adapter logs the following additional CSV events:

- whole_page_reference: a=reference count, b=complete coverage, c/d=page width/height.
- whole_page_verdict: a=pass, b=compared count, c=rejected count, d=textured count.
- revision_components: a=bit mask (1 representation, 2 object snapshot, 4 page identity, 8 style, 16 container, 32 bounds), b=preview changed, c=zoom active, d=previously approved.
- handoff_state: a=full-page verified, b=presenter exists, c=zoom active, d=pinch active. This is eligibility, not proof of actual presentation.
- input_state: a=pencil, b=single touch, c=pinch, d=remaining edit cooldown seconds.
- edit_transition: a=pencil active, b=single touch active, c=pinch active, d=possible edit ended. A single touch or key press does not necessarily modify the document.
- edit_recovery_presented: a=milliseconds from most recent possible edit end to first independently presented frame of the current revision, b=drawable frame, c=revision serial, d=render duration. No recovery event means recovery is not established, not zero delay.

Correlate these with existing drawable_presented, drawable_behind_native, drawable_hidden and drawable_fallback records. A preview-only reset is not proof that the omitted native operation-specific object is absent. The diagnostic code deliberately does not suppress that safety check. A successful compile or eligible handoff is not a pass for visual sharpness or frame cadence. The compiled diagnostic adapter is an object file for an authorized host build, not an installable IPA.
