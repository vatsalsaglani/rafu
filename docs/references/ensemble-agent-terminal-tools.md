# Ensemble agent terminal tools

- **Applies to:** `Sources/RafuCore/CanvasBridge/CanvasAgentTools.swift`,
  `Sources/RafuApp/Canvas/Integration/CanvasTerminalStarter.swift`,
  `CanvasAgentActions.swift`, `CanvasBoardState.swift`,
  `CanvasLiveBridge.swift`, `Canvas/Adapters/CanvasTerminalCard.swift`,
  `Sources/RafuApp/Terminal/TerminalReplyWriter.swift`,
  `WorkspaceTerminalController.sendReply`
- **Last verified:** Swift 6.2 language mode, macOS Darwin 27.0.0, on 2026-11-09;
  section 2 amended 2026-11-12 (Apple Swift 6.4, unit tests only); section 9
  amended 2026-11-15 (Swift 6.2 language mode, macOS 27.2, unit tests only)

## Rule or observed behavior

### 1. An agent command or prompt is one typed line, with design bounds

`terminal_create` and `terminal_start` do not spawn a process from an argument
string. They build a launch line, quote it with `CanvasAgentShell` (argv quoting,
never shell interpolation), and type that one line into the PTY. The bounds:

| Thing | Limit | Where |
|---|---|---|
| Arguments in a command | 32 | `maximumCommandArguments` |
| Bytes per argument | 1,024 | `maximumCommandArgumentBytes` |
| Bytes per quoted line | 4,096 | `maximumCommandBytes` |
| Agent `prompt` | 1,024 bytes | the prompt is one argument; schema `maxLength` 1024 |
| `terminal_send` `text` | 4,096 bytes | `maximumPromptBytes`, via `singleLine(_:maxBytes:)` |
| `send_message` text, note-node text | 16,384 bytes | `maximumTextBytes` |
| `note_write` body | 64 KiB | `maximumNoteBytes` |
| `mermaid_set` source | 16,384 bytes | `maximumTextBytes` |

All byte counts are UTF-8 bytes, and `singleLine(_:maxBytes:)` cuts on a scalar
boundary. Quoting grows a line (a `'` becomes `'\''`), so the per-argument limit
and the per-line limit are both needed.

**These are deliberate design bounds, not a measured tty limit.** Do not justify
them with `MAX_CANON`: an interactive zsh and every agent TUI run the tty in raw
mode, where that limit does not apply. The prompt bound also keeps clear of the
variadic-flag hazard fixed in `d79f9fe`.

A refusal is a `CanvasAgentShellRefusal` turned into
`invalidArgumentReason(key:reason:)`. The reason carries indices, byte counts and
limits only — never the text. `terminal_create` validates the launch line before
it creates anything, so a refused create leaves no node on the board.

### 2. A card view starts a process when one can host it; otherwise Rafu starts the pane itself

Amended 2026-11-12 (ADR 0026, amendment of that date). Before it: "a terminal
process starts only through the mounted `CanvasTerminalCard`", so a start was
lost whenever the card was unmounted or could not take the view (board on
another tab, window occluded). Now `CanvasTerminalStarter.start` picks:

- **A card can host** (`canvasResources[board].permitsLiveContent`: the board is
  the visible tab and its window is not hidden): the flow below (reveal, set
  `terminalStartRequest`, wait 2.5 s). If the card took the request and the pane
  is still not live, Rafu starts the pane itself.
- **No card can host**: `WorkspaceSession.startTerminalPane(_, background: true)`
  starts the pane and `hostCanvasTerminalView` creates the terminal view without
  mounting it, which spawns the shell. No lease, no reveal, no focus, no view
  move. A card shown later reuses the view. `terminal_create` and
  `terminal_start` report `running`, and the queued line types without a click.

The agent path still never calls `performTerminalGroupViewAction`. The detail of
the root causes is in [`canvas-live-sessions.md`](canvas-live-sessions.md),
"Agent starts without a card view".

The original card-view flow, still used when a card can host:

Root cause of the reported bug: `CanvasBoardState.terminalStartRequest` is
consumed only by a *mounted* card. A card culled by the viewport
(`visibleCards`), or shown as the compact face below 50 % zoom, never consumes
it — and the old code still replied `ok`.

`CanvasTerminalStarter.start` now:

- queues the line first, so a later start still types it;
- refuses early with a named reason — `unavailable` (no shell to start, or
  `startAvailability` says no), `refused` (the terminal manager put up its alert).
  The former `leaseCap` reason is gone (section 9);
