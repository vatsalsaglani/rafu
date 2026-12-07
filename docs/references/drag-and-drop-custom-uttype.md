# Custom-UTI drag and drop (SwiftUI → AppKit bridge)

- Applies to: `.onDrag`/`.onDrop` with a private `UTType`, `NSItemProvider`
  registration, and `NSTextView` drag acceptance
- Last verified: Swift 6.2, AppKit/SwiftUI on macOS 15+, 2026-07-13

## Rule or observed behavior

- `UTType(exportedAs: "your.reverse-dns.id")` alone creates a type whose
  `conforms(to: .data)` is `false` unless the identifier is also declared in
  the app bundle's `Info.plist` under `UTExportedTypeDeclarations` (with
  `UTTypeConformsTo` including `public.data` or another concrete supertype).
  SwiftUI's `.onDrag`/`.onDrop` path goes through
  `NSItemProvider → NSDraggingItem → pasteboard → reconstructed NSItemProvider`,
  and that bridge silently drops types that don't conform to `public.data`.
  The `.onDrop(of:)` validator never matches, so neither the drop overlay nor
  `performDrop` ever fires — with no crash and no console error, which makes
  this easy to misdiagnose as a gesture or hit-testing bug.
- Belt-and-suspenders fix: use
  `UTType(exportedAs: identifier, conformingTo: .data)` in code **and**
  declare the same identifier in `Info.plist`. Keep both in lockstep (Rafu's
  `script/build_and_run.sh` asserts the staged plist's
  `UTExportedTypeDeclarations.0.UTTypeIdentifier` equals the Swift-side
  literal after every stage, so a future rename can't drift silently).
- `NSTextView` does not need to "steal" a private, non-text UTI to break a
  text-view drop target — it already registers `public.utf8-plain-text`
  (etc.) by default, and a `Transferable`/`.draggable(String)`-style payload
  will paste as plain text if a text view is anywhere under the drop point.
  
  **CORRECTION (2026-07-24):** Excluding `.fileURL`/`.URL`/`NSFilenamesPboardType` from
  `acceptableDragTypes` stops INTERNAL drag payloads (tab/file drags with a
  private UTI) from being misread as text, but it does NOT solve real Finder
  file drops — the text type is still registered and still consumes the drop.
  The actual fix for "don't let real Finder files land as pasted text" is
  classifying the FULL pasteboard type-identifier set with precedence
  (`rafuEditorDrag` > `.fileURL` > text) and forwarding accordingly, not
  registration exclusion alone. See [`appkit-drag-destination-type-precedence.md`](appkit-drag-destination-type-precedence.md)
  for the complete classification fix. The `acceptableDragTypes` exclusion
  remains useful for the internal-payload case; it is insufficient by itself.
- Consequence (2026-10-20): because the private types conform to
  `public.data`, SwiftUI writes every Rafu drag with a file promise. Never
  call `DropInfo.itemProviders(for:)` while a drag hovers; it raises inside
  `NSFilePromiseReceiver` and leaves the window's SwiftUI clicks dead. See
  [`swiftui-drop-hover-file-promise.md`](swiftui-drop-hover-file-promise.md).
- `DropProposal(operation: .move)` from an `.onDrag`-originated SwiftUI drag
  session can be rejected by macOS's drag source mask, silently preventing
  `performDrop` from firing even once the UTI conformance problem above is
  fixed. `.copy` is the operation that reliably validates; treat the
  operation value as cosmetic; the actual effect is always a layout
  move/split, never a data copy.
- One `NSItemProvider` load handler pattern serves both same-process and
  cross-window/cross-process drops cheaply: cache the payload on the
  originating model (e.g. `session.activeEditorDrag`) when the drag starts,
  and also pre-encode the same payload as `Data` into the provider via
  `registerDataRepresentation(forTypeIdentifier:visibility:loadHandler:)`.
  `performDrop` first tries the cached same-process value (a synchronous
  fast path); if it's `nil` — a fresh window with no drag history — fall
  back to the async `loadDataRepresentation(for:)` decode. Never use the
  cached value to decide whether a drop is *acceptable*; only read it after
  the drop delegate has already validated the `.rafuEditorDrag` type.
- The `loadDataRepresentation` completion handler and `NSItemProvider`'s
  `loadHandler` are imported as `@Sendable` closures. Capturing a
  `@MainActor`-isolated, non-`Sendable` reference type (e.g. a
  `WorkspaceSession`) directly inside one is a compiler error under strict
  concurrency. The safe pattern already used for cross-actor tab/file drops:
  build a small `let action: @MainActor @Sendable (Payload) -> Void = {
  [session] payload in ... }` closure — capturing only `Sendable` value
  types plus the `@MainActor` class — and hand *that* Sendable closure
  value into the off-actor completion handler; hop back with
  `Task { @MainActor in action(payload) }` before touching `session`.

## Step-1 diagnosis outcome

This implementation went straight to the full fix (Info.plist declaration +
`conformingTo: .data` + unified drag/drop rewrite) rather than landing the
Info.plist declaration alone first and re-testing. The declaration-alone
hypothesis was **not** isolated in a standalone experiment; it is stated here
as advisor-verified prior art, not independently re-confirmed by this change.
What *was* independently verified in this change:

- `plutil -extract UTExportedTypeDeclarations.0.UTTypeIdentifier` against the
  staged `dist/Rafu.app/Contents/Info.plist` after `script/build_and_run.sh
  --stage` returns exactly `dev.vatsalsaglani.rafu.editor-drag`, matching
  `UTType.rafuEditorDrag`'s Swift-side identifier.
- `DropProposal(operation: .copy)` was adopted from the start (not `.move`)
  per the brief's stated risk; this was not independently A/B tested against
  `.move` in this change.

## Reproduction or evidence

- Unit tests exercise the payload → `Data` → payload round trip through both
  direct `JSONEncoder`/`JSONDecoder` and through a real
  `NSItemProvider.registerDataRepresentation` → `loadDataRepresentation`
  round trip (awaited via `withCheckedThrowingContinuation`, no fixed
  sleeps).
- `EditorDropGeometry.target(at:in:)` is covered for all four edge bands, the
  center dead zone, and degenerate (zero-size) containers.
- `EditorLayoutState.split(group:at:moving:)` followed by `insert(_:in:)` is
  covered for focus transfer and full restoration round-trip.
- `WorkspaceSession.handleEditorFileDrop`/`handleEditorTabDrop` are covered
  directly against a cheaply-constructible `WorkspaceSession()` (no open
  workspace, so `persistWorkspaceState()` is a documented no-op), including
  directory rejection, tab reuse instead of duplicate documents, and the
  nil-edge no-op-within-the-same-group behavior.
- Manual GUI drag verification (live preview tracking, actual mouse-driven
  tab/file drags, second-window and relaunch-restore behavior) cannot be
  driven headlessly and remains a pending manual pass — see the phase
  verification matrix in the implementation brief.

## Verification

`swift build`; `swift test` (`EditorDragAndDropTests`); `./script/format.sh
--fix` then `--lint`; `./script/build_and_run.sh --verify` plus `plutil
-extract UTExportedTypeDeclarations json dist/Rafu.app/Contents/Info.plist`.

## Related code, ADRs, and phases

- `Sources/RafuApp/Editor/EditorDragAndDrop.swift`
- `Sources/RafuApp/Editor/RafuTextView.swift`
- `Sources/RafuApp/Views/EditorCanvasView.swift`
- `Sources/RafuApp/Views/WorkspaceSidebarView.swift`
- `Sources/RafuApp/Models/WorkspaceSession.swift`
- `script/build_and_run.sh`
- `Tests/RafuAppTests/EditorDragAndDropTests.swift`
- [`build-and-run.md`](build-and-run.md)
- `docs/plans/phases/pre-initial-push-workbench.md`

## Second private type: `ensemble-drag` (2026-10-19)

Agent History rows drag onto an Ensemble board with their own type,
`dev.vatsalsaglani.rafu.ensemble-drag` (`UTType.rafuEnsembleDrag`,
`conformingTo: .data`), so editor groups and text views never see it. It has no
public text or file representation, so a drop anywhere else pastes nothing.
The item provider uses the same registration as
`EditorDragPayload.makeItemProvider` (`registerDataRepresentation`, `.all`
visibility).

- `script/build_and_run.sh` declares it as `UTExportedTypeDeclarations` index
  3 (0 is `editor-drag`, 1 `dev.rafu.ensemble`, 2 `dev.rafu.workspace`) and
  asserts it with `plutil -extract UTExportedTypeDeclarations.3.UTTypeIdentifier
  raw`. Release packaging uses the same script. Verified on 2026-10-19: the
  command returned `dev.vatsalsaglani.rafu.ensemble-drag` for
  `dist/Rafu Lightning.app/Contents/Info.plist`. Adding a fifth declaration
  means adding the next index assert in the same change.
- `UTType.conforms(to: .data)` is false inside a test process (the test
  runner has no app Info.plist). No test can check the declaration; only a
  source check of the script covers it. Do not write a test that expects
  conformance and conclude the plist is wrong when it fails.
- Never route a drop using the cached `session.activeEditorDrag`. After a
  cancelled drag it can be stale. Always decode the provider at drop time; the
  cache is only a hint for `validateDrop`. (This sharpens the "fast path" rule
  earlier in this note: the fast path is for decoding a payload already known
  to be valid, not for deciding what the drop is.)
- The board accepts this type, `rafuEditorDrag`, and `.fileURL`, in that
  priority. See [`canvas-interaction.md`](canvas-interaction.md), "Board
  drops".

## Previews, hover fidelity, and drag end (2026-10-19)

Commits 3380c53, 5860a98, 2debd37, 5c72b84. Verified on `main` at ba00643
(Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434)): format lint
clean; build with 0 warnings; parallel suite 250 + 2631 tests passed;
`--no-parallel` (CI mode) 250 + 2631 passed; `./script/build_and_run.sh
--verify` launched Rafu Lightning. Real mouse drags were not automated.

