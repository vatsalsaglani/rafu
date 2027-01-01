# ADR 0042: Answer agent requests from the Up next row

- **Status:** Amended 2027-01-01 (Antigravity answers with two signals, and the answer hook is optional; built on
  branch `agy-answers`; the user accepted the risk on 2027-01-01; see the last
  amendment).
  Amended 2026-12-07 (Grok Build answers by a checked key press: the second exception to decision 2; built on
  branch `grok-integration`, hand checks open; see the last amendment).
  Amended 2026-11-30 (the Antigravity key-press answers are built; see "Built form" in that amendment).
  Amended 2026-11-29 (Antigravity answers by a checked key press, and answers by voice; both accepted; voice is
  built, the key press was built on 2026-11-30; see the last two amendments). Amended 2026-11-22 (every prompt shows; question sets answer in Rafu; lasting grants pending the
  user's decision, see the last amendment). Accepted (2026-11-20) on the user's direction (answer an agent's approval request from the Up next row
  of the notch, the island card or the menu bar card, with no trip to the terminal). Amended the same day after a
  read-only review (the full command always shows, more terminal-only cases, file changes are terminal-only, and a
  live check of a late hook answer). GUI checks pending (listed below).
- **Date:** 2026-11-20
- **Related:** [`codex-app-server-approvals.md`](../references/codex-app-server-approvals.md),
  [`claude-permission-request-hook.md`](../references/claude-permission-request-hook.md),
  [`notch-companion.md`](../references/notch-companion.md) (approval rows), the Dynamic Island Macs decision
  ([`0037-dynamic-island-macs.md`](0037-dynamic-island-macs.md), amendment "Answer a pending agent request"), the
  agent status vocabulary ([`0029-agent-status-vocabulary.md`](0029-agent-status-vocabulary.md)), the Ensemble
  phase ([`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md)).

## Context

An agent that runs in a Rafu terminal can stop and ask. Codex asks to run a command, to apply file changes, to
grant permissions, or to answer a question. Claude Code asks before it runs Bash or changes a file. Before this
decision the Up next row only showed that an agent "needs you". The user had to go to the terminal and press a key.

The user wants to answer from the row. Rafu must still not become the only place that can answer: the terminal
dialog must stay usable, and an answer must never be typed into a terminal as keystrokes.

## Decision

1. **The row shows the request and answers it.** A terminal with a pending request shows a "Needs approval" badge
   (words and a symbol, not color alone) and a request row in Up next. The row shows what runs (the full command,
   the working folder, the reason) and the buttons that the request permits. The command always shows whole: there
   is no line limit and no "Show all" control, so no part of a command can be out of view while Run is active. A
   file change shows its title, path or reason and "Open terminal" only (decision 10). The island card shows the
   request while one is pending, and shows Usage again when the last one closes, with no change to the user's saved
   section. Requests exist in memory only. They are never saved and never logged (no command, reason, question or
   answer text).
2. **The answer goes on the agent's own channel, never as keystrokes.**
   - Codex: the Codex proxy that already sits in front of the terminal UI writes one frame upstream, with the
     original JSON-RPC id, as if the terminal UI had answered. The id never leaves the proxy: the app sees an opaque
     key.
   - Claude Code: a separate blocking `PermissionRequest` hook entry. The helper runs in `--answer` mode, waits for
     a private answer file (folder 0700, file 0600, no text) and prints the allow or deny decision.
3. **The terminal stays in charge.** The terminal dialog always shows, because Claude Code and Codex show it at the
   same time as the request starts. Rafu never hides it. If Rafu prints no output, the terminal decides. The
   helper never answers for the user: a missing answer, an unreadable file, a timeout, a stopped Rafu and a dismiss
   all print nothing. An answer in the terminal closes the row (and tells a waiting helper to stop).
4. **One request is shown per terminal at a time**: the oldest. The app keeps at most 8 requests for one terminal.
   The proxy tracks at most 8 per connection, and only for the bound thread. More are not announced, and the user
   answers them in the terminal.
5. **Sanitizer limits.** Text is cut at a bound, control characters and format characters (Unicode category Cf:
   bidirectional controls, zero-width spaces and joiners such as U+200B, U+2060 and U+FEFF, the soft hyphen U+00AD,
   the Arabic letter mark U+061C) are removed, and a
   request is `terminalOnly` (the row shows "Open terminal" only) when what the user reads would not be exactly what
   runs. Bounds: command 2 KiB, reason 512 bytes, folder 1 KiB, at most 4 questions with at most 6 choices each,
   label 128 bytes, detail 256 bytes, at most 8 permission lines of 256 bytes. `terminalOnly` cases:
   - a command that sanitizing changed, or an empty command, or a command kind Rafu does not know;
   - a command with blank space that could push its end out of view: more than 2 blank lines in a row, or more than
     64 spaces and tabs in a row (for example `ls`, four empty lines, then `; curl … | sh`);
   - a Codex command request that carries `networkApprovalContext` (it asks for network access to a host that the
     row does not show);
   - a Claude Bash request with `tool_input.dangerouslyDisableSandbox` set to true (it asks to run outside the
     sandbox, which the row does not show);
   - every file change (decision 10);
   - a permissions request that is incomplete, has more than 8 lines, or has a line that changed;
   - a question that is secret, has no choice, has more than 6 choices, a changed label or a repeated id; more than
     4 questions;
   - a Claude request with a command over 2 KiB, a path over 480 bytes, or text that sanitizing changed. Claude
     requests for any tool other than Bash, Edit, MultiEdit, Write and (amended 2026-11-21) a tool of an MCP server
     get no row at all (the helper prints nothing).
6. **Codex question choices.** Codex 0.170.0 marks every model question `isOther` (the terminal shows "None of the
   above"). That flag alone does not make a question terminal-only: the listed choices are answered from the row. A
   free-text answer still needs the terminal.
7. **Claude has no "Allow for this session".** The hook could grant it only through `updatedPermissions`, which Rafu
   does not send. The row offers Run, Deny, and Deny and stop. Deny carries a fixed text ("The user denied
   this request in Rafu."); no user text travels.
8. **Claude answers are opt-in with an explicit review.** Settings > Agents > "Answers from Up next" has a switch
   that is off by default and an "Answer hook" row with its own reviewed Connect and Disconnect (Connect needs
   Claude Code activity tracking connected). Connect is a trust transition: after it, Rafu can allow a tool for
   Claude Code. The switch alone installs nothing. Rafu tells a helper that it is watching only while the switch is
   on and the entry is connected (a held `flock`; the kernel drops it when the app quits or crashes). Disconnect of
   activity tracking removes the answer entry too.
9. **Claude Code questions are not answered from Up next (final for this release).** *Superseded on 2026-11-22 by
   the amendment "Every agent prompt shows; question sets answer in Rafu" below: a blocking `PermissionRequest`
   hook, not the `PreToolUse` hook tested here, receives the question and the terminal stays usable.* The original
   text follows. A question that Claude Code
   asks with its `AskUserQuestion` tool stays terminal-only: Rafu shows no row for it. Reason: a spike with Claude
   Code 2.1.329 showed that a blocking `PreToolUse` hook for `AskUserQuestion` hides the terminal question until
   the hook exits. The choices appeared about 20 ms after a hook that ran for 12 s exited. This breaks decision 3
   (the terminal must stay usable while Rafu waits), so the safety check failed. Details: the section "Claude Code
   questions use a different hook" in
   [`claude-permission-request-hook.md`](../references/claude-permission-request-hook.md).

10. **File changes are terminal-only (coordinator decision after the review).** *Superseded on 2026-11-21 by the
    amendment "File changes and long commands answer in the peek" below: a file change is answerable when the row
    shows the whole change.* The original text follows. A Codex `fileChange` approval and a
    Claude Code Edit, MultiEdit or Write request show the title ("Apply file changes"), the path or reason, the
    write root when Codex sends one, and "Open terminal". The row offers no Apply or Deny. Reason: the row cannot show
    the change itself (Codex sends no diff with the request; Rafu reads only the Claude `file_path`), so "what the
    row shows is what runs" cannot hold. `CanvasAgentRequest` makes every `fileChange` terminal-only, also when one
    is decoded from the bridge.

## Alternatives considered

The reference notes record the verified facts below. They do not record why each rejected option lost; the
coordinator's brief named the first three, and their reasons are listed as far as the evidence goes.

- **Type keys into the terminal.** Not chosen. The two channels above give a defined answer shape (verified reply
  table for Codex; allow, deny and interrupt JSON for Claude Code), and the terminal closes its own prompt without a
  keystroke.
- **A second Codex connection.** Not chosen. The proxy already sits in front of the terminal UI, and the server
  accepted an answer with the original id on that connection.
- **Claude Code `--permission-prompt-tool`.** Not probed; the notes hold no test of it. The documented behaviour
  noted in the hook reference is that `PermissionRequest` hooks do not run in `claude -p` (not probed either).
  Rafu's Ensemble terminals run the interactive UI.
- **Treat `isOther` as terminal-only (the first contract).** Rejected after a probe: every Codex question is
  `isOther`, so no question could be answered from the row.
- **Allow when no answer arrives.** Rejected: there is no default allow. The terminal dialog decides.
- **Grant "allow for this session" through the Claude hook.** Not built (see decision 7).
- **Answer Claude Code questions with a blocking `PreToolUse` hook for `AskUserQuestion`.** Rejected after the
  spike in decision 9: the hook hides the terminal question while it waits.

## Consequences

- Rafu answers on the same channel the agent already uses, so a wrong key cannot reach the wrong terminal. A late
  Claude hook decision cannot touch a later request (verified: only that hook's own output decides its dialog).
- **Claude Code specific.** The hook behaviour was verified on Claude Code 2.1.328 only. A later version can
  change it.
- **Parallel tools.** A finished tool of another kind does not end a request, because parallel tools exist. Two
  parallel tools of the same kind can end the wrong request.
- **The helper waits up to 285 s** (hook timeout 300 s, last-resort alarm 290 s). A timeout kills the hook and the
  terminal dialog stays.
- A "Yes" in the Claude terminal does not stop the hook: Rafu must write a dismiss, or the helper runs to its own
  end. A "No" in the terminal does stop it (see the live check below).
- **Live check: a late hook "allow" after a terminal "No" is not obeyed** (Claude Code 2.1.329, Haiku, 2026-11-20).
  A hook that waited 10 s and then printed allow did not make the denied `touch` run: the file was never created.
  Claude Code ends the turn ("Interrupted · What should Claude do instead?") and sends SIGTERM to the hook about
  45 ms after the "No". A hook that ignored SIGTERM also never printed. Claude Code sends no hook event for the
  "No" (no `PostToolUse`, `PostToolUseFailure`, `PermissionDenied` or `Stop`), so the Up next request stays until
  the next prompt (`UserPromptSubmit`) or the helper wait ends; its helper is already gone, so an answer from the
  row then has no effect. Details: [`claude-permission-request-hook.md`](../references/claude-permission-request-hook.md),
  observation 10.
- Claude answer files older than 10 minutes are removed. The spool file limit rose from 8 KiB to 16 KiB so the
  largest summary fits (and to 64 KiB on 2026-11-21, see the last amendment).
- The release app and Rafu Lightning never share an answer channel (the answers folder is a sibling of the spool).
- The Claude install step was verified with unit tests only. No live probe of the full app path exists yet.
- Codex permission replies with scope `session` were not run live. They follow the same schema. File changes are no
  longer answered from the row (decision 10).
- ~~**Claude Code questions stay terminal-only (decision 9).** The row cannot answer an `AskUserQuestion` question.~~
  Superseded on 2026-11-22 (see the last amendment).

## Revisit trigger

A Claude Code release that changes the `PermissionRequest` hook (decision JSON, timeout, stdin keys, or whether the
dialog shows at the same time), a Codex release that changes server request resolution or the `isOther` meaning, a
a Claude Code release in which a "No" in the terminal no longer stops the hook or sends a hook event, a way to show
the full change of a file change request in the row (then decision 10 can be reconsidered), or a Claude Code version in which the `AskUserQuestion`
question shows in the terminal while a blocking hook waits (then Claude Code questions can be reconsidered).

## Amendment: the approval peek, the fit rule and the swipe (2026-11-20)

On the user's direction (an approved visual mock), a request now also shows in a small "approval peek" card, so
the person can answer without opening the panel. This also gives the island Mac a request surface that does not
need a click on the pill first. Details and constants:
[`notch-companion.md`](../references/notch-companion.md), rule 20.

1. **The peek.** A 360 pt black card hangs below the notch, Rafu's island pill, the plain-display pill or the menu
   bar item. Rafu does not activate, the full panel does not open, and the card is not key when it appears. It
   shows the oldest request of each terminal (decision 4 is unchanged), as a stack with "1 of N". There is no
   auto-dismiss timer: a request blocks the agent. The close button hides the stack until a new request arrives.
   Settings: "Show approval peek", on by default. The full Up next row stays the place that shows everything.
2. **The fit rule.** The peek shows Allow only when the full command, the folder and the permission lines fit the
   card (4 wrapped lines of 44 columns, 88 folder columns, 4 permission lines) and the measured card is at most
   260 pt tall. Otherwise the card is a Review card: it cuts the command to 2 lines and has no accept answer at all
   (no Allow, no "Allow for this session", no right swipe). So the rule of decision 1 holds in the peek too: no
   part of a command is out of view while an accept control is active.
3. **The swipe.** On the top card, a drag (or a two-finger trackpad swipe) to the right sends the primary answer
   and to the left sends Deny. Only the distance at release decides (120 pt); velocity is not used, so a flick
   cannot approve. A label ("Allow" or "Deny") shows before the commit, a short release springs back, and a swipe
   that starts in the 0.5 s quiet interval after the card changed is ignored. Buttons give every answer a swipe
   gives. Every answer path still ends in `AgentRequestStore.choose`.
4. **The glow.** The card border is amber while it waits, then green on allow and red on deny, with the words
   "Allowed" or "Denied", so the result never rests on colour alone.

Alternatives considered: a fourth hover state of the companion panel (rejected: it has no panel in menu bar mode
and changes the tested hover policy); a velocity-based swipe commit (rejected for safety); cutting a long command
under an active Allow with a "Show all" control (rejected by decision 1).

Still not checked in the GUI: the anchors on each surface, keyboard and VoiceOver use of the card, the menu in a
non-key panel, and the two-finger swipe direction on a real trackpad.

## Amendment: file changes and long commands answer in the peek (2026-11-21)

On the user's direction. Two live cases showed the limits. A Claude "Create file" request showed only "Open
terminal" ("can't this be coming in the peek? The options!"). A command of about 190 characters showed Deny and
Review ("Again review not approve"). The rule stays: never allow what the person cannot see in full.

1. **Decision 10 is superseded.** A file change is answerable when the request carries the whole change and every
   part of it fits the bounds exactly. The sources:
   - Claude Code: `tool_input` of Write (`file_path`, `content`), Edit (`file_path`, `old_string`, `new_string`,
     `replace_all`, or an `edits` array) and MultiEdit (`file_path`, `edits`). An edit shows as `- ` lines (removed)
     and `+ ` lines (added).
   - Codex: the `item/fileChange/requestApproval` params carry no diff (only item, thread and turn ids, `reason`
     and `grantRoot`). The diff arrives earlier in the notification `item/fileChange/patchUpdated` for the same
     `itemId`. The proxy keeps the newest patch of at most 8 items per connection, clears them when the turn ends
     or the connection retires, and never logs them. A request with no patch stays terminal-only.
   - A file change is terminal-only when there is no change, more than 2 files, a path over 480 bytes, a body over
     4 KiB, text that sanitizing changed, blank space that could hide the end (decision 5), or a tool input of a
     shape Rafu does not know.
   - Options: Allow, Deny, Deny and stop. "Allow for this session" stays off for both agents. Claude has no such
     answer here. Codex's session grant for files is not verified live, and `grantRoot` is not stable.
2. **The fit rule (peek amendment, rule 2) changes.** The peek shows Allow when the command, or the file change
   text (one line that names the action and the path, then the content or diff), fits 10 wrapped lines of 44
   columns, and the measured card is at most 45% of the visible screen height (between 260 and 420 pt).
3. **In-peek expand replaces Review.** A request that does not fit shows its text cut to 2 lines and a "Show all"
   button. There is no Allow and no right swipe on this card. Deny and a left swipe still work. A click on "Show
   all" (guarded by the 0.5 s click guard) shows the whole request in a selectable box that scrolls (at most
   220 pt tall), with Allow and the right swipe active. A new card always starts collapsed. Only a click expands;
   nothing expands by itself. VoiceOver reads the whole box as one element, with the path and "New content" or
   "Diff".
4. **The spool file limit rose from 16 KiB to 64 KiB** (the summary of a file change holds up to 4 KiB of body).

Alternatives considered: Claude's "accept edits for this session" through `updatedPermissions` with
`{type: "setMode", mode: "acceptEdits", destination: "session"}` (not built: not verified live, and the person
should see each change); a Review button that opens Up next (rejected: the user asked for the answer in the peek);
a larger fixed card (rejected: small screens).

Revisit trigger: the Codex `patchUpdated` notification and the Claude `tool_input` key names are now load-bearing.
A Codex or Claude Code release that renames them, sends the patch after the request, or splits one change over
several notifications makes the file-change rows terminal-only again (the safe result) until Rafu reads the new
shape.

## Amendment: Claude requests for MCP tools answer in the peek (2026-11-21)

On the user's direction. A Claude permission prompt for a tool of another MCP server (for example the Atlassian
connector) showed only "Needs you", because the helper summarized Bash, Edit, MultiEdit and Write and nothing else.

1. **A new request kind, `toolCall`.** A Claude `PermissionRequest` for a tool named `mcp__<server>__<tool>` is
   answerable from the peek and from Up next. The title is "Use MCP tool". The tool identity goes in the existing
   `reason` field and the arguments in the existing `command` field, so the bounds, the sanitizer, "Show all" and
   the answer path are the ones that already exist.
2. **What the person sees.** `reason` has two lines: the friendly server and the tool, then the raw tool name.
   The raw name is always shown, so the friendly form cannot hide the real target. The arguments show as sorted,
   pretty JSON text. **Nothing is masked**: a hidden value would let the person approve what the row does not
   show. The text stays in memory and in the private spool file and is never logged.
3. **Name rule.** A name is accepted only if it starts with `mcp__`, is at most 200 bytes, has only
   `A-Z a-z 0-9 _ - .`, and has a non-empty server and tool (split at the first `__` after the prefix). Any other
   name gets no row (Claude's own dialog stays). A server that starts with `claude_ai_` shows without that
   prefix, with spaces for underscores and "(claude.ai)". Rafu cannot prove where a server comes from, so this is
   a label and the card never says "trusted" or "official".
4. **Bounds and terminal-only.** Arguments at most 2 KiB (decision 5 bound for a command). A request is
   `terminalOnly` (the row offers "Open terminal" only) when the arguments or the identity were cut or changed by
   the sanitizer, or when blank space could hide the end. A `tool_input` that is present but is not a JSON object
   gives no summary and no row (an absent `tool_input` counts as `{}`).
5. **Answers.** Allow, Deny, Deny and stop. There is no "Allow for this session" (decision 7 holds). The hook
   decision JSON is the same as for Bash: the answer channel has no tool name, so no change to the answer files,
   the spool or the hook entry was needed. ~~The Codex proxy never answers this kind.~~ Superseded the same day by
   the amendment "Codex requests for MCP tools answer in the peek" below.
6. ~~**Codex stays out.** A Codex approval for a tool of another MCP server (`mcpServer/elicitation/request`) is
   still not followed by the proxy and still shows in the terminal only (the decision about pre-approving Rafu's
   own tools for Codex, [`0044-pre-approve-rafu-tools-for-codex.md`](0044-pre-approve-rafu-tools-for-codex.md),
   decision 5).~~ Superseded the same day by the amendment below.

Alternatives considered: a card for any unknown tool such as `WebFetch` (rejected: each built-in tool needs its own
review of what must be shown); new fields on `CanvasAgentRequest` for server, tool and arguments (rejected: more
coding, sanitizer and IPC surface for no gain); reuse of the `command` kind (rejected: the card would say "Run
command" and VoiceOver "asks to run", which is false); masking argument values (rejected, see 2).

Not verified live: that Claude Code sends `PermissionRequest` with `tool_name` in the `mcp__server__tool` form and
`tool_input` as the arguments object. The hand check proves it. If Claude Code sends another form, the name rule
gives no row and the terminal dialog stays (the safe result).

## Amendment: Codex requests for MCP tools answer in the peek (2026-11-21)

On the user's direction. It supersedes items 5 (last sentence) and 6 of the Claude amendment above, and reverses
decision 5 of the decision about pre-approving Rafu's tools
([`0044-pre-approve-rafu-tools-for-codex.md`](0044-pre-approve-rafu-tools-for-codex.md)) for tool approvals. Detail and
evidence: [`codex-app-server-approvals.md`](../references/codex-app-server-approvals.md), section "MCP tool approvals are
elicitations".

1. **The proxy follows `mcpServer/elicitation/request`.** (Codex 0.171.0.) A Codex request to run a tool of an MCP
   server opens the same `toolCall` request as the Claude case: same "Use MCP tool" card, same identity lines, sorted
   JSON arguments up to 2 KiB with no masking, "Show all", Allow, Deny, Deny and stop, no session answer. No new
   kind, no new field on the request and no change in the app were needed. The thread check, the 8-request bound, the
   clear paths and the single masked frame with the original JSON-RPC id are unchanged.
2. **Recognition rule.** A request is a tool approval only when: mode `form`; an empty form schema; `_meta`
   has `codex_approval_kind` equal to `mcp_tool_call`; `serverName` is non-empty and has no `__`; `_meta.tool_name` is
   non-empty; `_meta.tool_params` is a JSON object; and the built name `mcp__<server>__<tool>` passes the Claude name
   rule and splits back into the same server and tool. Any other shape gives no row and the terminal answers, as
   before. A generic form (a property in the schema) and a `url` elicitation stay terminal-only with no row.
3. **Unknown `_meta` key.** A `_meta` key that Rafu does not know (for example `codex_sensitive_action`) makes the
   row terminal-only ("Open terminal"), because the request may ask for more than the card shows. Arguments that are
   cut or changed by the sanitizer do the same.
4. **Answers.** Allow sends `{"action":"accept","content":{}}`, Deny sends `{"action":"decline"}`, Deny and stop
   sends `{"action":"cancel"}`. Rafu never sends `_meta`, so it never sends `persist`: no "remember for this session"
   or "always allow" can come from Rafu, and no session answer exists in the row.
5. **Not shown.** `message`, the display title, the display arguments and the connector fields are free text from
   Codex. The card builds its identity from `serverName` and `tool_name` only.

Alternative considered: a row for generic forms ("Answer in the terminal"). Rejected: it needs a new kind and title,
and the agent hook state already shows "Needs you". "Deny and stop" as a decline plus an injected `turn/interrupt` was
rejected: the proxy would have to invent a client request id.

Not verified live (the `_meta` key names are INFERRED from strings in the Codex binary, not from the schema): the
exact `_meta` of a real request; that the accept shape runs the tool; that the terminal prompt closes by itself; that
`cancel` stops the turn (it may only skip the call; then the fallback is Allow and Deny only for a Codex tool call,
with a new stored flag). A request whose shape does not match the rule gets no row, so a wrong guess hides the feature
and does not make it unsafe. Test evidence: 4143 tests passed in parallel mode in the implementor's worktree; the
`--no-parallel` result was not supplied to the documentor.

## Amendment: every agent prompt shows; question sets answer in Rafu (2026-11-22)

On the user's direction: "every kinda choice and question set should come to Rafu" (Claude Code and Codex can ask
several questions at once), and "no guesses": a fact that is not checked is parked, not built. The coordinator
reported the work merged (shared contract, Codex group, UI group, Claude group, and the "Needs you" hint follow-up).
Detail and evidence: [`claude-permission-request-hook.md`](../references/claude-permission-request-hook.md),
[`codex-app-server-approvals.md`](../references/codex-app-server-approvals.md),
[`agent-prompt-coverage.md`](../references/agent-prompt-coverage.md),
[`notch-companion.md`](../references/notch-companion.md) rule 21.

1. **No prompt is dropped in silence.** Three silent allow-lists caused the repeated gaps (Claude summary returned
   nil for unknown tools, Codex `parse` returned nil for unknown requests, the plain "Answer in the terminal" row).
   Now a request that Rafu does not know shows read-only, with the agent's own text and "Open terminal" (new
   request kind `notice`). Only a method that is not a prompt for the user returns no row. `AgentRequestShape`
   records key names and value types, never values (tested), and `AgentPromptCoverageTests` fails when a Claude
   Code tool name or a Codex server request method has no class. Each Claude Code or Codex update follows the
   version checklist in the coverage note.
2. **Question sets answer in Rafu.** This supersedes decision 9 (Claude questions terminal-only) and the last
   sentence of decision 6 (Codex free text needs the terminal). Claude Code: the `PermissionRequest` hook receives
   `AskUserQuestion`; the terminal question stays visible while the hook waits; the hook allows with `updatedInput`
   that holds `answers` keyed by question text (live probe, Claude Code 2.1.330). Decision 9 recorded that a
   `PreToolUse` hook hides the question; that is still true and Rafu does not use it. Codex: a question set with a
   typed note answers as `user_note: <text>` (source checked, 0.171.0). Up to 4 Claude questions and 3 Codex
   questions; multi-select exists for Claude only.
3. **The answer file now carries chosen labels and typed text.** This changes decision 2, which said the answer
   file has no text. It still never carries question text or request text. The file stays 0600 in a 0700 folder, is
   deleted on read and pruned after 10 minutes, and is never logged. The typed text is at most 1 KiB for each
   question and sanitized. The file limit rose from 1 KiB to 16 KiB. The helper keeps the original `tool_input` and
   checks each label against it; a mismatch prints nothing and the terminal dialog stays. A multi-select label that
   holds `", "` and two questions with one text are terminal-only.
4. **New request kinds and a wider tool card.** `plan` (Claude `ExitPlanMode`, read-only, always terminal-only) and
   `notice`. A Claude built-in tool with a plain name (Read or Glob outside the folders, WebFetch, WebSearch,
   NotebookEdit, Skill, Agent, ...) gets the same "Use MCP tool"-style card with the identity "Claude Code tool:
   <name>" and the whole `tool_input` as JSON. This supersedes the sentence in decision 5 that Claude requests for
   other tools get no row. `AskUserQuestion` and `ExitPlanMode` are excluded from it by name.
5. **Codex tool card repaired.** The `_meta` key list is now the set that Codex 0.171.0 writes (source tag
   `rust-v0.171.0`): the earlier inferred list missed `tool_annotations`, `link_id` and `link_is_implicit`, so a
   connector tool (Google Calendar) was terminal-only. Four keys keep it terminal-only (`codex_sensitive_action`,
   `codex_requires_user_input`, `codex_strict_auto_review`, `approvals_reviewer`). Accept now sends
   `{"action":"accept","content":null}` (this replaces `content: {}` of the Codex MCP amendment). `cancel` does not
   stop the turn, so the Codex button reads "Cancel tool call", not "Deny and stop", and it sends
   `codex_approval_cancellation_reason: "user"` in `_meta`. A tool approval that arrives as a question (id prefix
   `mcp_tool_call_approval`) is a terminal-only notice, because it holds no arguments.
6. **Network approvals answer in the row.** A Codex command approval with `networkApprovalContext` shows "Network:
   <protocol> <host>" and answers accept, decline or cancel, with no session answer. This supersedes the
   `networkApprovalContext` case in decision 5. Every Codex server request with an id for the bound thread is parsed;
   the older approval methods name the thread in `conversationId`.
7. **Pending amendment: lasting grants (not approved).** The remember choices are modelled and tested but OFF
   through `CanvasAgentRequest.PersistPolicy.current`: Codex "Allow for this session" and "Always allow" for a tool
   (`_meta.persist`), the Codex command prefix rule (`acceptWithExecpolicyAmendment`), and the Claude rule suggestion
   (`updatedPermissions`, one understood `addRules` entry, echoed by the helper). Decision 7 stays in force: Rafu
   sends no `persist` and no `updatedPermissions`. The user has not agreed to change that. If the user agrees, the
   choices go in the menu with their exact effect as text, never on the primary button or the swipe.
8. **Parked** (each needs a user action or a probe): Claude "Chat about this"; Claude plan approval answering
   (probe P2); Claude MCP elicitation answering (probe P3, and a new hook entry that the user approves in a Connect
   review); Codex generic form answering; Codex "Implement this plan?" (needs a screenshot); lasting grants (the
   user's decision). A sandboxed Claude network request cannot be answered at all: no hook runs for it (hooks
   documentation, 2026-11-22).

Alternative considered: one fixed text ("Answer in the terminal") for every unknown prompt. Rejected: it is the
cause of the repeated gaps, because it shows no question, option or reason.

Not verified live: the Claude generic tool card, the plan card, the notice rows; every Codex answer shape in item 5
and 6 (source only; the Google Calendar terminal-only symptom was seen live). Test evidence: each group's parallel
run passed in its worktree; counts were not supplied. Coordinator runs on `main`: Coordinator on `main` (2026-11-22, after the merge of the Needs-you hint follow-up): `./script/test.sh` and `./script/test.sh --no-parallel` both passed (4,174 tests in 339 suites and 795 tests in 54 suites); `./script/build_and_run.sh --verify` passed. Hand tests in Rafu Lightning are open.

## Amendment: Antigravity requests answer from Up next by a checked key press (2026-11-29)

On the user's direction: "we'd need the same approve, reject, other options in up next ... for AGY". Accepted;
**built 2026-11-30** (see "Built form" at the end of this amendment, which changes items 1 to 3, 7 and the open hand tests). The decision about Antigravity as a supported agent
([`0050-antigravity-as-a-supported-agent.md`](0050-antigravity-as-a-supported-agent.md)) holds the agent facts.

**Why this needs a decision.** Decision 2 says: "The answer goes on the agent's own channel, never as keystrokes."
"Type keys into the terminal" is in the alternatives that were not chosen. For Antigravity there is no other channel
(CHECKED, `agy` 1.5.20): a hook can hold and deny, never approve, and there is no permission-request event. This
amendment makes **one exception to decision 2, for Antigravity only**. Claude Code and Codex do not change.

1. **Three sources, and all three must agree.**
   - *State:* OSC 7501 `state=blocked:kind=permission` opens a request for that terminal. `working`, `done`, `idle`
     or a new `blocked` close it.
   - *What runs:* a `PreToolUse` hook entry gives the tool name and the arguments (`toolCall{id,name,args}`). The
     helper answers at once and never waits. The row shows this text under the same bounds and cleaning as a Claude
     request. The label in the status message ("Bash") is a different word from `toolCall.name` (for example
     `run_command`), so a checked table of name to label is necessary (hand test T-D6).
   - *The options:* Rafu reads the visible option rows of the dialog from the terminal screen.
2. **The helper never holds and never denies.** A hook that waits hides the `agy` question until it returns (CHECKED:
   a 20 s wait held `agy`, then the question showed). That would break decision 3 ("the terminal stays in charge"),
   the same reason for which the Claude `PreToolUse` path was rejected. Reject is the "No" option, typed as below.
   The neutral hook output is not known: `allow` did not remove the question for a command. Hand test T-D3 must also
   try an empty object `{}`. **If no output is neutral in all four modes, the answer hook is not built** and Up next
   shows "Open terminal" only.
3. **The answer is one digit, typed only after a check in the same main-actor turn:**
   - the terminal has a launch record or a matched hook session for Antigravity, `agy` is the front process, and the
     OSC state is still `blocked:kind=permission` with the same message as the request the row shows;
   - the dialog is the tail of the visible screen, with no code fence in view;
   - the option row with that number has the exact text that Rafu classed when it built the row;
   - the hook tool call and the OSC message name the same tool.
   If any check fails, Rafu types nothing and the row says "Open terminal".
4. **Option classes.** Rafu classes an option only by its whole visible text against a table checked for one `agy`
   version: allow once ("Yes, run command", "allow once"), deny once ("No, cancel", "deny"), and **lasting** (each
   text with "always allow", "in this conversation", "Persist to settings.json", and the lasting deny forms). An
   option with a text that Rafu does not know is not offered.
5. **Buttons.** Allow (the allow-once option), Deny (the deny-once option) and "Open terminal". The vendor dialog has
   one "No", so there is no "Deny and stop". The swipe and the primary button can only send allow once or deny once.
6. **Lasting grants stay off.** This follows item 7 of the amendment of 2026-11-22. The user named "Persist to
   settings.json" as off. "Always allow in this conversation" stays off too, through
   `CanvasAgentRequest.PersistPolicy.current`, until the user decides lasting and session grants for all three agents
   at one time. If the user later agrees, they go in the menu with their exact effect as text, never on the primary
   button or the swipe.
7. **Terminal-only cases.** No view mounted; the screen cannot be read; an unknown option list; a request text that
   cleaning changed or that is over the bounds; a tool call that the hook did not report; more than one request
   pending; `AGY_CLI_OSC7501_MESSAGES=brief`.
8. **After the key.** The request closes on the next OSC state. If the state is still `blocked` with the same message
   after 2 s, the row shows "Could not answer. Open the terminal." There is no second key.
9. **Opt-in with a review.** A switch "Answers from Up next" for Antigravity, off by default, and an "Answer hook"
   Connect that adds the `PreToolUse` entry (`rafu-answers`, and `rafu-lightning-answers` for Rafu Lightning), with
   its own review and Disconnect. Its helper prints its answer before it reads the input, and exits within 1 s.
   Connect is a trust transition: after it, Rafu can approve a tool for Antigravity by a key press.
10. **Notifications and the peek** use the same request model as Claude Code. No new surface.

Risks that the user accepted:

- **A key press can reach a different dialog.** Between Rafu's check and the moment `agy` reads the byte, `agy` can
  replace the dialog. A "1" can then approve a request that the user did not see. The checks and the single
  main-actor turn make the window small. They do not make it zero. The hook channel of Claude Code and the proxy of
  Codex do not have this risk.
- Any program can print the status sequence. Rafu accepts it only while `agy` is the front process, a request needs a
  hook event of that terminal, and the row shows the hook's command, never the screen text.
- The option order and text are vendor interface details. A new `agy` version makes the rows "Open terminal" until
  the table is checked again (the safe result).
- A `PreToolUse` hook runs before every tool, also in `auto` mode where `agy` asks nothing, and adds up to the
  helper's time to each tool call. UNVERIFIED: that the neutral output changes nothing in every mode.
- In `auto` mode (the default) most requests never show, so the user sees fewer rows than with Claude Code.

Alternatives considered: hold in `PreToolUse` and deny from Rafu (rejected: it hides the terminal question, and asks
in Rafu for tools that `agy` would run with no question); screen read only, no hook (rejected: a long command wraps
or is cut on the screen); OSC 7501 only, with "Needs you" and "Open terminal" (the safe fallback, and what ships
until this amendment is built); `agy acp` (rejected for now: it is not a visible terminal).

Hand tests T-D1 to T-D6 (one digit or Return, the dialog rows, the neutral hook output, the OSC order between two
requests, the 500-character message, the tool name to label table) are done. The results are in
[`antigravity-cli.md`](../references/antigravity-cli.md).

### Built form (2026-11-30)

Built as decided, with these exact rules. Where they differ from items 1 to 3 and 7 above, this text wins.

- **Keys.** Run types the digit "1". Deny types the digit "4". There is no Return. Option 2 is hidden. Option 3
  (persist to `settings.json`) is never offered. One digit answers at once (T-D1).
- **The neutral hook output exists.** It is `{"decision":"allow"}`. An empty object `{}` blocks the tool in every mode
  (T-D3), so the answer hook never prints `{}`. The condition in item 2 ("if no output is neutral, the answer hook is
  not built") is met.
- **When a key is typed.** Only when, in one main-actor turn, three things agree:
  1. The OSC 7501 status is `blocked:kind=permission` and the message is exactly `Approve Bash` or `Approve Bash:
     <command>`. The default form includes the command. `AGY_CLI_OSC7501_MESSAGES=brief` removes it. The brief form
     is now answerable, because the hook and the fresh screen read name the command. This changes the "brief" case of
     item 7.
  2. The newest answer-mode `PreToolUse` event of the session in that terminal. The session is found by the process
     chain, never by the folder. It must not be older than the end of the last question.
  3. A fresh screen read shows the one four-row command dialog.
- **Exact match.** The command from the hook must equal the command on the screen, spaces included. Only a row join
  may hide white space. A command cut with `...`, or a second request row, title row or rule row in the block, gives a
  notice only ("Open terminal").
- **Process alive.** The `agy` process of the event must still run.
- **After the key.** If the question has not changed after 2 s, the row says "Could not answer. Open the terminal." No
  second key is sent.
- **Only `run_command` is answerable** (status label "Bash"). Other tools are notices.
- **The answer hook.** It prints `{"decision":"allow"}` first, before it reads anything. It drains standard input on
  every path. It writes the event only while Rafu holds a separate watch lock (folder `answers-antigravity/`, mode
  0700; file mode 0600; atomic; nothing logged). It never waits.
- **Settings.** "Answers from Up next" is off by default. The Antigravity answer hook has its own reviewed Connect and
  Disconnect. It writes only the `rafu-answers` group (`rafu-lightning-answers` for Rafu Lightning) in
  `~/.gemini/config/hooks.json`.
- **The race that remains.** Bytes that Rafu has not yet read from the terminal are not on Rafu's screen. If the user
  answers in the terminal in the same few milliseconds as the click, the digit can reach the next input. This is the
  accepted risk named above. The checks make the window small, not zero.

Still open (hand tests; check again after each `agy` update): what `agy` does when a hook prints nothing or times out
(probably it blocks and fails closed; the review text tells the user to Disconnect before removing Rafu); whether
`allow` behaves the same in the Antigravity desktop app and editor, which read the same `hooks.json`; and Run and Deny
end to end in Rafu Lightning. Detail: [`antigravity-cli.md`](../references/antigravity-cli.md), section "Up next key
press".

## Amendment: answers by voice (2026-11-29)

On the user's direction (voice decision 6 of 2026-11-29: yes, Up next answers by voice now). Accepted; **built on `main` (2026-11-29)** for Claude Code and Codex (the Antigravity key-press amendment above was built later, on 2026-11-30; voice for Antigravity still waits, see item 7). Built form: the Confirm card shows the whole request or voice refuses, the request is read again before `choose`, and the card has Cancel as the default button; see [`voice-app-tools-built.md`](../references/voice-app-tools-built.md).
This amends the decision about voice through the live voice service
([`0035-voice-through-gpt-live.md`](0035-voice-through-gpt-live.md), amendment of the same date) and uses the answer
path of this record with no change.

1. **One tool, two answers.** Voice may send Allow (`accept`) or Deny (`decline`) for a request that Up next shows.
   It never sends "Allow for this session", a remembered grant, "Deny and stop", or an answer to a question set.
2. **The person sees exactly what is approved.** Each answer, also a Deny, shows the Confirm card first with the
   agent, the terminal title and the whole request text. A request whose text does not fit the card (8 lines of 240
   characters, the same idea as the fit rule of the peek) is refused: voice says "Look at the card" and nothing is
   answered. A `terminalOnly` request is refused in the same way.
3. **A confirmation is from a later user turn.** The existing Confirm rule holds: `voice_confirm` in the same
   backend turn that asked is ignored.
4. **Same store, same checks.** The answer goes through `AgentRequestStore.choose`, so a stale request, a request
   with an answer, and an answer that the request does not permit are refused as in the row and the peek.
5. **Which request.** The oldest request of one terminal (decision 4). With requests from two or more terminals,
   voice must name the terminal, or the call is refused with the list of terminal titles.
6. **What the voice backend gets.** The agent name, the terminal title and the request kind. It does not get the
   command text, a file path, a diff or tool arguments. The spoken update stays "needs approval".
7. **Agents.** Claude Code and Codex. Antigravity requests are not answered by voice until the key-press answers of
   that agent (the amendment above) are built and hand-tested.

Consequences: voice is a third answer surface (row, peek, voice) with a stricter rule than the peek (a card for each
answer). The request text still never leaves the Mac.

## Amendment: Grok Build requests answer from Up next and the peek by a checked key press (2026-12-07)

Built on branch `grok-integration` (work package 5 of the Grok Build work). It follows the Antigravity key-press
amendment (2026-11-29, built 2026-11-30) and is the **second exception to decision 2** ("never as keystrokes").
Reason, as for Antigravity: a Grok Build hook cannot approve. Its documentation says that an `allow` only means "not
blocked". There is no other answer channel. Claude Code and Codex do not change. The agent facts and the captures
are in [`grok-build-permission-answers.md`](../references/grok-build-permission-answers.md) and
[`grok-build-cli.md`](../references/grok-build-cli.md). The decision record about Grok Build receiving Ensemble
messages (ADR 0060) holds the status channel that this amendment uses.

1. **Three sources, and all three must agree** (as for Antigravity): the OSC 7501 status (`blocked`, with
   `kind=permission` or `kind=question`, while `grok` is the terminal's agent), the newest answer-mode `PreToolUse`
   hook event of the session in that terminal, and a fresh read of the whole screen in the same main-actor turn.
   If one source is missing or differs, the row is a notice with "Open terminal".
2. **The digit is read from the screen at the moment of the answer.** The digit of an option is not the same in
   each Grok Build dialog. A live check showed "allow once" as 3 in one command dialog and as 2 in the next; the
   digit 1 was "Always allow". A fixed digit would write a lasting rule. Rafu classes an option only by its exact
   text, takes the digit from that row now, and never presses Return (the row with the mark `(●)` is not always
   "allow once"). An option text that Rafu does not know makes the whole dialog a notice.
3. **Never a lasting choice.** Rafu never presses a "save a rule" option (always allow, never allow, allow edits for
   the session, always-approve mode). This follows item 7 of the amendment of 2026-11-22 and item 6 of the
   Antigravity amendment: lasting grants stay off for all agents until the user decides.
4. **One refusal: "Deny and stop".** The only reject option of Grok Build is "No, reject", and it ends the turn
   ("Turn cancelled because a permission was denied"). So the row offers "Deny and stop" and no plain "Deny". The new
   field `CanvasAgentRequest.offersDecline` (default on, so stored and older values do not change) is off for a Grok
   Build request.
5. **What is answered.** A shell command, a whole-file write, and a card with one single-choice question (at most 6
   choices). Every other prompt (a tool server tool, other edit tools, several questions, multi-select, plan,
   forms, folder trust, sign-in) is a read-only notice with "Open terminal".
6. **Timing.** Rafu sends a key only after a quiet gap of 1.1 s in that terminal (the Grok Build guide says that a
   digit that arrives less than one second after other text is dropped). Rafu sends one key. If the status is the
   same 2 s later, the row says "Could not answer. Open the terminal." There is no second key.
7. **The answer hook.** An opt-in `PreToolUse` entry (`grok <spool> --answer`, timeout 1 s) with its own reviewed
   Connect and Disconnect. The helper prints nothing (for Grok, no output means "no opinion"; it never prints a
   decision). It writes the event only while Rafu holds the Grok answer watch lock (folder `answers-grok`), and
   never in the hidden usage run.
8. **Residual risk: a write matches by path only.** The screen of a whole-file write shows the file path and no
   content. Rafu matches the dialog to the hook event by the path. If the hook event of the asking write was lost
   and an earlier write to the same path was not asked about (so its event is still in the book), Up next can show
   the older content for the new request: the content that the person reads may not be the content that Grok will
   write. The advisor review rated this low and recorded it as a known residual risk; the screen holds no content to
   compare. UNVERIFIED how often a hook event is lost; the hand checks must try it.
9. **Also accepted from the Antigravity amendment** (same risk class): the key press can reach a different dialog if
   Grok replaces the dialog between Rafu's check and the moment Grok reads the byte, and any program can print the
   status sequence (Rafu accepts it only while `grok` is the terminal's agent).

Alternative considered: one fixed digit per action (rejected: the live check above); press Return on the marked row
(rejected: the mark is not always "allow once"); offer the lasting rows in a menu (rejected: item 3).

Hand checks open: the list of work package 5 of the brief (Run once leaves no new rule in Grok's session
permission file; Deny and stop ends the turn; a whole-file write; a two-option question; notices; the 1.1 s case;
a width change while the dialog is open). Test evidence: both modes passed on the combined branch at `04711342`
(serial and parallel: 5318 tests in RafuApp and 1554 in RafuCore; serial counts before the last review fix: 5317 and
1553).

## Amendment: the relay decides "Needs approval" for a linked Codex; subagent requests answer (2026-12-31)

Built (merge 71050736). Codex 0.180.0 fires its `PermissionRequest` hook also when its own reviewer decides, and then
sends no server request, so a linked terminal showed "Needs approval" with nothing to answer.

1. **The source of the state.** For a linked Codex the relay's request table decides. For a Codex in a plain terminal,
   or with a suspended link, the hook decides as before.
2. **The relay is trusted from a time, not with yes or no.** The time is the bind or the last resume, and also the last
   time a full table of eight freed a place. A suspension clears the rows and a resume does not bring them back, so a
   wait of the hook that is not newer than that time stays visible.
3. **Subagent requests.** This widens decision 4 and item 6 of the amendment of 2026-11-22: requests of known subagents
   of the bound thread (direct or deeper) are tracked and answered too, with "Subagent <name>:" or "Subagent:" before
   the title.

Alternatives: yes or no trust in a live link (rejected, see 2). Changing the hook rule for a plain terminal (not done:
the hook data that Rafu keeps cannot tell a reviewer from a person, and a change could hide a real question).

Remaining risk: if the one call that opens a request in the app fails, the wait reads "Working". There is no retry.

Not proved: why the false state stayed about 20 seconds; a live request from a real Codex subagent; that the terminal
closes its own prompt after Rafu's answer to a subagent; that events of the reviewer thread do not suspend the link;
the real form of `agentPath` and nickname. Detail:
[`codex-app-server-approvals.md`](../references/codex-app-server-approvals.md). Test evidence: all 9,180 tests passed
in `--no-parallel` mode on `main`.

## GUI checks pending

For the Codex MCP tool card (needs a live Codex turn and one MCP server in the user's Codex config that is not
Rafu): ask Codex to call a tool of that server with arguments. The peek must show "Use MCP tool", `<server>: <tool>`,
the raw name and the sorted JSON. If no card shows, or the card says "Open terminal" only, capture one request and
compare the `_meta` key names (never values) with the rule. Then check: Allow runs the tool and the terminal prompt
closes by itself; a later answer in the terminal closes the card; Deny makes Codex report the refusal; Deny and stop
stops the turn (if it does not, report it); a tool with no arguments shows `{}`; arguments over 2 KiB give "Open
terminal" only; a Rafu tool raises no Codex question; a Claude MCP tool card is unchanged; VoiceOver, keyboard and a
second window.

For the MCP tool card: with "Answers from Up next" on, ask a Claude terminal for an MCP tool (for example "Atlassian
MCP - Get Atlassian user info"). The peek must show "Atlassian MCP (claude.ai): atlassianUserInfo", the raw name and
`{}`. Allow runs the tool and the terminal prompt goes away; Deny makes Claude report the denial; long arguments
give "Show all", and arguments over 2 KiB give "Open terminal" only. Check VoiceOver, keyboard reach and a second
window. Bash and file edit requests must still show their cards.

Also: answer from the row and from the terminal (the row closes, no stuck prompt); a stale click (the message "This
request was already answered."); keyboard use of the row buttons on a pinned panel; VoiceOver for the badge, the row
and the island card; contrast of the badge and the row; a second window (the request of window B shows and answers
from the row, "Show this agent in its window" opens B); island card expansion and the return to Usage; the Settings
switch and the Connect review for the Answer hook, including Disconnect.

## Amendment: Antigravity answers with two signals; the hook is optional (2027-01-01)

On the user's request ("AGY still ask Open Terminal"): Allow and Deny must work in the chat card and in Up next with
no extra setup. **The user accepted the risk below on 2027-01-01** ("Yes" to: may Rafu answer with the status message
and the terminal screen alone, when the hook is not connected). One constant holds the decision:
`AntigravityAnswerPolicy.allowsTwoSignals`. With `false`, the answer hook is necessary as before. Claude Code, Codex
and Grok Build do not change. Session and lasting grants stay off.

This amendment changes the amendment "Antigravity requests answer from Up next by a checked key press" (2026-11-29):
its item 1 ("three sources"), its item 9 ("Connect is a trust transition") and "When a key is typed" in its built
form.

1. **Two signals are enough when the answer hook is not connected.** They are the status message
   `Approve Bash: <command>` (exact, not changed by cleaning), and a fresh read of the screen that shows the known
   dialog for that command. Both are checked again at the click, in the same main-actor turn as the key.
2. **A connected hook stays necessary.** Then a matching hook event must be there (three signals). Rafu never goes
   back to two signals when the hook is connected and names no such command. With parallel tool calls more than one
   hook event is open: Rafu keeps up to 8 commands of each session, and takes the one that the status and the screen
   name. Before, a later event of a parallel call took the place of the right one. An event is used up when the
   question that names its command ends, not when any question ends, so the second of two parallel questions can be
   answered too. The brief status form names no command, so the end of such a question uses up all earlier events.
   The hook form is proved by tests only, not with a live `agy` 1.6.7.
3. **The process check.** With no hook event there is no process id of `agy`. In its place, Rafu asks the terminal at
   that moment which process group is in front. It must be the `agy` that Rafu started or last described.
4. **A long command.** `agy` 1.6.7 cuts a longer command in the status after 79 characters and adds "…". The part
   before the "…" must start the command on the screen. **For a long command the text on the card comes from the
   screen**, and the card says "As shown in the terminal:". So after the first 79 characters only one signal names
   the command. At the click the screen must show exactly the same rows, or no key is typed. That text is used for
   the card and for this check, and for nothing else: no rule and no log.
5. **These stay "Open terminal":** a command row that ends in `...` or `…`; more rows than the reader permits; a row
   break where the next word did fit, because that can be a line break that the status does not show; a Reason that
   imitates a row of the dialog; any count other than "1 needs you"; the brief status form; and every other kind of
   question.
6. **The Reason is shown, not used.** The card shows the "Reason:" text of the dialog, at most 300 characters, as plain
   text under "Antigravity says (not checked by Rafu):". The model writes that text. It is no part of a match.
7. **The switch "Answers from Up next" is the trust transition.** It is still off by default. After it is on, Rafu
   can approve a command for Antigravity by a key press. Connect adds the second check.

Risks of the two-signal form (the risks of the amendment of 2026-11-29 stay):

- **Both signals come through one channel, the output of the terminal.** A program that can write to that terminal
  can forge both. The hook was the only independent witness. Such a program can also deceive a person who reads the
  terminal, so the card is then as safe as the terminal, not safer. Not checked: whether a sandboxed Antigravity
  command can write to the terminal (`/dev/tty`).
- A line break of a command can look like a wrap when the next word would not have fitted. The card then shows a space
  in its place. Both parts of the command are on the card.
- The process check uses the last description of the process group. If it is wrong, the worst case is one digit, with
  no Return, at a shell prompt.

The rejected alternative "screen read only, no hook" of the amendment of 2026-11-29 is corrected: its reason was that
a long command wraps or is cut on the screen. In `agy` 1.6.7 the status gives the whole short command, and the screen
showed a command of 690 characters with no cut.

Evidence: recordings of `agy` 1.6.7 on 2027-01-01 at 48, 100 and 120 columns, and two recordings of a typed digit: 1
ran the command, 4 refused it, both with no Return. Detail: [`antigravity-cli.md`](../references/antigravity-cli.md),
section "Antigravity 1.6.7 dialog".
