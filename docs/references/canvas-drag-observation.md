# Canvas drag, pan and zoom: observation and live geometry

## Applies to

Pan and zoom of the Ensemble (Canvas) board (`setViewport`), its saves, and
card moves and resizes: `CanvasCardShell` header and resize
gestures, `CanvasBoardState.showLiveRects` / `commitLiveRects`,
`CanvasLiveGeometry`, the board's `CanvasCardPlacement` modifier, the edge
layers (`CanvasEdgeScene.displays`), snap guides, card shadows, and the
mounting of resize zones and connection ports.

## Last verified

- Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434), arm64.
- Verified by build and by the pure tests below. The frame-time and memory
  effect was diagnosed by a profiler pass before the change; it was **not**
  re-measured after the change (see "Still to measure").
- The pan and zoom part (rule 2): Apple Swift 6.4.4 (swiftlang-6.4.4.3.6),
  macOS 27.3 (26C62), arm64, 2026-12-28.

## Rule

1. **No document write per drag frame.** A move or resize shows its rects
   through `board.showLiveRects(_:)`, which writes only
   `board.liveGeometry.rects`. Release commits once with
   `commitLiveRects(_:)` and then `endGesture()`: one undo step (ADR 0025
   semantics are unchanged), one dirty mark, one `requestSave`.
2. **`changeStamp` is for the content; a viewport step does not move it.**
   `cards`, `connections`, `title`, `canUndo` and `canRedo` read `changeStamp`,
   and any `markDirty()` re-runs the board body and every `CanvasCardShell`
   body. Do not put per-frame state behind it. `setViewport` moves
   `viewportStamp`, and `scaleStamp` only when the scale changes.
   - `board.viewport` reads `changeStamp` and `viewportStamp`: its readers run
     for each step. Only small views read it: `CanvasCardLayer` (culling),
     `CanvasCardPlacement`, `CanvasDotGrid`, `CanvasSnapGuideLayer`, the edge
     layers, the mascot's place, the overview and the zoom control. The body of
     `WorkspaceCanvasView` and the body of a card must not read it.
   - `board.viewportScale` reads `changeStamp` and `scaleStamp`. A card reads
     this one, so a pan runs no card and a zoom step runs each card once.
   - Work that is valid only until the content **or** the view moves compares
     `board.stamp` (both stamps): the marquee's link cache, and the collapse of
     a generated view's skeleton, because Undo also puts the old viewport back.
   - `CanvasCardLayer` runs for each step, so `CanvasCardShell` is `Equatable`
     and has `.equatable()`. Its `==` holds each value that the parent gives.
     A new parent value must go into `==`; the closures may hold only the
     board, the session, reference models and state boxes. Everything else must
     come from the environment or an observed property. A value that is
     `@ObservationIgnored` (`session.canvasResources`, the set of read replies)
     needs its identity in `==` or a read of an observed revision, or the card
     stays stale until something else runs it.
   - `@State` that a step writes also runs the body. The title frame of a card
     and the last pinch scale are in unobserved reference objects.
   - **A read of `board.viewport` also follows the content.** Observation tells
     its readers about each edit of a card, each letter in a note and each
     agent change, with an equal value. "The board moved" is therefore a
     comparison: keep the value and compare it (`.onChange(of:)` does this;
     `withObservationTracking` does not). A tracking of `withObservationTracking`
     also fires one time only and cannot be cancelled, so its owner must be able
     to ignore it: `LiveActivityObservation` does both. The first slash menu of
     a note had neither, and its own `/` closed it (2026-12-28).
     `CanvasNoteTools.watchBoard` compares the viewport and the rect of the
     card, and in the side panel of the chat it follows nothing.
   - A pan does not end a save as "changed": `acceptSaved` keeps the live
     viewport and leaves the board dirty. `writeUntilClean` then waits
     `WorkspaceCanvasStore.saveDelay` before the next write. A flush or a close
     (`save(_:)`) cancels that wait and the first one.
3. **Per-frame readers are small.** Only these read `liveGeometry.rects`:
   `CanvasCardPlacement` (a `ViewModifier` that applies frame, scale and
   offset for each card), `CanvasEdgeScene.displays` (read after its
   no-connections guard, so a board without edges ignores drag frames), and
   the resizing card itself (`shownRect`, read only while `resizeStart` is
   set). A modifier body re-runs without re-running its `content`, so the
   card's own body does not run per frame.