- **There is no SwiftUI drag-end callback.** `.onDrag` gives you a start and
  nothing else: no cancel, no completion. Anything a drag turns on must be
  turned off by something outside SwiftUI's drag API. Rafu's source ghost uses
  `WorkspaceSession.dragInFlight`, a token set inside each `.onDrag` closure
  and cleared by a **local** `NSEvent` monitor for `leftMouseUp` and
  `Escape`, with a 12 s fallback timer.
- **A local monitor must always return the event.** Rafu's returns the event
  unchanged in every branch, so it can never consume a click. A **global**
  monitor cannot consume events but needs Accessibility permission, which is
  the wrong trade for a cosmetic dim.
- **UNVERIFIED:** whether a local monitor observes `leftMouseUp` while
  `NSDraggingSession` runs its own nested event loop. If it does not, the
  source dim persists until the 12 s fallback fires. The designed fallback, if
  a manual pass shows that symptom, is a real `NSDraggingSource` implementing
  `draggingSession(_:endedAt:operation:)` — which is the only API that
  reliably reports drag end. Do not "fix" this by shortening the timer.
- **`.onDrag(_:preview:)` is the preview path.** All seven internal drag
  sources pass a `RafuDragPreviewLabel` (icon + title). Without an explicit
  preview, AppKit snapshots the source view, which for a list row or a tab is
  a wide, mostly-empty rectangle.
