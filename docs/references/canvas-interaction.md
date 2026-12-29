# Canvas interaction model

## Applies to

The Canvas board of the macOS redesign: card interaction and keyboard map,
z-order, snapping and haptics, zoom faces, edge layering and geometry, link
state indicators, and the Notes Read/Edit modes. It does not cover the live
session transport; see [`canvas-live-sessions.md`](canvas-live-sessions.md) and
[`canvas-native-boundaries.md`](canvas-native-boundaries.md).

## Last verified

- Swift 6.2 Linux toolchain (swift.org, ubuntu24.04); **macOS build pending**.
- Nothing here was built or run on macOS. RafuCore imports `Darwin` and RafuApp
  imports SwiftUI/AppKit, so neither compiles on Linux. Statements below
  describe behaviour as implemented, not as observed in a running app.

## Rule

### Input map

Behaviour as implemented by W6a (code-read only; macOS build verification
pending).

- **Header moves, body interacts.** The 32 pt header is the move handle. The
  card body belongs to its content (terminal, web view, note, etc.). There is
  no footer.
- **Background drag** pans. **Space + drag** pans even over cards, but only
  while the board (not card content) has keyboard focus. The **Hand** tool
  pans the same way without Space (see "Hand tool and palette layering").
- **Shift + drag** on empty board draws a marquee selection of cards and links
  (see "Marquee selection").
- **Double-click:** on a header title it renames inline; on the header
  background it zooms to the card (animated); on empty board it opens the Add
  popover at that point with type-ahead (Note, Terminal, File…, Image…,
  Web Page; the Mac App entry was removed on 2026-11-06). Double-click in a file card body opens the file at that
  line; a double-click on a note block enters Edit mode at that line.
- **Return** on one selected card enters its content; on a stopped terminal it
  starts the shell (an explicit key press); on a note it begins editing.
  **Option-Return** zooms to the card. **Arrow keys** move selected cards 8 pt
  (Shift: 40 pt); **Option-Command-arrows** resize one axis by 8 pt.
  **Tab / Shift-Tab** select the next/previous card in reading order and the
  viewport follows. **N** adds a note and **T** a terminal, only while the board
  has focus. Menu items show these keys as hints in their titles, because real
  arrow-key menu shortcuts would fire while a terminal or note has focus.
- **Delete (Backspace)** deletes the selected edge first
  (`deleteSelectedConnectionIfAny()`, one undo step). Otherwise it removes the
  selected cards from the Canvas, undoable, with a confirmation when a terminal
  is running. It never deletes source files. Rules for the edge path (round 4):
  - A non-empty card selection clears `selectedConnectionID` by every path
    (`selection.didSet`), so Delete never acts on a stale edge, and clearing
    the cards never brings an old edge back.
  - An edge is not focusable. Its click asks for board focus before and after
    `selectConnection` (the second request on the next main-actor turn),
    because leaving card content resigns the first responder in the same turn.
  - `CanvasEdgeDeleteKeyMonitor` (a local key monitor) deletes the selected
    edge on Delete/Forward Delete even when the board still has no focus. It is
    active only on the focused board, with an edge selected, the board taking
    keys and no label popover open, and it never takes the key from text input
    (`NSText` or any `NSTextInputClient`: editors, notes, terminals, fields).
  - The board also answers `.onDeleteCommand` with the same body.
  - The menu path is **Ensemble > Delete Link** (Command-Delete), enabled only
    with an edge selected and no card content active. Plain Backspace is never
    a menu key equivalent: it would take the key from text input. **Escape** clears the edge selection and deselects
  cards (in content, Escape goes to the content).
- **Zoom:** one 30 pt bar (UX Round C; 36 pt before) with a zoom capsule. Cmd-9 zooms to fit all cards,
  Opt-Cmd-9 fits the selection, Cmd-0 is actual size (100%); the percentage
  menu also offers 50% and 200%. Viewport scale is 25% to 400% by hand
  (buttons, menu, pinch, scroll); Fit may reach 10%, and a stored 10%
  viewport still decodes (UX Round A, below).
  Cmd + scroll zooms about the pointer.
- **Return to Board is Ctrl-Tab**, handled by a local key monitor. Ctrl-Tab is
  also Next Tab in the app commands. The monitor wins only while a card's
  content is active; otherwise Next Tab keeps it. This is a known conflict, not
  an accident: do not "fix" it by removing either binding without choosing which
  one the user keeps.
- **The "Return to Board" header button never wraps.**
  `CanvasReturnToBoardButton` (`CanvasCardChrome.swift`) uses
  `ViewThatFits(in: .horizontal)`: the full label ("Return to Board" plus "⌃⇥"),
  then a "⌃⇥"-only fallback. Each label has `.lineLimit(1)` and `.fixedSize()`.
  Help text and the accessibility label and hint stay on both. Check a narrow
  note card in edit mode, where the format bar also takes width.
- **Quick Open ⌘↩ adds a file.** With an Ensemble as the focused tab, ⌘P, a
  file row, then **Command-Return** adds that file as a card (Return still
  opens it). See "2026-10-20: Quick Open adds a file to the Ensemble".
- **Pointer feedback:** resize zones use `pointerStyle`. Resizing applies
  per-type minimum sizes with resistance and a spring.

### Inline card rename and board keys (round 4, code-read only)

- The inline title field (`CanvasCardRenameField`) opens on a double-click on
  the header title, on "Rename…" in the card menus, and from the list.
  **Return** and **clicking away** (focus loss) save; **Esc** cancels. The
  save is one undoable `board.edit`, the same as the Rename Card dialog.
  `CanvasInlineRename.committedTitle` trims the draft and saves nothing when
  it is unchanged or not a valid title (1 to 120 characters, no control
  characters). A stored title wins over the automatic agent title; only the
  automatic names "Terminal" and "Terminal Group N" show the agent title.
- **Board shortcuts stand aside while a title field is open.** The board's
  `.onKeyPress` handlers (Return, Space, Delete, arrows, Tab, Esc, N, T, ⌘A,
  ⌘Z) are on an ancestor of the field and can take the key before `onSubmit`
  (from code reading; confirm on a Mac). They now
  check `CanvasInlineRename.boardTakesKeys` (no card content active and
  `board.renamingCardID == nil`). Before this, a double-click selected the
  card, so Return reached the board's "enter content" handler, which handled
  the key: the field lost focus and the name was discarded. A rename from the
  context menu did not select the card, so it seemed to work.
- **A terminal card that is about to get the keys back counts as active
  content (2026-11-19).** Hiding the window (`CanvasBoardResources.pause`)
  ends content focus; `board.contentFocusToRestore` holds the terminal card
  until the window shows again, and both `boardTakesKeys` and
  `CanvasToolKeyHandler.keysActive` read it through
  `CanvasContentFocusRestore.contentHoldsKeys`. See
  [`ensemble-terminal-focus-restore.md`](ensemble-terminal-focus-restore.md).
- **A popover shown from a view under the board is part of the board's key
  path (2026-11-29).** The link label editor is a `.popover` anchored in
  `CanvasEdgeOverlay.popoverAnchors`, so keys typed in it also reached the
  board's `.onKeyPress` handlers: `t` added a terminal and Space started a pan.
  `CanvasInlineRename.boardTakesKeys` now takes `isEditingLinkLabel`
  (`board.labelEditorConnectionID != nil`), `CanvasToolKeyHandler.keysActive`
  is false while that ID is set, and "Delete Link" (⌘Delete) is disabled. Rule:
  any new text input hosted from a view inside the board must set a board flag
  that both gates read. Tests: `Tests/RafuAppTests/Canvas/CanvasInlineRenameTests.swift`.
  Hand check (pending): type "cat dog" in a new link label.
- **The paused-links notice stacks below the tool palette.** Both are
  top-centre overlays on the board, so they are one `VStack`
  (`WorkspaceCanvasView.boardTopOverlay`: palette, then notice, 8 pt apart, 10
  pt from the top). `CanvasToolPalette` no longer pads or frames itself. The
  list view has no palette and keeps its own notice at the top.

### Pointer ownership, focus ring, and file drops (round 2, code-read only)

- **One pan owner.** The grid's drag gesture is masked `.all` without Space and
  `.subviews` with Space (or Hand); the board's high-priority drag uses the opposite
  masks. Exactly one pan/marquee gesture is enabled at a time. A new
  `startLocation` resets stale pan state, because SwiftUI may not call
  `onEnded` when a mask flips mid-drag.
- **Empty-board pan.** The dot grid reads `board.viewport` in `body` and passes
  values into the `Canvas` renderer. A viewport read only inside the renderer
  is outside Observation tracking, so an empty board (no card reads the
  viewport) never redrew while its viewport changed.
- **No system focus ring.** The board is `.focusable()` for its keys and
  `.focusEffectDisabled()`; the system ring outlined the whole board and could
  spill over the sidebar. Cards keep their own gold content-focus stroke.
- **`CanvasScrollBridge` takes no mouse events** (`hitTest` is nil). It
  handles scroll/zoom through a local monitor and is also the board's AppKit
  drop destination (`CanvasBoardDropTarget`) for the private editor drag type
  and file URLs. AppKit routes a drag to a registered `NSView` under the
  pointer; editors of the same group stay mounted (hidden) below the Canvas
  overlay, and SwiftUI `.onDrop` did not receive drags over AppKit subtrees
  (see `drag-and-drop-custom-uttype.md`, "AppKit subtree dead zone"). Both the
  SwiftUI delegate and the bridge use `CanvasFileDrop`. (Until 2026-10-19 tab
  payloads were rejected on both paths and only `.file` was accepted from an
  editor drag. The board now owns every drag; see "Board drops" below.)
- **Dropped content.** Folders are skipped without an error; raster image
  extensions become image cards; files outside the workspace still reject
  the whole batch.
- 2026-10-18 update (code-read only): the UI says "Ensemble" for the board. A
  frame is created from a selection with the shortcut Control-Command-G
  (`CanvasDiagramMenus.swift`, "Convert Selection to Frame"). Whiteboard tool
  keys (V H R O D A L P X M I, Text on X because T adds a terminal) and the
  `CanvasScrollBridge` `focusRingType = .none` setting are confirmed in code
  (`Canvas/Whiteboard/CanvasWhiteboardTool.swift` `key`,
  `Canvas/Adapters/CanvasScrollBridge.swift` lines 82 and 87).
- Mac checks still required: plain drag pans an empty board; Shift-drag
  marquee; Space-drag over a card; Files-tree and Finder drops with and
  without open documents in the group; a tab dragged over a Canvas tab still
  splits.

### Board drops (2026-10-19)

Replaces the earlier "file drops" description. Verified by build, lint, and
tests on main (macOS 27.0.1 (26A434); Apple Swift 6.4 (swiftlang-6.4.0.34.1)):
parallel 250 + 2522 tests passed, `--no-parallel` 250 + 2522 passed,
`./script/build_and_run.sh --verify` exit 0. Real mouse drags were NOT driven
by UI automation; the manual checks listed below are still open. (The
`CanvasScrollBridge.swift` header comment still says "File drops" for this
section.)

