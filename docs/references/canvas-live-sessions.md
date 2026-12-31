# Canvas live session boundary

- Applies to: Canvas terminal session links (ADR 0026) and their shell bridge
  strategies (ADR 0028).
- Last checked: 2026-10-19, macOS 27.0.1 (26A434), Apple Swift 6.4
  (swiftlang-6.4.0.34.1), Claude Code 2.1.303, Codex CLI 0.163.0. Source checks are distinct from live model verification.
  The Claude launch argument form was re-verified on 2026-10-21 against Claude
  Code 2.1.304 (see "Claude bridge flags are variadic").
  The automatic answer to the channel dialog was added on 2026-11-07 and
  reworked on 2026-11-12 (dialog source read from Claude Code 2.1.322; no live
  run yet). Background agent starts and held messages were added on 2026-11-12
  (Apple Swift 6.4, macOS 27.0.1; source and unit-test verification only, no
  live provider check; see the sections dated 2026-11-12).

## Rules and verified provider interfaces

Claude accepts an MCP stdio channel with the experimental `claude/channel`
capability and `notifications/claude/channel` notifications. The startup flag
`--dangerously-load-development-channels=server:rafu` requires provider consent.
Rafu passes it, and `--mcp-config=<path>`, in the single-token `=` form only;
see "Claude bridge flags are variadic".
It does not change tool permissions. MCP protocol 2026-07-28 cannot carry these
notifications; the bridge selects 2025-11-25 and legacy negotiation.
A channel notification is not a model acknowledgement.

Sources: https://code.claude.com/docs/en/channels-reference and
https://code.claude.com/docs/en/mcp .

Codex 0.163.0 supplies `_meta.threadId` on MCP tool calls. Shell environment
`CODEX_THREAD_ID` is not an MCP startup identity. A plain launch creates an empty thread with `thread/start`, names it with
`thread/name/set` to make it resumable, and opens that same thread in the visible
TUI. A no-inference probe confirmed that resume fails before the naming step
and succeeds after it. No `turn/start` is used. No thread is guessed from a title,
working directory, history file, or terminal output.

MCP config overrides force the ordinary Codex launch away from its shared daemon.
A private `app-server --listen unix://...` with the visible TUI attached through
`--remote` keeps one real conversation. `queue --remote ... --thread ... --message`
adds to that same thread. Delivery after an active turn ends is verified live
(Codex 0.171.0, see "2026-11-21: Codex has no inbox"). Whether a queued message
starts a turn for a Codex that is already idle at its prompt is **not verified**:
the 0.163.0 source was read as showing idle wakeup, but no live run confirmed it.
An interrupted thread can retain queued input until resumed.

Sources (version rust-v0.163.0):
- https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/core/src/mcp_tool_call.rs
- https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/tui/src/daemon_startup.rs
- https://github.com/openai/codex/blob/rust-v0.163.0/codex-rs/ext/queue/src/service.rs

## Shell and resource ownership

Each prepared terminal owns private startup files. `CanvasShellBridgeStrategy`
in `CanvasTerminalBootstrap.swift` selects the mechanism by shell basename.
`supportsBridge(shellBasename:)` is true when the strategy is not
`environmentOnly`, which means "wrapper-directory PATH order is guaranteed after
the user's startup files". No user rc file is ever edited. See the per-shell
table below and ADR 0028.

The Codex supervisor uses a short private Unix socket directory, isolates the
server process group from terminal Ctrl-C, and terminates the server when the
visible TUI ends. Readiness and shutdown are bounded. Queue processes discard
output and receive arguments directly, with no shell interpolation.

The broker stores only live capability state. Every send checks the terminal
lifetime and current edge. Messages are bounded, not logged, and not saved with
boards. Disconnected nodes cannot receive new messages. Restored edges start Paused
and resume per link (see "Per-link states"). Generic app/file links grant no capture or filesystem capability.

## Per-shell bridge strategies (verified 2026-10-19)

Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1 (26A434). On `main`: format
lint clean, build with 0 new warnings, parallel suite 250 + 2563 tests passed,
`--no-parallel` (CI mode) 250 + 2563 passed, `./script/build_and_run.sh --verify`
launched Rafu Lightning.

| Shell | Mechanism |
|---|---|
| zsh | `ZDOTDIR` forwarding; user startup files run, then the wrapper PATH |
| bash | `--noprofile --rcfile <private rc>`; the private rc runs the login files |
| fish | `-l -i --init-command 'set -gx PATH $RAFU_CANVAS_WRAPPER_DIR $PATH'` |
| sh, dash, ksh, mksh | argv `["-i"]` (no `-l`) plus `ENV=<private>/env.sh` |
| tcsh, csh | argv `["-i"]`; `HOME` points at the private directory |
| nu | login arguments plus `-e '$env.PATH = ($env.PATH \| prepend $env.RAFU_CANVAS_WRAPPER_DIR)'` |
| xonsh | login arguments plus `-i`; `XONSHRC_DIR` gains a private `rc.d` |
| elvish, any other basename | `environmentOnly`: PATH prepended in the spawn environment only |

Every inline command is a static literal that reads environment variables at run
time; the private files hold only static text. Paths reach the shell only through
environment variables. The private directory is 0700 and its files 0600; cleanup
is unchanged. Tests assert that no written file contains the capability token,
the socket path, or base-environment values (fixture marker
`/fixture/$(evil)`).

Details that are not derivable from the code:

- **fish**: `--init-command` runs after `config.fish` and `conf.d`, so it wins
  over `fish_add_path`. Verified by hand with fish 4.0.2
  (`/opt/homebrew/bin/fish`): `PATH[1]` was the wrapper directory with the
  user's tide, fzf, and z plugins loaded and `fish_add_path` present.
- **POSIX shells — the naive form fails.** `ENV=<private>` together with
  `-l -i` does NOT work when the user's `~/.profile` sets `ENV`: the profile
  runs first and overrides `ENV`, so the private file never runs. Proven for
  `/bin/sh`, `/bin/dash`, and `/bin/ksh`. The implementation therefore drops
  `-l`, carries the user's value in `RAFU_CANVAS_USER_HAD_ENV` and
  `RAFU_CANVAS_USER_ENV`, and the private `env.sh` restores it, emulates the
  login sequence (`/etc/profile`, `~/.profile`) when the catalog marks the
  shell login, sources the user's `ENV` file (default `${ENV-}` for sh and
  dash, `${ENV-$HOME/.kshrc}` for ksh, `${ENV-$HOME/.mkshrc}` for mksh, with
  `~/` expansion and an `eval` of the user's own value only when it contains
  `$` or a backtick, matching POSIX `ENV` expansion), and only then prepends
  the wrapper directory.
- **csh family**: `HOME` is the private directory and `RAFU_CANVAS_USER_HOME`
  holds the real one. The private `.tcshrc` restores `HOME`, runs
  `/etc/csh.login` (login variant), `~/.tcshrc` or `~/.cshrc`, `~/.login`
  (login variant), then `setenv PATH "${RAFU_CANVAS_WRAPPER_DIR}:${PATH}"`.
  Only `/etc/csh.cshrc` runs while `HOME` is still private; on macOS it sets
  only the prompt. History loads from the real `HOME`.
- **nu**: `-e` runs after `env.nu`, `config.nu`, `login.nu`, and autoload, then
  the REPL. Source: nushell.sh/book/configuration.html "Launch Stages", fetched
  2026-10-19 (the book cites 0.116.0). Not verified by execution; nu is not
  installed.
- **xonsh**: `XONSHRC_DIR` becomes the user's value, or the default
  `/etc/xonsh/rc.d:<XDG_CONFIG_HOME or ~/.config>/xonsh/rc.d`, plus
  `<private>/xonshrc.d`, which holds `zzzz-rafu-canvas.xsh` with
  `$PATH.insert(0, $RAFU_CANVAS_WRAPPER_DIR)`. `rc.d` files load after all
  `XONSHRC` files (xon.sh/envvars.html, xonsh 0.24.2 docs). Not verified by
  execution; the lexicographic sort scope is unverified.
- **elvish** has only `-rc`/`-norc`, and evaluating the user rc for this purpose
  is undocumented, so it stays `environmentOnly`.

macOS platform facts that shape the table:

- `/bin/sh` is Apple's trampoline to `/private/var/select/sh`, which is bash
  3.2.57 in POSIX mode. `shopt login_shell` is therefore false for bash-as-sh.
- `/bin/ksh` is ksh93 93u+ (default `ENV` is `~/.kshrc`).
- `/bin/csh` and `/bin/tcsh` are tcsh 6.21.00.
- `/etc/profile` and `/etc/csh.login` run `path_helper`, which REORDERS PATH.
  Environment-only PATH prepending therefore does not survive a login shell;
  this is why `environmentOnly` carries a notice instead of a guarantee.

Notices and residual limits:

- `environmentOnly` shows a soft notice: "Agent links are on. If your startup
  files change PATH, the claude and codex commands can start without Rafu."
- A genuine failure (a missing CLI or socket only) shows "Agent links are not
  available. Start a new terminal to try again." The old
  `BootstrapError.unsupportedShell` case is removed.
- `execName` on the bootstrap is `"-<basename>"` for nushell, xonsh, and
  `environmentOnly` (they get login behaviour from argv0) and nil for the
  others, which emulate login themselves. Used at
  `WorkspaceTerminalController.swift` (~line 1266).
- sh, dash, ksh, mksh, tcsh, and csh are not native login shells here: csh
  `logout` fails with "Not a login shell", and tcsh `~/.cshdirs` is not
  restored. A syntax error in a user startup file can stop the private file
  before its PATH line (same exposure bash already had). mksh, nu, xonsh, and
  elvish are unverified by execution.
- `CanvasTerminalBootstrapTests` covers the strategy table, per-strategy argv
  and environment, file contents and modes, and the no-leak rule, plus opt-in
  integration tests that really ran `/bin/sh`, `/bin/dash`, `/bin/ksh`, and
  `/bin/tcsh` against a fixture `HOME`. tcsh writes "no access to tty" and its
  prompt to stdout, so that test greps for a marker line.

## Host session variables must be scrubbed from bridge terminals

Verified on 2026-10-19 on the toolchain above. Claude Code inside a card
reported "Transcript saving is off — inherited CLAUDE_CODE_CHILD_SESSION…"
beside the development-channels notice, and channel pushes did not deliver
replies although the tools worked. Cause: Rafu Lightning had itself been
launched from inside a Claude Code session. `script/build_and_run.sh` uses
`/usr/bin/open -n`, which passes the caller's environment, so the app carried
11 host-session variables into the bridge environment.

`TerminalChildEnvironment.scrubbed(_:)` removes an EXACT list: `CLAUDECODE`,
`CLAUDE_PID`, `CLAUDE_EFFORT`, `CLAUDE_CODE_SESSION_ID`,
`CLAUDE_CODE_CHILD_SESSION`, `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_CODE_EXECPATH`,
`CLAUDE_CODE_MESSAGING_SOCKET`, `CLAUDE_CODE_MESSAGING_TOKEN`,
`CLAUDE_CODE_BRIDGE_SESSION_ID`, and `CLAUDE_CODE_SESSION_ATTENDED`. It is
deliberately NOT a `CLAUDE_CODE_` prefix rule: user settings such as
`CLAUDE_CODE_USE_BEDROCK` (for example through `launchctl setenv`), every
`ANTHROPIC_*` variable, and `CLAUDE_CONFIG_DIR` must survive.