- **Hover must not decode the provider on the SwiftUI path.** `.onDrop`'s
  update callbacks have no synchronous decode, and an async decode per hover
  frame is both slow and racy. Use type presence plus a same-window cached
  hint (`activeEditorDrag`, `activeEnsembleDragHint`) and accept a generic
  label for cross-window drags: generic but never wrong. Only the AppKit
  bridge, which can read `NSPasteboard` synchronously, shows an exact preview.
  The decode-at-drop-time rule above is unchanged.
- **The deepest-registered-NSView rule bites more views than the scroll
  view.** `RafuTextView` kept `NSTextView`'s default drag types including the
  file URL, so a Files-tree drag (private editor-drag type **and** a file URL)
  was routed to the text view, which forwarded only external files. It now
  forwards every non-text kind through a pure, `nonisolated`
  `RafuTextView.shouldForward`. Dropping an already-open file into the same
  group now selects that file's existing tab instead of doing nothing.
- **A note card's `NSTextView` was taking board drops** for the same reason.
  Its drag types are now unregistered. Known cost: you can no longer drag
  selected text to reposition it inside a note.
- **Never cache a failed pasteboard decode per `draggingSequenceNumber`.**
  `CanvasScrollBridge` cached a `nil` decode and then rejected the whole drag
  for its remaining lifetime. Only successful decodes are cached now
  (`canReuseCachedDecode`).