- **Cause of "cannot drag a History chat or a terminal tab onto the board".**
  The History row had only a `.contextMenu`, so no drag was ever built. The
  board accepted only `.rafuEditorDrag` (files) and `.fileURL`, and refused
  `.tab` payloads in both the SwiftUI delegate and the AppKit
  `CanvasScrollBridge`.
- **The board owns every drag over a visible board.** Both halves decode into
  one `CanvasBoardDropContent` (`.files`, `.agentSession`, `.tab`) and share
  the `CanvasFileDrop` policy, so a drop is handled once whichever half AppKit
  picks. Type priority: `rafuEnsembleDrag` > `rafuEditorDrag` > `fileURL`. The
  proposal is an explicit `.copy`.
- **Agent History row.** `CanvasBoardDragPayload.agentSession(provider,
  sessionID)` carries ids only (no title, path, or transcript), decodes at most
  16 KB, and rejects an id that `AgentHistoryResumeCommand.arguments(for:)`
  refuses. Drop creates the normal resume card at the drop point
  (`CanvasBoardDropGeometry.boardPoint`). The summary is looked up in
  `AgentHistoryStore.shared`, so a row dragged from another window works.
  Existing rules apply: folder rules, full board refusal.
- **Terminal Group tab.** A one-pane Terminal Group tab dropped in the CENTRE
  zone calls `moveTerminalGroupToEnsemble`, which moves the LIVE terminal (no
  restart). The tab leaves the editor, the group is parked, and the card takes
  the ADR 0025 presentation lease. **Superseded 2026-10-19 — see "Board drop
  previews, labels, and undo" below: undo now restores the tab in its source
  editor group, and the process keeps running.** Refusals,
  each with a message on the board: more than one pane; already on a board;
  board full; tab from another window. A drop in an EDGE band, or of a
  non-terminal tab, is forwarded to `handleEditorTabDrop` on the editor group
  that shows the board, so splitting still works under a visible board.
- **Menu path.** "Move to Ensemble" in the Terminal Group tab context menu
  (`moveTerminalGroupToCurrentEnsemble`).
- **Possible older bug, unverified.** Since commit bc795ec the bridge
  registers `rafuEditorDrag`, so it may have swallowed tab drags over a visible
  board and broken edge-split. The forward-to-group rule above is meant to fix
  that, but only a manual drag can confirm it.
- **Never route a drop with the cached `activeEditorDrag`.** A cancelled drag
  can leave it stale. Decode the incoming provider at drop time. The cache is
  only a `validateDrop` hint.
- Dead code `addCanvasTerminal` was removed.
- Manual checks still required: drag a History row onto an empty and a busy
  board, from a second window, and onto a full board; drag a one-pane terminal
  tab to the centre; drag it to an edge (must split); drag a two-pane group
  (refusal message); undo after a move; drag a file tab onto the board.

### Agent status on the board (2026-10-19)

Commit 9c6c095. An agent terminal card carries a header pill with its status
word, and the board bar `CanvasAgentSummaryBar` rolls the board up as
"N agents · N working", with an amber "N needs you" and a red "N failed" that
open jump menus routing through `focusCanvasCard`. Shell-only terminal cards
show none of this. The seven states, their precedence, and the deliberate
refusals (no cost, no sub-agent count, no tab badge) are
[ADR 0029](../decisions/0029-agent-status-vocabulary.md); the engineering
nuances are in
[`agent-hooks-and-now-playing.md`](agent-hooks-and-now-playing.md), "Agent
card status vocabulary". Counts never carry meaning by colour alone — the word
is always present.

### Board drop previews, labels, and undo (2026-10-19)

Commits 3380c53 (fixes), 5860a98, 2debd37, 5c72b84 (previews). Verified on
`main` at ba00643 (Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1
(26A434)): format lint clean; build with 0 warnings, test targets included;
parallel suite 250 + 2631 tests passed; `--no-parallel` (CI mode) 250 + 2631
passed; `./script/build_and_run.sh --verify` launched Rafu Lightning. Real
mouse drags were not driven by UI automation; the manual checks below are
open. (The stale "File drops" wording in `CanvasScrollBridge.swift`'s header
comment was corrected on 2026-11-06; see the next section.)

**Preview contract.** The board's drop contract widened from a boolean
`targeted` to `update(CanvasDropPreview?)` plus a preview closure. A pure
`CanvasDropPreview` and `CanvasDropAction.resolve` decide what the preview
says, using the same `decide`/geometry rules as the drop itself, so the
preview cannot promise an outcome the drop refuses. The board then shows a
projected ghost card, an edge band, or a whole-board highlight, with a label
capsule. `CanvasBoardDropGeometry.defaultRect` / `defaultSize` are shared with
`CanvasBoardState.add`, so the ghost sits exactly where the card lands.

**Hover fidelity differs by path, deliberately.** On the AppKit
`CanvasScrollBridge` path the preview is exact, because `NSPasteboard` can be
decoded synchronously. On the SwiftUI delegate path there is no synchronous
decode, so the preview uses type presence plus same-window hints
(`activeEditorDrag`, the new `activeEnsembleDragHint`). The resulting labels
are generic for a cross-window drag but never wrong. **Hover must not decode
the provider on the SwiftUI path** — see
[`drag-and-drop-custom-uttype.md`](drag-and-drop-custom-uttype.md).

**New payload.** Terminals-panel group rows now drag
`CanvasBoardDragPayload.terminalGroup(id:)` on the private ensemble-drag type,
handled by `dropTerminalGroupOnCanvas`. This is what lets a **parked** group be
dragged: a parked group has no tab id, so the `.tab` payload could not name it.

**Undo restores the tab.** User decision 2026-10-19, recorded as Amendment 2 of
[ADR 0025](../decisions/0025-workspace-canvas-and-app-previews.md): undo after
moving a terminal onto a board restores the tab in its source editor group — or
the focused group if that group is gone — and the process keeps running; redo
re-parks it. Mechanism: `CanvasBoardState.undoRedoObserver`, one per board,
attached lazily by `WorkspaceSession`, plus a session-only
`movedTerminalCardSourceGroups` map that is never persisted (so after a
relaunch undo falls back to the focused group). VoiceOver announces the move
and the undo.

**Placement labels, and why they are ordered.** The Ctrl-Tab switcher's
placement text follows one precedence: canvas-owned ("On an Ensemble") beats
not-running, which beats "Hidden · Running". The Terminals list uses "On an
Ensemble" for the same state. An orphaned card — the group is gone after a
reopen — shows "No terminal yet" and a "Start Terminal Here" action;
`startTerminalHere` keeps the card's id and rect and starts no process.

**"Terminal view is not attached" on a stopped card** was a decision-order
bug: lease ownership was checked before running state. The order is now a pure
`CanvasTerminalCardBlock.decide(isRunning:ownsLease:)`, and "Show Terminal"
focuses (acquire + reveal) instead of taking the lease only.

Open manual checks: a real-mouse drag of each source onto each target; the
source ghost clears on drop and on Escape; undo and redo of a move; every
placement label; the orphaned-card path after a reopen.

### Drop preview ownership, board notices, and outside images (2026-11-06)

Applies to `CanvasBoardState`, `CanvasFileDropDelegate`, `CanvasScrollBridge`,
`WorkspaceCanvasView`, `WorkspaceCanvasActions.addCanvasDroppedFiles`, and
`CanvasAssetImport.swift`. Last verified: Apple Swift 6.4.2
(swiftlang-6.4.2.1.9), macOS 27.0.1 (26A434), by build and the parallel suite.
Real mouse drags were not driven; the manual checks below are open.

The user saw the dashed drop outline stay on the board after dropping a
History chat and after dropping 11 Desktop screenshots, and the screenshots
showed "Choose a file inside this workspace." inside the save-failure banner.

**One owner for the hover preview.** The preview was a `@State` in the board
view, written by two drop halves (the SwiftUI `.onDrop` delegate and the
AppKit `CanvasScrollBridge.Host`), and cleared only by the half that got the
exit or the drop. Other drag destinations sit under the board (card text
views, the editor group's `.onDrop`, opacity-0 editor `NSTextView`s;
`allowsHitTesting(false)` does not stop AppKit drag routing), so a session
could end without either half hearing it. The preview is now
`CanvasBoardState.dropPreview` (view state, never saved). Both halves write it
through `updateDropPreview`, and `clearDropPreview()` (idempotent) runs on:
`dropExited`, `validateDrop` returning false, `performDrop`, `draggingExited`,
`prepareForDragOperation` returning false, `performDragOperation`,
`concludeDragOperation`, the new `draggingEnded` (AppKit sends it to every
destination the session visited, also when the drop lands elsewhere or Escape
cancels), every `CanvasFileDrop.perform`, `dropAgentSessionOnCanvas`,
`dropTerminalGroupOnCanvas`, `dropEditorTabOnCanvas`, the start of
`addCanvasDroppedFiles`, every successful board edit, the board view's
`onDisappear`, and `NSApplication.didBecomeActiveNotification`. A last safety
net in the view, `CanvasDropPreviewWatchdog`, checks every 0.5 s while a
preview shows and clears it once the primary mouse button is up: no mouse
drag runs without it. (A VoiceOver drag holds no button; its preview can
flicker, but the drop still works.)

**Notice versus save failure.** `errorMessage` was one string for every
failure, and its only renderer was the save-failure banner (Save Again, Save
Copy, Reload). It is split: `saveFailureMessage` is written only by the
store's save, reload and Save Copy paths and by `saveCanvasCopy`; every other
message is a `CanvasBoardNotice` (message, info or warn tone, one optional
action) shown by `CanvasBoardNoticeView` as a capsule under the tool palette.
A new notice replaces the old one. A click, its close button, Escape on the
board, the next successful edit or undo, or 8 s dismisses it. VoiceOver
announces it once. `CanvasBoardState.errorMessage` remains only as a routing
shim for files another workstream owned at the time (`CanvasToolPalette.swift`,
`CanvasWhiteboardCardFace.swift`); writing it shows a warn notice.
`CanvasBoardNoticeTests.saveFailureWriters` lists those files and fails on any
new writer.