Ordinary (non-bridge) terminals pass `environment: nil` to SwiftTerm, which
builds a small fixed set (TERM, COLORTERM, LANG, plus LOGNAME/USER/DISPLAY/
LC_TYPE/HOME when present). They never inherit the app environment, so they
needed no scrub.

Open: whether the `server:rafu • no MCP server configured with that name`
warning is fully explained by these inherited variables is NOT yet confirmed by
the user. See "Claude dynamic MCP warning in 2.1.302" for the separate false
positive.

Unrelated diagnostic worth one line so nobody debugs it inside Rafu: Codex
reporting `Hook failed … exited with code 127` came from `~/.codex/hooks.json`
entries that run Cider's missing helper
(`~/Library/Application Support/Cider/Helpers/cider-events`). Exit 127 means
"command not found", not a Rafu bridge fault.

## Per-link states (macOS redesign; macOS build verification pending)

The session-wide "Enable Links" / "Pause Links" bar (`CanvasSessionLinksBar`) is
gone. `CanvasLinkStatusItem` replaced it, and state is now per link:

- States (`CanvasLinkState`): **Live**, **Paused**, **Disconnected(reason)**,
  **Failed(reason)**.
- A new terminal-to-terminal link starts **Paused**. This is a behaviour change:
  creating a link no longer makes it live. A restored link also starts Paused.
- Mapping implemented in `CanvasLiveBridge`: stopping a terminal gives
  Disconnected; a changed conversation gives Disconnected (a Codex link comes
  back on the bound thread, see the section of 2026-12-16); a lost transport
  gives Disconnected; a refused send gives Failed until the next accepted
  message or a pause/resume. A send to a peer that is still starting is held,
  not refused (see "Held messages for a peer that is still starting").
- `CanvasLiveBridge` per-link API: `pause`, `resume`, `pauseAll(in:)`,
  `resumeAll(in:)`, `linkStates(in:)`, `linkState(of:in:)`, `activity(of:in:)`.
- Accepted-message events carry the connection, direction and date only. They
  carry no message body, so activity indicators cannot leak content. "Show
  Message Log…" was omitted because no log exists.
- Haptics: none for incoming agent messages (see
  [`canvas-interaction.md`](canvas-interaction.md)).

Evidence: pure logic only, compiled and tested outside the repo on a Linux
toolchain. The bridge was not run against Claude or Codex after this change, so
the live-exchange checks below must be repeated on a Mac.

## Reproduction and verification

Run focused CanvasBridge, CanvasCodexSession, and CanvasLiveBridge tests through
`./script/test.sh --filter Canvas`, then the full parallel and serial suites. SwiftTerm replaces its entire default
environment when an explicit environment array is supplied; the bootstrap must
merge inherited HOME/PATH and set TERM/COLORTERM. JSON paths used as TOML strings
must disable slash escaping: `\/` is not a valid TOML escape.
Launch only `./script/build_and_run.sh --verify` (Rafu Lightning).

Create two Canvas terminals. Run `claude` and `codex`. Accept only the provider's
visible channel/MCP consent. Connect the two nodes, then ask each CLI to list
Canvas connections. Ask Claude to send a short message to Codex and have Codex
reply through send_message. Check the same terminal conversations. Repeat while
busy, after pausing the link, after node removal, after /new, and in a second window.
Provider-backed model delivery must be recorded separately from fake transport
tests; source inspection alone does not prove a live exchange.

Related code: `RafuCore/CanvasBridge`, `CanvasLiveBridge`, `CanvasTerminalBootstrap`.
Related phase: `docs/plans/phases/workspace-canvas.md`.

## Additional lifecycle findings

A fully initialized Swift class runs deinit when its initializer later throws.
The Unix WebSocket client therefore has one descriptor owner in deinit; its
handshake error path must not also close the descriptor. A second close can
close an unrelated descriptor that another thread has just allocated.

Live edge permission uses the board object identity plus the edge UUID. Saved
board and edge UUIDs can be identical in two windows. A UUID-only permission set
would enable the second window by mistake. Weak board ownership prevents object
address reuse from inheriting permission. Removing or retargeting an edge
revokes permission before undo history changes; undo restores the line only.

## Codex conversation navigation

A loaded MCP session does not prove that the TUI still displays its thread.
Codex keeps side threads loaded, and unsubscribe does not evict a busy thread.
The TUI-only Unix WebSocket proxy therefore suspends the broker before forwarding
a navigation request or a message that identifies another thread. The original
protocol bytes are forwarded; no terminal text is read or stored. Frame and
message buffers are bounded to 256 KiB.

Suspension is route-scoped since 2026-10-22, not permanent for the terminal
capability. The broker rejects later registration attempts from the same client
and endpoint, and cancels and awaits pending queue processes before
acknowledging suspension. The proxy closes the transport if it cannot confirm
suspension. A provider can already have accepted a message before suspension;
that message cannot be recalled. The supervisor sends a `release` operation
after the visible TUI exits, which clears the route and the suspension; if
`release` does not reach the app, the next `bind` from a new supervisor
endpoint replaces a dead, stale, released, or suspended route. A new `codex`
run in the same terminal therefore reconnects. A bind is still refused while a
live agent holds the route. Since 2026-12-16 a changed conversation is not final:
the link recovers on the bound thread with proof (see "2026-12-16: a Codex link
recovers on its bound conversation"). See
[`ensemble-bridge-resilience.md`](ensemble-bridge-resilience.md).
Explicit resume/fork/agents commands use the normal CLI without a bridge.
Child-agent thread activity can suspend links conservatively. This limit is visible in the terminal status.

A native transport probe against installed Codex 0.163 also created, named,
and resumed the same empty thread through the proxy without a model turn.
The fake transport test checks that suspension occurs before `thread/start`
reaches the backend, while an initial resume of the bound thread stays connected.
Provider source: `codex-rs/tui/src/session_lifecycle.rs` and
`codex-rs/app-server/src/thread_lifecycle.rs` at `rust-v0.163.0`.

## Status reads must not change window state

During the live two-terminal check on 2026-10-18, Rafu Lightning stopped
responding. A three-second process sample showed the main thread repeatedly in
`CanvasTerminalSessionStatus.body`, `CanvasLiveBridge.status`, and
`WorkspaceWindowRegistry.sessionSnapshots`. The snapshot getter called a prune
operation that assigned the observed entries array on every read. The assignment
invalidated the view that had just read it, creating a continuous update loop.

Window snapshot queries must filter dead weak references without changing
observed registry state. Registration and removal own registry mutations.
A regression test tracks observation while reading the registry. Reproduce the
UI check by starting two Canvas terminals while one live provider is connected;
verify that menus, selection, and typing remain responsive.

After the fix, the three observation regression tests passed. The live repeat
started both Canvas terminals and created their session edge; the controls
remained responsive. Provider startup and model-message checks are separate
from this UI-loop check.


## Claude bridge flags are variadic

- Applies to: `CanvasBridgeLaunch.plan` (claude branch) and
  `claudeBridgeArguments(configPath:)` in
  `Sources/RafuCore/CanvasBridge/CanvasBridgeLaunch.swift`.
- Last verified: 2026-10-21, macOS 27.0 (Darwin 27.0.0), Claude Code 2.1.304.

Rule: pass Rafu's Claude flags as `--mcp-config=<path>` and
`--dangerously-load-development-channels=server:rafu`, one token each. Never
use the spaced form `--flag value`. The `=` form lets Rafu keep its flags as a
prefix and never moves, splits, or reads the user's arguments.

Why: Claude Code declares both options as Commander variadic options
(`--mcp-config <configs...>`, `--dangerously-load-development-channels
<servers...>`). In the spaced form, Commander gives the option every later
token up to the next token that starts with `-`. The old prefix
`--mcp-config <path> --dangerously-load-development-channels server:rafu`
followed by a positional prompt made the prompt a second channel entry.
Claude Code then exited at once with:

```text
--dangerously-load-development-channels entries must be tagged: Read the Rafu note titled "Local Keycloak – brief" (…) … Report to the coordinator terminal over the Rafu message link.
  plugin:<name>@<marketplace>  — plugin-provided channel (allowlist enforced)
  server:<name>                — manually configured MCP server
```

Launches whose first user argument was an option (for example `--resume`)
worked by chance. Codex is not affected: its `-c key=value` option takes one
value.

Evidence:

- Source, from the strings of the installed 2.1.304 executable. In
  Commander's `parseOptions`, the variadic capture is reset before each token.
  The `--name=value` branch emits one value and does not start a capture
  again. Claude Code's own argv scanners (the `u()` value lookup and the
  `iyt` settings scan) also accept `--mcp-config=<value>`.
