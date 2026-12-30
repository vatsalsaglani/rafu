# Rafu answers the Antigravity folder-trust dialog

- Applies to: `Sources/RafuCore/CanvasBridge/AntigravityTrustPrompt.swift`, `CanvasChannelPrompt.swift` (`CanvasChannelPromptWatch`), `Sources/RafuApp/Canvas/Integration/CanvasChannelPromptConfirmer.swift` (`CanvasPromptKind`), `CanvasLiveBridge.recordAntigravityLaunch`, `WorkspaceTerminalController` (launch record), and the Settings copy `EnsembleAntigravityTrustCopy`.
- Last verified: macOS 27.2, `agy` 1.5.20, 2026-11-29. Unit tests passed in both modes on `main` (see the work log in the phase document). The dialog text was copied from two screenshots; the exact column spacing is not known. No live hand test of the Return answer is in the handoff.

## Rule or observed behavior

- This reverses an earlier written rule for ONE agent. Before, the documents said Rafu never answers folder trust. For Claude Code that is still true (the Claude Code watch only waits longer while its trust dialog shows). For Antigravity, Rafu now presses Return once on "Do you trust the contents of this project?" to choose the preselected "Yes, I trust this folder". The user decided this on 2026-11-29. The decision record that makes Antigravity a supported agent is accepted ([`0050`](../decisions/0050-antigravity-as-a-supported-agent.md)); this note does not replace it.
- Gates, all of them (`AntigravityTrustPrompt.mayConfirm`):
  1. Settings ▸ Ensemble "Trust the folder when Rafu starts Antigravity" is on (`agents.antigravity.trustFolder`, default on).
  2. Rafu's own code started this `agy`: a launch record, never an inference from terminal text. Three triggers: an Agent Terminal specification whose provider is Antigravity, an `agy` launch line that an Ensemble tool typed (`CanvasAgentLaunch.startsAntigravity`), and (added 2026-12-07 on the user's decision) an `agy` started on an Ensemble from the Agents pane ("Start on Ensemble", the main Start button with an Ensemble selected, or a drag of the row) or from the Add palette, menu bar or command palette entry. The last trigger goes through `CanvasAgentProfiles.addAgentNode(cli:...)`, which queues the line with `startsAntigravity: CanvasAgentStartLine.startsAntigravity(cli)`; only the `agy` line sets it. A hand-typed `agy` is never answered.
  3. A terminal that is not on a board (an Agent Terminal tab) is answered. On a board only Agent control Allow answers (Off and Ask do not).
- The machine is the same as for the Claude Code channel dialog: one task for each launch, at most four samples a second of the visible rows, 60 s window, a one-second look while a gate is closed (no row is read), exactly one Return, one notice on a board, states-only logging (`Antigravity trust prompt`). The prompt kind is a value (`CanvasPromptKind`), so the watch has no second copy. For Antigravity `keepsWaiting` is always false: the window never extends.
- The `agy` watch ends early when the empty prompt (`AntigravityPromptScreen.showsIdlePrompt`) shows for one second with no dialog. This matters for the chat: `ChatTerminalReadiness` holds each message while the watch runs. Seen on 2026-12-30: the folder was trusted already, and a message waited the full 60 seconds. On a board in Ask or Off no row is read, so the watch still runs to its end there.
- Matcher (`AntigravityTrustPrompt.matches`, pure): an "Accessing workspace:" row; the title (wrapped rows joined); exactly one row that is a selection mark and "Yes, I trust this folder"; "No, exit" as the next row with content and with no mark; after it only blank rows, at most one key-hint row (`↑/↓ Navigate · enter Confirm`) and at most one status row (`auto · Gemini 4 Neon · high`, whose first part must be a known mode name). Anything else below (a permission question, agent text) gives no match. Any code fence in view gives no match. NUL cells count as spaces. Selection marks accepted: `>`, `❯`, `›`, `▸`, `▶`.
- The board notices are "Rafu trusted this folder for Antigravity." and "Rafu could not answer Antigravity's folder question; answer it in the terminal."
- A trusted folder lets `agy` load hooks, MCP servers and plugins from that folder. The Settings footer says so.

## Why it matters

- The answer is a trust grant for a folder. The gates keep it to terminals Rafu started, with a visible switch, and, on a board, to Allow.
- A resume of a conversation from another folder asks for trust again (see [`antigravity-cli.md`](antigravity-cli.md)). Rafu resumes only in the session's own folder. Resume in Ensemble and a board handoff type a line into a shell with no launch record, so a trust question there stays for the user (expected from the design; not hand-tested). The pane's Start on Ensemble and the drag are NOT in that group since 2026-12-07: the advisor first recommended no launch record for them, and the user decided to arm the watch. The gates of items 1 and 3 still apply to them (not hand-tested for this trigger).

## Reproduction or evidence

- `Tests/RafuCoreTests/AntigravityTrustPromptTests.swift` (matcher and gate) and `Tests/RafuAppTests/Canvas/AntigravityTrustConfirmerTests.swift` (watch with a fake clock). The Claude Code channel prompt tests passed with no edit.

## Verification

```bash
swift test --filter AntigravityTrustPromptTests
swift test --filter AntigravityTrustConfirmerTests
```

Hand check owed (Rafu Lightning only): start Antigravity from the Agent Terminal sheet in a folder that is not trusted yet; the dialog closes by itself. Then the same in an Ensemble terminal with Agent control Ask (no answer) and Allow (answer plus notice). Then type `agy` by hand (no answer).

## Related code, ADRs, and phases

- Earlier rule and the Claude Code dialog: [`canvas-live-sessions.md`](canvas-live-sessions.md) (development-channel prompt) and the decision record about Ensemble live session links (ADR 0026), which still says folder trust is never answered. That sentence is true for Claude Code only.
- [`antigravity-cli.md`](antigravity-cli.md), [`agent-prompt-coverage.md`](agent-prompt-coverage.md).