**Outside images are copied in with consent** (ADR 0025, Amendment 4). A card
never references a path outside the workspace root. `CanvasAssetImportPlan`
classifies a drop off the main actor (symlinks resolved): a regular file
inside is referenced in place; a folder inside is ignored; a raster image
outside (`CanvasDroppedFileKind.imageExtensions`) is copied; anything else
outside, folders included, refuses the whole batch with a notice that names
the file. Copies go to `<root>/.rafu/ensemble-assets/<board-slug>/` (the
per-workspace `ensembleAssetFolder` value in `CanvasAssetImportPreferences`
replaces the parent; there is no settings UI for it yet). A sheet asks first
("Copy 11 images into …?", Copy / Cancel, "Always copy without asking in this
workspace", remembered per workspace root in `UserDefaults`). The copier is
`@concurrent`, reads each file through an `O_NOFOLLOW` descriptor with a
16 MiB cap checked by `fstat` before any read, writes a temporary file in the
target folder and renames it with `renamex_np(RENAME_EXCL)`, so it never
overwrites (collisions become `name-2.png`, `name-3.png`) and a reader never
sees half an image. A batch is all or nothing: on failure the files it wrote
are removed. The target folder must resolve inside the root, also through
existing symlinks. Rafu never edits `.gitignore`.

**Hover labels agree with the outcome.** `CanvasDropAction.Context.rootPath`
lets the preview classify files lexically (no file-system call on the main
actor): outside images read "Copy and add 11 image cards" (accept tone);
an outside non-image reads "Needs a file inside this workspace" (warn tone;
the drop is still accepted so the notice can explain). Placeholder hover
files (`CanvasDropAction.unknownFileURL`) and Files-list drags are never
classified as outside. A workspace root reached through a symlink can make
the hover label say "Copy" for a file that the drop then references in place.

**Where a card lands.** One dropped file is now centred on the drop point
with `CanvasBoardDropGeometry.defaultRect`, exactly the ghost's rect (it used
to put its top-left corner there). A batch still cascades from the drop point.
A History chat already used `defaultRect`; the "card below the ghost" report
was the stale ghost.

**Image decode memory (E-fix 3).** `CanvasPreviewLoader.decodeImage` no longer
reads up to 16 MiB into a `Data` and then draws a second bitmap. It checks
the size on a no-follow descriptor, decodes the thumbnail with
`CGImageSourceCreateWithURL`, and returns ImageIO's thumbnail. Only an image
deeper than 32 bits per pixel is redrawn into 8-bit sRGB, so
`CanvasImagePool`'s 4-bytes-per-pixel budget stays true.

Not changed: `setViewport` still marks a board dirty on every pan or zoom.
Since UX Round C the tab shows no dirty dot; a saved tick shows only after a
save that changed cards, links or the name (below).

Verification: `swift test --filter CanvasBoardNoticeTests`,
`--filter CanvasAssetImportTests`, `--filter CanvasDropPreviewOutsideTests`,
then `./script/test.sh`. Open manual checks: drag a History chat onto a board
(the outline clears, the card lands on the ghost); drag 11 Desktop PNGs (the
sheet asks, Copy adds 11 image cards and an info notice); "Always copy" skips
the sheet next time; drop a Desktop `.txt` (a warn notice, no save banner);
press Escape mid-drag; drag out of the window and release elsewhere; drag a
workspace image; repeat in a second window; VoiceOver reads the notice.

### Drop placement avoids existing cards (2026-11-06)

Applies to `CanvasBoardDropGeometry` (`CanvasBoardDragPayload.swift`),
`CanvasDropAction.Context.occupied`, `CanvasBoardState.add(center:)`, and
`WorkspaceSession.placeCanvasDroppedFiles`. Last verified: Apple Swift 6.4.2,
macOS 27.0.1, by build and the parallel suite. Real mouse drags were not
driven; the manual checks below are open.

The user saw the "Resume chat in a new terminal" ghost sit on top of an agent
terminal card, and the dropped card land overlapping it.

**One placement rule.** A card dropped at a board point (History chat, file,
image, Terminals-panel row, one-pane terminal tab) lands on
`CanvasBoardDropGeometry.freeRect(for:centeredAt:avoiding:)`. It returns the
centred `defaultRect` when that keeps `placementGap` (16 board units) clear of
every obstacle. Otherwise it walks square rings of Chebyshev radius 1 to 24
around the drop point, 40 board units per step, and returns the nearest free
position of the first ring that has one (strictly nearer wins; the first found
breaks ties). When no ring has a free position, it returns the original
`defaultRect`. The function is pure, `nonisolated`, and allocates nothing: at
most 2,400 positions against at most `CanvasLimits.cards` (100) rects.

**The ghost uses the same function.** `CanvasDropAction.Context.occupied`
carries `CanvasBoardDropGeometry.obstacles(in: board.cards)`; the ghost is
drawn at `freeRect` with it, and the drop uses the same call with the board's
cards at that moment. So ghost and result match, unless the board changed
between the hover and the drop (an outside image waits for the copy sheet).
The hover builds one small `[CanvasRect]` per tick; there is no other
per-tick allocation.

**What is an obstacle.** Every card except `.frame`, `.shape`, and `.stroke`.
A frame holds other cards, and shapes and strokes are drawing marks, so a card
may land on them.

**Not changed.** `add(center:)` applies `freeRect` only when the caller passes
an explicit centre (a drop). The Add menu's `creationCenter`, the toolbar add,
and the centre-of-view cascade keep their exact position. A batch of files
still cascades from the drop point and its ghost is the whole-board highlight.
(Superseded 2026-11-07 by UX Round A: a batch lands in a grid from
`batchRects`, whose anchor is this `freeRect`, and draws one ghost per file.)

Verification: `swift test --filter CanvasDropPlacementTests`. Manual checks:
drag a History chat onto an agent terminal card (the ghost moves beside it and
the card lands there); drop a file onto a card; drop on empty space (no
change); drop on a frame (no change).

### Shell choice and card navigation (2026-10-19)

Verified on `main` by lint, build, and the full suite in both modes
(Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434)): parallel
250 + 2545 tests passed, `--no-parallel` 250 + 2545 passed,
`./script/build_and_run.sh --verify` passed. Keys were not driven by UI
automation; the manual checks at the end are still open.

The user asked to choose the shell when adding an Ensemble terminal, to give
each shell its own shortcut, and for shortcuts to move between cards.

**Add surfaces.** `CanvasAddItem` (`CanvasAddMenu.swift`) lists the card kinds
plus one row per discovered shell, but only when the machine has two or more
shells. Titles come from `TerminalNaming.shellMenuTitle`. The Add popover's
type-ahead covers the shell rows as well ("fish" finds the fish row; "term"
matches both the terminal kind and the shell rows). The same shells appear as a
"Terminal with Shell" submenu in the board menu, the board's pull-down, and
Ensemble > Add to Ensemble, and as palette commands
"Ensemble: Add Terminal — <shell>". A card created with a chosen shell shows
the shell basename in its not-running block instead of "Default shell", because
the profile now stores the concrete approved path even when no shell was passed.

**New keys.**

- `Control-Option-1` … `Control-Option-9`: add a Terminal with the shell at
  that position in the catalog (1 is the default shell). With only one shell,
  `Control-Option-1` is plain Add Terminal.
- `Control-Command-Left/Right/Up/Down`: Focus Card Left/Right/Up/Down.
- `Control-Command-]` / `Control-Command-[`: Focus Next/Previous Card, in the
  existing reading order, wrapping.
- `Command-1` … `Command-9` are deliberately left free for future tab
  selection.

Shortcut data lives in `CanvasNavigationShortcuts.swift`, the items in
`CanvasCommands.swift`.

**Gating rule: declare an Ensemble key equivalent only inside the
board-and-session block.** A menu key equivalent is consumed app-wide before
the first responder reaches it (`RafuAppCommands.swift:303-308`), so a
permanently installed Ensemble key would be lost to every embedded shell. Every
new key is declared inside `CanvasCommands`' existing
`if let board, let session { … }` block, so the menu item *and* its key
equivalent exist only while an Ensemble board is the selected tab. This
existence gating was chosen over the optional
`.keyboardShortcut(KeyboardShortcut?)` overload because it is the file's proven
idiom. Follow it for any further Ensemble key.

**Shared-key nuance (one open question).** `Control-Command-arrow` is also
"Focus Terminal Pane" in `RafuAppCommands` (lines 468-483). On a board the card
items are `.disabled` whenever pane focus in the same direction is enabled.
Pane focus is never enabled on a board, because an Ensemble terminal card
always has exactly one pane (splits are refused on a board, and
`moveTerminalGroupToEnsemble` accepts a one-pane group only). **UNVERIFIED:**
that AppKit routes `Control-Command-arrow` to the enabled card item when a
disabled pane item with the same key equivalent exists in an earlier menu. This
needs a check on a Mac by hand.

**Ordering is geometry, not creation or z-order.** Direction keys compare card
centres and prefer a target that overlaps on the other axis; there is no wrap.
Creation order is invisible to the user and z-order changes with Bring to
Front, so neither can order navigation.

**Focus rule.** `focusCanvasCard(_:in:)`
(`Canvas/Integration/CanvasBoardNavigation.swift`) always reveals the target
card. A terminal card is entered through `board.focus`, and
`CanvasTerminalCard`'s `onChange(of: active)` is what makes SwiftTerm the first
responder — that step is not duplicated. Any other card kind is only selected,
so arrowing onto a note does not enter Edit mode. `focusedCardID` is updated so
repeated direction keys continue from the current card (`leaveContent` never
clears `focusedCardID`). Navigation is silent when there is no target.

**Deferred on purpose:** a shell parameter on the MCP `terminal_create` tool
(it is a consent surface; ADR 0021 and ADR 0025), per-shell shortcuts for
editor Terminal Groups, and numbered card focus.

Tests: `CanvasAddItemTests`, `CanvasBoardNavigationTests`,
`CanvasNavigationShortcutsTests`, `WorkspaceSessionShellLaunchProfileTests`,
and extended `CanvasLayoutMathTests`.

Manual checks still open: the shell submenu and the `Control-Option` keys on a
Mac with two or more shells; `Control-Option-2` inside an editor Terminal Group
reaching the shell instead of the board; `Control-Command` arrows and
`Control-Command-]`/`[` moving focus from inside a terminal card; arrowing onto
a note not entering Edit mode; save and reopen keeping the shell name;
VoiceOver labels on the new items.

### Hand tool and palette layering (2026-10-20)

Applies to `WorkspaceCanvasView`, `CanvasToolPalette`,
`CanvasWhiteboardCreationLayer` and `CanvasWhiteboardTool.swift`
(`CanvasBoardPanRouting`, `CanvasBoardPan`). Last verified: Apple Swift 6.4,
macOS 27.0.1, arm64, headless only (no live Lightning run).

- **Hand is Space-drag, latched.** `CanvasBoardPanRouting.panOverridesCards`
  is true while Space is down or the tool is Hand. Both pan masks read it, so
  the board's high-priority background pan takes a drag over cards, and a
  click (no movement) still reaches card chrome. Shift-drag does not start a
  marquee in Hand. The creation layer is inert for Select, Hand and Image
  (`drawsOnBoard`); Hand used to lay a full-board `DragGesture(minimumDistance:
  0)` over every card, with a `panStart` that only `onEnded` cleared.
- **The palette is outside every board gesture.** `boardTopOverlay` is an
  `.overlay(alignment: .top)` applied after `.highPriorityGesture` and the
  magnify gesture and before `.focusable()`, not a `boardLayers` ZStack child.
  A palette click that moves 5 pt in Hand selects the tool and does not pan.
  **Since UX Round C the palette reads no keys.** The board installs
  `CanvasToolKeyMonitor` in `boardChrome`, before `.focusable()`, gated by
  `CanvasToolKeyHandler.keysActive(boardFocused: boardHasKeyboardFocus, …)`:
  the board's own `@FocusState`, not `@Environment(\.isFocused)`, which a
  palette hosted in the bar (outside `.focusable()`) cannot see. A wide bar
  hosts the palette (`CanvasBarLayout`, 980 pt); the bar is a sibling of
  `boardSurface`, so the hosted palette is also outside every board gesture.