- Real CLI, with no session and no inference. Each probe gives an untagged
  `--channels` entry, so Claude Code exits at its channel-tag check. The
  `--channels` check is not gated on print mode, and `--channels` is the same
  `<servers...>` option type. As a second safety net, the probe set
  `ANTHROPIC_BASE_URL=http://127.0.0.1:9` (a dead local port),
  `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, stdin from `/dev/null`, and a
  40-second alarm. Results:
  - `--channels bogus 'probe prompt "q" $(x)'` gives
    `--channels entries must be tagged: bogus, probe prompt "q" $(x)`. This
    reproduces the bug.
  - `--channels=bogus 'probe prompt …'` gives `… must be tagged: bogus`.
  - `--mcp-config <file> 'probe prompt …' --channels=bogus` gives
    `MCP config file not found: …/probe prompt "q" $(x)`. The spaced
    `--mcp-config` also takes the prompt.
  - `--mcp-config=<file> --channels=bogus 'probe prompt …'` and
    `--mcp-config=<file> --channels=bogus --add-dir /tmp /var -- '-dash prompt'`
    both stop at `… must be tagged: bogus`. The prompt stays positional.
  - `--add-dir /tmp /var --channels bogus` gives `… must be tagged: bogus`.
    An option token ends a variadic capture.
- Do not probe `--dangerously-load-development-channels` itself this way. Its
  tag check is skipped in print mode, so a non-TTY probe could go on to a
  session.

Not covered by this rule: an argument list that is malformed by itself.
For example, `--add-dir a b 'prompt'` gives the prompt to `--add-dir` in any
launcher, with or without Rafu.

Verification:

```bash
swift test --filter CanvasBridgeLaunchTests
```

`claudeBridgeFlagsNeverTakeAUserArgument` asserts the exact argument arrays
for a positional prompt (spaces, quotes, `$()`), a prompt with options,
`--resume`, a user `--` marker, and an empty list. It also replays
Commander's variadic rule on the result, and on the old spaced prefix.

## Claude dynamic MCP warning in 2.1.302

Verified on 2026-10-18 by inspection of the installed Claude Code 2.1.302
executable. A server supplied through `--mcp-config` can produce the startup
warning `server:rafu • no MCP server configured with that name`. The banner
checks only enterprise, managed, user, project, and local configuration scopes.
It does not check the dynamic configuration supplied through `--mcp-config`.

The actual notification gate is separate. It checks the server capability,
legacy protocol, provider availability, feature and organization policy, and
the opted-in channel name. Its server-name match uses the connected server's
name and the accepted development-channel entry; it does not require that
server to occur in the banner's configuration scopes. Accepting the development
channel dialog adds the entry with its development flag. Thus the banner alone
is not evidence that channel subscription failed. This is source verification,
not a live message-delivery result.

An upstream report describes the same false warning and reports successful
notification delivery on 2.1.295:
https://github.com/anthropics/claude-code/issues/100865 . The documented
`--dangerously-load-development-channels server:rafu` syntax remains correct:
https://code.claude.com/docs/en/channels-reference . Rafu sends the same entry
in the `=` form; see "Claude bridge flags are variadic".

Do not change user or repository MCP configuration to hide this warning. Check
`/mcp` in the running terminal to confirm that `rafu` is connected. If provider
debug logging is already enabled, the exact registration diagnostic is
`MCP server "rafu": Channel notifications registered`; a `Channel notifications
skipped:` diagnostic identifies a gate that actually declined registration.
Do not retain or print notification bodies while checking those diagnostics.
The Rafu connection status proves local bridge registration only. Claude login
and a live model response require separate checks. No inference request was
made for this investigation.

## Automatic answer to the development-channel dialog (2026-11-07)

- Applies to: `CanvasChannelPrompt`, `CanvasChannelPromptWatch`
  (`Sources/RafuCore/CanvasBridge/CanvasChannelPrompt.swift`),
  `CanvasChannelPromptConfirmer`
  (`Sources/RafuApp/Canvas/Integration/CanvasChannelPromptConfirmer.swift`),
  the launch announcement in `CanvasBridgeLaunch.run`, and the `launch`
  operation in `CanvasLiveBridge`.
- Dialog text last seen on a screen: Claude Code 2.1.304 (screenshot from the
  user, 2026-11-07). Dialog source read from the installed binary: 2.1.322
  (2026-11-12, see "2026-11-12: why Allow still waited" below). The dialog is not
  a Rafu string; if Claude Code changes it, the matcher stops matching and the
  user answers the dialog by hand.
- In the 2026-11-09 live voice test (Allow mode) the dialog was not answered and
  no board notice appeared. Diagnostics were added (see "Diagnostics" below) and
  the window went from 30 s to 60 s. The 2026-11-12 review found the causes
  listed below; a live run after that change is not done yet.

User decision, 2026-11-07: "When we open Claude session on a terminal we see
that allow thing. Can we write one automation for that terminal where if that
pop up is visible we select yes in allow mode." Because Rafu starts Claude with
`--dangerously-load-development-channels=server:rafu`, Claude asks on every
start:

```text
WARNING: Loading development channels
--dangerously-load-development-channels is for local channel development only. ...
Channels: server:rafu
❯ 1. I am using this for local development
  2. Exit
Enter to confirm · Esc to cancel
```

Rafu now presses Return once on this dialog, and only on this dialog.

Footer case (2026-12-16): Claude Code 2.1.348 writes the footer in lower case,
`enter to confirm · esc to cancel`. The matcher compared the key words with
their case, so the dialog never matched ("watch ended: window elapsed, dialog
never matched" in the log, with agent control Allow and the setting on). The
key words are now compared in lower case; every other gate is unchanged.
`CanvasChannelPromptTests` covers both footers and the refused footers.

Gates. All must hold, and Rafu checks them on every sample:

1. Rafu launched this Claude. The `claude` wrapper (`rafu _canvas-agent claude`)
   sends one `launch` bridge request with the terminal's private token, only when
   it adds Rafu's channel flag (`CanvasBridgeLaunch.shouldAttach`). The app
   records the launch from that request. Nothing starts from terminal output, so
   a Claude the user starts by hand, `codex`, `claude -p`, and `claude mcp` are
   never watched. A newer launch in the same terminal replaces the older watch.
2. The Ensemble's Agent control is Allow. While it is Off or Ask, Rafu reads
   nothing from the terminal and presses nothing. The watch still runs (since
   2026-11-12) and looks once a second, so a switch to Allow after the start is
   honoured. The board is looked up by terminal at every sample.
3. Settings ▸ Ensemble ▸ "Answer Claude Code’s channel question" is on (`ensemble.confirmChannelPrompt`, default on). It is
   read at every sample too.

Window and sampling. There is no terminal content hook, so after the launch one
task samples the visible rows (`WorkspaceTerminalController.recentOutputLines`
with `fullViewport: true`: every viewport row, also rows below the cursor, never
scrollback) at most four times a second for at most
60 s (30 s until 2026-11-09). It stops at the first match, when the input box
stays for 1 s (since 2026-12-31, see the last section of this note), or when the window
ends. The sample is the last 40 rows that have text. No timer runs outside that window. While Claude's folder-trust dialog is
on screen the window restarts at every sample, up to 600 s after the launch
(`CanvasChannelPromptWatch.maxWindow`); Rafu never answers that Claude Code dialog
(since 2026-11-29 the same watch, as a value `CanvasPromptKind`, also answers the
Antigravity folder-trust dialog; see
[`antigravity-folder-trust-answer.md`](antigravity-folder-trust-answer.md)). While a
gate is closed the pace is one look per second and no row is read
(`idleInterval`).

Matcher (`CanvasChannelPrompt.matches`, pure). Every part must be present:
a "Loading development channels" title; the
`--dangerously-load-development-channels` flag name; one `Channels:` row, at the
start of its row, whose only entry is exactly `server:rafu` (a second entry, a
`plugin:` entry, or another name gives no match); "I am using this for local
development" as the selected option (`❯ 1.`) followed by `2. Exit`; and nothing
after that but blank rows and at most a key-hint footer (`Enter to confirm ·
Esc to cancel` or any row made only of `<Key> to <action>` parts; the words are
not fixed, 2026-11-12). Wrapped rows are joined, so 60 and 80 column terminals
match. Any code fence in view gives no match. The folder-trust dialog, the "New
MCP server found" consent, and tool-permission prompts lack these parts and
never match.

Action. Exactly one `"\r"` goes to the terminal's pty through
`WorkspaceTerminalController.sendReturn`. There is one attempt per launch. When
the dialog is gone, the board shows the info notice "Rafu confirmed the
development-channel prompt for server:rafu." When it is still visible 2 s
later, Rafu does nothing more and shows "Rafu could not confirm the channel
prompt; answer it in the terminal." Rafu never logs or keeps terminal content.

Why this is safe. The answer covers Rafu's own channel only. It runs only in
Allow, which already lets agents act on the board. It is one keypress for the
option the user would choose, with a visible notice, and the setting turns it
off. It does not change tool permissions: Claude's own approvals stay with the
user.

An agent in the terminal can read `RAFU_CANVAS_TOKEN` and the socket path, so
two rules stop it from steering the watch toward its own Claude:

1. A `launch` request is refused while a Claude client is already bound and
   fresh on that terminal (`clientID` set and `lastSeen` under 15 s old, the
   same rule as `register`). The wrapper sends `launch` before `execve`, so no
   client is registered at that time. A running Claude cannot open a new watch,
   and a repeated `launch` cannot replace one.
2. The matcher needs the dialog to be the tail of the sample: after the selected
   option only `2. Exit` and a key-hint footer may follow (until 2026-11-12 the
   last row had to say "Enter to confirm"). The sample includes rows below the
   cursor, so this rule does not depend on where Claude leaves the cursor. The
   real dialog sits at the bottom of the screen. Dialog text that an agent
   prints, followed by a tool-permission prompt or any other output, does not
   match.

If the folder-trust dialog comes first, the window restarts at every sample
while it is on screen (cap 600 s), so a slow answer no longer ends the watch.
Rafu does not answer the Claude Code trust dialog; the user does. (Antigravity is
different: its trust dialog is answered for terminals Rafu starts, with its own
switch and gates. Rule and matcher:
[`antigravity-folder-trust-answer.md`](antigravity-folder-trust-answer.md).)

Diagnostics (2026-11-09; changed 2026-11-12). `CanvasChannelPromptConfirmer`
writes `Logger` lines (subsystem `dev.vatsalsaglani.rafu`, category
`ChannelPrompt`) with states only, never terminal content: watch started with
the Agent control mode and the setting at the start; launch not recorded
because another Claude client is still bound; and why it ended — `confirmed`,
`could not confirm` (also "Return refused"), `window elapsed, gate closed`,
`window elapsed, no view`, `window elapsed, dialog never matched`, `no view
after the Return`, `the program shows its prompt` (since 2026-12-31), or `cancelled`. The lines are `notice` level since
2026-11-12: `info` lines are memory-only unless a log stream is open, so
`log show` found nothing after the 2026-11-09 failure. The no-logging rule for Voice does not cover Canvas code. Read
them with:

```bash
/usr/bin/log show --last 10m --predicate 'subsystem == "dev.vatsalsaglani.rafu" && category == "ChannelPrompt"' --info
```

"dialog never matched" with the dialog on screen means Claude Code changed the
dialog text: update `CanvasChannelPrompt.matches` and its tests from a fresh
sample.

Verification:

```bash
swift test --filter CanvasChannelPromptTests
swift test --filter CanvasChannelPromptConfirmerTests
swift test --filter CanvasChannelPromptLaunchTests
```

Manual check: set an Ensemble to Allow, start `claude` in one of its terminals,
and watch the dialog answer itself with the notice. Set Agent control to Ask, or
turn the setting off, and start `claude` again: the dialog waits for you. Start
`claude` in Ask, then switch to Allow within 60 s: the waiting dialog answers
itself.

### 2026-11-12: why Allow still waited, and what changed

Claude Code 2.1.322 (`~/.local/share/claude/versions/2.1.322`, a Bun binary; read
with `strings`, no run). The component is `DevChannelsDialog`; its source is in
the binary as plain text:

- title `WARNING: Loading development channels` (a dialog with a top rule and the
  title in the error colour);
- paragraph `--dangerously-load-development-channels is for local channel
  development only. Do not use this option to run channels you have downloaded
  off the internet.`, a blank row, `Please use --channels to run a list of
  approved channels.`, a blank row, then the dim row `Channels: ` followed by the
  entries joined with `, ` (`server:<name>`, `plugin:<name>@<market>`);
- a two-option select (`confirmLabel` "I am using this for local development",
  `cancelLabel` "Exit"), confirm first, so `❯ 1. I am using this for local
  development` and `  2. Exit`. No arming delay (`armAfterMs` unset);
- the footer is not fixed text. The dialog component builds it from the key
  bindings active in its focus chain (`Enter` = `confirm`, `Esc` = `cancel`,
  `↑/↓` = `navigate`, `select:accept` = `select`). On 2.1.304 a screenshot showed
  `Enter to confirm · Esc to cancel`; on 2.1.322 the words could not be read
  without running the TUI. The matcher therefore no longer needs them.

Folder trust text (same binary): `Quick safety check: Is this a project you
created or one you trust? ...` and the option `Yes, I trust this folder`.

Causes found, with the code that held each one:

1. Gates read once (`CanvasChannelPromptConfirmer.recordLaunch`, before the
   change). A launch in Ask or Off never started a watch, so switching the board
   to Allow while the dialog waited did nothing. The mode, setting, and board are
   now read at every sample; the board by terminal (a moved terminal follows its
   new board).
2. Footer too strict (`CanvasChannelPrompt.matches`, before the change). The last
   non-empty row had to start with "Enter to confirm". Claude builds the footer
   from active bindings, so a different footer would never match. The dialog is
   now accepted as the tail of the screen instead.
3. Folder trust first (`CanvasChannelPromptWatch`, before the change). A user who
   took more than 60 s over the trust dialog lost the watch. The trust dialog now
   extends the window (cap 600 s); it is never answered.
4. Diagnostics invisible (`Logger.info`). Info lines are not persisted, so the
   2026-11-09 run left nothing to read. They are `notice` now.
5. Stale board (`CanvasLiveBridge.recordClaudeLaunch`, before the change). The
   watch captured the board at the launch. It looks the board up at every
   sample now.

Checked and not a cause: an off-screen board. `WorkspaceTerminalController` owns
its `RafuTerminalView` and process; the SwiftUI card only mounts the view, and
`recentOutputLines` reads the terminal buffer (`getLine` is relative to the top
visible row, `yDisp`) whether or not a window shows it. A view that does not
exist yet reads as `nil`, and the watch already waited through `nil` until the
window ended; a test now covers rows that appear later. A terminal can only
launch Claude after its view started the shell, so the launch record never comes
from a terminal without a view.

Not fixed, with the reason: a `launch` request is still refused while a Claude
client is bound and fresh (15 s). A clean Claude exit sends `unregister`, which
clears the binding, so a restart after `/exit` is accepted. A Claude that was
killed (no `unregister`) leaves the binding for up to 15 s, and a restart within
that time is not watched; the log says "launch not recorded". Removing the rule
would let an agent that read the token open a watch for its own Claude.
(Narrowed on 2026-12-31: the place is free at once when the kernel proves that the
old Claude Code ended. See the last section of this note.)

Voice. `VoiceToolExecutor` `terminal_create` makes an ordinary terminal card in
the board and types the `claude` line into its shell (`CanvasTerminalStarter`).
The shell function `claude` is the same wrapper, so it sends the same `launch`
request. Voice has no allow/ask setting of its own (its tools use the board's
Agent control through `VoicePolicy`). Decision: no new setting; a Voice-started
Claude is confirmed when the board is Allow and
`ensemble.confirmChannelPrompt` is on. In Ask, Voice's spoken yes covers the
action, not Claude's own dialog.

Verification for this change:

```bash
swift test --filter CanvasChannelPromptTests
swift test --filter CanvasChannelPromptConfirmerTests
swift test --filter CanvasChannelPromptLaunchTests
swift test --filter CanvasChannelPromptVoiceTests
```

## Terminal click focus and Canvas selection

AppKit can make a native terminal first responder before its `mouseDown` runs.
An early return for an already-focused terminal skipped the Canvas callback.
Characters then went to the clicked terminal while Canvas shortcuts and paste
could still use the previous node. Always notify the host after a click leaves
the terminal first responder; call `makeFirstResponder` only when needed. A
native regression starts with that split state and checks selection, focused
card, and content mode after the click. The visible Focus button is an explicit
route to the same state, but ordinary content clicks must work too.


## Codex custom Unix endpoint is a symlink

Verified on 2026-10-18 with installed Codex CLI 0.163.0 on the toolchain and OS
listed above. `app-server --listen unix:///tmp/<private-directory>/socket`
publishes an owned symlink at the requested path. The actual Unix socket is
inside `/private/tmp/codex-daemon-<uid>`, whose owner is the current user and
whose permissions are 0700. `lstat` of the requested endpoint therefore reports
`S_IFLNK`; `stat` of its resolved target reports `S_IFSOCK`.

