# Rafu agent guide

## Mission and current checkpoint

Rafu is a small, native macOS repository companion for focused edits beside terminal-based coding agents. It is not a general IDE. Protect the product's defining constraints: native interaction, predictable memory, explicit user control, and a deliberately narrow feature set.

The repository is currently at the **pre-initial-push workbench checkpoint**. The active acceptance contract is [`docs/plans/phases/pre-initial-push-workbench.md`](docs/plans/phases/pre-initial-push-workbench.md). It intentionally pulls polished local editing, search, Markdown, Git, themes, provider-backed commit drafting, restoration, and workbench navigation forward before the user creates the first commit in Rafu. Developer ID signing, notarization, and Sparkle self-updates are also pulled forward in the release pipeline (gated on GitHub secrets; see the decision record about app updates with Sparkle and signed releases, ADR 0058). SSH and the remaining Phase 5 hardening remain later phases.

Explicit initial-product non-goals include an extension host, embedded coding agent, debugger, collaboration, full LSP ecosystem, custom SSH stack, and per-document web views. The embedded terminal was originally a non-goal; ADR 0004 adopted a lazy, bounded SwiftTerm boundary, and ADR 0023 now defines one Terminal Group editor tab with bounded panes and inert saved layouts. It preserves explicit user start, no automatic command execution, no task runner, and no process restoration; see [`docs/plans/phases/terminal-groups.md`](docs/plans/phases/terminal-groups.md). Language servers were likewise excluded under the "full LSP ecosystem" non-goal; the user narrowed that in ADR 0005 — an opt-in, memory-bounded LSP client with a transparent, user-controlled server registry over Tree-sitter fallbacks, no extension host and no always-on servers (see [`docs/plans/phases/language-intelligence.md`](docs/plans/phases/language-intelligence.md)). The "embedded coding agent" non-goal still holds. The old Ensemble (runs, workflows, coordinator, file-based handoffs, worktrees, gated merge-back) was removed. The board formerly called Canvas is now named **Ensemble** in all user-visible strings. Agents that run in Ensemble terminals control the board through Rafu's MCP tools (`Sources/RafuCore/CanvasBridge/CanvasAgentTools.swift`). Every mutation is visible and can be undone, and each Ensemble has an Agent control setting (Off / Ask / Allow, default Ask). Processes start only in visible terminal nodes, with three exceptions: the hidden meeting agent described below, the hidden `agy -p /usage` run for the opt-in Antigravity usage card (the decision record about the hidden Antigravity usage run, ADR 0051), and the hidden `grok usage --json` run for the opt-in Grok Build usage card (the decision record about the hidden Grok usage run, ADR 0059). Supported agent CLIs: Claude Code, Codex, Antigravity (`agy`; the decision record about Antigravity as a supported agent, ADR 0050), Grok Build (`grok`; it replaced the Cursor CLI row on 2026-12-07; the decision records about the hidden Grok usage run, ADR 0059, and about Grok Build receiving Ensemble messages, ADR 0060) and the other roster entries. Rafu embeds no agent. Ensemble agents never receive Rafu-held credentials; Rafu features may use the user's provider key from Keychain (ADR 0035; see [`docs/plans/phases/ensemble-canvas.md`](docs/plans/phases/ensemble-canvas.md)). Naming: internal Swift symbols keep the `Canvas*` prefix (board) and the `Conductor*` prefix (agent CLI ids and adapters). Never introduce "Conductor" or "Canvas" into a new user-facing string.

Round-2 additions: multi-folder workspaces (`Sources/RafuApp/Workspace/`); Agent History, read-only (`Sources/RafuApp/AgentHistory/`); agent hooks (`Sources/RafuApp/AgentTracking/`, helper `Sources/RafuAgentEventHelper/`); Now Playing through the vendored BSD-3 MediaRemote adapter (`Vendor/MediaRemoteAdapter/`).