- **Choosing a tool returns the keys to the board.** `choose` calls
  `board.backToBoard()` when content is active, then `focusBoard()`. Before,
  with a terminal or note active, Escape and V reached the card, and Hand could
  not be left from the keyboard. A Hand pan that starts over a card also
  focuses the board.
- **A cancelled drag ends the pan.** Each background-drag attachment has its
  own `@GestureState` (`gridDragIsLive`, `boardDragIsLive`); SwiftUI resets
  them on end and on cancel. When neither is live, `endBackgroundDrag()` runs,
  so `pan.isPanning` and the grab pointer cannot stay stuck when `onEnded` is
  skipped. Two states, not one shared state: a Space mask flip hands a live
  drag from one attachment to the other, and one shared state could reset
  mid-drag and restart the pan (code-read, not observed). The board-wide pointer is
  `grabIdle`/`grabActive` only in Hand.
- **Root cause status.** The reported freeze (Hand selected; palette, Select
  and keys do not respond; the process idle in its run loop) was NOT
  reproduced headlessly. In an `NSHostingView` harness, palette clicks worked
  in Hand before the fix too. The fix removes the Hand-only full-board
  zero-distance gesture and fixes the proven keyboard defect. Confirm on a Mac:
  Hand, pan over a live terminal card, then click Select, press Escape, press V.

Headless gesture diagnostics: an `NSHostingView` in an offscreen borderless
`NSWindow` takes synthetic `NSEvent.mouseEvent` events through
`window.sendEvent(_:)`, and `RunLoop.main.run(until:)` lets SwiftUI update, so
SwiftUI gestures can be driven from a test without moving the pointer. Do not
override `canBecomeKey` there: the test process cannot activate, so AppKit
treats every press as a first click and swallows it for views that refuse
first mouse (the Hand pan did not move). Keyboard paths that check
`window.isKeyWindow` cannot be driven this way. Do not commit such a harness;
it needs a run-loop wait.

Verification: `swift test --filter CanvasHandToolTests`.

### Marquee selection (2026-12-26)

Applies to `WorkspaceCanvasView.backgroundDrag`, `CanvasMarquee`,
`CanvasMarqueeDrag`, `CanvasMarqueeLayer`, `CanvasSelectHint` and
`CanvasBoardState.selectByMarquee`. Last verified: macOS 27.3, headless build
and tests only; no live pointer run.

- **A plain drag pans; Shift-drag selects.** The user kept this on 2026-12-26
  after a report that "click and drag does not select". Do not swap them.
- **The hint.** A plain mouse pan of 24 pt or more with the pointer tool, on a
  board with cards, shows "Hold ⇧ and drag to select" at the bottom of the
  board until 1.5 s after the drag. Not for Hand, Space, scroll, pinch or a
  finger. It stops for good after one Shift-drag that selected something, or
  after three shows (`canvasSelectHintShown`, `canvasSelectHintLearned` in
  UserDefaults). It takes no hit and VoiceOver skips it.
- **The marquee selects what it touches**, live, and replaces the selection. A
  frame counts as any card: a marquee that covers a part of it selects the
  frame, and a move of the frame carries its members. A Shift-drag that starts
  on a frame's empty area moves the frame; it draws no marquee.
- **Links.** A link is selected where its visible curve is touched. A part
  under a card does not count, and neither does a link that Show Links hides.
- **The board takes the keys when the marquee starts** (`backToBoard`, then
  focus now and on the next turn). Before, a terminal, web page or note that
  had the keys kept them, so Delete went into it.
- **Delete** removes the selected cards, their links and the marquee's links in
  one undo step, through `closeSelectedCanvasNodes` and its confirmation.
- **Protection.** `marqueeConnectionIDs` is written only by `selectByMarquee`.
  Every other selection write (a click, Select All, each agent tool) clears
  it, so Delete never removes a link the user did not select.
- **Cost.** `interaction.marquee` changes on each move and only
  `CanvasMarqueeLayer` reads it. The link paths are built once per marquee and
  again only when `changeStamp` moves. The selection is written on a change.

Verification: `swift test --filter 'CanvasMarqueeTests|CanvasSelectHintTests'`.

### Board key map (2026-11-06)

Applies to `CanvasBoardKeyMap`, `CanvasToolKeyMonitor`, `CanvasToolPalette`,
`CanvasAddPopover` and `CanvasCommands`. Last verified: Swift 6.2 language
mode, macOS 27, headless build and tests only.

- One table, `CanvasBoardKeyMap`: tools V H R O D A L P X M I, Add N T F I W,
  Icon Library / Service Icon S, Convert Selection to Frame G. Image tool and
  Add Image share I (same action). Free: B C E J K Q U Y Z.
  `duplicateKeys()` must stay empty (`CanvasBoardKeyMapTests`).
- The letters show as a 9 pt badge at the bottom-right of each tool button,
  as a key hint at the top-right of each Add tile, in tooltips ("Rectangle
  (R)") and in VoiceOver hints ("Shortcut R"). The Ensemble Shortcuts sheet
  reads the same table.
- **Single-letter keys never become menu key equivalents.** A menu equivalent
  with no modifiers runs before a text field sees the key, so "r" in a note
  would pick the Rectangle tool. Ensemble ▸ Tools has plain titles. A source
  scan fails on `keyboardShortcut("<letter>", modifiers: [])`.
- The local monitor acts only with the board focused, no card content active,
  no rename, no sheet, its own key window, and a first responder that is not
  text input (`NSText` or any `NSTextInputClient`, which includes terminals).
  `NSHostingView` itself is not an `NSTextInputClient` (checked with a
  compiled probe), so the focused board still passes.
- N and T stay in `WorkspaceCanvasView.boardKeys`; the monitor lets them pass
  (`boardHandledAddKinds`), so each runs once.

Verification: `swift test --filter CanvasBoardKeyMapTests`.

### Z-order is array order

Stacking order is `board.cards` array order: the last card is on top.
Bring-to-front is an array reorder, not a separate z-index. It is **skipped**
for clicks inside native terminal or web bodies so that the first responder is
not stolen from them. Any new card type that hosts a native responder must
follow the same skip.

### Snapping and haptics

- `CanvasSnapper` computes snapping and guides while moving and resizing.
- Haptics use a throttled `.alignment` pattern (`RafuHaptics`), gated by the
  `canvasHapticsEnabled` user default (default on, toggle in Settings ▸ Ensemble).
- Apple documentation says haptics are for user-initiated events and work on
  Force Touch trackpads. SwiftUI `sensoryFeedback` supports `.alignment` on
  macOS and `.levelChange` on macOS only. `.success`, `.error`, `.impact` and
  `.selection` are iOS and watchOS only. Therefore there is **no** success or
  failure haptic on the Mac, and **no** haptic for incoming agent messages.
- PTY resize happens once, on mouse-up, not during the drag.

### Zoom faces

`CanvasZoomFace` chooses how much of a card is drawn at the current zoom.

- Zoom never resizes a PTY. Only an explicit card resize does.
- Terminal and web cards **unmount** below 50% zoom and show a face instead.
  Web cards carry an explicit Load control. Exception (2026-11-15): a terminal
  that is content-active stays live down to 25 % (`CanvasTerminalLiveRule`:
  live when scale >= 0.5, or when content-active and scale >= 0.25). A terminal
  card that unmounts keeps its presentation lease; see
  [`ensemble-agent-terminal-tools.md`](ensemble-agent-terminal-tools.md)
  section 9.
- Notes also use zoom faces.

### Edge layering and geometry

- **Superseded 2026-10-20** (see "2026-10-20: every edge draws below every
  card" below): every part of an edge now draws in `CanvasEdgeLayer`, below
  the cards. The original split, kept for history: `CanvasEdgeLayer` drew
  edges **below** cards, and `CanvasEdgeOverlay` drew **above** cards the
  arrowheads and port stubs of every edge, the hovered or selected edge with
  its accent halo and draggable end handles, the connection drag preview with
  target and snap feedback, and the label / "Connect to new…" popovers.
  `CanvasConnectionPorts` provides the connection ports.
- `CanvasEdgeGeometry` rules: edges leave from the facing sides of the two
  cards; endpoints on one side spread 8 pt apart; Bezier control distance is
  `clamp(0.4 * d, 24, 160)`; one pass bends the curve; hit test tolerance is
  6 pt; level of detail follows zoom tiers; a drag snaps to a port within 24 pt.
- Bezier math uses `Double` locals. Mixed `Double` and `CGFloat` expressions
  measured slow in `-warn-long-expression-type-checking` (2.8 s and 5.5 s) and
  were rewritten.
- Default labels "Related to" and "Session link" are treated as unlabelled.

### Link states and activity dots

States are Live, Paused, Disconnected(reason), Failed(reason); see
[`canvas-live-sessions.md`](canvas-live-sessions.md). `CanvasLinkStatusItem`
shows them. The message-activity dot is driven by a `TimelineView` that exists
**only while a link is active**, so an idle board has no per-frame work. With
Reduce Motion on, the badge pulses instead of animating the dot. State is never
carried by color alone.

**Link reason `tools_not_connected` (2026-11-30).** A Disconnected link whose
terminal runs Antigravity while Rafu's tool entry is not connected (or names
another copy of Rafu) has the reason `tools_not_connected` (`CanvasLinkState`;
`linkReason` in `list_connections`; message "Antigravity runs here without
Rafu's tools. Connect them in Agents, then start agy again."). `notConnected`
turns into `toolsNotConnected` only when the cached tool-entry state says
not connected or stale; an unknown state keeps `notConnected` (no false reason).
The other reasons are `agent_not_running`, `session_ended`,
`conversation_changed` and `connection_lost`. Agents must not retry or restart
the terminal for it. Last verified: macOS 26 / Swift 6.2, source read; no test
counts in the handoff (the test is `CanvasBridgePeerLinkReasonTests`). Details:
[`agents-pane-and-connect.md`](agents-pane-and-connect.md).

**One start list for agent nodes (2026-11-30).** The Add palette's Agents
section, the menu bar Ensemble ▸ Add to Ensemble ▸ Agent, the command palette
and the Agents pane use one list, `CanvasAgentStartCatalog` (Default, then each
profile, for each ready kind). `addAgentNode(center:)` puts the node at an exact
board point; `dropAt:` is a drop and lands on the nearest free spot with the
set-down ring. A dragged Agents row carries `agentStart(kind:profile:)` with ids
only. See [`agents-pane-and-connect.md`](agents-pane-and-connect.md).
Since 2026-12-07 the list also holds one entry for each ready agent with no
accounts, and such a row drags as `rosterAgentStart(cli:)`.

### Notes: Read and Edit modes

- **Read mode** renders Markdown through MarkdownUI one top-level block at a
  time (`RafuNoteMarkdownStyling.swift`). Task checkboxes toggle through the
  TextKit buffer, so undo stays intact.
- **Edit mode** uses SF Pro with incremental syntax styling (`CanvasNoteSyntax`),
  formatting commands (`CanvasNoteFormatCommand`) and a Format menu. Cmd-B and
  Shift-Cmd-L conflict with app commands and are handled by a key monitor only
  while a note is being edited.
- **Links:** workspace files open in Rafu; `http`, `https` and `mailto` open in
  the system; every other scheme is ignored. Images load only from workspace
  files.
- **Known limits (MarkdownUI):** Cmd-C in Read mode copies rendered text, so a
  "Copy Note as Markdown" context item exists; links show no hover underline;
  inline code has no corner radius.

### Known skipped items

Not implemented, with the stated reason:

- Stop for a running terminal (no safe API).
- Image pixel size in the image card.
- Selection in the file excerpt card (excerpt is 40 lines or 8 KiB).
- A "last command" summary on terminal cards.
- A board-focus VoiceOver hint.
- Real arrow-key menu shortcuts (titles show hints instead).
- "Show Message Log..." (no message log exists).

## 2026-10-20: one Add palette, no List mode, no ⋯ overflow

Verified on `main` at 716370a (Apple Swift 6.4 (swiftlang-6.4.0.34.1),
macOS 27.0.1 (26A434)). This supersedes the List-mode and overflow-menu
statements above.

### List mode is gone

The board has one presentation. `⌃⌘1` and `⌃⌘2` are **freed** — do not treat
them as taken. The accessible path that List mode used to serve is now a
VoiceOver **"Cards" rotor** built with `accessibilityRotorEntry`; its `prepare:`
closure selects the card **and** reveals it, which is required because a rotor
destination off-viewport is otherwise unreachable.

### One Add palette

`CanvasAddPopover` is the single add surface, reached three ways: the bar's `+`
(which passes `boardPoint: nil`), a double-click on empty board (which passes
the point), and type-ahead. It presents a `LazyVGrid` of tiles including a
Service Icon tile, plus shell chips carrying their `⌃⌥n` hints. Navigation is a
pure value type, `CanvasAddPaletteNavigation`, so key handling is testable
without a board.

### The ⋯ overflow menu is retired

Its contents were redistributed rather than dropped: Export is its own button,
the link controls moved into the link popover as a `RafuSegmentedPicker`,
**Select All Cards** moved to the menu bar, and the Icon Library is reached
through the palette.

### Card title: one `Text`, with a separate `▾` menu

The title is a single `Text` with a `TabClickIntent` double-click rename, and
the card menu is a separate borderless SwiftUI `Menu`. **A borderless `Menu`
opens on mouse-down, so a double-click on the menu label is impossible** — the
rename gesture cannot live on the menu. The user accepted that split.

### Terminal Group cards

No accordion and no `expandedGroupIDs`: a Terminal Group card shows its panes as
chips in a flow `Layout`, with an `AgentStatusPill`, a hover/focus `⋯` backed by
the context menu, and a Start Agent card row.

`CanvasBoardState.ensembleSymbol` is `circle.hexagongrid`.

## 2026-10-20: Quick Open adds a file to the Ensemble

Last verified: Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434).
Build and tests only; the key path was not driven with real input.

- **Path:** ⌘P (file mode), select a file row, **⌘↩**. The palette closes and
  `WorkspaceSession.addFileToSelectedCanvas(_:)` runs. Return keeps its meaning
  (Open). The footer shows "⌘↩ Add to Ensemble" only while an Ensemble is the
  focused tab (`PaletteFooterHints.text(boardActive:)`). VoiceOver gets the same
  action as the row's "Add to Ensemble" accessibility action.
- **Placement:** `CanvasBoardState.add` (now `@discardableResult`, returns the
  new `CanvasCardID`) at the middle of the visible board with the 24 pt cascade.
  `creationCenter` is cleared first, as every non-popover add path must. The
  card kind comes from `CanvasDroppedFileKind.content(forRelativePath:)`, so a
  raster image becomes an image card and everything else a file card, exactly
  as a drop does. One `edit`, so one undo step.
- **After the add:** `focusCanvasCard(_:in:)` reveals, selects and tracks the
  card (`focusedCardID`), and does not enter content.
- **No duplicate:** `CanvasFileCardLookup.existingCard(forRelativePath:in:)`
  finds the first `.file` or `.image` card with that path; the action then
  selects and reveals it instead of adding a second card.
- **Other folders are refused.** Board paths are relative to the primary
  folder. A match whose `rootID` is not `descriptor?.id` sets
  `board.errorMessage` to `WorkspaceSession.canvasFileOutsideFolderMessage`
  and adds nothing. A full board (`CanvasLimits.cards`) shows the capacity
  error.
- **Scope:** one row at a time. No ⇧⌘↩, no multi-select, no folder rows.
- **Key routing:** a local key monitor (`CommandPaletteKeyMonitor`), not
  `onKeyPress`. See pitfall 5 in
  [`command-palette-and-search-pitfalls.md`](command-palette-and-search-pitfalls.md).
- **Tests:** `Tests/RafuAppTests/Canvas/CanvasQuickOpenAddTests.swift`.
- **Manual check still required:** open an Ensemble tab, ⌘P, type a file
  name, ⌘↩: the palette closes and one selected card appears in the middle of
  the board; ⌘Z removes it; ⌘P and ⌘↩ on the same file again selects the
  existing card; ⌘↩ in a plain editor tab does nothing and the footer has no
  ⌘↩ hint; Return still opens the file in both cases; ⌘↩ while a note is in
  Edit mode behind the palette still goes to the palette.

## 2026-10-20: every edge draws below every card

Last verified: Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434).
Build and tests only; the layering was not checked with real input.