- reveals the node: `revealCard` pans at live zoom, `zoomToCard` below it. This
  moves the user's view, and the report says so (`viewMoved`);
- sets `terminalStartRequest` only when it is `nil` or already this card, so
  another card's pending request is never overwritten;
- waits at most 2.5 s (25 steps × 100 ms), re-asking at most 3 times;
- reports `state` as `running` or `stopped`, the same words `ensemble_describe`
  uses.

### 3. "Pane live" ≠ "process running" ≠ "shell ready"

A re-entrant start is impossible: `.start` flips the pane to `.live`
synchronously and `startOrRestart` acts only on `.stopped`/`.exited`. The real
cause of a lost `terminal_send` right after `terminal_start` is the three-state
gap — `sendReply` returns false and queues nothing while the pane is live but the
process has not run yet.

The fix is an ordered per-node queue, `CanvasBoardState.pendingTerminalLines`:

- at most 8 lines per node, 15-minute expiry;
- `@ObservationIgnored`, never persisted, never logged;
- pruned when the node is removed and when the board closes (`forgetClosed`);
- drained once `controller.isProcessRunning` has held for 500 ms (5 × 100 ms)
  **and** the terminal has printed nothing for 300 ms
  (`WorkspaceTerminalController.secondsSinceLastOutput`). A terminal that never
  goes quiet (an agent redraws a spinner) gets its line 2 s (20 steps) after
  the drain first saw its process, quiet or not. No terminal skips the settle:
  the old `hasBootstrap` skip for bridge terminals typed the launch line while
  zsh was still starting, and the line showed twice (the tty echoes typeahead
  in cooked mode, then the line editor reads and echoes it again; it still ran
  once);
- the drain loop is bounded at about 10 s, one drain per node
  (`terminalLineDrains`); each line leaves the queue before the send and is
  pushed back to the front if the send refuses;
- `CanvasTerminalCard` drains through `.task(id: pane.sessionID)`, so a later
  `terminal_start` — or the user pressing Start — types the waiting lines.

The drain types **one line per 100 ms step**, and each line waits for quiet
again. `sendReply` writes a line's Return 250 ms after its text (section 10), so
the step lets that Return land before the next line's text. If line 1 starts an
interactive program, line 2 still lands inside it. That ordering is the agent's
responsibility, not Rafu's.

### 4. The IPC budget decides how long an in-call wait may be

The bridge socket timeout is 20 s
(`LauncherIPCClient.canvasBridgeTimeoutSeconds`), and Ask-mode approval can use
12 s of it (`CanvasAgentCenter.approvalWait`). **An in-call wait must stay at or
below 2.5 s.** The typing wait is the exception because it runs *after* the reply
has gone back.

### 5. Result messages carry counts, never content

The Activity log records `toolResult.message`. A result message therefore states
byte counts and states only — never the typed line, the prompt, or a message body.

### 6. A refused start must be detected by the matching alert title

`isOpenFolderErrorPresented`/`openFolderErrorTitle` is shared by six producers,
so it cannot tell a refused terminal start from anything else.
`WorkspaceSession.terminalGroupErrorTitle` and `isTerminalGroupErrorPresented`
are the only Terminal Group signal.

### 7. Swift: a task-local in a MainActor-default module

A `@TaskLocal static var` in a module with default `MainActor` isolation needs a
`nonisolated` default value (hence `nonisolated static let defaultConfirmSteps`).
A test seam that shortens a wait should be a task-local or an injected parameter,
**not** a mutable static: parallel `@MainActor` tests interleave at every `await`
and would see each other's writes.

### 8. terminal_create link, and who may receive text

- `terminal_create` with `link: true` adds a caller→new-node message edge and
  sets it live, returning `edge_id` and the mention. A link failure *after* the
  node exists is reported in the result message, not thrown — the node is real.
- `terminal_send` accepts `text` when Rafu created the node with an `agent`, or
  when `CanvasLiveBridge.connectedProvider(controllerID:)` reports a connected
  provider. A `command` that happens to start a known agent CLI only records a
  describe hint (`launchedAgents`); it never opens the text path.
- Only `claude` and `codex` register with the bridge. Rafu never scrapes
  terminal output to guess what is running.
- `send_message` success returns `delivered: true`, with "Queued … not
  acknowledged yet" in the message. Failures stay errors.
