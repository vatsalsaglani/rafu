# SwiftUI and AppKit boundary

- **Applies to:** scenes, per-window state, native commands, and the TextKit editor
- **Last verified:** Swift 6.2.4, Xcode 26.3, macOS 26.1 on 2026-07-13

2026-10-17 amendment: source review on Swift 6.4 / macOS 27.0.1 for retained
resources, incremental gutter indexing, and deferred Find highlights.

## Ownership rule

Use SwiftUI to own scenes and small UI-visible metadata. Each `WindowGroup` instance creates one `WorkspaceSession`; do not place window selection, tabs, drafts, or connection errors in a global singleton.

Use AppKit only for capabilities that genuinely require it. The editor boundary is an `NSViewRepresentable` around `NSTextView`/TextKit. SwiftUI passes stable configuration and metadata into the bridge; the text system owns the mutable document storage and high-frequency selection/editing behavior. A bounded editor working set keeps a document's `NSTextView` mounted when the document is visible in any editor group, marked dirty, or among the newest eight by access order; all other documents hibernate (text storage released), reloading from disk on refocus with restored selection and scroll position. Dirty documents are never hibernated. See [`editor-working-set-and-hibernation.md`](editor-working-set-and-hibernation.md) for the working-set rule. Loaded documents retain TextKit resources independently of the SwiftUI mount host; moves transfer the scroll view and preserve undo. See [`editor-resource-lifetime-repair.md`](editor-resource-lifetime-repair.md).

## Non-negotiable buffer rule

The full live document string never becomes an `@Observable`, `@State`, `@Binding`, environment, or view property that changes on every keystroke. Observable metadata may include file identity, revision, dirty state, encoding, line endings, and lightweight selection/status values.

## Scene and control rule

- Primary workspaces use `WindowGroup`; settings use a dedicated `Settings` scene.
- Keep the sidebar native and selection-driven with stable IDs.
- Add repeatable actions to commands/menus and expose important ones visibly in content or toolbar.
- Prefer native materials and system-adaptive chrome. Apply Indigo/Khadi to content/editor semantics, not as opaque paint over every native pane.
- Use AppKit panels, responder-chain hooks, or lower-level window control only after SwiftUI's scene/control APIs prove insufficient.

## Editor checkpoint

The pre-first-commit checkpoint uses a focused bespoke bridge with native undo/find and debounced syntax attributes. Future Phase 0/2 work must still evaluate IME and Unicode behavior, line numbers, larger-file performance, and whether a specialized editor component earns its dependency cost without breaking the no-full-text-observation rule.

## Editor decorations must not live in text storage

The Neon syntax pipeline periodically calls `setAttributes` over the full `NSTextStorage` range (`SyntaxHighlighter.applyBaseStyle`), so any decoration written as a storage attribute is silently clobbered. Verified decoration layers that survive re-highlighting:

- Current-line highlight, indent guides, and matched-bracket boxes draw in `RafuTextView.drawBackground(in:)`.
- Line numbers and Git change strips draw in `EditorGutterRulerView` (an `NSRulerView`); its per-buffer line-start index applies character edits incrementally. Width changes run after edit processing and share one queued update.
- Find-match highlights use `NSLayoutManager` temporary attributes, capped at 2 000 painted matches. Inactive refresh does no matching. Active matching runs off the main actor. Storage callbacks invalidate requests immediately but defer highlight changes until edit processing returns.

Two supporting nuances:

- `NSTextView(frame:)` can create a TextKit 2 view that silently converts to TextKit 1 when `layoutManager` is touched. `RafuTextView.makeTextKit1()` builds the `NSTextStorage → NSLayoutManager → NSTextContainer` stack explicitly so gutter and background drawing are deterministic.
- Editing behaviors (⌘/ toggle comment, auto-indent on Return) must run through `shouldChangeText`/`replaceCharacters`/`didChangeText` (or `insertText(_:replacementRange:)`) so undo and the Neon `didProcessEditing` path both observe a normal edit.

## File importer result shape

SwiftUI's `fileImporter` overload that includes `allowsMultipleSelection:` returns `Result<[URL], Error>` even when the argument is `false`. Select the first URL explicitly and handle an empty success defensively. URLs returned by the importer may be security-scoped; acquire the new scope before releasing the current workspace, keep access for exactly the workspace lifetime, and balance a successful `startAccessingSecurityScopedResource()` with `stopAccessingSecurityScopedResource()`.

Evidence: the initial Xcode 26.3 build rejected treating the success value as a single `URL`; `WorkspaceWindowView` and `WorkspaceSession` contain the verified handling.

See Apple's [`startAccessingSecurityScopedResource()` documentation](https://developer.apple.com/documentation/foundation/url/startaccessingsecurityscopedresource()).

## Verification