**Rule.** A card always hides the part of an edge it covers. `CanvasEdgeLayer`
(below the `ForEach` of cards in `WorkspaceCanvasView.boardLayers`) draws every
part of every edge: the stroke, the hover weight (+0.5 pt), the selection halo
(6 pt accent at 22%), the arrowheads and port stubs, the label pill, and the
12 pt hit area. Inside the layer, `CanvasEdgeLayering.drawOrder` puts the
hovered edge and then the selected edge last, so emphasis sits above the other
edges and never above a card. `CanvasEdgeOverlay` (above the cards) draws only
interaction chrome: the connection drag preview with its target and snap
feedback, the end-drag preview, the selected edge's end handles, and the label
and "Connect to new…" popovers. This supersedes review 7.6 ("a selected or
hovered edge draws above all nodes"; "arrowheads and port stubs draw above the
node border") and the old overlay split above.

**Why.** The overlay redrew the whole hovered edge above every card. Hover is
set by the edge's hit area wherever the edge is not covered, so a pointer that
rested on the visible part of an edge (or a stale `hoveredConnectionID`)
painted the full curve over every card between its two ends. Seen on the
"DFAI 0001" board: a relationship from "Default shell" to ".dockerignore"
crossed "Terminal Group 1" and a new "AUTHORING.md" card. The stroke in those
screenshots is the 1.5 pt hover weight, not the 1 pt rest weight of the same
edge in the earlier screenshot where it passed under the card; the earlier
build already held the live-drag change (eff2980), so that change is not the
cause. A card raise and its undo restore the array order exactly
(`gestureStart` snapshots the document before the raise).

**Hit testing follows drawing.** Clicks, hover, the context menu and Delete
reach an edge only where it is visible: the hit area and pill are in the layer,
so a covering card takes the click. The selected edge's end handles are the
only edge hit targets above the cards; a handle whose port lies strictly inside
a card that is not one of the edge's two ends (`CanvasEdgeLayering.isCovered`,
live drag rects included, frames excluded) is not shown, so it never floats
over that card or takes its clicks.

**Stale hover.** SwiftUI sends no hover exit to a view that goes away (zoom
tier hides relationships, Show Links, a closed tab). `CanvasEdgeView` clears
`hoveredConnectionID` in `onDisappear` when it still names itself.

**Trade-off.** An arrowhead at a port that another card covers is hidden with
the rest of the edge. An arrowhead tip touches its card's border; the 1 pt
border (and the selection ring, 2 pt outside) can cover the tip pixel.

- **Tests:** `Tests/RafuAppTests/Canvas/CanvasEdgeLayeringTests.swift`
  (draw order, covered ports with zoom and live rects, frames, undo of raise
  plus drag restoring the order, and a source contract that the overlay draws
  no edge stroke, halo or arrowhead).
- **Manual check still required:** hover and select an edge that passes under
  a card: it thickens and gets its halo only where it is visible; click the
  covering card over the edge: the card is selected, not the edge; click the
  visible part of the edge, then press Delete: the edge goes, ⌘Z restores it;
  drag a card across an edge: the edge stays under it; select an edge whose
  port lies under a third card: that end shows no handle.

## 2026-10-20: a card draws exactly inside its stored rect

Last verified: Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434).
Build and tests only; not yet checked on the live board.

**Symptom.** On "DFAI 0001" an edge ended at the visible top border of the
".dockerignore" file card, but the selected edge's end handle sat about 20 pt
lower, inside the header. The card was drawn above its stored rect; edges,
ports, handles and resize zones use the stored rect.

**Root cause (a SwiftUI layout rule).** A flexible frame with a maximum and no
minimum, `.frame(maxWidth: .infinity, maxHeight: .infinity)`, reports
`max(proposal, child)`. When the child is inflexible and larger, the frame is
larger than the proposal. The file excerpt is up to 40 lines of fixed 15 pt
(620 pt with its insets), so its frame, the shell's body frame and the card face
all became taller than the card. `CanvasCardPlacement` then gave the face a
`.frame(width:height:)` with the default centre alignment, which centres the
oversized face on the rect: the top moved up by half the excess, the bottom
down by half. The face's background, `clipShape`, border, selection ring and
ports are attached to the oversized face, so they moved with it. The resize
zones have an explicit rect size, so they stayed on the rect. The excerpt's own
`.clipped()` clipped at the oversized frame, so it cut nothing. Measured: a
shell for a 200 × 64 terminal card with a missing group reported 200 × 158;
the placement put an oversized card's header at y = −176 for a rect at y = 50
(50 − (652 − 200) / 2).

**Same class elsewhere.** Every inflexible body in a short card: the
terminal's "No terminal yet" and "Start Shell" blocks, the native app's
reference and permission faces, the image notice, and the zoomed-out (summary
and silhouette) faces, whose title font grows as the scale falls. A note body
is a `ScrollView` and was not affected. Whiteboard items (shape, text, frame,
service icon) fill their frame; their outer frame now has the same cap.

**Rule.** `View.canvasCardFill(alignment:)` (in `CanvasCardViews.swift`) is
`.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
alignment:)`. The minimums cap the frame at the proposal; the content
overflows from `alignment` (top-leading by default). It is applied to the
standard card face (before its background and clip shape), the live body, the
whiteboard item face (centre alignment) and `CanvasFileExcerptLines`. Overflow
goes downward and the face's clip shape cuts it at the card's bottom edge.
`CanvasCardPlacement` also uses `alignment: .topLeading`, so a card that still
reports more than its rect keeps its header on the rect. The stored rects,
the undo steps and the edge geometry are unchanged. Use the same cap for any
new card body: `.frame(maxHeight: .infinity)` without `minHeight: 0` does not
bound an inflexible child.