- The no-agent error points the caller at `edge_create` plus `link_set_state`.

### 9. Only a terminal that is live (or starting) holds a presentation lease

**Superseded 2026-11-12 (section 11):** the four-lease cap no longer exists.
The text below records why stopped cards do not take a lease; that still holds.

**Amended 2026-11-15 (ADR 0025 Amendment 5): the lease follows the card.**
Verified on Apple Swift 6.2 language mode, macOS 27.2; unit tests and headless
checks only, no device pass yet. Applies to `CanvasTerminalCard.swift`
(`CanvasTerminalCardBlock`, `CanvasTerminalLeaseHolder`,
`CanvasTerminalLiveRule`, `CanvasTerminalAddStart`, `startCanvasTerminalCard`,
`revealTerminalGroupWhereItLives`), `CanvasBoardResources.swift` and
`CanvasCardViews.swift`. Where the list below says a mounted card takes a lease
only on certain events, or that `onDisappear` releases it, this block governs.

Cause of the defect. The lease decides only which surface shows the one
SwiftTerm view. `WorkspaceTerminalController.makeOrReuseView` keeps that view
and its buffer while no card is mounted, so releasing the lease saved no memory.
Six defects made a running terminal read "not attached":

- D1: `onDisappear` released the lease on each cull or zoom-out, and the claim
  ran only when can-present, active, or `sessionID` changed. A lease lost while
  mounted was never reclaimed.
- D2: ⌃`, Terminals panel Hide, and the palette hide of a card terminal called
  `hideTerminalGroup`, which clears the owner while the card stays mounted.
- D3: reveal ignored boards and opened an editor tab, and `isCanvasOwned` read
  the lease, so a culled card read "Hidden".
- D4: `sizedBody` in `CanvasCardViews.swift` has the card body in two `if`
  branches. On a branch swap SwiftUI calls the new branch's `onAppear` before
  the old branch's `onDisappear` (probe-verified, macOS 27), so the old
  instance cleared the lease the new one had just taken.
- D5: a focused terminal unmounted below 50 % zoom.
- D6 (not confirmed): after a board reload `installCanvasResources` makes new
  resources with no owner, and `WorkspaceCanvasView` keeps its identity, so
  `present(owner:)` may not run again. Fix: the `.onChange(of: ObjectIdentifier(board))`
  block also calls `canvasResources[board.id]?.present(owner:)`. Whether the
  defect occurred in the app is unconfirmed.

Rules now.

- **No release on unmount.** The lease is released only on board hide or window
  hide (`stopAll`), card removal, Transfer Here, group close, `hideTerminalGroup`,
  `CanvasBoardResources.prune()` (`releaseCanvasTerminalLeasesWithoutCards`: the
  board's owner entries whose group has no card), and undo of a move.
- **Level-triggered claim.** `CanvasTerminalCardBlock.decide(isRunning:holder:boardCanPresent:)`
  returns `.live`, `.claim`, `.heldElsewhere(holder)` or `.notRunning`. A running
  terminal with a free lease is `.claim`: the card claims it in
  `.onChange(of: block, initial: true)` and draws an empty terminal background
  for that frame, with no button. This heals D2 and D4.
- **Holders.** `CanvasTerminalLeaseHolder` is `none`, `thisBoard`, `otherBoard`
  or `editorTab`. `editorTab` is reported only when no board owns the group and
  its `.terminalGroup` tab is the selected tab of an editor group (Transfer Here
  with the board visible in a second editor group must not take the lease back).
- **Placeholder only when held elsewhere.** "Show Here" and the text "This
  terminal is shown in an editor tab." or "This terminal is shown on another
  Ensemble." appear only for `.editorTab` or `.otherBoard`. A board view that
  cannot present shows "This terminal is shown in another view." with no
  button.
- **Focused terminal stays live.** `CanvasTerminalLiveRule.isLive`: scale >= 0.5,
  or content-active and scale >= 0.25 (`CanvasCardShell.faceContent` and
  `resizeOverlay`). Other card kinds keep 50 %.
- **Reveal goes to the card.** `revealTerminalGroupWhereItLives` selects the
  board that shows the group and focuses the card; if the group has its own
  editor tab and no board holds the lease, it selects that tab; otherwise it
  calls `revealTerminalGroup`, which move and undo flows still use. Callers:
  Terminals panel, `revealTerminalSession`, the tab switcher. The Terminals
  panel and the tab switcher label a group with a card on a presented board "On
  an Ensemble" (`canvasCardTerminalGroupIDs`).
- **A user add starts the shell.** `addCanvasTerminal` is add plus
  `startCanvasTerminalCard`. Mode by `CanvasTerminalAddStart.mode`: foreground
  when the board permits live content, the zoom face is live, and the board holds
  the lease: the card takes focus and the pane starts with `startTerminalPane`.
  Otherwise background: `board.select([cardID])` and
  `startTerminalPane(_, background: true)`, with no view move. Nuance:
  `startTerminalPane` without `background` reveals the group as an editor tab
  unless `selectedTerminalGroupID == groupID`, so the foreground path checks
  that first and falls back to background. Not used: `terminalStartRequest` (it is
  not consumed while the card is unmounted and it blocks other cards) and
  `CanvasTerminalStarter.start` (it moves the view).
- **Test nuance.** A test that uses any user terminal add path must set
  `spawnsHeadlessCanvasTerminals = false`. Tests that set `canvasTerminalOwners`
  directly (`CanvasNodeInteractionTests`, `CanvasIntegrationTests`) still pass
  unchanged.

Unverified: keyboard focus at mount; readability of a focused terminal at
25–50 %; the Terminals panel may update late because `canvasResources` is
not observed; undo of an add leaves a parked running shell; two cards for one
group are both live (pre-existing).

**⌃` and Ensemble terminals (corrected 2027-01-01).** Each card's terminal is a
parked group, so `toggleTerminal()` took the newest card's terminal (for example a
running agent) and opened it in an editor tab. It now skips each group that is on
an Ensemble (`isOnEnsemble`), and with a board in front it does not hide the
focused card's terminal. It shows the terminal that the user hid, or a new one.

