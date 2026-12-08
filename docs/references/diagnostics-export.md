# Export Diagnostics and the Ensemble drop log

- Applies to: Help ▸ Export Diagnostics… (`Sources/RafuApp/Support/RafuDiagnosticsExport.swift`),
  the `ensemble-drop` log category (`Sources/RafuApp/Support/EnsembleDropLog.swift`),
  and every `Logger` call in Rafu, because the export writes what they log
- Last verified: Swift 6.2, macOS 27.2.1 (26B8132), Mac17,13, 2026-12-07. The
  drag-lifecycle lines (2026-12-08) are verified by format lint, build, and both
  test modes on `main` (parallel 1557 tests in 150 suites, `--no-parallel`
  5347 tests in 470 suites); their live behavior is not yet read from a user run.
  The 2026-12-08 evidence is from `v0.1.31-beta` on macOS 27.2.

## Rule or observed behavior

### Export Diagnostics…

- Help ▸ Export Diagnostics… reads Rafu's own log for the current run with
  `OSLogStore(scope: .currentProcessIdentifier)`, off the main actor
  (`@concurrent`), and writes one plain text file through a save panel.
  Nothing is sent. The person shares the file by hand.
- Subsystems read: the bundle id (`Bundle.main.bundleIdentifier`) and the
  fixed `dev.vatsalsaglani.rafu`. Many Rafu loggers hard-code the release id,
  also in Rafu Lightning, so Lightning reads both.
- The file keeps the newest 5,000 entries (`RafuDiagnosticsLog.maximumEntries`)
  and says how many it left out. The read checks for cancellation every 512
  entries. One export runs at a time.
- The header: app name, version, build, bundle id, macOS version and build,
  hardware model (`hw.model`), and the export date (ISO 8601, UTC). It reuses
  `MeetingDiagnosticsHeader.current()`.
- Default file name: `Rafu Diagnostics yyyy-MM-dd HH.mm.ss.txt` (no colon).
- Help ▸ Export Meeting Diagnostics… is a different export (a zip of the
  meeting diagnostics files) and stays as it is.

### What `OSLogStore` gives back (privacy)

Measured with a small command-line probe on the machine above, unsigned, no
logging profile installed:

| Logged as | Read back as `composedMessage` |
|---|---|
| `\(s, privacy: .private)` | `<private>` |
| `\(s)` (a string with no privacy mark) | `<private>` |
| `\(s, privacy: .public)` | the value |
| `\(42)` (an integer with no mark) | `42` |
| `\(7, privacy: .private)` | `<private>` |

- So the file holds only what Rafu marks `.public`, and integers. A string
  with no mark stays redacted. If the person has installed a configuration
  profile that turns on private data logging, `<private>` values can show;
  that is the person's own choice on their Mac.
- `debug` entries are NOT returned for the current process; `info`,
  `notice`, `error` and `fault` are. Log diagnostics with `.notice` (or
  `.info`) so the export sees them.
- `NSCompoundPredicate(orPredicateWithSubpredicates:)` of
  `subsystem == %@` predicates works with `getEntries(at:matching:)`.

### `.public` values: audit and decisions (2026-12-07)

An advisor read every `.public` interpolation in `Sources/` (58). Decisions:

- Changed to private: the theme name in `JSONRenderTheme+Rafu.swift` (hashed);
  the error text in `MoveToApplicationsPrompt.swift` and `AppUpdateStore.swift`
  (domain and code stay public, the text is `.private`); the image host in
  `RemoteImageLoader.swift` (hashed; these are `.debug` lines, which the export
  does not get anyway). Each `reason` there is a fixed string and stays public.
- Safe, no change: `AgentHookSetupModel.swift`,
  `AntigravityToolServerRepairer.swift`, `GrokToolServerRepairer.swift` log
  `String(describing: error)` of `AgentHookConfigurationError`, which has seven
  cases and no associated values (typed throws), so no path.
- Accepted by design: `Sources/RafuCore/AgentTracking/AgentRequestShape.swift`
  logs a tool name such as `mcp__<server>__<tool>`, so the names of the
  person's MCP servers can be in the file. No tool values.
- Safe: `MeetingDiagnosticsLogger.swift` makes only the first 8 characters of a
  meeting ID, numbers and case names public; device names are private.
- Pasteboard type identifiers in the drop log show from which app a drag came
  (for example a mail app or a browser type). A `dyn.*` identifier is a
  reversible encoding of a tag such as a file extension, not a file name. They
  are logged for every drag over a board (Finder and editor drags too).
