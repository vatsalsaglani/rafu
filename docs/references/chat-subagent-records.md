# Subagent records of the four programs, and how Ensemble Chat joins them

- Applies to: the subagent rows in Ensemble Chat. Files: `ChatSubagent.swift`, the four readers in
  `Sources/RafuCore/EnsembleChat/LiveFeed/`, `ChatSubagentFile.swift`, `ChatSubagentSteps.swift`,
  `ChatConversationLog.swift`, `ChatRow.swift`, `ChatSubagentRow.swift`.
- Last verified: 2026-12-26, real sessions on the user's Mac with Claude Code 2.1.358, Codex 0.180.0,
  Antigravity 1.6.x and Grok Build 2.0.25. Swift 6.2 language mode. macOS 27.3,
  Xcode 27.3.

## Rule or observed behavior

All four formats are private to their program and can change with an update. An unknown form gives a plain step or
nothing, not an error.

### Claude Code

| Event | Record in the parent file |
|---|---|
| Start | `tool_use` with the name `Agent`. Input: `description`, `subagent_type`, `prompt`, optional `model` and `run_in_background`. The last one can be the text `"true"`, not a boolean. |
| Launch | The tool result has `toolUseResult` beside `message`: `status: async_launched`, `agentId`, `resolvedModel`. Calls without `run_in_background` are also launched this way. |
| Result of a call that the agent waits for | `status: completed` with `agentType`, `content`, `totalDurationMs`, `totalTokens`, `totalToolUseCount`. `content` can have a block of the program that starts `[Harness note`. |
| End | A text that starts `<task-notification>`, with `task-id` (= `agentId`), `tool-use-id` (absent in about a third), `status` (`completed`, `failed`, `stopped`), `result` (absent for `stopped`) and `usage`. It comes as a `user` line with `origin.kind: task-notification`, or as an `attachment` with `commandMode: task-notification`. |
| Report | It often comes before the end, in a line with `origin.kind: peer`, `senderTaskId`, `handback: true` and `handbackReportText`. A later message of the subagent has only `body`. |

- One subagent can have several notifications. The newest one counts.
- A background shell command or a monitor gives the same notification with a task id that no `Agent` call has.
  Rafu ignores it.
- The subagent's own lines are in `<session id>/subagents/agent-<agentId>.jsonl`, with `isSidechain: true`. A
  subagent of a subagent is in the same folder. Its `meta.json` has `spawnDepth: 2` and `parentAgentId`. Rafu does
  not read `meta.json`; it builds the path from the checked `agentId` (letters and digits, at most 64).

### Codex

| Event | Record in the parent file |
|---|---|
| Call | `function_call` with `namespace: collaboration`, `name: spawn_agent`. Arguments: `task_name` and an encrypted `message`. Rafu removes `message` before it makes any text. |
| Start | `event_msg` `item_completed` with `item.type: SubAgentActivity`, `kind: started`, `id` (the call id), `agent_thread_id`, `agent_path` (`/root/first`), `model`. |
| End | The same item with `kind: completed`. Join on `agent_thread_id`. |
| Result | `response_item` `agent_message` with `author` = `agent_path`, after the end. The text starts `Message Type: FINAL_ANSWER`; the result is after `Payload:`. A `Message Type: MESSAGE` one is encrypted. |

- The name is the last part of `agent_path`. The time is the difference of the two records.
- The output of `spawn_agent` and `wait_agent` does not show. If no `started` record comes, the `spawn_agent` call
  shows as a plain step.
- The child has its own rollout file. It starts with a copy of the parent's history. Its own part starts at
  `thread_settings_applied` with its own `thread_id`, or at `task_started` with `turn_attribution.parent_turn_id`.
- The child's first line `session_meta` has `parent_thread_id` and `source.subagent`. The child file is in the same
  folder tree, has the same `cwd` and starts seconds after the parent. The session finder and Agent History must not
  take it for the session of the agent. A test covers this.

### Antigravity

| Event | Record in the parent transcript |
|---|---|
| Call | One `invoke_subagent` in `tool_calls` for each subagent, with `Role`, `TypeName`, `Prompt`. |
| Started | One `GENERIC` line for each, in the same order, with `conversationId` in its text. This result means started, not done. |
| End | `SYSTEM_MESSAGE` with `[Message] timestamp=… sender=<conversationId> … content=<report>`. |

- A `sender` of the form `<id>/task-N` is a background command, not a subagent.
- The calls have no id. The reader makes one from the step.
- The line is written when the parent reads the message. The time comes from the `timestamp` field.
- The child transcript is `brain/<conversationId>/.system_generated/logs/transcript.jsonl`. Rafu builds the path
  from the checked UUID and does not use the URI in the text.