Readiness must accept this provider interface. The requested directory must
remain owned by the current user with permissions 0700. The link and its
resolved socket must have the same owner. The resolved socket's parent must
also be owned by the current user with no group or other permissions. It must
be within the requested private directory or directly below the root-owned,
sticky `/private/tmp` directory. This prevents another user from replacing an
otherwise private target parent through a public ancestor. The link must name a direct absolute socket target; only the system `/tmp` to
`/private/tmp` alias may occur in its parent path. Other intermediate symlinks
are rejected because another user could redirect them after validation. A link
to a regular file, a dangling link, or a socket in a public directory is not a
valid endpoint. Direct owned sockets remain valid for the transport fixtures.

A full supervisor PTY probe reproduced the startup failure after 15 seconds
without a model call. At two seconds the Codex process was running and the
endpoint existed. A bounded vnode watcher probe received the directory write
notification, but the old `S_IFSOCK` predicate rejected the symlink. This was
a validation failure, not a missing notification or slow provider startup.
The fix also rechecks the readiness predicate before reporting a timeout.

Reproduce without inference: start `codex app-server --listen unix://<private
path>`, inspect the endpoint with `lstat`, inspect its resolved socket and
parent, then stop that private server. Do not inspect or stop the shared daemon.
Run `./script/test.sh --filter CanvasCodexSession` for direct-socket, owned-link,
regular-file-target, and public-target-directory regression checks. The canonical
Rafu Lightning launch then checks the actual visible terminal route.

Related code: `CanvasCodexSession.socketIsOwned`, `validateEndpoint`, and
`CanvasCodexSessionTests`. Related decision and phase: ADR 0026 and
`docs/plans/phases/workspace-canvas.md`.

Provider source confirms the actual socket directory and direct target shape:
https://raw.githubusercontent.com/openai/codex/rust-v0.163.0/codex-rs/uds/src/daemon_directory.rs
and https://raw.githubusercontent.com/openai/codex/rust-v0.163.0/codex-rs/app-server-transport/src/transport/unix_socket.rs .

Foundation file-URL normalization is not a POSIX canonical-path check on macOS.
The native path probe showed that `standardizedFileURL` and
`resolvingSymlinksInPath()` can shorten `/private/tmp` to `/tmp`. Comparing that
result with a literal `/private/tmp` rejects the valid Codex endpoint. Endpoint
validation therefore uses `realpath` for canonical paths and frees its returned
buffer. It permits the system temporary-root alias and rejects other intermediate
symlinks. The actual-provider probe must use the production validation functions;
a transport-only probe with a placeholder validator cannot prove readiness.


## Codex startup reads other threads' metadata

Verified without inference on 2026-10-18 with installed Codex 0.163.0 and the
native TUI proxy. After reading and resuming the bound thread, the TUI sends
`thread/read` requests for other saved threads while it builds its history UI.
The requests omit `includeTurns` or set it to false. They do not select those
threads. Treating every different `threadId` as navigation suspends a new Canvas
connection before the user enters any input.

The proxy permits the read-only summary queries described here. A full-history read of
another thread, a different-thread resume, a new thread, unsubscribe, and unknown
operations keep the conservative suspension rule. Regression checks distinguish
startup metadata queries from actual thread selection and unknown operations.
The diagnostic probe records only whitelisted protocol method names, direction,
and identity-match booleans. It does not record thread IDs or message content.


The complete startup trace also found `thread/turns/list` requests for other
saved threads with `limit: 1` and `itemsView: null`. The versioned protocol uses
summary items when `itemsView` is null or omitted. `notLoaded` also excludes turn
items. These read-only forms are permitted. `full`, unknown item-view values,
and different-thread resume retain suspension. Regression checks include JSON
null explicitly; a Swift dictionary key with `NSNull` is present and is not nil.


## Visible startup and focus checks

Verified on 2026-10-18 in the canonical Rafu Lightning app, with Codex 0.163.0
and Claude Code 2.1.302. A plain `codex` command in a Canvas terminal opened the
interactive prompt and retained the `Codex connected` state through startup.
A plain `claude` command in the other terminal retained `Claude connected` after
the user-approved local channel consent. Both terminals remained interactive.
The restored edge began paused and became active only through the then-current
Enable Links control (since replaced by per-link resume; see "Per-link states").

A separate shell check clicked each terminal body, pasted a distinct `printf`
command, and pressed Return. Each terminal displayed only its own marker. The
selected card followed the clicked terminal. Starting the second terminal and
opening a second workspace window did not reproduce the snapshot observation
loop. The second window showed its independent welcome screen. These are
functional checks, not sustained performance measurements.

The live round-trip check then passed: Claude called the Rafu connection and
send tools, the existing visible Codex terminal received the request, Codex
called `rafu.send_message`, and the same Claude terminal displayed the channel
reply `CANVAS_ROUND_TRIP_OK`. No replacement conversation or managed run was
created. The first request required clarification because generic terminal
peers did not identify their provider; live peer metadata now includes the
verified provider so agents can select Claude or Codex directly. The test used
only a short marker request, with no repository content sent.

## Colour environment and named peers

Applies to Canvas shells prepared by `CanvasTerminalBootstrap`; verified on the
OS and toolchain above on 2026-10-18. The command runner sets `NO_COLOR=1`.
Passing the whole host environment to a PTY preserves that hint, so Claude and
Codex can suppress their own ANSI styles despite `TERM=xterm-256color` and
`COLORTERM=truecolor`. Remove inherited `NO_COLOR`, `FORCE_COLOR`, `CLICOLOR`,
and `CLICOLOR_FORCE` before shell startup. User startup files run afterward and
can still set any of these values. Ordinary terminals already use SwiftTerm's
curated default environment. Do not force a CLI theme or rewrite its output.
The bootstrap tests cover inherited values and explicit zsh startup overrides.

A terminal card's Rename action sets its persisted display name. The bridge
exposes a normalized `@mention` alias and the live provider in connection
results. `send_message` accepts that alias or the existing exact card UUID.
Aliases resolve only among live authorized peers in the same Canvas. Duplicate
normalized names produce an ambiguity error; no arbitrary match is selected.
Renaming a card changes its alias while the UUID stays stable. Copy Mention in
the card menu and the Rename dialog show the same helper's spelling.

A successful `send_message` returns `delivered: true` with "Queued … not
acknowledged yet" in its message: it reports handoff to the peer's terminal, not
an acknowledgement. Failures stay errors. `terminal_send` accepts `text` when
Rafu created the node with an `agent`, or when
`CanvasLiveBridge.connectedProvider(controllerID:)` reports a connected
provider; a `command` that happens to start a known agent CLI only records a
describe hint and never opens the text path. Only `claude` and `codex` register
with the bridge, and Rafu never scrapes terminal output to guess.

Mentions are interpreted by the connected agent through Rafu's tools. They do
not intercept terminal keystrokes or replace Claude/Codex native `@file`
completion. A file, app, or plain shell does not become an agent endpoint when
it is named or connected. Verify with the Canvas bridge and bootstrap test
suites, followed by the canonical Lightning launch and a named-peer exchange.

