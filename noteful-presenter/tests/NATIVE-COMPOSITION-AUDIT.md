# Noteful 1.5.3 native composition and presentation

The Presentation IPA fails the fidelity and sustained presentation targets in
the iPad session ending in `1796719311`. The report includes a stroke changing
color during the session. The CSV has no captured screen pixels or stroke IDs,
so it cannot identify the affected stroke or the transaction that caused it.

Run `replay_trace_audit.py` with the exported CSVs to reproduce the presentation
counts. A join uses the layer, request time and sequence because the sequence
restarts when a page recording is rebuilt.

| Measurement | Zoom-Out IPA | Presentation IPA |
| --- | ---: | ---: |
| Drawable commits | 336 | 312 |
| Drawables with a display timestamp | 137 | 305 |
| Zoom-in commits with a display timestamp | 8 of 159 | 118 of 120 |
| Zoom-out commits with a display timestamp | 107 of 138 | 132 of 133 |
| Median request to display | 49.45 ms | 49.37 ms |
| Longest replay run near the display cadence | 6 frames | 10 frames |
| Native grid comparisons with disagreements | 0 of 1 | 7 of 10 |

The two recordings used different gestures. The latest run's first comparison
had no textured pixels. Its next two comparisons matched in sampled textured
areas at rest. Each of the seven later comparisons rejected the candidate,
including one with 118,030 of 1,536,694 pixels differing by more than eight
channel levels. The worst sample also had 105,111 differences over 24 levels
away from detected edges. The last observed replay presentation callback was
at 20.948 seconds in a 34.947-second recording.

## Tile producer inputs

These addresses refer to the supplied V4 executable before applying its
runtime relocation. The two draw calls below are present in the Retention
executable as well.

- The background tile path stores pass flag 1 at `0x100a40f08` and
  `0x100a40f0c`. The foreground path builds its callback inputs at
  `0x100a40fc4–0x100a41000` and reaches the native tile drawing routine
  through `0x100a4169c–0x100a416b0`.
- At `0x100a413ec–0x100a41460`, the renderer reads the tile operation's
  `drawWithRenderer` byte and can invoke the renderer-provided drawable
  with flag 14. It first writes the audio/style fields to the drawing
  context at `0x100a41404–0x100a41410`.
- At `0x100a4146c–0x100a414ac`, it checks the metadata slot of a separate,
  optional drawable existential in the operation descriptor. When present,
  it invokes that drawable with flag 14 on the same context after the
  preceding pass. The descriptor fields in Swift metadata include
  `drawWithRenderer` and `objectDrawOnTop`. The mangled field type of
  `objectDrawOnTop` resolves to an optional `Drawable` protocol value.
- Swift metadata identifies a separate `NewObjectOnTileRenderOperation` with
  `object` and `descriptor` fields. Two callers in the editor allocate it
  through the metadata accessor at `0x100a40954`, then call the same
  initializer at `0x1008dcb58`. They place the object and its witness in
  the operation separately from the descriptor. The editor can therefore
  submit an operation-specific object independently of the page snapshot.
- At `0x100a4d5e8–0x100a4d600` and `0x100a4e208–0x100a4e220`, native
  coordinator methods increment `DrawableTiledLayer.nextLivePagePreviewRevision`
  when their parent has a live page preview. They also store that revision in
  the coordinator. The comparison invalidates a recording on this counter
  even during zoom and rechecks it when the asynchronous comparison returns.
  The trace ending in `1796719311` sampled revisions 5 through 267 at ten
  replay resets. The counter tracks preview work and cannot distinguish
  document edits from other preview updates by itself.
- The replay adapter calls the `PageDrawable` witness at `0x100a42388`
  for both flags. It receives a page and its snapshots. It has no operation
  descriptor and cannot receive the extra drawable at the call above.

This establishes a gap between replay input and the native producer. The
trace cannot establish when the optional drawable was present in this session.
The seven disagreements also leave open stale native references, blend state
and other composition inputs.

The supplied Metal shader library exports a vertex and fragment pair plus
particle vertex and fragment functions. The particle reflection describes
brush particles and texture sampling. That evidence does not establish a
native Metal backend for complete committed pages, PDF graphics or erasures.
The separate native geometry branch preserves raw stroke style bytes and
erasure counts. Those values alone do not supply the final painted geometry,
the ordered blend operations or the content for non-stroke objects.

## Native producer experiment

The UIKit call at `0x100a449c8` is `imageWithActions:`. Its block forwards to
the tile factory's drawing-context constructor before running the native
callback. The foreground action at `0x100a4169c` supplies the inputs to the
stock tile routine. The opt-in capture matches the return address and the
block's forwarding functions before reading the descriptor. It skips the
partial-update branch when both the existing image and the descriptor flag
are present. The app returns its own native image. A separate recording is
compared to the complete image in the same RGB space.

Executing `0x100a4124c` from both the V4 and Retention executables in an ARM64
emulator verified all four combinations of `drawWithRenderer` and the optional
on-top object. The calls dispatch the selected witness with flag 14, in
renderer-then-object order when both are present. The test stubs Swift
ownership helpers and the graphics drawing calls. It verifies arguments and
control flow. It supplies no evidence about the on-screen bitmap.

The production adapter is compiled as an opt-in experiment. Its hosted tile
fixture draws native-format opaque and transparent bitmaps including a PDF,
erased ink, multiply blending, and a translucent object drawn on top. Exact
matching must detect a missing on-top object before using a recording beyond
its production pixel grid. The V4 comparison build records whether the
producer probe armed. For the next eligible tile it reports the reference
pixel count, exact match flag, presence of the separate on-top object and
number of recorded operations. When the first tile has no on-top object,
it waits for a second full operation that includes one. The native tile
continues to supply the visible pixels.

For a successful producer recording, the comparator also draws the full
program into a Quartz Metal texture and compares the original tile grid. It
records the sampled, different, interior and textured pixel counts. An on-top
operation has a separate event so its result can be identified after deferred
readback.

## Quartz Metal backdrop

The hosted Quartz probe reads the texture through a separate Metal command
queue before requesting Quartz's image snapshot. On the Mac runner, all five
camera poses produced identical discrepancy counts for the texture and image
snapshot against the bitmap reference. At 2048 × 2752, 824 to 1905 pixels out
of 5,636,096 differed by more than eight channel levels or in alpha. The
measured synchronized drawing calls took 1.63 to 1.81 ms after the first pose.
Texture readback and image creation together added enough work to exceed
16.7 ms in this probe. See the `QuartzMetalContextTest` workflow output.

The independent page's complex background path uses that Quartz backend
when the writable texture passes a two-frame, device-specific probe. The
probe checks Metal command completion, pixel values, orientation and whether
the second Quartz drawing is visible to a consumer command queue. The page
retains the native CPU path when the system rejects this backend. The iPad
camera fixture reports how often a Quartz Metal background was prepared.