Meetings: an app-level feature that is not tied to a workspace. Rafu records a call on two tracks, writes the transcript on the Mac (Nemotron, Apple speech or WhisperKit for the text; Nemotron 3 or SpeakerKit for the speakers; the downloaded engines run in a helper process), and keeps meetings in its app data. A meeting never shows as a workspace file, a Git change or a search result. Export is Markdown, on a user action. For a question about one meeting, or for speaker-name suggestions, and only on an explicit user action, Rafu may start the user's Claude Code or Codex with no visible terminal. Two runs need no user action for each run (the decision record about the probe and the automatic summary, ADR 0049): a probe with fixed text and no meeting text, and one title and summary run after each processing job. The summary is on by default and the Settings switch `meetings.autoSummary` turns it off. Claude Code reads the files of that one meeting, read-only. Codex gets the text of that one meeting on standard input. It gets no Rafu-held credential. This is one of three exceptions to the visible-terminal rule (the decision record about a meeting agent with no visible terminal, ADR 0046; the others are the hidden Antigravity usage run, ADR 0051, and the hidden Grok usage run, ADR 0059); each other hidden process needs its own decision record. Other agents read meetings only when the user turns on Settings ▸ Meetings ▸ "Allow agents to read your meetings" (default off). Meetings writes a diagnostics log with no transcript text; the user exports it by hand. Meetings needs macOS 26; the package minimum stays macOS 15. See [`docs/plans/phases/meetings.md`](docs/plans/phases/meetings.md).

Only report to me in ASD-STE100 Simplified Technical English

Never refer to an ADR, phase, work package, gate, question or ticket by number or ID alone. The user does not remember them. Always say what it is in words and, when possible, give a short example. Wrong: "ADR 0041 needs an update." Right: "The decision record about answering agent requests from the Up next row (ADR 0041) needs an update." The number may follow in brackets. This applies to reports, plan notes and briefs written for agents.


## Other agents run on the Ensemble board

An agent may run its own CLI's subagents inside itself: Claude Code runs its advisor, implementor and documentor subagents (Fable, Opus, Sonnet) in the session, and Codex runs Codex subagents. An agent of another CLI or model (Codex, for example "Astra" = `codex -m gpt-6.3-astra`; Claude Code; Antigravity `agy`; Grok Build `grok`) always runs on the Ensemble board in a linked terminal: load the `rafu-ensemble` skill, call `terminal_create` with `link: true` and a one-line prompt that names a brief file, then check `ensemble_describe` and `list_connections`. Never start it as a hidden process (`codex exec`, `claude -p`, `agy -p`, `grok -p`): the user cannot see it, stop it, or read its messages, and Rafu must use its own Ensemble. (User direction, 2026-12-16.) Rafu's own hidden runs (the meeting agent, the Antigravity and Grok usage runs) are product features with their own decision records, not agent delegation.

## Sources of truth

Apply guidance in this order:

1. The user's explicit current direction. When it intentionally changes a durable decision, update or supersede the affected ADR in the same work.
2. Accepted decisions in [`docs/decisions/`](docs/decisions/).
3. The active phase/worktree plan for execution scope, ownership, order, and gates.
4. [`docs/plans/rafu_product_architecture_plan.md`](docs/plans/rafu_product_architecture_plan.md), the canonical product plan.
5. Verified engineering notes indexed by [`docs/references/README.md`](docs/references/README.md).
6. Skill and plugin guidance.

[`docs/plans/rafu_plan.html`](docs/plans/rafu_plan.html) is a visual rendering of the canonical Markdown plan, not a second specification. Plan v0.4 supersedes stale v0.3 naming in the raw theme artifacts: use **Rafu**, **Indigo**, and **Khadi**, not Darn or Linen.

An active phase brief cannot silently supersede an ADR. When non-user sources disagree, follow the accepted decision or record the unresolved choice and add a superseding ADR before making a durable commitment.

## Start every implementation task here

1. Read this file, the active phase document in [`docs/plans/phases/`](docs/plans/phases/), and every reference it marks as required.
2. Inspect `git status --short --branch` and preserve unrelated user changes.
3. Confirm the task's owned paths and phase boundary before editing.
4. Select skills using [`docs/references/skill-routing.md`](docs/references/skill-routing.md). Skill examples never override Rafu's macOS architecture.
5. Decide what evidence will prove the change: build, tests, launch behavior, logs, trace, memory measurement, or an explicit manual check.

## Canonical commands

- Build everything: `swift build`
- Run all tests: `swift test`
- Exercise the CLI: `swift run rafu --help`
- Build and launch the local Rafu Lightning app bundle: `./script/build_and_run.sh`
- Build, launch, and verify the Rafu Lightning process:
  `./script/build_and_run.sh --verify`