## AppKit subtree dead zone (2026-07-13 follow-up)

SwiftUI `.onDrop` on the editor group only received drag events while the
pointer was over the group's SwiftUI-drawn chrome (tab bar/breadcrumb strip).
Over the `NSScrollView`/`NSTextView` subtree the preview vanished: AppKit
routes a drag session to the deepest registered NSView under the pointer, and
nothing in that subtree accepted the private type. Fix:
`EditorDropForwardingScrollView` registers for `rafuEditorDrag` and forwards
`draggingEntered/Updated/Exited/performDragOperation` (top-left-normalized
location + bounds) into the same overlay state and session drop handlers via
`EditorDropForwarding` closures injected by `EditorGroupView`. Additionally,
the SwiftUI `EditorDropDelegate.dropUpdated` now sets `isTargeted = true`
itself — enter/exit pairing is unreliable when bodies re-evaluate mid-drag.

## `-v2` identifiers conform to `public.item` (2026-10-20)

Both private drag types are now `dev.vatsalsaglani.rafu.editor-drag-v2` and
`dev.vatsalsaglani.rafu.ensemble-drag-v2`, declared in the staged Info.plist
with `UTTypeConformsTo` `public.item` (not `public.data`). This supersedes the
"must conform to `public.data`" rule above: that rule is true only for an
UNDECLARED type, which conforms to nothing. A DECLARED `public.item` type
crosses the SwiftUI bridge intact.

Evidence (offscreen harness app with its own declared types, in-process
`NSApp.postEvent` only, `NSCoreDragManager` drag-tracking entry points
replaced so no session tracked the real mouse; Swift 6.4, macOS 27.0.1
26A434): a SwiftUI `.onDrag` provider with a declared `public.item` type
puts exactly that type on the drag pasteboard (plus `public.file-url` when a
file URL is registered), no `NSFilePromiseItemMetaData` and no
`promised-file-url`. SwiftUI `.onDrop` destinations validate, enter, and
perform; `itemProviders(for:)` returns the type and
`loadDataRepresentation` returns the payload, with no exception. The same
harness with a declared `public.data` type writes eleven promise types next
to the private type, and `itemProviders(for:)` raises in
`receivePromisedFilesAtDestination` outside a real drop.