- If the person installed a logging profile that turns on private data,
  `<private>` values can be clear text in their file. Ask them to review it.

### The `ensemble-drop` log

Logger subsystem `Bundle.main.bundleIdentifier`, category `ensemble-drop`,
level `notice`. Every value is a fixed enum name, a boolean, a count, a type
identifier, or an error domain and code, all `.public`. It never logs a
session id, a path, a title or message text.

| Line | When | Fields |
|---|---|---|
| `type` | once, at `applicationDidFinishLaunching` | `id` (the identifier), `isDeclared`, `isDynamic`, `conformsItem`, `conformsData` of `UTType.rafuEnsembleDrag`; `lookupDeclared`, `lookupConformsItem` of `UTType("dev.vatsalsaglani.rafu.ensemble-drag-v2")` (the system's own record) |
| `drag start` | once per board drag (`CanvasBoardDragPayload.makeItemProvider`: History row, Agents-pane row, Terminals-panel row) | `payload` (case name), `encoded` (true/false), `type`, `fullScreen` |
| `dropEntered` / `validateDrop` (SwiftUI half), `draggingEntered` / `draggingUpdated` (AppKit half) | on entry, then only when the accept result of this drag changes | `half` (`swiftUI`/`appKit`), `hasEnsembleDrag`, `hasEditorDrag`, `hasFileURL`, `valid`, `branch`, `types` (the drag pasteboard type identifiers, only when the ensemble type is missing; `-` otherwise), `fullScreen` |
| `performDrop` | each drop | the same booleans, `valid`, `branch`, `providers` (item provider count; pasteboard item count in the AppKit half), `providerTypes` (registered type identifiers of every provider, only when the ensemble type is missing), `fullScreen` |
| `dropUpdated` | SwiftUI half only; once per drag (drag pasteboard change count) and proposal, again only if the proposal changes (`EnsembleDropProposalGate`) | `half=swiftUI`, `proposal` (`copy`, `forbidden` or `cancel`) |
| `dropExited` | the drag left the SwiftUI half with no drop there | `half=swiftUI`, `fullScreen`, `buttons` |
| `draggingExited` | the drag left the AppKit half | `half=appKit` |
| `draggingEnded` | AppKit ended the drag session; it goes to every destination the drag visited, dropped or not | `half=appKit`, `buttons` |
| `source begin` | when the source row's drag tracking starts (`WorkspaceSession.startDragSourceTracking`, on the main-queue turn after the drag lifts) | `fullScreen`, `window` (window number, or `-`), `key` (is the key window), `activeSpace` (window is on the active Space) |
| `source end` | when that tracking ends | `reason` (`mouseUp`, `mouseDown`, `mouseMoved`, `escape` or `timeout`), `elapsedMs` since `source begin`, `buttons`, `fullScreen`, `pointerWindow` (number of the window below the pointer), `pointerWindowClass` (Rafu window class name, `other-process`, or `none`), `sameWindow` (the pointer window is the drag's own window) |
| `key during drag` | a key-down other than Escape reached Rafu while the drag tracking runs | `escape=false`, `repeat` (key repeat), `buttons` |
| `press no lift` | a left press in the rail-plus-sidebar column that moved at least 8 pt, lasted at least 150 ms and produced no `drag start` (`EnsembleDropPressMonitor`, `EnsembleDropPressRule`) | `heldMs`, `movedPt`, `fullScreen`, `window`, `hitClass` (class name of the view under the press, or `none`) |
| `load` | after the payload read | `noData`, `loadError domain=… code=…`, `decodeFailed` with `tooLarge`, `unsafeIdentifier` or `malformed`, or `decoded <case>` |
| `outcome` | end of an ensemble drop | `added <case>`, or `refused` with `notAccepted`, `noProvider`, `unreadable` or `dropRefused <case>` |

- The hover gate (`EnsembleDropLogGate`) names a drag by the drag
  pasteboard's `changeCount`, so one drag logs once per accept change and
  never on every hover update.
- The SwiftUI half reads only type presence (`hasItemsConforming`) and the
  drag pasteboard's type list while a drag hovers. It calls
  `DropInfo.itemProviders(for:)` only in `performDrop` (see
  [`swiftui-drop-hover-file-promise.md`](swiftui-drop-hover-file-promise.md)).
  So a drag that SwiftUI never validates shows its types on the
  `validateDrop` line, not as provider types.

#### How to read the drag-lifecycle lines (2026-12-08)

- `buttons` is `NSEvent.pressedMouseButtons`, a bitmask: `1` means the left
  button is held, `0` means no button.
- `fullScreen` is `true` or `false` for the window of the current event (else
  the key window); `-` means no window. `window` is `-` for no window.
- No `drag start` and a `press no lift` line for the same press: the row never
  lifted, so the drag session never began.
- A `key during drag` line before `source end`: a key-down reached Rafu while
  the button was held. Compare its time with the system log (below).
- `source end reason=timeout` is the 12 s fallback; it logs only when the
  event monitor was still active.
- `buttons=1` on `draggingEnded`, `dropExited` or `source end` means the left
  button was still held when the drag ended, so the person did not release it.
- Privacy: none of these lines holds a key code, a character, a modifier, a
  path, a title or an id. `key during drag` holds only whether the key repeats.

## Why it matters

- Board drags work in Rafu Lightning but have never worked in the release
  Rafu, and the cause is not known (2026-12-07). The `type` line tests the
  theory that Launch Services gives the release type declaration to a
  different bundle; the hover and drop lines show where the drag stops:
  no `drag start`, no hover line, `hasEnsembleDrag=false`, `valid=false`, a
  load error, or a refusal.
- Now that releases are signed, a person can send the log file without any
  tool. The file has only public values, and the person reviews it first.

## How to ask a person for the file

1. Ask them to reproduce the problem (for example, drag an Agent History row
   onto an Ensemble board) and keep Rafu open.
2. In the same run: Help ▸ Export Diagnostics…, save the file, read it, then
   send it. A file from a new run does not have the earlier run's log.

## Reproduction / evidence

- Privacy probe: a command-line Swift program logs one value four ways, then
  reads `OSLogStore(scope: .currentProcessIdentifier)`; the output is in the
  table above.
- Developer check of the drop log on a live app, without the export:
  `/usr/bin/log stream --level info --predicate 'category == "ensemble-drop"'`.
- Button and key times from the system (to compare with the Rafu lines):

  ```bash
  /usr/bin/log show --start "<time>" --end "<time>" --info --style compact \
    --predicate 'process == "WindowServer" AND (category == "KeyboardEvent" OR eventMessage CONTAINS "Button event")'
  ```

  In zsh `log` is a shell builtin, so write `/usr/bin/log`.
- Evidence that motivated the lifecycle lines (the user's test on 2026-12-08,
  `v0.1.31-beta`, macOS 27.2, read from the system log):
  - In full screen, 5 presses on a source row produced no `drag start` and no
    system drag session.
  - In a normal window, 3 of 5 drags were cancelled by a key-down delivered to
    Rafu: WindowServer logged `delivery manager destinations for
    kCGSEventKeyDown event: <keyboardFocus; pid …>` 5 to 11 ms before the Dock
    logged `SetDragStatus … message=3`.
  - The cause is not proven. The new lines record the fields needed to prove
    or reject it on the next test (`fullScreen`, `key during drag`,
    `press no lift`, `buttons`).
  - These are system-log observations from one test, not part of the unit
    tests, and the new Rafu lines have not yet been read from a live user run.

## Verification

- `swift test --filter "EnsembleDropLogTests|RafuDiagnosticsExportTests"`
  (gate decision, decode failure names, header, line format, limit, file
  name, subsystems).
- `./script/test.sh` (parallel suite).

## Related

- `Sources/RafuApp/Support/RafuDragSourceToken.swift` (`EndReason`),
  `Sources/RafuApp/Support/EnsembleDropPressMonitor.swift`,
  `Sources/RafuApp/Models/WorkspaceSession.swift` (`startDragSourceTracking`)
- `Sources/RafuApp/Canvas/Views/CanvasFileDropDelegate.swift` (SwiftUI half),
  `Sources/RafuApp/Canvas/Adapters/CanvasScrollBridge.swift` (AppKit half),
  `Sources/RafuApp/Canvas/Views/CanvasBoardDragPayload.swift` (drag start)
- [`drag-and-drop-custom-uttype.md`](drag-and-drop-custom-uttype.md)
- `Sources/RafuApp/Meetings/Diagnostics/MeetingDiagnosticsExporter.swift`
  (the meeting export, a different file)
- The decision record about app updates with Sparkle and signed releases
  (ADR 0058)