**Closing a split pane of an Ensemble terminal (corrected 2027-01-01).** Ensemble
groups are not in `retainedPaneCount`, but `finalizeClose` always took 1 from it.
With no other terminal in the window the count was -1, and the close failed with
"TerminalGroupSnapshotError error 1" (`retainedPaneLimitExceeded`). A change to a
group must use the same rule as the count: 0 for a group in `ensembleGroupIDs`.

Tests: `CanvasTerminalAddStartTests`, `CanvasTerminalLeaseTests`. Run
`swift test --filter "CanvasTerminalAddStartTests|CanvasTerminalLeaseTests"`.

The ADR 0025 lease cap was four Ensemble terminals per window (ADR 0023). A
mounted card used to take a lease whenever its board could present, also when
its pane was stopped. Four stopped cards on screen then filled the cap, and the
fifth start failed with "Four Ensemble terminals already hold a live view"
while nothing ran.

Now:

- a card takes a lease on mount only when it has a controller to show
  (live, or exited with its last output); a stopped card takes none;
- the card's Start/Restart (`startOrRestart`, which also serves
  `terminalStartRequest`) takes the lease **before** it starts the pane, through
  `WorkspaceSession.claimCanvasTerminalLease`. Without that, a card whose lease
  was released would start and then show "Terminal view is not attached";
- `.task(id: pane.sessionID)` takes the lease when a session appears by any
  other path;
- (Removed 2026-11-12.) At the cap, `claimCanvasTerminalLease` and the
  starter's `leaseBlocked` first called `releaseIdleCanvasTerminalLeases`.
  Both and the cap are deleted; `claimCanvasTerminalLease` now only refuses a
  group another board already holds.

### 10. Return is CR, not LF, and it goes in a second write

Every typed line (`terminal_send`, queued launch lines, notch and notification
replies, Agent History resume, agent hand-off) goes through
`WorkspaceTerminalController.sendReply`, which uses `TerminalReplyWriter`:

- Return is `"\r"` (0x0D). Agent TUIs put the tty in raw mode, so the kernel
  does not map CR and LF. Claude Code (ink) and Codex (crossterm) read 0x0A as
  Ctrl-J, which **inserts a newline** in their prompt; only 0x0D submits. zsh's
  ZLE accepts both, which is why `text + "\n"` looked right in a shell and
  failed in every agent: "hi" sat in the prompt with an empty line under it.
- The text is written first and `"\r"` **250 ms** later in a second write.
  Codex detects a paste by timing: an Enter that arrives within about 120 ms
  of a fast burst of characters is kept as a newline. With 50 ms (verified
  2026-11-09, Codex v0.167.0, voice `terminal_send`), a 335-byte line was
  submitted and the next 282-byte line was not: the text sat in the prompt with
  the cursor on a new line.