Why: with the promise, a tab drag dropped on the tab strip received the
promise and did not reorder (user report, 52c02bc), and any promise-accepting
destination (Finder, the Files tree's `dropDestination(for: URL.self)`) can
materialize a tab drag as a JSON file. The new identifiers keep the old
`public.data` declarations still registered by older bundles out of the way.
`script/build_and_run.sh` asserts each identifier and its `public.item`
conformance. Regression: `EditorTabDragDropTests`.

## Tab strip vs AppKit editor routing (2026-10-20)

Each SwiftUI `.onDrop` is its own `_PlatformDraggingDestinationView`
(registered for `public.data`/`public.item`), sized to the modified view.
AppKit picks the destination with `-[NSWindow _findDragTargetFrom:]`, which
walks `-[NSView _hitTest:dragTypes:]` from the frame view: topmost subview
first, deepest registered view wins, ancestor frames clip, and the private
type matches `public.item` by its declared conformance. A test can call
`_findDragTargetFrom:` with a synthetic `NSDraggingInfo` to get the real
routing. Verified on Swift 6.4, macOS 27.0.1 (26A434), with a hosted
`EditorCanvasView` and a hosted `WorkspaceWindowView`: the strip and the
AppKit editor never overlap, but the strip target covered only the 28 pt
tab row. The 6 pt breathing room above and below the row and the trailing
controls had NO destination, so a release there ended the drag with no
`performDrop` anywhere (user `DragDiag` log, 01:44:53, pid 57929; `DragDiag`
was temporary instrumentation and was removed in 79d8950). The whole
shelf is now the target, and tab frames are read in the shelf's coordinate
space, so the index includes scroll offset and spacing. The index counts
slots in the group's full tab order, not rendered frames. Regression:
`EditorTabStripDropRoutingTests` (5 of its 7 hosted tests fail on the old
strip).

### Tests need the Launch Services declaration (2026-10-20)

**`_findDragTargetFrom:` matches the private type against a view registered
for `public.item` only through the declaration Launch Services REGISTERED
from a bundle's `UTExportedTypeDeclarations`.** The in-process
`UTType(exportedAs:conformingTo: .item)` is not enough. A view registered for
the exact identifier (`EditorDropForwardingScrollView`) still matches.

Why it matters: a test that resolves routing through `_findDragTargetFrom:`
passes on a Mac where Rafu Lightning was ever staged and launched, and fails
on a host that never registered a Rafu bundle. The first CI run of
`EditorTabStripDropRoutingTests` (run 39447129379, `macos-26` hosted runner,
main 75a8144) failed 6 hosted tests with 42 issues: the shelf and the group
body resolved to `.none` and only `.editor` resolved, while the same tests
passed locally on macOS 27.0.1. `EditorTabDragDropTests` never hit this: its
fixture walks the registered views type-agnostically and does not ask
AppKit to match types.

Evidence (Swift 6.4, macOS 27.0.1 26A434, local `lsregister -dump` lists
`dev.vatsalsaglani.rafu.editor-drag-v2` from Rafu Lightning): with the
identifier temporarily changed to an undeclared
`dev.vatsalsaglani.rafu.editor-drag-v2-unregistered` and the gate forced open,
the same 6 tests failed with the same per-test issue counts as CI
(9, 4, 3, 12, 12, 2 = 42), the column sweep gave `[.none, .editor]`, and the
editor-centre test still passed. With the real identifier, all pass.

Rule:

- The 6 hosted routing tests carry `.enabled` on
  `StripDropFixture.launchServicesDeclaresDragType`: an offscreen window whose
  content view is a plain `NSView` registered for `public.item`, asked
  through `_findDragTargetFrom:` with the same probe pasteboard. True only
  when AppKit returns that view. The editor-centre and pure insertion tests
  are not gated.
- `script/verify.sh` (CI and release) stages the Lightning bundle with
  `RAFU_KEEP_STAGE=1`, runs `lsregister -f` on it, fails unless
  `lsregister -dump` lists the identifier, and runs the tests with
  `RAFU_REQUIRE_DRAG_TYPE_DECLARATION=1`, which enables a test that fails
  when the gate is closed. A skip therefore cannot pass verification.
  See [`build-and-run.md`](build-and-run.md), "CI and resource validation".
- Locally, without a registered bundle, the gated tests skip with a message
  that says to stage and register the bundle
  (`lsregister -f dist/.RafuLightning-stage.app`).

Verify: `swift test --filter EditorTabStripDropRoutingTests` (13 tests; the
required-declaration test skips unless the environment variable is set), and
`./script/verify.sh`.

## A `Button` label swallows `.onDrag` (2026-10-20)

**A `Button(action:)` with `.buttonStyle(.plain)` placed inside a view that
carries `.onDrag` owns the mouse-down, so the drag never starts.** The row looks
draggable, the cursor does nothing, and there is no error. This was the actual
cause of "Files and History rows cannot be dragged".

The fix is structural, not a modifier: **the label is plain content**, and the
click is handled explicitly (see
[`swiftui-macos-click-latency.md`](swiftui-macos-click-latency.md) for the
`TabClickIntent` single-handler pattern).

- `f425b3c` — Files and History rows: the `Button` around the label is gone.
  Drag-source tracking is deferred so it does not run on mouse-down.
- `bfb1710` — editor tab labels became plain content for the same reason, so a
  tab drag now starts anywhere on the tab, not only on the small non-button
  margin. Confirmed with real `CGEvent`s: a drag from the tab's title and from
  its icon both reorder, and a plain click still selects.

**An async drag session consumes the mouse-up.** The source ghost therefore
ends on *whichever comes first* of mouse-up, the first pointer move, or Escape.
Waiting for mouse-up alone leaves the ghost on screen after the drag.

### Never decode providers during hover

`52c02bc` fixed a hard failure, not a cosmetic one. SwiftUI's `.onDrag` wrote
`public.data` types as **file promises**, so reading item providers during hover
raised inside `NSFilePromiseReceiver`; the drag was cancelled *and* the window's
whole SwiftUI input went dead. Read only `hasItemsConforming(to:)` while
hovering. Full account in
[`swiftui-drop-hover-file-promise.md`](swiftui-drop-hover-file-promise.md); the
`-v2` identifiers that conform to `public.item` (527cbea) are what stopped the
promise registration at the source.

LaunchServices caches type declarations: after changing a `UTType` identifier,
stale declarations from an older bundle can still be resolved, so a
mis-registering build may appear to survive the fix.

## A new board payload case: add a case, never change an old one (2026-12-07)

Last verified: Swift 6.4.2, macOS 27.2.x; both test modes on `main` passed (RafuCore 1437, RafuApp 5243 tests).

The board drag payload (`CanvasBoardDragPayload`, with `EnsembleDragHint` and `CanvasBoardDropContent`) is
JSON-encoded in the item provider and lives for one drag only. To let every launchable roster agent be dragged from the
Agents pane, a NEW case `rosterAgentStart(cli:)` was added (JSON `{"rosterAgentStart":{"cli":"antigravity"}}`). The old
`agentStart(kind:profile:)` case (Claude Code and Codex with an account) is byte-for-byte unchanged.

- **Rule: add a case, never change an old one.** The old JSON, its tests (for example the refusal of
  `{"agentStart":{"kind":"gemini"}}`) and a drag between two app versions stay valid. An older build that gets the new
  case fails to decode and drops nothing, which is safe.
- A new case needs the compiler's help in each `switch` over the payload (`sessionKey`, `terminalGroupID`, the drop
  delegate, `CanvasScrollBridge`, `CanvasDropPreview`). An unknown `cli` raw value does not decode.