## Terminal node removal order

Verified by source tracing and lifecycle regressions on 2026-10-18. A confirmed
close-and-remove finalizes the terminal group before it removes the Canvas
card. Cleanup must not then call the group parking API with that deleted ID:
that raises `TerminalGroupValidationError.groupNotFound` (displayed as error 0).
Remove the card transaction first, release its presentation ownership, then
park only groups that still exist. Remove-only continues to keep the terminal
group. Deferred Canvas resource cleanup must also discard stale group owners
without parking missing groups. Tests in `CanvasNodeInteractionTests` cover
close-and-remove, remove-only, and deferred cleanup after group deletion.


## Connection drag coordinates

Applies to the Canvas connection handles added on 2026-10-18. A handle drag uses
an untransformed, named board coordinate space. Target hit testing subtracts
the viewport offset and divides by its scale, then checks cards in reverse
paint order. Preview drawing uses the same coordinates. The drag is transient
state: only a valid release on a different card edits the document. Escape,
self-drop, background-drop, and a removed source must leave connections alone.
The handle is separate from terminal input, card movement, and card resizing.
Its button action keeps a keyboard-accessible target chooser. Tests in
`CanvasConnectionDragTests` cover the pure transform and routing rules; the
native gesture order and target highlight require the Lightning UI pass.

## Codex large response streaming

Verified with Codex 0.163.0 on 2026-10-18: a no-inference startup probe received
an ordinary `app/read` response of 15,523,530 bytes. The previous 256 KiB frame
limit rejected it, closed the proxy transport, and left the TUI in its reconnect
loop. The server and TUI processes were still alive. This was not navigation.

Keep the 256 KiB buffered identity check for requests and notifications. A large,
final, unmasked incoming text frame may instead stream when its canonical
id-first `result` or `error` envelope matches an outstanding TUI request. The
response consumes that ID once. The pending set is bounded to 256 IDs, envelope
recognition to 4 KiB, transfer size to 64 MiB, and chunks to 8 KiB. The existing
partial-transfer deadline still applies. No full response tree or transcript is
stored. Unknown IDs, large notifications, and unsupported envelope shapes fail
closed. This fast path depends on the verified provider response serialization;
future provider changes need direct transport verification, not a wider blind
pass-through rule.

Transport loss and session navigation have separate fixed reason codes. A
transport failure must not report that the user changed sessions. Both revoke
message delivery; restarting the terminal creates a new capability. A successful
single exchange is insufficient evidence: verify startup with the actual app
catalog, idle time, and repeated exchanges. The focused Codex proxy tests cover
large responses, exact request identity, and rejected envelope forms.

The Swift Testing `#require` expansion cannot directly invoke the mutating
`CanvasConnectionDrag.finish` method: it captures the receiver as an immutable
closure parameter. Evaluate the mutation into a local optional first, then pass
that optional to `#require`. This was verified by the Swift 6.4 compiler while
building the drag regression. A syntax parse alone does not catch this error.

## Lightning follow-up UI evidence (2026-10-18)

The bundled Lightning app was launched with `script/build_and_run.sh --verify`.
In a separate test canvas, two ordinary terminals were renamed Planner and
Reviewer, then started with plain `claude` and `codex`. Both showed their native
CLI colours. Dragging a terminal link handle to the other terminal created a
session link; dragging it to a note created a Related edge, confirmed in List.
A third running shell node was closed and removed with Command-Shift-W and the
close confirmation. No TerminalGroupValidationError appeared, and the other
two sessions remained connected.

Claude sent to `@reviewer`, and Codex replied to `@planner` with NAMED_LINK_OK.
A later reverse request and direct reply delivered SECOND_LINK_OK in the same
visible sessions. Both sessions remained connected through startup, idle time,
and multiple turns. Claude's own auto-mode permission check declined one
channel-triggered reply; a direct authorized prompt sent it successfully. Rafu
must preserve that provider permission boundary. These checks do not prove
arbitrary network-failure recovery or every provider version.

## Paused-link diagnostics (verified 2026-10-18, macOS 27.0.1, Swift 6.4)

The message bridge reports `connected` as permission to deliver a message, not merely the presence of a running CLI. Peer responses also expose `linkState` (`live`, `paused`, `disconnected`, `failed`, or `related`). A paused edge must be resumed in Canvas. Restarting either terminal does not resume an edge. The MCP instructions explain this distinction; explicit sends to a paused peer return the same recovery step. No pause permission is bypassed. Older peer responses without this optional field still decode.

Evidence: the CC1 and Codex sessions changed from Paused to Live when the existing edge was resumed, without restarting either CLI. A real check then passed from Codex to CC1 and back through `send_message`, with `LINK_OK` visible in Codex. Claude’s startup channel notice alone did not establish a missing bridge. Check the current link state and MCP status before diagnosing startup failure. Regression coverage: `CanvasLiveBridgeTests.livePeerProviders` and `canvasPeerProviderRemainsCompatibleWithOlderResponses`; run `./script/test.sh --filter CanvasLiveBridgeTests` and `./script/test.sh --filter CanvasBridgeTests`. The edge badge uses intrinsic width within its text limit, so a short state label does not fill the hover width.

## Off-screen agent edits (2026-10-22)

(2026-11-06: app docking and `app_inspect` were removed with the Mac App card.)

The mutation guard in `CanvasAgentActions` is "the board is open in this
workspace" (`session.canvas.boards[board.id] === board`), not "the Ensemble
view is on screen". Notes, nodes, edges, mermaid and `diagram_build`, frames,
export, and `terminal_create` without a process work while the Ensemble tab is
not the selected tab.

Until 2026-11-12, tools that start a process (`terminal_start`, `terminal_create`
with an agent or a command, `terminal_send` to a stopped terminal) needed the
Ensemble shown, because a terminal card starts its process only through its view
(`terminalStartRequest`, the canvas terminal lease, `permitsLiveContent`). That
guard and the "Show this Ensemble in Rafu ..." error are removed; see
"Agent starts without a card view" below.

**Amended 2026-10-25.** "Shown" is no longer enough on its own: a card culled by
the viewport, or drawn as the compact face below 50 % zoom, is not mounted and so
never consumes `terminalStartRequest`. `CanvasTerminalStarter` now reveals the
node first (pan at live zoom, zoom in below it), waits a bounded 2.5 s, and
reports `running` or `stopped` instead of a bare `ok`. A line that cannot be
typed yet is queued per node and typed when the process runs, so a
`terminal_send` straight after a `terminal_start` is no longer dropped. See
[`ensemble-agent-terminal-tools.md`](ensemble-agent-terminal-tools.md).
A closed board returns: "This Ensemble is closed in Rafu. Open it to let agents
change it. Reading still works."

Ask mode is unchanged off screen: the call waits 12 s and then returns
`pending_approval`, and the user sees the request when the tab is next shown.

The restore notice derives its paused count from current bridge state. Only its dismissal is view state. Keeping the initial count in `@State` left a paused banner visible after an individual link was resumed. `WorkbenchChromeRedesignTests.canvasLinkStatusLayout` guards the observation boundary and compact badge layout.

## Agent starts without a card view (2026-11-12)

- Applies to: `CanvasTerminalStarter.start`, `WorkspaceSession.startTerminalPane(_:background:)`,
  `hostCanvasTerminalView`, `CanvasTerminalCard`, `CanvasAgentActions`.
- Last verified: 2026-11-12, Apple Swift 6.4, macOS 27.0.1. Unit tests only; no
  live Claude or Codex check yet.

User report: "When the connection is established with Codex or Codex with Claude
or vice versa we sometimes get start terminal and until the user starts the
terminal it doesn't start." Root causes, all in one place: a shell process
exists only after a terminal **view** exists, and the view was created only by a
mounted `CanvasTerminalCard` (`TerminalHostView.updateNSView` calls
`makeOrReuseView`). Every path that left the card unmounted or unable to take
the view left the node `stopped` with its line queued:

1. The Ensemble was not the selected tab. The guard `needsShownBoard` answered
   "Show this Ensemble in Rafu ..." and started nothing (`terminal_create` with
   an agent created no node at all).
2. The window was occluded, minimized, or on another Space. `CanvasScrollBridge`
   calls `CanvasBoardResources.pause()`, so `permitsLiveContent` is false and
   `CanvasTerminalCard.startOrRestart` could not take a lease. It then cleared
   `terminalStartRequest` and returned with no start and no message. The agent
   saw `stopped`; the user saw the Start Shell button.
