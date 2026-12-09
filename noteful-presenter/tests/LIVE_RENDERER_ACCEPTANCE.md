# Live renderer acceptance checklist

The independent camera fixture is not the production note editor. Its successful
compilation, offscreen pixel comparison, and simulator completion are prerequisites,
not release approval. NFViewport.m currently calls the independent renderer as a
read-only comparison under NF_ENABLE_INDEPENDENT_COMPARE; the native tile remains
the visible output. Do not label a package as the final renderer on that basis.

## Integration contract

For an authorized application source integration:

- Consume the document's authoritative ordered paint operations and the current
  page-to-view transform, not a previously rasterized tile. Include background,
  PDF, committed ink, erasure semantics, temporary ink, and on-top objects in their
  original composition order.
- Publish immutable scene revisions. Camera-only changes must not rebuild document
  geometry. Document changes and resize invalidate older preparation generations.
- Use one camera identity for background and ink. Never present a new ink transform
  over an old background, nor enlarge a stale tile to simulate an updated frame.
- Retain native editing, selection, drawing, erasing, undo/redo, page transitions,
  scrolling, export and persistence behavior. Unsupported paint operations must
  remain on the correct native rendering path rather than being dropped.
- Present at native drawable dimensions; keep the original content visible until
  a correct frame for the current revision and camera can be presented. A fallback
  must not be reported as pixelation-free independent rendering.
- Bound GPU submissions and prepared frames, and release reservations on failure,
  cancellation, resize, and document replacement.

## Evidence required for acceptance

1. Pixel fidelity: compare the same native paint operations on the same pixel grid,
   including real text/PDF, highlighters, transparency, clipped content, erased
   strokes, transient ink and on-top objects. Synthetic fixtures alone are insufficient.
2. Performance: compare reproducible camera sequences, full drawable resolution,
   portrait and landscape, with sustained and abrupt zoom, dense ink, mixed PDFs,
   page transitions and repeated camera positions. Report distinct camera submissions,
   actual distinct presented camera identities, presentation gaps, missed refreshes,
   maximum latency and p95/p99, rather than only GPU completions or averages.
3. Hardware: run the presentation audit on a physical target iPad. Simulator reports
   without hardware presentation timestamps cannot establish display FPS. Report
   whether the native or independent path was visible for each measured interval.
4. Editing: exercise live drawing, erasing, undo/redo, selection, page replacement,
   app background/foreground, resizing, saving and reopening. Verify that the
   renderer and persisted document agree.
5. Packaging: verify normal app installation and launch on the intended device.
   Check absence of the unwanted third-party welcome screen separately, and verify
   that the expected renderer revision is actually present and active.

No final package should be called accepted until each category has supporting
evidence. A 60 Hz display allows about 16.67 ms per refresh; a median below this
does not show that every frame meets the budget. An inherently raster source cannot
supply detail that is absent from the source.