The Codex Run action lives in [`.codex/environments/environment.toml`](.codex/environments/environment.toml) and must call the same build-and-run script. Do not launch the SwiftUI product as a raw SwiftPM executable for normal GUI verification; stage and open a real `.app` bundle.

See [`docs/references/build-and-run.md`](docs/references/build-and-run.md) for the supported modes and troubleshooting contract.

### App variant safety

Agents build, launch, inspect, and stop only **Rafu Lightning**. Never run
`pkill` or `pgrep` against a bare process named `Rafu`; that is the user's
release editor. Release builds are a CI action, not a normal local workflow.
The only exception is a phase contract that explicitly requires non-launching
release-package validation.
The Rafu Lightning process name is `RafuLightning` (no space); find it with
`pgrep -x RafuLightning`.

### Build lock: check it before you conclude "the build hung"

SwiftPM serializes on `.build/.lock`. A second `swift build`/`swift test` does not fail fast on a busy `.build` — it blocks on `flock` with **no output at all**, so it looks exactly like a slow compile. Multiple agent sessions on one checkout hit this constantly, and a build killed mid-flight leaves the lock file behind with no live holder, after which every later invocation waits forever on nothing.

**Run one SwiftPM invocation at a time.** Backgrounding a long suite is fine — blocking a session on it is not — but a backgrounded run still owns the checkout, and starting a second against it strands both and leaves a stale lock behind. If you background one, treat the checkout as busy until it reports.

**Never sit on a silent `swift build`/`swift test` for ten minutes.** Before diagnosing a hang, and before any long run, clear the lock:

```bash
./script/await_build_lock.sh    # 0 = free (or stale lock cleared), 1 = a real build is running
```

`script/build.sh` and `script/test.sh` already call it, so prefer those over bare `swift build`/`swift test`.

The rule it implements — apply it by hand if you invoke SwiftPM directly:

1. No `.build/.lock` → proceed.
2. Lock present: ask whether it is **held** or merely **present**. `lsof -t .build/.lock` lists live `flock` holders; the file's contents are the owning pid.
3. Holder alive → a real build is running. Wait ~3 minutes and re-check, up to 4 attempts. Do not kill it and do not delete the lock.
4. No `lsof` holder **and** the recorded pid is dead → the lock is stale. Remove it and proceed.
5. Still held after every attempt → stop and say so. Do not force it.

Only remove the lock when *both* signals say nobody owns it. `lsof` alone can miss a process mid-startup; a recycled pid can make a dead owner look alive.

A silent SwiftPM invocation is a lock question until proven otherwise. A genuinely slow build still prints progress.

### Never poll — no `until`/`while` wait loops

**Do not write a shell loop that waits for something to finish.** No `while kill -0 <pid>; do sleep …; done`, no `until [ -f … ]; do sleep …; done`, no `sleep 300 && check`. This is a standing rule, not a preference.

Run long work as a single backgrounded command and let the harness's completion notification wake you. A wait loop does not make the work finish sooner — it blocks a slot, hides the real exit status behind the loop's, and stacks up when several agents do it at once. `script/await_build_lock.sh` is the *only* sanctioned wait, because it is bounded, it distinguishes a held lock from a stale one, and it gives up loudly instead of spinning.

The correct shapes:

- Long build/test → one background invocation of `script/build.sh` / `script/test.sh`; do something else, or end the turn and wait to be notified.
- Lock contention → **serialize by not starting**. If another SwiftPM process holds `.build/.lock`, do not queue a second run behind a loop; wait for the notification from the run that is already going, or start yours after it reports.
- Something genuinely external and untracked (CI, a deploy) → one scheduled wake-up sized to how fast that state actually changes, never a tight poll.

A wait loop that times out reports the *loop's* failure, not the work's. That is how a lock-starved run gets misread as a failing test suite — the log says "exit 1" while zero tests ever ran.

### Worktree build cache: delete it when you finish

One `.build` is 2–5 GB. Phase worktrees accumulate silently: this repository reached **20 build directories totalling 48 GB with 13 GB of disk left**, which is one fan-out away from the next agent's build dying on ENOSPC. SwiftPM does not fail cleanly when the disk fills — you get corrupt module caches and "cannot find type in scope" errors that read like source bugs, so the agent that hits it wastes its run debugging your code instead of the disk.