- **Tests:** `Tests/RafuAppTests/Canvas/CanvasCardBoundsTests.swift` (the
  SwiftUI frame rule itself, a 40-line excerpt, the shell at 100% and 15% for
  a terminal and a file card, and placement top alignment with an oversized
  card). The shell test failed (200 × 158) and the placement test failed
  (y = −176) before the fix.
- **Manual check still required:** on a board with a long file card (40 or
  more lines) in a short rect, select an edge that ends on its top: the end
  handle sits on the visible top border and the header shows the first line
  below it; resize the card shorter: the lines are cut at the bottom edge and
  the header does not move; zoom out to 25% and 10%: the card's border stays
  on its edges' ends; repeat with a terminal card whose group is missing (the native app
  card of the original check was removed on 2026-11-06).

## 2026-11-01: a card past the board edge takes no clicks

Last verified: Swift 6.2 language mode, macOS Darwin 27.0.0. Build, lint,
parallel tests (2,887 in 203 suites) and `build_and_run.sh --verify` only;
not yet checked by hand on the live board.

**Symptom.** With an Ensemble open, a click on the left sidebar, the editor tab
bar, or other chrome went to a card that was scrolled partly under that chrome.
With no card underneath, the click worked.

**Root cause (a SwiftUI rule).** `.clipped()` clips drawing only, not hit
testing. `boardLayers` in `WorkspaceCanvasView.swift` ended in `.clipped()`, so
the hidden part of a card still took clicks. The deck lane is also a later
child than the rail and sidebar in the workbench `HStack`, so it was on top for
hit testing.

**Rule.** A clipped container whose children can overflow must also declare
`.contentShape(.rect)` after `.clipped()`. The board now does. The Activity Rail
and sidebar pane carry `.zIndex(1)` in `WorkspaceWindowView.workbenchContent`,
so no deck content can win their clicks.

- **Test:** `boardHitTestingStaysInsideItsFrame` in
  `Tests/RafuAppTests/WorkbenchDeckPresentationTests.swift` (source contract).
- **Manual check still required:** pan a terminal card and a note card so they
  sit partly under the sidebar and under the tab bar; click sidebar rows, the
  rail, and tabs; each click must reach the chrome, not the card. Also check
  that a native terminal card (an AppKit view) obeys the content shape; if it
  does not, its `NativeContentMount.hitTest` needs a visible-rect guard.

## 2026-11-01: Find in Ensemble (⌘F) and the find gate

Last verified: Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434).
Build and unit tests only; the key path was not driven with real input.

- **Paths:** the bar's magnifying-glass button, Ensemble > Find in Ensemble…
  (⌘F), and the palette row "Ensemble: Find…". All three set
  `CanvasBoardState.isFindPresented`. The board shows `CanvasFindPanel` as a
  palette near its top (`CanvasFindOverlay`, an overlay on the board surface,
  over a light scrim): command-palette width and chrome, no animation. A
  click on the scrim or Esc closes it. Return or a click calls
  `focusCanvasCard(_:in:)` (reveal and select, as the agent-summary jump
  menus do).
- **⌘F ownership.** Edit > Find in File… (⌘F) is `.disabled` while no document
  is selected, and selecting an Ensemble tab sets `selectedDocumentID = nil`.
  The Ensemble item is declared inside `CanvasCommands`' `if let board,
  session` block, so ⌘F exists as an Ensemble key only while a board is the
  selected tab. A split with an editor in one group and an Ensemble in the
  other has one of them focused; check both focus orders by hand.
- **The find gate.** The palette's field must never send N, T, V, H, Space or
  Delete to the board. `CanvasInlineRename.boardTakesKeys` now also needs
  `isFindPresented == false`, and "Delete Link" (⌘Delete) is disabled while
  the palette is open. Any new palette or popover that owns a text field over
  the board must join that gate.
- **Index.** `CanvasBoardSearchIndex` (pure, `Domain/CanvasBoardSearch.swift`)
  holds titles and small metadata only: kind, path, host, bundle id, a Mermaid
  first line, a 120-character prefix of a text or shape label, a frame's card
  count, agent name, peer titles and link labels. It never holds a note body
  (up to 64 KiB, and a stale snapshot) or terminal output. Matching reuses
  `CommandPaletteMatcher`; the title counts in full, other fields at half.
- **Agent kind is runtime-only.** A terminal card stores a group id. The
  provider comes from the live pane (`directAgentTerminal`, else the
  controller's `resolvedAgentProvider`) and is injected into the pure index.
  Provider changes do not bump `changeStamp`, so the list refreshes on
  reopen, not live.
- **Filters.** Kind chips and agent chips show only what is on the board.
  Kinds and agents are one "or" group; "Linked" is an "and". Chips for cards
  that vanish are dropped from the filter.
- **Tests:** `Tests/RafuAppTests/Canvas/CanvasBoardSearchTests.swift`,
  `CanvasInlineRenameTests` (the gate).
- **Manual check still required:** ⌘F in a split with an editor in both
  focus orders; typing "n", "t", Space and Delete in the field changes
  nothing on the board; VoiceOver reads the field and each row; Return on an
  off-screen card pans to it and selects it; after Return on a terminal card
  the terminal has keyboard focus (the popover close must not take it back).

## 2026-11-01: Markdown file cards render a preview

Last verified: Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434).
Build and unit tests only; the card was not driven with a real pointer.

- **Behaviour.** A file card for a `.md` or `.markdown` file opens as a rendered
  preview: front matter (`MarkdownFrontmatterCard`), headings, lists, tables,
  fenced code with the Tree-sitter fence highlighter, and native Mermaid
  diagrams. Other file cards keep the plain excerpt. A "Show Source" /
  "Show Preview" button sits at the card's top trailing corner (only while the
  pointer is over the card or it is active), and the card menu has the same
  action (`CanvasCardCommands.secondary`).
- **The toggle is view state, not saved.** `CanvasCardContent` is a Codable
  enum; a flag on `.file(path:)` would change the shape of every file card in
  every `.rafuensemble` file. The choice lives in
  `CanvasBoardResources.markdownCardShowsSource` and is dropped on prune or
  stop. A reopened board shows Preview again. A test pins that the encoded
  cards are identical before and after a toggle.
- **Read path.** `CanvasPreviewLoader.text(path:root:limit:)` takes a limit
  (default 8 KiB for the excerpt) clamped to
  `CanvasLimits.markdownPreviewBytes` (64 KiB). The open document's buffer
  (even a dirty one) wins over the disk. The text is cut at its last line end
  when it reaches the limit (`CanvasMarkdownCard.truncatedAtLastLine`) and the
  card ends with "Preview shows the first 64 KB". A cut can still fall inside
  a fenced block; that is accepted and shown with the notice.
- **Render path.** The source is parsed off the main actor into
  `CanvasMarkdownCard.Item` rows (`MarkdownPreviewSegmentParser`, then
  `CanvasNoteMarkdown.blocks(in:)` per Markdown segment). Only the rows stay in
  `@State`; the source string is dropped. Rows sit in a `LazyVStack`, one
  MarkdownUI view per top-level block, so a long file builds only what is
  scrolled to. Row ids are running numbers: each segment numbers its blocks
  from line zero, so a source line is not unique. At most 8 Mermaid diagrams
  render natively per card; later fences show as code.
- **Refresh.** No file watcher. The load task is keyed by path and the matching
  open document's `revision`, which changes on save and on an external reload.
  Typing in an open editor does not refresh the card until it is saved.
- **Scroll ownership.** Superseded 2026-11-15: the card's scroll view is no
  longer `.scrollDisabled` and `capturesScroll` is gone. A wheel or trackpad
  scroll over the card scrolls its content with no click; see "Scroll routing"
  below. A single click on the body still makes the card content-active
  (`activateCard` -> `board.focus`).
- **Source mode no longer colours prose as code.** The regex
  `SyntaxHighlighter` appended its Markdown rules after the generic operator,
  number and keyword rules, then the trailing string and `#` comment rules
  repainted headings and quoted prose, so "In", "for" and "in" turned into
  keywords. `md` and `markdown` now use their own rule list
  (`markdownRules`: HTML comment, heading, bold, italic, list, quote, link,
  inline code). The editor uses Tree-sitter for Markdown, so this path serves
  the excerpt card and the regex fallback.
- **Known limits.** Task-list boxes are inert (no `canvasNoteTasks` context:
  a file card never writes the file) but VoiceOver still announces them. A
  double-click opens the file in the editor, so it cannot select a word.
  Relative images and links resolve against the file's own folder;
  `CanvasNoteLink` and `CanvasNoteImageProvider` still refuse anything outside
  the workspace.
- **Tests:** `CanvasMarkdownCardTests`, `EditorSyntaxHighlighterTests`
  ("Markdown source is never coloured as code"), `CanvasRepositoryCardTests`
  (limit clamp), `CanvasCardBoundsTests` (the preview keeps its size).