### Grok Build

| Event | Record |
|---|---|
| Call | `CallDynamicTool`, `namespace: cursor`, `toolName: Task`, arguments `description`, `subagent_type`, `prompt`, `run_in_background`. |
| End of a call that is not in the background | The next assistant line of the parent. |
| End of a subagent | The last line of its file: `{"type":"turn_ended","status":"success"}`. |

- The child file is `subagents/<id>.jsonl` beside the parent file.
- The parent does not name the child id. Rafu finds the file whose first line (role `user`) is the `prompt`, by a
  SHA-256 digest; the instruction is not kept. Equal instructions go by file creation date, the oldest first. Rafu
  looks at no more than the 200 newest files.

### What each program does not record

| Program | Not recorded in the parent |
|---|---|
| Claude Code | Progress of a working subagent (it is in the child file only). |
| Codex | A type, tool count and tokens; a time (Rafu computes it); the result in the end record. |
| Antigravity | A model, tool count and tokens; a time (Rafu computes it); an id for the call. |
| Grok Build | A result, a time, a model, tool count, tokens, the child id, and the end of a background one. |

### How Rafu joins and shows them

- A reader emits one `subagent` report for each record, all with the same call id. The newest report counts. A
  report with no result keeps the result that was there. `ChatConversationLog` keeps one item for each subagent, so
  several reports do not take several of the item places.
- Each reader keeps at most 256 subagent calls. The oldest goes first.
- One row for each subagent. Two or more in sequence, with only thinking between them, get a header with counts,
  for example "1 of 3 subagents working" or "3 subagents: 2 done, 1 failed".
- A subagent of a subagent shows as one step inside its parent's open row. Its own steps do not show.
- The row has a symbol and a word for the state: working, done, failed, stopped.
- A working one shows as stopped, with "The session ended before a result was recorded", when the agent does not
  run or a session boundary follows.

### When Rafu reads a subagent file

- Only while a view shows the conversation: for each open row, and for the newest 3 working subagents.
- A file of an ended subagent is read once. A working one is followed.
- The file is read with the same reader as a session, with a line limit of 256 KiB. In the checked Claude Code
  child files about 90 % of the bytes were tool results and request data (median file 1.4 MB, largest 82 MB).
- An open row has the last 40 steps, with each detail and result cut to 2 KiB, and the number of earlier steps.
- A file that is not there yet is tried again, at most 10 times. A file that cannot be read gives no steps and no
  notice.

## Why it matters

Without this, a subagent looks like one step that is done at once, because the call returns when the subagent
starts. A wrong join can show a result of another task. A Codex child file that is taken for the parent session
moves the chat to the wrong conversation.

## Reproduction or evidence

Live runs on 2026-12-26 with two subagents at the same time, and a nested one in Claude Code. The Claude Code record
shapes also come from one older session with 299 `Agent` calls. The tests use invented text in the recorded shapes.

### Cases with no real sample

- Codex: a failed or stopped subagent. Only the kinds `started` and `completed` are read; another kind changes
  nothing and the stale rule applies.
- Grok Build: a call with `run_in_background: true`, and two equal prompts. The code and tests follow the rules
  above; they are not proven.
- Antigravity: the message of a failed call. The general error mark of a result is used.
- Claude Code: `is_error` on an `Agent` result.

### Known limits

- A resumed old session can show a subagent that never ended as working.
- A subagent that continues after its end does not go back to working.
- A report for a call that is before the point where the feed starts (the reader sees 1 MiB of earlier text) is
  ignored.
- A Grok Build subagent in the background shows as done only after Rafu reads its file (an open row, or one of the
  newest 3 working ones). A file that ends with another status does not end the row.
- A Grok Build row has no elapsed time.

## Verification

- `swift test --filter SubagentTests` (the four reader suites) and `--filter ChatSubagent` (file path, steps, rows).
- `swift test --filter ChatRowMapperTests` and `--filter ChatSessionFinderTests`.
- By hand (open): start two subagents in each program and look at the rows, the header and VoiceOver.

## Related code, ADRs, and phases

- `Sources/RafuCore/EnsembleChat/`, `Sources/RafuApp/EnsembleChat/`.
- [Ensemble Chat phase](../plans/phases/ensemble-chat.md).
- [Agent History](agent-history.md) (hidden subagent files).
- [Canvas live sessions](canvas-live-sessions.md), "2026-12-26: Codex subagents keep the link".