**If you are working in a git worktree — not the primary checkout on `main` or a long-lived `dev` branch — delete the build cache as your final step**, after your gates are green and every commit is made:

```bash
rm -rf .build
```

Ordering is the whole rule. Never delete it *before* the gates pass, and never as a way to make a failing build go away: a broken build is a real signal, and a cold rebuild that "fixes" it has only hidden something. Deleting last costs nothing — the branch is committed, and anyone who needs to rebuild can.

Do **not** do this in the primary checkout. The coordinator builds, tests, and launches there on every merge, and a cold rebuild there is minutes off each one.

The coordinator reclaims already-merged worktrees on `main` with the guarded sweep in [`docs/references/build-and-run.md`](docs/references/build-and-run.md) — merged branches only, never the primary checkout, never a worktree with a live process.

## Architecture invariants

- Use SwiftUI for scenes, window composition, toolbars, commands, settings, sheets, and observable UI metadata.
- Use a narrow AppKit/TextKit 2 boundary for the editor and responder-chain behavior SwiftUI cannot provide cleanly.
- Use `WindowGroup` for independent workspace windows. Each window owns exactly one `WorkspaceSession` and its ephemeral selection/layout state.
- Never place a document's live full text in SwiftUI observable state. `NSTextStorage`/`NSTextView` own live text; observation exposes only small metadata such as identity, revision, dirty state, selection metadata, and connection state.
- Keep UI-visible coordination on `@MainActor`. File I/O, syntax parsing, SSH, Git, AI, and other blocking or CPU-heavy work must be isolated away from the main actor, cancellable where relevant, and reviewed for `Sendable` correctness.
- Local and SSH workspaces share domain models and a `WorkspaceFileSystem` boundary. Views must not become parallel local/remote implementations.
- A remote path is not a local `file://` URL. Preserve workspace identity and remote path semantics explicitly.
- Use system `/usr/bin/ssh`; never build a second SSH configuration or authentication authority.
- Spawn processes with an executable plus argument array. Never interpolate workspace, Git, SSH, or user input into a shell command string.
- Keep Git and AI explicit. No automatic commit, no automatic diff transmission, and no silent overwrite of external changes. One exception: the automatic meeting title and summary after processing (on by default, Settings switch, agent named on the summary block; see the decision record about the meeting agent probe and automatic summary, ADR 0049).
- Store secrets in Keychain, never `UserDefaults`, source files, fixtures, or logs. Never log document text, diffs, credentials, askpass responses, or API request bodies.
- Keep Markdown preview native and shared through the approved MarkdownUI boundary. Do not add one `WKWebView` per document.
- Do not introduce an extension/plugin runtime or long-lived language servers without an explicit product-strategy ADR.

## Swift and module rules

- Use Swift 6.2 language mode with strict concurrency checking.
- The GUI target uses default `MainActor` isolation because it is UI/lifecycle-heavy. Shared domain and CLI targets remain nonisolated by default; actor boundaries there must be explicit.
- Prefer value types that honestly conform to `Sendable`. Do not use `@unchecked Sendable` as a compiler escape hatch.
- Prefer `@Observable` plus private `@State` ownership for new UI reference state. Pass injected observable models explicitly; use `@Bindable` only when a child needs bindings.
- Keep `@State` and `@FocusState` private. Do not mark parent-provided values as `@State`.
- Keep business logic, process execution, networking, and filesystem access out of SwiftUI view bodies.
- Keep views small and responsibility-focused. Extract real `View` types for independent sections rather than growing one `ContentView` or using large computed subviews.
- Use stable identity in lists and file trees. Do not sort, parse, format paths, generate icons, or perform other expensive work in `body`.
- Prefer Foundation and Apple frameworks until a phase plan explicitly approves a dependency. Evaluate editor, Tree-sitter, Markdown, and remote-protocol dependencies behind replaceable boundaries before adoption.

## macOS interface rules