4. **Child views with closure properties re-run whenever the parent re-runs.**
   `CanvasCardShell` takes several closures, so SwiftUI cannot prove it
   unchanged. Keeping the board body (`WorkspaceCanvasView`) stable during a
   drag is what keeps the cards stable. For the same reason the snap guides
   are their own view (`CanvasSnapGuideLayer`): guides change on many drag
   frames and must not re-run the board body.
5. **Observation notifies on every write, equal or not.** Guard writes to
   observed or `@State` values that a drag repeats: `CanvasLiveGeometry.set`,
   `CanvasInteractionState.show(guides:)`, and `snappedX`/`snappedY`.
6. **Frames refit live.** `showLiveRects` runs `normalizeFrames` against the
   stored document and keeps only the rects that differ, so a frame still
   grows while a member is dragged, exactly as the commit will.
7. **No live rect outlives its gesture.** `endGesture()` clears live rects, an
   invalid rect keeps the card's last live rect, and a card that disappears
   mid-gesture commits what it showed (`disappeared()`).
8. **One blur pass while lifted.** The lifted card keeps one blurred shadow;
   the contact hairline becomes a clear, unblurred no-op so the lift still
   animates. The resting card keeps two quiet shadows.
9. **Mount hit targets only where they are used.** `CanvasResizeZones` (eight
   zones) mount only on the hovered, selected or resizing card; the four port
   dots mount only on the hovered card, while one of its ports is hovered
   (`isPortHovered`: a port reaches past the card's edge, outside the card's
   own hover area) or while one is dragged (`isDraggingPort`), so unmounting
   never pulls a dot from under the pointer or cancels a port drag.

## Why it matters

Before this change each drag frame called `setRects`, which bumped
`changeStamp`. Every card body re-ran, the save loop
(`WorkspaceCanvasStore.writeUntilClean`, which repeats while `isDirty`) kept
writing the board during the drag, and the double shadow on the lifted card
drove RenderBox/Metal work; a transient footprint of about +100 MB was seen
during a drag.

## Evidence and verification

```bash
swift test --filter CanvasLiveGeometryTests
swift test --filter CanvasFrameBoardTests
swift test --filter CanvasBoardStateTests
swift test --filter CanvasViewportStep
swift test --filter CanvasNoteMenuStaysTests
```

`CanvasLiveGeometryTests` proves: 30 drag frames change no `changeStamp`, no
`isDirty`, no save request and no undo entry; release is exactly one stamp
bump, one save request and one undo step; a frame refits live; equal rects are
not live; an invalid rect keeps the last live rect; `endGesture` clears.

`CanvasViewportStep…` proves, on the real board view in a window that never
shows: 20 pan steps run no card and no board body; 20 zoom steps run each card
at most once for a step; after a pan each input of a card still shows; and the
saves of a pan, with a clock that the test moves.
`CanvasCardShell.bodyRuns` and `WorkspaceCanvasView.bodyRuns` exist only in Debug.

## Still to measure

The frame time of a pan and a zoom in a Release build after the split of the
stamps (2026-12-28). It was not measured with the change.

Record an Instruments SwiftUI + Allocations trace of a card drag on a board of
about 20 cards in a Release build: card body counts per frame should be near
zero for unmoved cards, no `CanvasPersistenceStore.save` during the drag, and
no transient footprint spike.

## Related

- `Sources/RafuApp/Canvas/Integration/CanvasLiveGeometry.swift`
- `Sources/RafuApp/Canvas/Integration/CanvasBoardState.swift`
- `Sources/RafuApp/Canvas/Views/CanvasCardViews.swift`
- `Sources/RafuApp/Canvas/Views/WorkspaceCanvasView.swift`
- `Sources/RafuApp/Canvas/Views/CanvasEdgeLayer.swift`
- [`canvas-interaction.md`](canvas-interaction.md),
  [`canvas-diagrams.md`](canvas-diagrams.md) (frame bounds),
  ADR 0025 (undo semantics).