3. A card the viewport culls or the compact face hides is not mounted. That was
   already handled by `reveal` (it moves the user's view).
4. In Ask mode an unselected board only pended the approval.

Reasons 1 and 2 are the "board in the background" case that a user hits whenever
they work in another app while agents talk to each other.

Rule now: when `canvasResources[board].permitsLiveContent` is false, the starter
calls `startTerminalPane(_, background: true)`. It runs the same
`terminal.startPane` transaction (so the live-session limit still applies and a
refusal still raises the Terminal Group alert, reported as `refused`), then
`hostCanvasTerminalView`, which calls `makeOrReuseView(theme:)` without mounting
the view anywhere. SwiftTerm opens the pty at its default 80 x 25 (its
`processSizeChange` ignores a zero-size frame, checked in the SwiftTerm checkout)
and resizes it (SIGWINCH) when a card mounts the same view later; this is the
path a parked terminal already uses. It does not call `revealTerminalGroup`, does not focus,
does not take a presentation lease and does not move the user's view. A card
that mounts later takes its lease on mount (`.onChange(initial: true)`), and
that handler now also runs when the window becomes visible again, because
`pause()` released every lease. The same background path is also the fallback
when a mounted card consumed `terminalStartRequest` and the pane is still not
live after the wait.

The invariant is unchanged: a process starts only in a terminal node that exists
on the board and is recorded in the Agents panel. The node need not be on screen.
Not changed: the lease cap, the 2.5 s in-call wait, the 8-line queue.

Test seams: `WorkspaceSession.spawnsHeadlessCanvasTerminals` (false in tests, so
`makeOrReuseView` never spawns a process) and `CanvasTerminalStarter.drainSeams`
(task-local; replaces readiness and send for the typing task `start` begins).

## Held messages for a peer that is still starting (2026-11-12)

- Applies to: `CanvasLiveBridge` (`send`, `hold`, `flushHeld`, `expireHeldMessages`),
  `CanvasLinkStateMapper`, the MCP instructions and the `rafu-ensemble` skill.
- Last verified: 2026-11-12, Apple Swift 6.4, macOS 27.0.1. Unit tests with a
  fake clock and a fake `codex queue`; no live provider check.

User report: "if the session starts with a prompt and then claude/codex waits for
the reply and sends another message the edges go failed because we've a
requirement that on start we send a ping pong".

There is no ping/pong message in Rafu. The requirement the user means is
registration: a message is deliverable only when the target's MCP client has
registered and its heartbeat is fresh (`hasLiveEndpoint`: a client id, under 15 s
old), and a Codex target also needs its thread, endpoint and executable. The
thread comes from the supervisor `bind` or from `_meta.threadId` on Codex's
first tool call (the "ask it to list Ensemble connections" status). The MCP
server registers on start, then heartbeats with `receive` every 300 ms.

What turned a link Failed (`recordFailure`, sticky until the next accepted
message or a pause/resume), before this change:

- `send` to a Codex peer whose client had registered but whose thread was not
  known yet: "Codex is waiting for its first Ensemble tool call". The order is
  real: `codexBindAfterRegistration` shows MCP `register` can arrive before the
  supervisor `bind`.
- `codex queue` refused while the Codex TUI and thread were still coming up:
  "Codex could not accept the message".
- A full Claude inbox (16) and the 20-per-minute limit. These stay failures.

A send to a peer that had not registered at all returned an error but no Failed;
the sender simply lost the message.

Rule now:

- A peer is **starting** when its terminal runs (the Live route resolves), no
  client has ever connected on this capability (`everConnected`), it is not
  suspended, and either Rafu started an agent there (`CanvasAgentCenter`
  creator or launched-agent hint) or a Codex route is bound. A quit agent
  (`unregister`), a suspended route and a plain shell are not starting; their
  senders still get the old error.
- A message to a starting peer, to a connected Codex peer without a thread, or
  behind older held messages is **held** per target terminal: at most 8, in
  send order, 5 minutes (`heldLifetime`, was 2 minutes until 2026-11-21), never
  saved, never logged, counts only.
  The sender gets `delivered: false` and "Held: ..." (the words depend on the
  cause, see "2026-11-21" below).
- Held messages go out in order when the peer registers, when the supervisor
  `bind` supplies the thread, and on each heartbeat `receive` (`scheduleFlush`).
  Every message passes the same route, sender-liveness, rate-limit and inbox
  checks at delivery. Pause, removal of the link or of either card, and
  `remove(controller)` drop them. One timer (no polling) expires the oldest.
- A `codex queue` refusal (`deliveryFailed`, not a timeout, which may have
  delivered) within 45 s of the client connecting is a start-up race: the
  message waits and is retried every 3 s. Later, it is a real failure.
- **Failed means a real failure:** a held message the peer never took in 5
  minutes ("The peer did not connect in time. Send the message again."), a
  refusal after the grace, a full inbox, the send limit. While the peer is not
  connected the link shows Disconnected, as before.

The start prompt is **not** a channel message. `terminal_create` with `prompt`
types `claude '<prompt>'` or `codex '<prompt>'` as one shell line
(`CanvasAgentLaunch.argv`), so the agent receives it as its first task at start,
ordered before any message. What this does not prove: whether Claude Code's
first turn can already call Rafu tools before its MCP server finishes
connecting. That needs a live check; the guidance tells the creator to wait for
`connected` before it sends anything.

Verification:

```bash
./script/test.sh --filter CanvasHeldMessageTests
./script/test.sh --filter CanvasLiveBridgeTests
./script/test.sh --filter CanvasTerminalStartTests
```

Manual check (the user, Rafu Lightning only): from a Claude node run
`terminal_create` with `agent: codex`, a one-line `prompt` and `link: true`
while the Ensemble tab is not selected; the Codex node starts, its line is
typed, and the edge reaches Live without a click. Send a second message at
once: the result says Held and the message arrives after Codex connects, the
edge never shows Failed. Repeat Codex to Claude, Claude to Claude, and with the
window minimized.

## 2026-11-21: reply identity, honest holds, idle Codex (source and unit tests only)

Applies to: `CanvasBridgeMessage.framedText` (`CanvasBridgeProtocol.swift`), the channel notification in
`CanvasBridgeMCPServer.swift`, `deliver`, `hold`, `accepted` and `peers(for:)` in `CanvasLiveBridge.swift`. No live
provider run yet.

- **A child could not name the sender.** A message carried the sender's node id only in the Claude channel `meta`
  (`source_id`), never in the visible text, so a child Claude wrote that it could not send a reply ("the send tool
  needs the listed destination of the sender"). The node id is a valid `send_message` destination, and the sender is
  listed for the child, so nothing was wrong with the link.
- **Rule now.** Every received message starts with one Rafu line: `Ensemble message from @mention (peer id <id>).
  Reply with send_message to that mention or peer id.` then a newline and the sender's text, unchanged. The same
  line goes to Claude (channel `content`, plus `source_mention` in `meta`) and to Codex (the queued text). The
  mention comes from the sender's card title, and a mention that is not a plain `@handle` of at most 64 bytes is
  dropped rather than repaired, so the line never carries peer-controlled text. `CanvasBridgeMessage` gained
  optional `sourceMention` and `sourceTitle` (an older peer sends neither and still decodes). The MCP instructions
  and the `send_message` and `receive_messages` descriptions state the reply rule.
  **Amended 2026-11-22:** the first line now says a reply is the default, not only how to reply. The prefix
  (`Ensemble message from @mention (peer id <id>).`) is unchanged. See "2026-11-22: peers reply to the sender by
  default".
- **Honest holds.** `hold` used to say "that peer is not connected yet" for every cause. It now has four texts: no
  client yet; connected, but the Codex agent has no thread or route yet; the agent refused while it starts (retried
  every 3 s); earlier held messages go first. All say `delivered: false`, the 5 minute limit and that the link then
  shows Failed.
- **`list_connections` fields.** A peer now has `pending` (held messages, a count) and `lastDelivery` (`expired` or
  `failed`, cleared by the next message the peer takes). A sender whose message expired can see it.
- **Idle Codex.** `codex queue` adds the message to the thread. Whether it starts a turn for an idle agent is **not
  verified** (this bullet first said it does not; that claim had no live evidence either, and it disagreed with the
  statement near the top of this note). The accepted reply for a Codex peer first said: "Codex reads a queued
  message when it next runs. If it waits at its prompt, start it with terminal_send." The same day it was replaced
  by text that covers both cases (see "2026-11-21: Codex has no inbox").
- **Register without route keys.** A Codex MCP client that registered without `RAFU_CANVAS_CODEX_ENDPOINT` and
  `RAFU_CANVAS_CODEX_EXECUTABLE` used to write nil over the bound route and clear the thread: the peer showed
  connected, and every delivery found no route. A Codex register without route keys now keeps the route and thread
  that the supervisor bound (only when the route is not suspended).
- **Pre-approved tools.** The Codex launcher adds `mcp_servers.rafu.default_tools_approval_mode="approve"` (decision
  record [`0044-pre-approve-rafu-tools-for-codex.md`](../decisions/0044-pre-approve-rafu-tools-for-codex.md)).

Verification:

```bash
./script/test.sh --filter CanvasHeldMessageTests
./script/test.sh --filter CanvasLiveBridgeTests
./script/test.sh --filter CanvasBridgeTests
./script/test.sh --filter CanvasBridgeLaunchTests
```

Manual checks (the user, Rafu Lightning only): a coordinator Claude sends to a child Claude and the child answers
over the channel with no question about the sender; a message to a Codex peer right after it starts says "not
connected yet" or "cannot take messages yet", never a wrong cause; after 5 minutes `list_connections` shows
`lastDelivery: expired` and the link shows Failed; a send to a Codex peer says it takes the message when its
current turn ends and names `terminal_send` for a Codex that stays idle (reworded the same day, see the next
section).

## 2026-11-21: Codex has no inbox; agents wait by ending their turn

Applies to: the `receive_messages` case and the MCP instructions in `CanvasBridgeMCPServer.swift`
(`codexInboxNote`), `accepted(_:)` in `CanvasLiveBridge.swift`, the `prompt` descriptions in
`CanvasAgentTools.swift`, the `rafu-ensemble` skill. Verified live with Codex 0.171.0 (rollout of 2026-11-21) for
the failure; the fix is source and unit tests only. Decision record:
[`0045-codex-messages-are-queued-turns.md`](../decisions/0045-codex-messages-are-queued-turns.md).

- **Failure.** A Codex agent told "wait for the next message" looped `receive_messages` plus the hidden Codex tool
  `clock.sleep {"duration_ms":60000}`: 9 polls in 9.5 minutes. The Codex TUI showed only "Working". Every
  `receive_messages` result was empty because `CanvasLiveBridge` returns an empty response for a non-Claude caller
  (Rafu has no inbox for Codex). The tool text ("Use receive_messages to read pending messages") told Codex to poll.
- **Delivery.** Messages sent with `codex queue` during the active turn started new turns (`turn_trigger: "queue"`)
  only after that turn ended. Codex then answered in seconds. The polling turn never ended, so the messages waited
  about 9 minutes.
- **Rule now.** A Codex message arrives as a new user turn. To wait, the agent ends its turn. For a Codex client,
  `receive_messages` still calls the app (it is the heartbeat that retries held messages) but ignores the message
  list and returns the fixed note `codexInboxNote` ("No inbox for Codex ... end your turn now. Do not sleep and do
  not call receive_messages again."), `isError` false. Claude is unchanged. The MCP instructions differ by provider,
  `receive_messages` is described as "Claude Code only", the `terminal_create` and `terminal_send` `prompt`
  descriptions say not to tell an agent to wait or poll, and the skill and its snippet say the same.
- **Sender hint.** The accepted reply for a Codex peer now says Codex takes the message as a new turn when its
  current turn ends, and that if Codex waits idle at its prompt and does not start, the sender can use
  `terminal_send`. It covers both cases because the idle case is unverified.
- **Unverified: a queued message for an idle Codex.** The rollout shows only messages queued during a turn. The
  two older statements in this note disagreed (one said the source shows idle wakeup, one said `codex queue` does
  not start an idle agent); both now say "unverified". To close it: start a Codex peer with a neutral prompt, wait
  until it is idle at its prompt, then `send_message` to it, and record whether a turn starts. `codex queue` has a
  `--resume` flag ("After queueing, try to resume the thread on the local daemon or selected --remote server. A
  failed resume produces a warning and the command still succeeds"); Rafu does not pass it, and no result with it is recorded.
- **`turn/steer` exists but is not used.** The stable Codex 0.171.0 client protocol has `turn/steer` (`threadId`,
  `expectedTurnId`, `input`; it fails when `expectedTurnId` is not the active turn; result `{ turnId }`). The
  `thread/queue/*` requests exist only with `--experimental`; only the notification `thread/queue/changed` is in
  the stable set. Rafu defers steering: it cannot be proven without an inference call, it needs a new app-to-proxy
  path (the proxy runs in the helper, the app delivers through a spawned `codex queue`), the proxy would have to
  hide a response frame the terminal UI did not request (today it never changes the forwarded stream), and it
  would put peer text into a task in progress. Design notes are in the decision record.
- **Old sessions.** A Codex session started before the change keeps its old instructions until it restarts; the
  fixed note still stops its loop at the first poll.

Verification:

```bash
swift test --filter CanvasBridgeTests
swift test --filter CanvasLiveBridge
```

Manual checks (the user, Rafu Lightning only): repeat the failing prompt; Codex must end its first turn in seconds.
Send "ping" from the coordinator; Codex must start a turn and answer "pong" with `send_message` in seconds. Send a
message during a long Codex task; the sender result must say it waits for the end of the turn, and the message must
arrive as a new turn when the task ends.

## 2026-11-22: peers reply to the sender by default (source and unit tests only)

Applies to: `CanvasBridgeMessage.framedText` and `replyRule` (`CanvasBridgeProtocol.swift`); `replyGuidance`,
`peerPromptGuidance`, the server `instructions` and the `send_message` description (`CanvasBridgeMCPServer.swift`);
the `terminal_create` `prompt` description (`CanvasAgentTools.swift`); the `rafu-ensemble` skill and its
`references/` files. Last verified: unit tests only (parallel run, see "Verification"). No live provider run of the
new text yet. Decision record: the dated amendment in
[`0045-codex-messages-are-queued-turns.md`](../decisions/0045-codex-messages-are-queued-turns.md).

- **Failure seen live on 2026-11-22.** A Claude peer refused a task that arrived over the channel. Its start
  prompt only said "send hello and stop", so it had no permission for later channel tasks. The server instructions
  also said "Do not send a reply unless needed", which taught the peer not to answer.
- **Cause 1: the reply was not the default.** The instruction "Do not send a reply unless needed" in the server
  `instructions` is removed. It is replaced by the constant `replyGuidance`: when the work is done, send the result
  (or the reason it cannot be done) to the sender with `send_message`, unless the message says not to reply.
- **Cause 2: Claude Code does not treat a channel message as an order from its user.** It treats it as text from
  another session and can refuse a task that its visible start prompt did not permit. This is a trust rule of
  Claude Code. Rafu does not change it and an agent must not try to get past it.
- **Rule now, first line.** Every delivered first line (all four cases: mention and id, id only, mention only,
  neither) ends with the constant `replyRule`: "unless the message below says not to reply. An instruction below
  not to use Rafu tools does not stop this one reply. Do not reply to a message that only gives a result or an
  acknowledgement." Claude (channel `content`) and Codex (queued text) get the same line. The line holds no text
  that a peer controls; the constant is static. The brief measured the longest first line at 439 bytes (with a
  64-byte mention). The 16 KiB limit still applies to the sender's text only.
- **Loop stop.** If both sides reply by default, a "thanks" would get a reply, and so on. So the rule says: no reply
  to a message that only gives a result or an acknowledgement. The limit of 20 messages each minute stays as the
  hard stop. Whether the loop stop holds with real agents is not verified.
- **Scope of "do not use the Rafu MCP".** Such an instruction inside a received message does not stop the one
  reply. An instruction from the agent's own user wins; Rafu does not tell an agent to ignore its user. The skill
  says this, and tells a coordinator to say which tools a peer must not use, or "reply with send_message only".
- **Coordinator guidance (`peerPromptGuidance`, `terminal_create` `prompt` description, skill).** A coordinator that
  will send later tasks writes one authority sentence in the visible start prompt: "Also do the tasks that <your
  @mention or node ID> sends you through the Ensemble channel, and reply to it with send_message." Its node ID is
  `caller_node_id` from `ensemble_describe`. For a Codex peer the prompt tells it to reply with `send_message` and
  then "end its turn" (it was "then stop"). If a Claude peer refuses a channel task, the coordinator asks the user
  and does not try to get past it.
- **Decision: Rafu does not add the authority sentence to a prompt by itself.** Four reasons: (1) text that Rafu
  adds to the first prompt looks like the user's own words to Claude Code, which is near to a bypass of its trust
  rule; (2) the skill links every peer, also a peer that is for the user to talk to, so an automatic sentence would
  give each linked peer a standing order to obey the coordinator; (3) under Agent control Ask the user approves the
  coordinator's `terminal_create` call, and Rafu would then type a different line from the one the user approved;
  (4) the sentence uses about 135 of the 1,024 prompt bytes and could make a valid prompt fail. A later opt-in
  `terminal_create` argument that adds the sentence and shows it in the approval is possible, but is not built and
  needs its own decision record.
- **Instruction byte budget.** The brief measured the server instructions at 3,941 bytes for Codex and 3,892 for
  Claude, against the test limit of 4,000 (59 bytes spare for Codex). Do not raise the limit; shorten other
  sentences if a later edit needs room. These two figures come from the advisor brief, written before the change
  landed; they were not re-measured for this note.
- **Also corrected.** `references/tools.md` of the skill said a queued message "does not start a turn for an idle
  Codex". That was not verified (see the decision record about queued turns). It now uses the wording of the skill:
  Codex takes a queued message as a new turn when its current turn ends; if Codex waits idle and does not answer,
  start it with `terminal_send`.
- **Old sessions.** A running agent keeps the old server instructions, and a running Claude helper keeps the old
  first line, until the agent starts again. Installed skill copies in `~/.claude/skills` and `~/.codex/skills` stay
  old until the user installs them again (Settings ▸ Agents ▸ "Rafu skills for another agent").

Verification:

- Implementor: the parallel run passed (4,144 tests and 714 tests, as the implementor reported them; the handoff did
  not say which suites the two counts cover).
- Coordinator, on main after the merge (2026-11-22): `./script/test.sh` passed (4,144 tests in 339 suites and 714
  tests in 49 suites) and `./script/test.sh --no-parallel` passed (the same counts). `./script/build_and_run.sh --verify` passed.

```bash
swift test --filter canvasMessag
swift test --filter SkillPack
swift test --filter CanvasBridgeTests
```

Manual checks are open; see the status section of the Ensemble phase document (2026-11-22).

## 2026-11-14: NUL gaps — the real reason Allow still waited

Applies to: `CanvasChannelPrompt.matches`, `RafuTerminalView.recentOutputLines`.
Verified with Claude Code 2.1.323, SwiftTerm as pinned, macOS 27.

- Observation: the `ChannelPrompt` log said "watch started: agent control allow,
  setting on", then after 60 s "window elapsed, dialog never matched", while
  the dialog was on screen.
- Cause: Claude Code draws the dialog with cursor moves between words
  (`ESC[12G`), not spaces. The skipped cells are never written, and SwiftTerm's
  `translateToString` returns `"\0"` for them (`CharData.getCharacter`). The row
  read `❯\0 1.\0\0I\0am…`; `\0` is not whitespace, so the option row never
  equalled `❯ 1. I am using this for local development`. Unit fixtures used real
  spaces, so every test passed.
- Rule: any code that compares terminal rows as text must treat NUL as a space.
  The matcher does (`cleaned`), and `recentOutputLines` maps NUL to a space for
  every caller (the confirmer and Voice's `ensemble_describe`).
- Evidence: a pty capture of `claude --dangerously-load-development-channels=server:rafu`
  at 100 columns; regression test
  `CanvasChannelPromptTests.cursorPositionedDialogWithNulGapsMatches`.
- Verify: `swift test --filter CanvasChannelPromptTests`; live: Allow board,
  start Claude, the dialog answers itself and the log says "confirmed".

## 2026-11-21: Launcher loop when Rafu inherits another terminal's PATH

Applies to: `CanvasBridgeLaunch.resolve`, `CanvasTerminalBootstrap`,
`TerminalChildEnvironment.scrubbed`. Verified with Claude Code 2.1.x, fish,
macOS 27, Swift 6.4.

- Observation: in an Ensemble terminal, `claude` showed only a cursor and the
  title said "Running". It worked in a Terminal Group terminal.
- Cause: Rafu Lightning is started with `/usr/bin/open -n`, which keeps the
  `PATH` of the terminal that ran the script. From an Ensemble terminal of the
  release app, that `PATH` starts with the release app's
  `/var/folders/.../T/rafu-canvas-shell-<UUID>` wrapper folder. An Ensemble
  terminal passes the app environment to its shell (a Terminal Group terminal
  does not). The launcher (`rafu _canvas-agent claude`) skipped only its own
  `RAFU_CANVAS_WRAPPER_DIR`, so it picked the release wrapper, which ran the
  Lightning `rafu` again. Result: `execve` in a loop with one pid, each pass
  adding the `--mcp-config` and dev-channel flags and a launch announce.
- Reproduction: put a foreign `rafu-canvas-shell-<UUID>` folder with the two
  wrapper scripts on `PATH`, then run `rafu _canvas-agent claude --version`. It
  spun at full CPU for 39 s. Without the folder it printed the version at once.
- Rules:
  - The launcher never picks a `PATH` entry whose folder name starts with
    `rafu-canvas-shell-`, and never picks a file whose content is a Rafu
    wrapper (`CanvasBridgeLaunch.wrapperScript`, one source of truth shared with
    the bootstrap).
  - A re-entry guard (`RAFU_CANVAS_LAUNCH_PID`) stops a loop that still gets
    through: `execve` keeps the pid, so a second entry in the same pid exits
    with status 127 and one stderr line. A nested `claude` from Claude's Bash
    tool has another pid and is not blocked.
  - `TerminalChildEnvironment.scrubbed` removes wrapper folders from `PATH`
    and the inherited `RAFU_CANVAS_*` keys.
- Ruled out: agent hooks (same in both terminal kinds), the announce IPC (1 s
  timeout), `TERM`/`COLORTERM`, fish configuration.
- Verify: `swift test --filter CanvasBridgeLaunchTests`,
  `--filter TerminalChildEnvironmentTests`,
  `--filter CanvasTerminalBootstrapTests`. By hand: start Lightning with
  `./script/build_and_run.sh` from an Ensemble terminal of the release app; in
  a fish Ensemble terminal `claude` shows the dev-channel dialog or the Claude
  screen within seconds, `claude --version` prints at once, and `echo $PATH`
  shows one `rafu-canvas-shell-` folder.
- Open: Codex took the same path by the code (`CanvasCodexSession` spawn) and is
  covered by the same fix, but the report only named `claude`.

## Codex bind: the resolved executable can be `codex.js` (npm install)

Applies to `CanvasLiveBridge.validCodexRoute` and the `bind`/`register` route checks.
Verified 7 Dec 2026 (`npm view @openai/codex bin` → `{ codex: 'bin/codex.js' }`).
The launcher (`CanvasBridgeLaunch.resolve`) follows symlinks, so an npm install sends
`…/node_modules/@openai/codex/bin/codex.js` as the executable. The bind check accepted
only a file named `codex`, so every `codex` started in an Ensemble terminal on an npm
install failed with "Ensemble could not bind the Codex session. This terminal cannot bind
that Codex session." The check now accepts exactly `codex` and `codex.js`
(`CanvasLiveBridge.codexExecutableNames`); test
`CanvasLiveBridgeRequestTests.bindAcceptsTheNpmCodexScript`. Message delivery
(`CanvasCodexSession.send`) compares resolved paths with links in `~/.local/bin`,
`/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`, so an npm install under a node
version manager (nvm, fnm, volta: `~/.nvm/versions/node/<v>/bin/codex`) binds but is not
an approved delivery path. That is not changed yet.

## 2026-12-16: a Codex link recovers on its bound conversation

- Applies to: `CanvasCodexProxy` (relay rule), `CanvasLiveBridge` (`resume`,
  `register`, the link change log) and `link_set_state`. Decision record: a
  Codex link recovers on its bound conversation
  ([ADR 0062](../decisions/0062-codex-link-recovers-on-its-bound-conversation.md)).
- Last checked: 2026-12-16, macOS 27.3, Swift 6.2 language mode. Source and unit
  tests only. No live Codex 0.178 capture.
- Why: Codex 0.178 sends a recap `thread/start` about 30 minutes after the last
  turn. The relay stopped the link for it, for ever, also when the server
  refused the start. Links showed `conversation_changed` and did not come back.

Rule: the link is live only while the last thread-selecting frame on the active
connection names the bound thread.

| Frame | Relay action |
|---|---|
| TUI `thread/start` | Stop before forward (`away`). Remember the request id (at most 4 per connection; a fifth makes the outcome unknown). |
| Server answer with `error` to a remembered start | Forget the id. If no start waits, nothing else navigated and the connection is the active one: `resume`, Live. |
| Server answer with `result.thread.id` N | Forget the id. Remember N (at most 64 threads). Stay down. |
| Server answer too large to read (streamed) | Stay down; the outcome is unknown. |
| TUI fork, unsubscribe, or a request for another thread (also N) | Stop; stay down. |
| Server event for N | No change. |
| Server event for another unknown thread | Stop; stay down. |
| TUI `turn/start` or `thread/resume` for the bound thread, active connection, no start waiting | Proof: `resume`, Live. |
| Transport loss while down | Stay down. The proof frame on the new connection recovers it. |

- The decision is two pure functions, `CanvasCodexProxy.linkEvent` (frame to
  event) and `linkEffect` (event and state to action). `apply` holds the `state`
  lock across the `suspend` and `resume` exchanges, as the old `revoke` did. Lock
  order: `state`, then the connection's own lock. Nothing takes them in the
  other order.
- A refused `resume` keeps the link down. Each later proof frame tries again.
  The transport-loss restore keeps its one attempt per connection.
- The app accepts `resume` after `sessionChanged` for the same provider,
  endpoint and thread. It no longer empties the terminal inbox on `suspend`.
  Approval rows are cleared on `suspend` and are not restored.
- A helper `register` on a supervisor-bound route (`bind` set the thread; flag
  `boundBySupervisor`) cannot change the thread. `unregister` keeps the bound
  thread; `release` and a new route clear the flag. Before, a tool call from a
  side thread sent its `_meta.threadId`, and delivery moved to that thread.
- New text for a changed conversation (status, notice, link tooltip): "Codex
  shows another conversation. Go back to the linked conversation in this
  terminal and send a message, or start a new terminal."
- Not proven: the frame shape of the recap and the `turn/start` name in Codex
  0.178. A successful recap keeps the link down until the user sends a turn in
  the bound thread. `isSideThreadStart` returns false until a capture.

### Link change log

- `Logger(subsystem: "dev.vatsalsaglani.rafu", category: "EnsembleLinks")`, level
  `.notice` (lower levels are not kept on disk). One line per changed link:
  `link <edge UUID> <old>-><new> cause=<cause>`. States: `none`, `live`,
  `paused`, `disconnected:<reason code>`, `failed`, `removed`. All fields are
  public: a UUID and fixed words only.
- Causes: `user_pause`, `user_resume`, `pause_all`, `resume_all`, `agent_tool`,
  `profile_change`, `board_edit`, `board_loaded` (first sight of a board object:
  app start or a board opened again), `relay_<thread_start|fork|unsubscribe|foreign_request|foreign_event|transport>`
  (`relay_suspend` when the relay sent no known word), `relay_resumed`,
  `agent_connected`, `agent_exited`, `agent_silent`, `terminal_started`,
  `terminal_ended`, `delivery_failed`, `message_accepted`.
- `CanvasLiveBridge.noteLinkChanges` compares with a cache. It runs only at
  change sites, never from `linkStates` (views read that).
- Limit: no timer watches the 15-second heartbeat age. A link that goes down
  because its agent went quiet is logged at the next change, with the cause
  `agent_silent`. The held-message expiry timer runs only while messages wait,
  so it was not used.
- Read: `log show --last 1d --predicate 'subsystem == "dev.vatsalsaglani.rafu" AND category == "EnsembleLinks"'`.

### `link_set_state`

A result after `live` that is not Live names the reason: for Disconnected the
reason message and `Reason: <code>.`; for Failed the failure text. Only
`agent_not_running` keeps "It turns Live when both terminals run claude, codex,
agy or grok." (`CanvasAgentActions.linkStateMessage`).

### Verify

- `swift test --filter CanvasCodexSessionTests` (relay tests
  `relayRecoversWhenTheServerRefusesAThreadStart`,
  `relayStaysDownAfterAThreadStartUntilABoundTurn`,
  `relayNeverRecoversAForkOrUnsubscribeOnARefusal`,
  `relayForeignEventDuringAPendingStartBlocksTheRefusalRecovery`,
  `relayIgnoresAStaleRefusal`,
  `relayKeepsTheLinkDownWhenTheStartAnswerIsTooLargeToRead`,
  `relayKeepsTheLinkDownWhenTheAppRefusesTheResume`,
  `relayResumesAChangedConversationAfterAReconnectOnlyWithProof`, and the pure
  `linkEventsClassifyFramesWithoutState`, `linkEffectsFollowTheRecoveryRule`).
  The fake server takes `params.fixture` = `refuse`, `large-refuse` or `silent`,
  and `fixture/emit` sends chosen server frames before its answer.
- `swift test --filter CanvasLiveBridge` (`linkChangesAreLogged`,
  `resumeClearsSessionChangeOnTheBoundThread`,
  `heldMessageSurvivesAChangedConversation`,
  `helperCannotChangeTheBoundThread`, `changedConversationClearsRequests`) and
  `--filter CanvasAgentActionsTests` (`linkSetStateNamesTheRealReason`).
- By hand (not done yet): two linked Codex terminals in Rafu Lightning; `/new`
  gives Disconnected with the new text; `/resume` of the first thread and a
  message give Live; `log show` shows the lines. Then leave Codex 0.178 idle for
  30 minutes and read the log.

## 2026-12-26: Codex subagents keep the link

- Applies to: `CanvasCodexProxy.linkEvent` and `linkEffect`.
- Last checked: 2026-12-26, Codex 0.180.0 (recorded event order) and unit tests.
  Checked on macOS 27.3, Xcode 27.3.

### Rule or observed behavior

Codex sends no `thread/started` for a subagent. The parent names it first, in an
`item/started` or `item/completed` whose item has the type `subAgentActivity` and
`agentThreadId`. This comes before the subagent's first own event.

- The relay remembers that thread id if the item's `threadId` is the bound thread,
  or a thread that it remembers already (a subagent of a subagent). Later server
  events of that thread do not change the link.
- An item from an unknown parent counts as an event of another conversation.
- A turn or request from the terminal for the subagent's thread still stops the
  link: the user writes to another conversation.
- The relay remembers at most 64 thread ids (`maximumOtherThreads`), for threads
  that the terminal started and for subagents. The oldest goes first.

**Added 2026-12-30:** the relay also reads two more forms: a `collabAgentToolCall` item (`receiverThreadIds`,
order not known) and a `thread/started` with a `parentThreadId`. So "no `thread/started`" above is what was recorded,
not a rule.

### Why it matters

Before, the first event of a subagent was an event of an unknown thread. The link
stopped as soon as Codex started a subagent, and the Ensemble showed the terminal
as disconnected.

### Verify

`swift test --filter CanvasCodexSessionTests`
(`subagentsOfTheConversationKeepTheLink`). A hand check of a linked Codex
terminal that starts subagents is not recorded.

### Related

Records of the subagents themselves:
[`chat-subagent-records.md`](chat-subagent-records.md). Decision record: a Codex
link recovers on its bound conversation
([ADR 0062](../decisions/0062-codex-link-recovers-on-its-bound-conversation.md)).

## 2026-12-31: a chat message waits for the input box of Claude Code

- Applies to: `ClaudePromptScreen` (`Sources/RafuCore/AgentTracking/`), `ChatTerminalReadiness`, `ChatSendQueue`,
  `ChatWaitingLine`, `CanvasChannelPromptConfirmer`, and `noteHolder` / `releaseEndedHolder` in `CanvasLiveBridge`.
- Last checked: 2026-12-31, the screen form of Claude Code 2.1.358. The macOS and Xcode versions were not recorded.

### Rule or observed behavior

The recorded form of the input box:

- Near the bottom, a row that starts with `❯` is directly between two rows of `─` that start in column one.
- Each start question takes the place of the box.
- The name of a conversation is at the right end of the **upper** row (`──── Parser review of the week ─`, recorded
  with `claude --name` on 2026-12-31), never in the lower row.
- Cells that were never written read as NUL.

A message of the chat goes when the box shows. It does not wait for the end of the channel warning watch. The cause of
the old delay: the watch ended early only when Rafu itself answered the warning.

The row of a message that waits says why:

| Log reason | Words in the chat |
|---|---|
| `starting` | "Starting Claude Code…" |
| `stopped` | "Starting Claude Code again…" |
| `question` | "Claude Code asks something in its terminal." |
| `approval` | "Answer Claude Code first, then Rafu sends this." |
| `otherLine` | "Rafu types another line first, then sends this." |
| `notResumed` | "Rafu could not resume the last conversation. Select Start New Conversation, and Rafu sends it." |

The program name in the words is that of the agent. After 8 s, a row whose mark moves also shows the time.

`question` shows after 2 s of a known start question (channel warning, folder question). For a screen that is not
known it shows after 10 s, and only when the program gave a start sign (for example, it connected).

The queue looks again after 0.3 s when the terminal is ready, after 0.5 s while it starts or asks, and else after 5 s.

The place of a Claude Code client that ended with no `unregister` is free at once when the kernel proves it (process
id and start time). A Claude Code that runs keeps its place. See the decision record about Ensemble live session
links ([ADR 0026](../decisions/0026-canvas-live-session-links.md)), amendment of 2026-12-31.

### Not proved

- The screen of the resume question was never recorded. The message waits, and the row is expected to say "asks
  something" after 10 s.
- Several rows of text in the box, an open menu, `!` mode or a scrolled view hold the first message.
- Why the channel warning was not answered by itself on a second Mac of the user. A possible cause: a taller terminal
  where the question was above the last 40 rows. Rafu now reads the last 40 rows **with text**.

### Why it matters

A typed line ends with Return. In a question it answers the question, so in doubt the message waits.

### Verify

The log category `ChatSend` has states and seconds only:

```bash
/usr/bin/log show --last 1h --info --style compact --predicate 'subsystem == "dev.vatsalsaglani.rafu" AND category == "ChatSend"'
```

```bash
swift test --filter ClaudePromptScreenTests
swift test --filter ChatTerminalReadinessTests
swift test --filter ChatSendQueueTests
swift test --filter CanvasChannelPrompt
```

### Related

`ChatWaitingLine`; the Ensemble chat phase document
([`ensemble-chat.md`](../plans/phases/ensemble-chat.md)).