- **Manual check still required:** a `.md` card renders by default; it scrolls
  inside with the wheel with no click (changed 2026-11-15; see "Scroll
  routing") and the board pans and zooms at its end or off the card;
  Show Source colours Markdown only; resize and zoom faces keep the borders;
  a save in the editor refreshes the card; Reduce Motion and VoiceOver; reopen
  the board and see Preview again with no new keys in the `.rafuensemble` file.

## 2026-11-15: Scroll routing

Applies to `CanvasScrollRouter`, `CanvasScrollRoute`, `CanvasScrollExtent`
(`Canvas/Domain/CanvasScrollRouting.swift`) and `CanvasScrollBridge.Host`
(`Canvas/Adapters/`). Last verified: Apple Swift 6.2 language mode, macOS 27.2
(Darwin 27.2.0). Router unit tests (19) and a headless probe only; the live app
was not driven with a real wheel or trackpad (see Unverified).

**Why.** The board's scroll monitor used to keep every wheel event unless the
pointer was on the body of the focused, content-active card. A Markdown/MDX
file card (and a generated view, which never calls `board.focus`) could only be
scrolled by its scrollbar.

**Rules, in order, decided once per gesture.**

1. Space held or the Hand tool (`panOverridesCards`): the board pans.
2. Pointer on the body of the content-active card: content gets the event, with
   any modifier (terminal and web cards rely on it).
3. ⌘ or ⌃ held: the board zooms. Zoom ignores an event whose
   `scrollingDeltaY` is 0.
4. An `NSScrollView` under the pointer can scroll on the dominant axis in the
   delta's direction: content scrolls. Any of up to four enclosing scroll
   views may qualify, so a horizontal scroller inside a vertical one works.
5. Otherwise the board pans.

**Numbers.**

| Name | Value | Meaning |
|---|---|---|
| `CanvasScrollRouter.legacyLatch` | 0.25 s | A wheel without phases keeps its last route while ticks are less than this apart |
| `CanvasScrollRouter.panStreak` | 0.3 s | A gesture that starts less than this after a board pan stays with the board. Applies to rule 4 only, so a card that slides under the pointer does not catch a run of pans |
| `CanvasScrollExtent.endTolerance` | 0.5 pt | A scroll view counts as at its end within this distance |
| Walk depth | 4 | Scroll views collected from the hit view outward |

The dominant axis is vertical when `abs(deltaY) >= abs(deltaX)`. A zero delta
at `.began` asks whether the view overflows on any axis.

**Latch.** The route is decided at `.began` and kept through `.changed`,
`.ended` and momentum, so a card that reaches its end mid-gesture does not hand
the rest of that gesture to the board; the next gesture then goes to the board.
`.mayBegin` clears the latch and passes through; `.cancelled` clears it. While
the board owns a gesture, ⌘/⌃ and Space are read again on each event (pressing
⌘ mid-pan zooms). A gesture that content owns ignores modifiers. The hit test
runs only at decision points (`needsDecision`), not on every `.changed`.

**Phase mapping (`CanvasScrollBridge.routerPhase`).** `mayBegin`, `began`,
`cancelled`, `ended` map from `event.phase` in that order; `changed` or
`stationary` map to `.changed`. When `phase` is empty and `momentumPhase` is
not, the event is `.momentum`. When both are empty it is `.legacy`.

**Probe facts (macOS 27.2).**

- `scrollingDeltaX/Y` already include natural scrolling. A positive Y moves
  toward the top of the document and a positive X toward the leading edge.
  `canScroll` uses this convention; do not use `deltaY`.
- `NSHostingView.hitTest` returns a view inside SwiftUI's `HostingScrollView`,
  so `enclosingScrollView` gives the document and clip sizes. A point outside a
  short scroll view's document hits no scroll view. The hit test honours
  `scaleEffect`.
- `NSClipView.isFlipped` follows its document. Measure the offset on
  `clip.bounds` and add `contentInsets`, with the top as offset zero whether or
  not the document is flipped (`CanvasScrollBridge.Host.extent(of:)`).
- The walk stops at a scroll view that contains the board itself; that view is
  not card content.
- A SwiftTerm view is not an `NSScrollView`, so an inactive terminal still lets
  the board pan.
- When SwiftUI changes its scroll view class, rule 4 never matches and the board
  pans as before: the safe fallback.

**Expected side effect (not observed).** A wheel over any scrollable overlay
under the board's monitor (for example the Find panel list) should now scroll
that list, because rule 4 matches any `NSScrollView`.

**Unverified.** The hit test into a SwiftUI `ScrollView` on the scaled board in
the live app; content insets; hidden editor views under the board; momentum
delivery; wheel pan speed. ⌘-scroll over a non-active card always zooms.

**Verification.** `swift test --filter CanvasScrollRouterTests`. Manual: wheel
and trackpad over a Markdown/MDX card without a click; at the card's end the
next gesture pans the board; ⌘-scroll zooms; Space or Hand tool pans over a
card; a terminal that is not active still lets the board pan.

## Body click (2026-11-15)

Applies to `CanvasBodyClickMonitor` and the pure resolver `CanvasBodyClick`
(`Canvas/`). Last verified: Xcode with the macOS 27.2 SDK (26B118), Swift 6
language mode, Darwin 27.2.0, Mac17,13. Both test modes on `main` passed
(parallel and `--no-parallel`: 3640 tests in 294 suites). The user confirmed in
Rafu Lightning that a click in a card body selects and focuses the card. No ADR
change: the lease rules are unchanged.

**Rule.** A left click anywhere in a card body selects and focuses that card.

- One board-level, non-consuming left-mouse-down monitor decides. The event
  still reaches the view under it.
- The frontmost card that contains the point owns it.
- The header is 33 board units times the scale. An 8 screen-point band at the
  card edge is not body (resize and port zones).
- Compact zoom faces and whiteboard items have no body.
- Overlays register their frames in the coordinate space
  `dev.rafu.canvas.body-click`.
- ⌘ and ⇧ keep their selection meaning (toggle and extend). The decision uses
  the state from **before** dispatch. It is applied in a `Task` after dispatch,
  so a native self-focus (SwiftTerm, a web view) cannot undo the ⌘/⇧ result.
- A terminal receives keys only when this board holds the presentation lease and
  a controller exists. A click never steals a lease and never starts a shell.
- Per-kind mouse-up taps must not handle ⌘/⇧ any more. The monitor owns that.

**Root cause.** Two defects, both from the code:

1. Some bodies had no handler at all: the generated view, Mermaid (except a
   double-click), a terminal that is not running, held elsewhere or in a claim
   block, and a web view before it loads.
2. Others used SwiftUI mouse-up taps. A mouse-up tap misses a click that a
   nested AppKit tracking loop takes (selectable text, scrollers).

Why mouse-down: see
[`appkit-click-tracking-and-synthetic-events.md`](appkit-click-tracking-and-synthetic-events.md).

**Verification.** `./script/test.sh` and `./script/test.sh --no-parallel`
(a focused `--filter` name was not in the handoff). Manual: click the body
of each card kind (note, file, Markdown, generated view, Mermaid, web before and
after load, terminal not running, held elsewhere, live) and see it select and
focus; ⌘-click and ⇧-click still toggle and extend; a click on a terminal held
elsewhere does not take the lease.

## 2026-11-07: UX Round A — arrival, zoom floor, overview, drop grammar, landing, seeds

Applies to `CanvasArrival`, `CanvasMinimapLayout`, `CanvasSeedLayout`
(`Canvas/Domain/`), `CanvasBoardDropGeometry.batchRects`, `CanvasDropPreview`
(`.cards`, `glyph`, `name`), `CanvasDropAcceptance`, `CanvasBoardState`
(`arriveIfNeeded`, `landing`, `withoutCreationMotion`), `CanvasZoomCapsule`,
`CanvasMinimapView`, `CanvasSeedLayer`, `CanvasSetDownRing`, and the board view.
Last verified: Apple Swift 6.4.2, macOS 27.0.1, by build and the parallel
suite. Real mouse drags, trackpad pinches and haptics were not driven; the
manual checks below are open.

**Arrival (B1).** A board fits on its first non-zero `visibleSize` when it
opens zoomed out below 25 % or with no card in view. A card is "in view" when
at least 25 % of its width and 25 % of its height show. A board with a card in
view keeps the viewport the user parked; an empty board below 25 % resets to
the identity viewport. This runs once per `CanvasBoardState` object
(`arrivalPending`), so open, window restore and reload (a new object; the view
hands the size over in `onChange(of: ObjectIdentifier(board))`) all arrive; a
later resize never refits. **Arrival never dirties the board:**
`applyArrivalViewport` writes the viewport and moves `changeStamp` so views
redraw, but does not set `isDirty` or request a save, so opening a
`.rafuensemble` file never makes it Git-modified. The next real edit saves the
fitted viewport with it.

**Zoom floor (B2).** `CanvasZoomMetrics.interactiveMinimumScale` is 25 %.
Buttons, menu, pinch and scroll clamp with `interactiveClamped(_:from:)`;
`fitAll`, `zoomToSelection` and `zoomToCard` keep the 10 % floor, and
`CanvasViewport.isValid` still admits 10 %, so old files decode. A board that
Fit left below 25 % does not jump: hand zoom cannot go further out than the
current scale, and zooming in is smooth. Zoom Out (capsule and menu) disables
at the floor. The capsule shows `Fit` while any card is out of view
(`CanvasArrival.anyCardOutOfView`, O(cards) on each viewport change).

**Overview (B3).** A 140 × 90 pt vector map: one `Canvas` that fills card
rects and strokes the visible board, from `CanvasMinimapLayout` (the union of
the cards and the visible board, padded 10 %, aspect kept). The board and
viewport are read in `body`, not in the renderer (the dot-grid rule). No
bitmap, no per-card view, no shadow. It shows while the pointer is over the
zoom corner, while a pan runs (drag or scroll), for 1.5 s after the last pan
step (`CanvasInteractionState.holdOverviewAfterPan`, one sleeping task,
restarted per step), or always with **Ensemble ▸ Show Overview** (⌃⌘M,
`@AppStorage("canvasOverviewPinned")`, also in the capsule menu). It hides
during a drop and on an empty board. A drag in the overview keeps the mapping
from its start, because moving the board changes the mapped area. ⌥⌘M was not
used: it is the system's Minimize All; ⌃⌥M (no ⌘) was not used because a menu
key equivalent without ⌘ takes the key from a focused terminal card.

**Drop grammar (B5).** Accept and refuse now differ by shape, glyph and
cursor, not by hue alone:

- Accept: a solid accent ring (1.5 pt; 2.5 pt under Increase Contrast) with an
  8 % fill, the kind's glyph (`doc`, `photo`, `terminal`, `doc.on.doc`) and the
  name (`lastPathComponent`, or "Chat"/"Terminal"; never content; hidden below
  120 pt of ghost width), and the accent label pill below the ghost.
- Batch: one ghost per file (`.cards`), at most 24 drawn, the name and pill on
  the first only. The grid is `batchRects`: the anchor is G10's `freeRect` for
  the first file; the rest is a plain 3-column grid with `placementGap`, no
  search. The drop (`placeCanvasDroppedFiles`) calls the same function, so the
  ghosts and the landing match. A promise drag that does not name its files
  uses file sizes on hover; the drop uses the real kinds (all file and image
  cards share one default size, so they agree today).
- Refuse (warn tone): no ghost, no outline; a 3 pt `warning` bar on the
  board's top edge and an `xmark.octagon` pill below the tool palette
  (`CanvasBoardTopOverlayMetrics.belowPalette`).
- **A refusal no longer performs.** `CanvasDropAcceptance` maps a warn preview
  to `.forbidden` in the SwiftUI delegate (`dropUpdated`) and to `[]` in the
  AppKit bridge (`draggingUpdated`), so the cursor shows "not allowed" and the
  drop never runs. The perform-time notice stays for refusals the hover cannot
  see (an unnamed promise file, a symlink to outside). Because a lexical hover
  refusal now blocks the drop, the hover also accepts paths inside the root
  with symlinks resolved (`Context.resolvedRootPath`, a few `lstat` calls per
  hover tick on the main actor).
- Hover cost limit: one `obstacles` array (at most 100 rects), one `freeRect`
  (at most 2,400 × 100 comparisons), one O(N) grid, no decode, no image, and no
  allocation beyond the rect array.

**Set-down (S1).** A drop sets `CanvasBoardState.landing` (ids and a token):
`add(center:)` for one card, `placeCanvasDroppedFiles` for a batch (which now
also uses the `nodeCreate` spring). `CanvasSetDownRing` draws one hairline ring
per landed card (at most 12) that grows 6 pt and fades in 0.24 s, then clears
`landing` after 300 ms. Reduce Motion draws no ring. One alignment haptic on
channel `landing` plays for a user drop that landed a card: in
`CanvasFileDrop.perform` (sync paths, when the landing token changed) and in
`placeCanvasDroppedFiles`; the channel throttles, so a batch plays once. A tab
forwarded to the editor group, or a refusal notice, plays none. Keyboard
creation (N, T) runs inside `withoutCreationMotion`: no spring, no transition.

**Seeds (O1/S3).** An empty board without a drop preview shows three dashed
seeds on the board (Note, Terminal, Drop files or a chat) at the size and
place of the card each makes (`CanvasSeedLayout`, centred in the visible
board; one row, or two when the row is wider than the visible board), and the
caption "Double-click the board for more". Note and Terminal add their card at
the seed's centre (pointer path, with the spring); Drop opens the Add palette.
Seeds are plain buttons (Full Keyboard Access, VoiceOver "Add Note, Shortcut
N"); solid under Increase Contrast; title only when zoomed far out. The old
tip panel and its `canvasEmptyBoardTipDismissed` default are gone.

Verification: `swift test --filter "CanvasArrivalTests|CanvasMinimapLayoutTests|CanvasSeedLayoutTests|CanvasBatchDropPlacementTests|CanvasDropActionResolveTests|CanvasBoardArrivalTests|CanvasDropHoverSafetyTests|EnsembleBarRedesignTests|TerminalAnsiPaletteTests"`.
Manual checks (Rafu Lightning, Indigo and Khadi, a second window): a board
saved at 10 % opens fitted, and a board with a parked visible card keeps its
view; Zoom Out stops at 25 % and disables; `Fit` appears only with a card out
of view; the overview on capsule hover, during and after a pan, pinned with
⌃⌘M, and not during a drop; accept versus refuse drags (ring, glyph and name
versus bar, pill and not-allowed cursor; a refused release does nothing); 11
screenshots land in the ghost grid with one haptic; N and T add with no
motion; seeds with Tab and VoiceOver; Increase Contrast and Reduce Motion.

## 2026-11-07: UX Round C — bar, hosted palette, saved tick, silhouettes

Applies to `CanvasBar` (`CanvasBarLayout`), `CanvasToolPalette`
(`Placement`, `CanvasToolKeyHandler`), `CanvasInteractionState.paletteHostedInBar`,
`WorkspaceCanvasView` (`boardChrome`, `boardTopOverlay`,
`CanvasBoardTopOverlayMetrics.belowPalette(hosted:)`), `CanvasEditorTabItem`,
`CanvasCommands` (`CanvasRecentBoards`), `CanvasBoardState.lastSavedAt`,
`CanvasBoardSilhouette` (`Canvas/Domain/`), `CanvasSummary.silhouette`,
`CanvasBoardSilhouetteView` and the Open Ensemble rows. Last verified: Apple
Swift 6.4.2, macOS 27.0.1, by build and the parallel suite; the GUI checks
are manual and open.

- **Bar.** 30 pt, no title, no name menu: the Ensemble tab names the board
  (ADR 0031 §h). Rename: double-click the tab, its context menu, its
  VoiceOver "Rename" action, File ▸ Rename Ensemble…. Duplicate, Open Recent
  Ensemble (`CanvasRecentBoards`: the library minus the shown board, at most
  8), Open Ensemble… and Close are in the tab context menu and the File menu.
  The bar still runs `prepareCanvasLibrary()`, which those recents read.
- **Palette placement.** The bar measures its width with
  `onGeometryChange(for: Bool.self)` and writes
  `interaction.paletteHostedInBar` only when the 980 pt rule flips, so a
  resize near the threshold does not invalidate the board each frame. Hosted:
  `expandedTools` only, no card, no shadow; the selected tool's `accentSoft`
  fill gains a `borderStrong` edge under Increase Contrast. Floating: as
  before. Never animated.
- **Keys.** The monitor lives on the board (see "Hand tool and palette
  layering"). Its other gates are unchanged: own key window, no sheet, and a
  first responder that is not text input, so a note, a terminal, a card
  title field or the Find field keeps its letters. Escape and V return a
  drawing tool to Select in both placements. Choosing a tool by click still
  calls `focusBoard()`.
- **Labels below the palette.** The drop refusal pill and the tab-move label
  use `CanvasBoardTopOverlayMetrics.belowPalette(hosted:)`: the top inset when
  the bar hosts the palette, otherwise below the floating palette. The
  paused-links notice and `CanvasBoardNoticeView` sit in the same top stack,
  so they move up by themselves when the floating palette is gone.
- **Saved tick.** `acceptSaved` sets `lastSavedAt` only when the stamp
  matches **and** the saved title, cards or connections differ from the last
  saved ones. A pan or zoom saves (`setViewport` marks dirty) but shows no
  tick. The tab runs `.task(id: board.lastSavedAt)` and shows the tick only
  when the save is newer than `successHold`, so a tab that reappears does not
  replay an old tick.
- **Silhouettes.** `CanvasBoardSilhouette(cards:)` keeps the first 64 card
  rects as unit rects relative to their bounds plus the bounds' aspect;
  `rects(in:inset:)` fits that aspect into a 56 × 36 pt box with a 3 pt inset,
  centred. The persistence index fills it while it already decodes each
  board; the store refreshes it after a save. Frames, shapes and strokes
  count. An empty board shows an empty frame.

Verification: `swift test --filter "CanvasBarLayoutTests|CanvasBoardSilhouetteTests|CanvasBoardStateTests|EnsembleBarRedesignTests|CanvasHandToolTests|CanvasBoardKeyMapTests|WorkbenchChromeRedesignTests"`.
Manual checks: see the Round C hand-off (bar without a title; double-click
rename; tick after a shape, none after a pan; palette in the bar at ≥ 980 pt
and floating below; V/H/R/O and Escape in both placements; no letters while a
note, terminal or Find field has focus; drop labels just under the bar on a
wide window; silhouettes in Open Ensemble).

## 2026-12-27: frames in the side panel of Ensemble Chat

Applies to `Sources/RafuApp/EnsembleChat/Frame/`,
`EnsembleChat/Panel/ChatPanelAddList.swift` and
`Canvas/Diagram/CanvasFrameEdits.swift` (`createEmptyFrame`, `appendToFrame`,
`removeFromBoard`). Last verified: 2026-12-27, macOS Darwin 27.3.0. Format lint,
build and 136 focused frame and chat tests on `main`. Not verified: the running
app, a real agent, VoiceOver, and large text sizes on the new cards. The full
test suites on `main` have not run.

### Behaviour

- The panel has its own viewport and its own selection. An action in the panel
  does not change the selection of the board.
- Each edit in the panel is one undo step in the history of the board.
- A frame always fits its members, so the board frame shrinks round its first
  item. The panel keeps its own drawing area of at least 640 x 400, so the view
  does not jump.
- Delete asks first for a terminal and for a note with text, as on the board.

### SwiftUI facts

- **A shifted letter key.** With Shift, the key event has the character "Z", and
  `.onKeyPress("z")` does not get it. Use `keys: ["z", "Z"]`. For this reason
  Redo (Shift-Command-Z) did nothing on the board.
- A `Link` takes the button style of its parent.
- In a `Layout`, `subviews[(n+1)...]` stops the app when there are too few
  subviews.
- Off-screen, a default button shows its accent only when
  `controlActiveState` is `.key`.
- **Text can make the window grow.** At width zero, text wraps to one letter for
  each line. The chat approval card for a diagram then had a minimum height of
  1,917 pt. A test now holds the limit.

### Test and memory facts

- SwiftUI drags reach a test window only after the window is ordered in.
- A drawing as large as the view, drawn again at each scroll step, holds its
  buffers for some seconds.
- Measured in a Debug build with 90 strokes: panel memory 36 to 46 MB, stroke
  p95 6.4 ms, 0.0 % CPU at rest.
- **Open:** the memory of the board view still grows while it scrolls (62 to
  166 MB peak, 85 MB after a rest).

## Why it matters

Canvas mixes gesture-driven custom views with native responders (terminal, web,
text). Most defects here are ownership defects: who gets the first responder,
which layer wins a hit test, which key binding wins. Recording the choices lets
the first Mac pass test the right places.

## Evidence

- `swiftc -parse -swift-version 6` over all Sources and Tests: 0 errors. Without
  `-swift-version 6`, bare `/regex/` literals are rejected; this is a toolchain
  nuance, not a source defect.
- `swift-format lint --strict --recursive Sources Tests`: clean.
- Pure-logic code (snapper, edge geometry, link state, layout math, note syntax,
  format commands) was compiled and tested in scratch SwiftPM packages outside
  the repository, with `import CoreGraphics/SwiftUI` swapped to `Foundation`,
  and with default isolation set to `MainActor` to mirror the GUI target. About
  250 Swift Testing tests passed across the redesign workstreams. The Canvas
  audit alone ran 107 or more tests in 8 or more suites. These runs are not the
  repository test suite, in either parallel or `--no-parallel` mode; neither
  mode has been run.
- Three compile audits read every changed symbol against its definition and
  checked risky SwiftUI/AppKit APIs against Apple documentation JSON.

## Verification commands

On a Mac, in this order (run one SwiftPM invocation at a time):

```bash
./script/format.sh --fix
./script/format.sh --lint
./script/build.sh
./script/test.sh --filter Canvas
./script/test.sh --filter CanvasBodyClickTests
./script/test.sh
./script/test.sh --no-parallel
./script/build_and_run.sh --verify
```

Manual checks still required (from the handoff follow-ups plus the items this
note names): Tab key reaching the board; terminal first-click focus; Ctrl-Tab
with a terminal active versus board focus; Space + drag and Shift + drag; haptics on a Force Touch trackpad; terminals and web
cards unmounting below 50%; Reduce Motion badge pulse; note Read/Edit toggling
with undo; edge layering with overlapping cards; inline rename (double-click,
type, Return / click away / Esc) on a terminal, note, and file card; the
paused-links notice below the palette at a narrow split width.

## Terminal card and tab titles

A Terminal Group shows one title on its Ensemble card, its editor tab, and the
tab switcher, resolved by `TerminalNaming.resolvedGroupTitle` (verified
2026-10, c6b0c3b):

- A name the user gave the group or the card always wins.
- An automatic name ("Terminal", "Terminal Group 1") carries no information.
  It gives way first to the focused pane's explicit user name, then to the
  agent title, then stays as stored.
- The card stores the group name unchanged, so undo and redo do not touch it.
  Only the shown title is resolved.
- The card rename field starts with the shown title. Saving it unchanged is a
  no-op, so opening and closing the field does not turn an automatic name into
  a stored user name.
- The tab switcher passes no agent title, so it falls back to the pane name or
  the stored name.
- Tests: `TerminalNamingTests`, `CanvasBoardDropTests`.

## Related

- Code: `Sources/RafuApp/Canvas/` (views, `CanvasSnapper`, `CanvasZoomFace`,
  `CanvasEdgeLayer`, `CanvasEdgeOverlay`, `CanvasConnectionPorts`,
  `CanvasLinkStatusItem`), `CanvasEdgeGeometry`, `CanvasLinkState`,
  `CanvasConnectionRules`, `CanvasLayoutMath`, `CanvasNoteSyntax`,
  `Support/RafuMotion.swift`, `Support/RafuHaptics.swift`.
- References: [`canvas-live-sessions.md`](canvas-live-sessions.md),
  [`canvas-native-boundaries.md`](canvas-native-boundaries.md).
- Phase: `docs/plans/phases/macos-redesign.md`.