- When the program turned bracketed-paste mode on (SwiftTerm
  `Terminal.bracketedPasteMode`; Claude Code, Codex and zsh do), the text is
  sent as an explicit paste, `ESC[200~` text `ESC[201~`, so the CR is a key
  press and never part of a paste. Callers already refuse control characters
  in a line, so the text cannot end the paste early.
- The Ensemble drain does not type the next queued line while the previous
  line still owes its Return (`WorkspaceTerminalController.isReturnPending`).
- Order: a line that still owes its CR writes it at once when the next line
  arrives (`flushReturn` before the text), so lines never interleave whoever
  calls and however fast. The drain also paces one line per step.
- The owed CR is dropped (`discard`) when the process exits or the controller
  shuts down, so it never reaches the next process.
- `sendReply` still returns `true` once the text is written and `false` when
  no process runs; the delayed CR does not change that.
- `sendReturn` (channel-prompt confirmer) flushes an owed CR first, then
  writes one CR.

## Why it matters

An agent that gets `ok` for a start that never happened, or a `terminal_send`
that is silently dropped, cannot recover — it has no way to see the board. The
queue plus the reveal plus the honest `running`/`stopped` state make the failure
either visible or self-healing. The byte bounds and the counts-only reporting are
what keep a prompt out of the shell grammar and out of the Activity log.

## Reproduction or evidence

Verified on this change (2026-10-25):

- `./script/format.sh --lint` clean.
- `./script/build.sh` with 0 source warnings. Only the pre-existing SwiftPM
  "missing creator for mutated node … SwiftTerm bundle" notice appears.
- `./script/test.sh` (parallel): 2,885 tests in 203 suites passed in 16.1 s.
- `./script/test.sh --no-parallel` (CI mode): 2,885 tests passed in 47.4 s.
- `./script/build_and_run.sh --verify`: exit 0.

**Not yet verified — a live MCP pass inside Rafu Lightning.** Still open: an
off-screen / zoomed-out create; `terminal_start` followed at once by
`terminal_send`; the 500 ms settle against heavy rc files; the 4-terminal lease
cap; Ask mode; the `CanvasTerminalCard` `.task(id: pane.sessionID)` drain; the
refused-start alert path.

2026-11-09 live voice test (transcript `voice-20261109-134202-a9e3.jsonl`):
`terminal_send` "hi" into Claude Code and into Codex inserted a newline and did
not submit (LF); the `claude` launch line showed twice above and in the prompt
(no settle for a bridge terminal); with four **stopped** cards on screen a
start failed with the lease-cap message. Fixed by sections 3, 9 and 10. Unit
evidence: `TerminalReplyWriterTests` (text then CR, never LF; two lines never
interleave; refused and discarded CR), `CanvasTerminalStartTests`
(`drainWaitsForQuiet`, `drainTypesAfterTheQuietWait`,
`ensembleTerminalsHaveNoLeaseCap`). A
live re-check in Rafu Lightning is still owed (see the voice-control phase
manual checks).

### 11. An agent's `node_remove` on a terminal is silent; Ensemble terminals have no count limit

Applies to: `CanvasAgentActions.nodeRemove`, `WorkspaceSession
.removeCanvasTerminalCardForAgent`, `closeTerminalGroupWithoutConfirmation`,
`TerminalGroupRuntime.ensembleGroupIDs`. Verified 2026-11-12 on Swift 6.2,
macOS 26 (Darwin 27).

**Close.** The user's close of a running terminal card goes through
`closeCanvasTerminalCard` and `requestTerminalGroupClose`, which sets
`pendingTerminalGroupClose` and shows the "Close Terminal Group?" sheet when a
process runs. The old agent path reused it, so an agent's `node_remove` left that
sheet open (and did not remove the node until the user confirmed). It also did
nothing, while it still answered "Removed", when another terminal or Ensemble
sheet was open (`isTerminalGroupModalInputBlocked`). Now the agent path calls
`closeTerminalGroupWithoutConfirmation`: `prepareClose`, then `finalizeClose`
(which stops every process), drops the editor tab, and removes the card and its
edges in one board edit (`removeCanvasCards`). It never touches
`pendingTerminalGroupClose` of another group. The Agent control approval (Ask) or
Allow is the only prompt. No board notice appears, because
`CanvasAgentProvenanceStore.noteEdit` finds no card to name after a removal. Undo
restores the node and its edges; the node then has no group, so it shows the
Start Terminal Here block and no process comes back. The user's own close keeps
its confirmation.