- Design for pointer, keyboard, menus, accessibility, and multiple windows from the first implementation.
- Use standard scenes and controls before custom chrome: `WindowGroup`, `Settings`, commands, toolbars, `NavigationSplitView`, inspectors, native lists, sheets, and alerts.
- Follow ADR 0002: one visually quiet Files/Search/Source Control Navigator selected by an icon-only activity strip, one system sidebar toggle, and editor-hosted diffs/details. Do not reintroduce a permanent Git inspector or compressed principal-toolbar file icon.
- Keep the editor canvas opaque and calm by default; the only translucency is the opt-in frosted window base, the opt-in Real frost look of a terminal card that has no focus, and the glass of the replies above the board message field (ADR 0038). Reserve color for meaning, and never communicate Git or connection state using color alone.
- Use system-adaptive chrome. Indigo/Khadi tokens style editor/content surfaces; paint frame surfaces (titlebar row, rail, sidebar, status bar, deck gutter) through `rafuFrameSurface`, never a direct opaque fill; no material or blur anywhere else (ADR 0038).
- Important actions need a visible UI path and a menu/keyboard path. Do not hide core actions behind gestures or icon-only context menus.
- Respect VoiceOver, Full Keyboard Access, Reduce Motion, Reduce Transparency, Increase Contrast, and user text settings. Reduce Transparency and Increase Contrast force the solid window background.
- Frequent keyboard actions and tab/cursor changes are immediate; do not add decorative motion to them.
- Panel and tab containers pin to the top. SwiftUI's `.frame(maxHeight: .infinity)` centers its content by default, so a header + tab picker + content stack filled that way MUST pass `alignment: .top`, and each tab's empty state must itself expand (`.frame(maxWidth: .infinity, maxHeight: .infinity)`) so it centers within the remaining space. Otherwise an under-filled tab (e.g. History with no commits) floats the whole panel — header, tabs, and all — to the vertical middle. Recurred across several tabs before being fixed categorically; check every new tab/panel against this rule. The overfilled case is the mirror image: `.frame(maxHeight: .infinity)` without `minHeight: 0` grows to an inflexible child taller than the proposal, and a fixed `.frame(width:height:)` around it centres the overflow upward. A view that must stay inside a fixed rect (an Ensemble card) caps it with `minWidth: 0, minHeight: 0` (`canvasCardFill`); see `docs/references/canvas-interaction.md`.

## Performance and security evidence

Native implementation is an opportunity, not proof, of lower resource use. Preserve these plan budgets and measure in Release builds when the relevant phase begins:

- Idle local workspace resident-memory target: roughly below 150 MB.
- Syntax parsing only for open buffers; file trees load lazily.
- No persistent local Git process and no complete repository preload.
- Typing-path work targets one display frame at p95.
- Remote and AI work never blocks typing.

Any change to process execution, IPC, remote paths, file writes, credentials, Git hooks, diff transmission, signing, or restoration needs a security review appropriate to its phase. Prefer bounded messages, atomic writes, expected-version checks, private sockets, redacted logging, and explicit trust transitions.

## Tests and verification

- Add focused tests with new domain behavior and regression tests with every bug fix.
- Prefer Swift Testing for new tests. Await async APIs directly; do not use fixed sleeps as synchronization.
- Run `swift test` before handoff. Run the canonical app script when app sources, resources, scenes, packaging, or launch behavior change.
- UI changes require at least a launch/usability pass covering a second window, keyboard reachability, and selection/state ownership where applicable.
- Concurrency changes require the `swift-concurrency-pro` review path. Performance claims require Instruments/signpost evidence, not intuition.
- Treat warnings as work to resolve or document; do not suppress them broadly.

### Which test mode, and who runs it

Parallel and serial catch **different** bugs, so neither is redundant — but running both on every stage is waste, and under a multi-worktree fan-out it is also the main source of confusing failures.

- **Parallel** (`./script/test.sh`, ~40 s) is the only mode where concurrency bugs appear. The documented forkpty hang "fails deterministically (3 of 3) under plain `swift test`" and passes serially — serial would never have found it.
- **Serial** (`./script/test.sh --no-parallel`, ~107 s) is what **CI runs** (`RAFU_TEST_FLAGS: --no-parallel`). It is therefore the release gate, and it is the only mode that catches order dependence between tests.

Division of labour:

| Who | Runs |
|---|---|
| Implementor, while iterating | parallel |
| Implementor, final sequence | `format --fix` → `format --lint` → `build` → **parallel** → commit |
| Advisor, verification | **serial**; also parallel when the change touched concurrency |
| Coordinator, after merging to `main` | both, uncontended |