- Open two workspace windows and confirm independent session state.
- Confirm Settings uses its own scene.
- Confirm every important action has keyboard/menu reachability.
- When the editor exists, trace typing without SwiftUI-wide invalidations or full-string copies.

## Related material

- Product plan §§4, 6, 7, and 15
- `Sources/RafuApp/`
- Phase 0 and Phase 1A plans

## NSRulerView draws unclipped on macOS 14+

- Applies to: `EditorGutterRulerView` and any future custom `NSView.draw`
  override that fills its dirty rect.
- Last verified: macOS 15 SDK, 2026-07-13.
- Rule: `NSView.clipsToBounds` defaults to **false** since macOS 14, and
  AppKit passes ruler views a dirty rect wider than their bounds. An
  unclipped `dirtyRect.fill()` therefore paints over the entire editor
  content (glyphs, tab bar, breadcrumbs render invisible while line numbers
  drawn afterwards survive). Set `clipsToBounds = true` in the view's init,
  or fill `bounds.intersection(dirtyRect)`.
- Evidence: offscreen bitmap probe rendered ~52 non-background pixels with
  the unclipped gutter vs ~1,314 after the fix; regression covered by
  `Tests/RafuAppTests/EditorGutterRenderTests.swift`.
- Related: hand-built TextKit 1 stacks must also retain their
  `NSTextStorage` (`NSLayoutManager.textStorage` is an `assign` reference;
  the view only retains its container) — `RafuTextView.ownedTextStorage`.

## An AppKit view must not be its own delegate (NSSplitView sidebar recursion)

- Applies to: `Sources/RafuApp/Terminal/TerminalGroupSplitView.swift` (`TerminalGroupSplitDelegate`) and any `NSView` subclass that sets `delegate = self`, in particular any `NSSplitView`.
- Last verified: Swift 6.4.2, macOS 27.2.1 on 2026-12-13.
- Rule: never set an `NSSplitView`'s `delegate` to the split view itself. AppKit's `NSSplitView(NSSplitViewSidebar)` category answers `respondsToSelector:` for the sidebar actions (for example `toggleSidebar:`) by asking its delegate. With the view as its own delegate the answer asks itself again, without end. Use a separate `NSObject` that conforms to `NSSplitViewDelegate`. `NSSplitView.delegate` is weak, so the view must own the delegate with a strong reference. Give the delegate no back-reference to the view.
- Crash signature (Rafu 0.1.33-beta, build 42, 2026-12-10, macOS 27.2.1, M4 Pro, 24 GB): `EXC_BAD_ACCESS` by stack overflow on the main thread, 174,119 levels of `-[NSSplitView(NSSplitViewSidebar) respondsToSelector:]` under `_objectFromResponderChainWhichRespondsToAction`, `NSApplication targetForAction`, `NSMenu _enableItem`, `NSMenu _simulateOpening`, `UIIntelligenceSupport`. The selector was `toggleSidebar:`.
- Trigger: menu validation while any pane of a split Terminal Group is in the responder chain. The split can be rows, columns or nested. A restored split also triggers it before any shell starts. A macOS background service (`UIIntelligenceSupport`) "simulates opening" menus, so no click or key press is needed. The crash is not related to memory.
- Cause in Rafu: `TerminalGroupSplitView` set `splitView.delegate = splitView`.
- Fix: a separate non-generic `TerminalGroupSplitDelegate: NSObject, NSSplitViewDelegate`, owned strongly by the view and set in both initializers.
- Evidence:
  - A scratch program: with no delegate, or with a separate delegate, `responds(to: toggleSidebar:)` returns false. With the view as its own delegate the process dies with `SIGSEGV` (exit 139).
  - An independent depth-limited Objective-C test by Codex showed the recursion only with self-delegation.
  - A sweep found no other AppKit view in `Sources/RafuApp` that is its own delegate.
- Test: `Tests/RafuAppTests/TerminalGroupSplitViewTests.swift` has a test that checks the delegate exists, is not the view, and `responds(to: toggleSidebar:)` is false. The scratch program showed that self-delegation ends the process with `SIGSEGV`, so a regression can crash the test process instead of giving a normal failure.
- Test side effect: a bare test view now always has the minimum-pane clamp. The divider tracking test needed a 1001-pt view. In a 201-pt view, two 120-pt minimum panes do not fit, so both limits meet at half the usable length: 96 pt with the default divider, 100 pt with the thin divider. Codex measured this in AppKit on 2026-12-13. See also [`nssplitview-divider-position-quantization.md`](nssplitview-divider-position-quantization.md).
- Fix location: commit bc4038b5, merged to main in b082d609. The same commit fixes the Meetings memory-pressure crash described in [`concurrency.md`](concurrency.md) (section "GCD DispatchSource handler isolation under default-MainActor").