**Count limit.** Ensemble terminals are exempt from the window's 20-group,
200-retained-pane and 200-live-session bounds, and the four-lease cap is gone
(ADR 0024 Amendment 1). Any new creation path that adds an Ensemble card for a
new group must call `insertStoppedSavedGroup(_:ensemble: true)`; a plain call
counts toward the tab bounds and fails at 20 groups. `CanvasLimits.cards`
(100 nodes) is still the practical ceiling.

**Evidence.** `CanvasAgentActionsTests.agentRemovalOfRunningTerminalIsSilent`,
`agentRemovalOfTerminalAsksOnceThenStaysSilent`,
`agentCreatesTerminalsPastTheOldBounds`; `EnsembleTerminalCapacityTests`.
Run `swift test --filter EnsembleTerminalCapacityTests`.

### 12. One typed line for each roster agent: `CanvasAgentStartLine` (2026-12-07)

Applies to: `Sources/RafuApp/Canvas/Integration/CanvasAgentStartLine.swift`, `CanvasAgentProfileActions.swift`,
`CanvasAgentActions.swift` (`terminal_create`), `Sources/RafuApp/Terminal/AgentTerminalLaunchService.swift`
(`AgentTerminalLaunchShape.forCLI`). Verified on Swift 6.4.2, macOS 27.2.x; unit tests only (`CanvasAgentStartLineTests`).

- **One source.** A start from the Agents pane, a drag of its row, the Add palette, the menu bar, the command palette,
  and `terminal_create` all take the line from `CanvasAgentStartLine`: the **bare command name** from
  `CanvasAgentLaunch.executables` plus the roster's interactive arguments. Lines: `claude`, `codex`, `opencode`,
  `cline --tui`, `kimi`, `gemini`, `cursor-agent`, `agy`. `agentName(_:)` is an exhaustive `switch`, so a new roster
  agent fails to compile until it has a name.
- **Why a bare name and not the roster's absolute path.** Each Ensemble terminal has a private wrapper folder at the
  front of `PATH` with wrappers for `claude`, `codex` and `agy` (`CanvasBridgeLaunch.wrapperProviders`). The wrapper
  gives the agent Rafu's tools and the node's account. An absolute path goes around the wrapper, so `agy` would start
  with no Ensemble connection.
- **Cline.** `AgentTerminalLaunchShape.forCLI(.cline)` is the only roster shape with interactive arguments
  (`--tui`). Before this change the pane typed `cline --tui` and `terminal_create` typed `cline`; now both use
  `cline --tui`.
- **Known limit.** If the command is not on the `PATH` of the node's login shell, the visible node shows "command not
  found". Nothing runs hidden.
- **Antigravity state.** A line that Rafu types is the same case as a hand-typed `agy` for the status: the plain shell
  environment sets the OSC 7501 variable, and the foreground sample finds the agent (the fix of the first idle report
  of a typed `agy` covers it). Only the `agy` line arms the folder-trust watch (`CanvasAgentStartLine.startsAntigravity`;
  test "Only the agy line arms the folder-trust watch").
- **Who types the queued line from the pane.** `addAgentNode` queues the line and starts the node; the mounted card
  types it (as for Claude Code and Codex). Tests assert the queued line directly, with no real shell.

## Verification

```bash
./script/format.sh --lint
./script/build.sh
./script/test.sh
./script/test.sh --no-parallel
./script/build_and_run.sh --verify
swift test --filter CanvasAgentStartLineTests
```

## Related code, ADRs, and phases

- `Sources/RafuCore/CanvasBridge/CanvasAgentTools.swift`,
  `CanvasBridgeMCPServer.swift`
- `Sources/RafuApp/Canvas/Integration/CanvasTerminalStarter.swift`,
  `CanvasAgentActions.swift`, `CanvasBoardState.swift`, `CanvasLiveBridge.swift`
- `Sources/RafuApp/Terminal/TerminalReplyWriter.swift`,
  `WorkspaceTerminalController.swift` (`sendReply`, `sendReturn`,
  `secondsSinceLastOutput`)
- ADR 0023 (Terminal Group editor tab), ADR 0025, ADR 0026
- Phase: [`../plans/phases/ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), workstream X4
- [`canvas-live-sessions.md`](canvas-live-sessions.md),
  [`ensemble-bridge-resilience.md`](ensemble-bridge-resilience.md)