**The implementor's final ordering is load-bearing.** Nothing may modify a file after the parallel run — not a formatter, not a doc tweak. If anything does, that parallel result describes a tree that no longer exists and must be re-run. This is the whole reason the advisor may skip parallel.

### Triage a failing test by isolation, not by mode

A test that fails in parallel and passes serially is the ambiguous case, not a diagnosis. **Re-run the single test alone** — that is the discriminator:

```bash
swift test --filter "<exact test name>"
```

| Alone | Serial | Verdict |
|---|---|---|
| fails | fails | Real bug. Fix it. |
| passes | passes | Scheduler starvation under load. Note it; change nothing. |
| passes | **fails** | Order dependence. **Must** be fixed — CI runs serial. |
| fails | passes | Genuine concurrency bug; the class only parallel catches. |

Never "fix" row two, and never edit a test you do not own to make a gate green. A failure in an integration-owned test file is a STOP-AND-REPORT to the coordinator, not a fix-it-yourself. If the same test flakes across rounds with no code change between them, that is a time-sensitive test worth documenting — not a bug to grind on.

Bound the advisor↔implementor loop at **two verification rounds**; a third means escalate to the coordinator rather than ping-pong.

## Standing learning and documentation rule

**A task is not complete if implementation reveals a reusable platform, SDK, toolchain, lifecycle, concurrency, security, performance, packaging, or testing nuance and that nuance is not documented in the same change.**

Classify what was learned:

- Use an ADR in [`docs/decisions/`](docs/decisions/) for a choice among viable alternatives that changes architecture, compatibility, data flow, or a long-term constraint.
- Use a focused note in [`docs/references/`](docs/references/) for verified behavior, ownership rules, commands, failure modes, SDK quirks, measurements, and repeatable diagnostics.
- Update the active phase plan when scope, dependency order, owned paths, or exit criteria changes.

Every reference note must state what it applies to, the last verified toolchain/OS, the rule or observation, why it matters, reproduction/evidence, verification commands, and related code/ADR/phase. Add it to [`docs/references/README.md`](docs/references/README.md). Promote a note into this file only when nearly every future task must know it.

During final review, explicitly check for newly learned nuances. If there were none, no documentation-only churn is required.

## Skill and plugin routing

Use the exact routing table in [`docs/references/skill-routing.md`](docs/references/skill-routing.md). Key defaults:

- Use the project-local `swiftui-expert-skill` while implementing or reviewing SwiftUI; read its latest-API reference first and use its macOS routes.
- Use the project-local `swift-concurrency-pro` for actors, tasks, async streams, continuations, cancellation, process I/O, or cross-actor state. Use only the root skill file, not its nested duplicate.
- Use Build macOS Apps `swiftui-patterns` for scenes, commands, settings, toolbars, split layouts, and inspectors.
- Use Build macOS Apps `build-run-debug` for the canonical run script and any build, launch, startup, or runtime diagnosis.
- Use Build macOS Apps `appkit-interop` when the work crosses into `NSTextView`, TextKit, responder chains, panels, or lower-level window behavior.
- Use Build macOS Apps packaging/signing capabilities only when the active hardening/distribution scope calls for them.

## Phase and worktree contract

- The bootstrap repository needs an initial commit before Git worktrees can be created. Do not attempt phase worktree fan-out before that commit exists.
- One worktree/agent owns one bounded phase workstream and the paths named by its phase document.
- Avoid concurrent ownership of `Package.swift`, `AGENTS.md`, shared indexes, protocol contracts, and project/build metadata. Land shared contracts first, then fan out.
- A worktree handoff includes: delivered behavior, changed paths, verification evidence, remaining risks, references/ADRs updated, and the next integration dependency.
- Do not commit, push, open a pull request, publish a release, or choose a license unless the user explicitly asks for that external/repository action.

## Definition of done

A change is complete only when it:

1. Fits the active phase and preserves the architecture invariants.
2. Builds and passes the relevant focused and full tests.
3. Uses the canonical app launch verification when GUI behavior changed.
4. Includes accessibility, concurrency, security, and performance checks proportional to the risk.
5. Updates ADRs, references, and/or the phase plan for every durable decision or newly discovered nuance.
6. Leaves no secrets, generated build products, unrelated edits, or knowingly stale guidance in the diff.
