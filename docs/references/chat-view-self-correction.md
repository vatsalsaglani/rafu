# A `Stop` hook that asks an agent to correct a view

- Applies to: `ReplyViewCheck`, `ChatViewCheckNote`, `ChatViewCorrection`, the hook helper at `Stop`, and the chat
  readers of the session files.
- Last verified: captures of 2026-12-31 with Claude Code 2.1.358 (Sonnet 5.6) and Codex 0.180.0, in visible terminals.
  macOS 27.3, Xcode 27.3.

## Rule or observed behavior

- Both programs send `stop_hook_active: false` at the first `Stop` and `true` at the second.
- No `UserPromptSubmit` comes for the continued step. Codex keeps the same `turn_id`, with one `task_started` and one
  `task_complete`.
- Claude Code records the `Stop` context as a line `type: "attachment"` with `attachment.type:
  "hook_additional_context"`, `hookEvent: "Stop"` and a list `content`. A `hook_success` attachment line with the raw
  output comes before it. A reader must ignore that line. Thinking lines and `stop_hook_summary` system lines can come
  between the note and the correction.
- The Claude Code `block` form is recorded differently (a `user` line with `isMeta: true`, `Stop hook feedback:` before
  the reason), and the terminal calls it a problem of a hook. Rafu uses the context form.
- With text, then a tool, then text, `last_assistant_message` of Claude Code has only the text after the tool.
- Codex records the reason two times: a user `response_item` with `<hook_prompt …>REASON</hook_prompt>` and XML escapes
  (`>` is `&gt;`), and an `item_completed` line with `item.type: "HookPrompt"` and no escapes. Read only one. Rafu reads
  the first.
- A `Stop` event can continue a turn (`continuesTurn`). Code that reads `Stop` as the end of a turn must look at it.
- The new reply takes the place of the broken blocks only when it has the same number of blocks as the note names and
  at most 200 bytes of other text. A user message, a peer message or a session boundary ends the wait. If there is no
  merge, both texts show as they are.

## Why it matters

Two readings of one Codex note give two notes. A `Stop` that continues and is read as an end shows "finished" and can
give the broken reply to voice. A loose merge can hide a real reply.

## Reproduction or evidence

Scratch hooks in temporary configuration (Claude Code `--settings`, a temporary `CODEX_HOME`), invented text.

- Claude Code, real model: the agent wrote only the corrected block. Time to the corrected block: 1.1 s (block form),
  1.9 s (context form). Output tokens: 47 and 133. About 90,000 cached input tokens in that session.
- Codex 0.180.0: the first capture used an invented model server and proved only how Codex sends and records the note.
- Codex 0.180.0, live in Rafu Lightning with a real model (2026-12-31, by the user): a block of the unknown kind `todo`
  became a `steps` view in 1.9 s, in the same place, with no additional message. So the hooks of Codex get the two
  `RAFU_CANVAS` variables.

Not proved: the full loop in the running app with Claude Code; Grok Build 2.0.31 (`stop_hook_active: false` at the first
`Stop`, and the form of the note in its session file).

## Verification

`./script/test.sh` includes `ReplyViewCheckTests` and `ChatViewCheckTests` (Core and App). This note records no test
count.

## Related code, ADRs, and phases

- `Sources/RafuCore/AgentTracking/ReplyViewCheck.swift`, `Sources/RafuCore/EnsembleChat/ChatViewCheckNote.swift`,
  `ChatViewCorrection.swift`, `Sources/RafuAgentEventHelper/AgentEventHelper.swift`.
- The decision record about an agent that corrects its own view
  ([ADR 0084](../decisions/0084-an-agent-corrects-its-own-view-that-rafu-cannot-draw.md)).
- [Ensemble Chat](../plans/phases/ensemble-chat.md).