- Tests: `CanvasBoardDropTests` (`rosterAgentStartPayload`, `rosterAgentStartRefusals`),
  `CanvasBoardDropRoutingTests` and `CanvasDropPreviewTests` ("Start Antigravity in a new terminal"). A real mouse
  drag is not automated.

## Board drop routing and the failed History drag (2026-11-15)

Last verified: Xcode with the macOS 27.2 SDK (26B118), Swift 6 language mode,
Darwin 27.2.0, Mac17,13. Both test modes on `main` passed (3640 tests in 294
suites each).

**Report.** A user could not drag a History item onto an Ensemble board. The
report was against a Rafu Lightning built from `fd3ed77`. After a rebuild from
`ec33440` (no drag code change in between) the drag works; the user confirmed
History to board in Rafu Lightning.

**Proven by hosted tests** (`Tests/RafuAppTests/Canvas/CanvasBoardDropRoutingTests.swift`,
gated on Launch Services declaring the type, like `StripDropFixture`):

- `-[NSWindow _findDragTargetFrom:]` routes an `ensemble-drag-v2` drag over a
  visible board to the **board's own** SwiftUI drop target (900x431), never to
  the editor group's `.onDrop` (900x462).
- `_findDragTargetFrom:` skips unregistered sibling `NSView`s, so live terminal
  and web views do not hide the board target.
- A SwiftUI `.onDrop` is an `AppKitPlatformViewHost<...DraggingDestinationView>`
  that holds a `_PlatformDraggingDestinationView` registered for
  `public.data` and `public.item`.
- The board mounts two `CanvasScrollBridge.Host` instances: a visibility-only
  one (`drop == nil`) and the drop bridge. Filter on `drop != nil` to find the
  drop one.

**Not provable in a test.** Synthetic events do not start a SwiftUI `.onDrag` in
a test process, so a drag-start regression needs a manual GUI check.

**Probable, unproven cause of the old failure.** Launch Services listed 8
`ensemble-drag-v2` declarations from several staged bundles. A stale or
duplicate type registration is the probable cause of the failed drag start in
the older build. This was not isolated. First diagnostic when a drag does not
start: rebuild, then re-register the bundle (`lsregister -f` on the staged app)
and look at the `lsregister -dump` count for the identifier.

**Verification.** `swift test --filter CanvasBoardDropRoutingTests` (hosted
tests skip unless the bundle is registered; see "Tests need the Launch Services
declaration" above).
