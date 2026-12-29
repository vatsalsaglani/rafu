# Claude Code `/resume` into a background conversation

- Applies to: which conversation a terminal shows after `/resume` in Claude Code (`ClaudeShownSession`,
  `AgentShownSessions`), and the first read of a large session file (`ChatFileTail`)
- Last verified: 2026-12-29, macOS 27.3, Claude Code 2.1.358. **One capture.**

## Rule or observed behavior

### The record

The user starts `claude`, types `/resume` and picks a conversation that already runs in the background. The
terminal shows that conversation. The file of the session that the user started gets one line:

```json
{"type":"system","subtype":"local_command",
 "commandRun":{"command":"resume","args":""},"isSidechain":false,
 "sessionId":"<start id>",
 "content":"<local-command-stdout>Opening \"<title>\", running in the background (<8 hex>)</local-command-stdout>"}
```

- The 8 characters are the start of the id of the shown conversation. Its file is in the same project folder.
  Rafu accepts it only when exactly one file there matches.
- The title can have any text. Read the ending from the end of `content`.
- These lines after the record change nothing: `data-flow-records`, `cost-state`, `continued-in`, and an
  `attachment` with `attachment.type` = `session_cron_carry`. **Each other line, also an unknown one, ends the
  link.**
- `continued-in` (`continuedInSessionId`) names a **parked copy of the start session**, not the shown
  conversation. It had no file in the capture. Nobody may follow it.
- The shown process runs under the Claude Code daemon. It is **not below the shell of the terminal**, so the
  match by process tree does not connect its hooks to the terminal. Lines typed in the terminal do reach it.
- Each other form keeps the old behaviour: the terminal shows its own session.

### The link in Rafu

- One value, "the session that a terminal shows", is read by the activity store and by the chat signal. See
  the decision record about that value ([ADR 0078](../decisions/0078-one-value-for-the-session-that-a-terminal-shows.md)).
- The link ends when the shell is in front, because Claude Code is then not there.
- The start session gets no events while the terminal shows another conversation. It is therefore **not
  dropped after 6 hours without events** while the link holds. Without its row the terminal has no link to what
  it shows.
- Rafu reads only the last 4 MB of the start file. At rest a live Claude Code terminal costs one file watch
  and no timer.

### First read of a large session file

- A read from the start gives the chat only the lines that begin in the **last 32 MB**. The lines before are
  counted and not parsed, so **line numbers stay true** and event ids and read marks stay valid.
- A tool call that was opened before this part is not known. Its result shows as "tool".

## Why it matters

Without the record Rafu follows the start session, which is almost empty. The chat then shows nothing, and the
state and Resume use the wrong conversation. A guess would show another conversation and could send text to it.

## Reproduction or evidence

- The shape of the record and of the lines after it comes from the one capture above.
- First read, measured **once**, in a **Debug** build, with made-up files that were **probably cached**:

| File | First rows | Whole read | Whole read before the change |
|---|---|---|---|
| 172 MB | 0.01 s | 0.07 s | 0.30 s |
| 524 MB | 0.04 s | 0.09 s | 0.92 s |

  This is not a Release measurement and not a cold-read measurement.

## Open hand checks

1. The real case in the app: `claude`, `/resume`, pick a background conversation, send a message.
2. What the start file gets when the user leaves the shown conversation. Until a line comes there, Rafu can
   continue to show the background conversation.
3. A second `/resume` inside the shown conversation.
4. Resume after a Rafu restart while the conversation still runs in the background.
5. Whether a question shows after a model change in a long conversation. **The cause of the lost message in
   the reported case is not proven.**
6. `/resume` inside Codex, Antigravity and Grok Build. Antigravity can pick the wrong conversation for an
   older one. None of the three has a capture.

## Known limits

- Old lines can count as unread when the chat already follows the card.
- A mode change that needs a restart is refused for a background conversation. The text of the refusal is
  about hooks, which is not the true reason.

## Verification

`ClaudeShownSessionTests`, `ChatShownSessionTests`, and `ChatFileSourceTests` (made-up text and ids only).
Repeat the capture after a Claude Code update: a changed record gives the old behaviour, with no error.

## Related code, ADRs, and phases

- `Sources/RafuCore/EnsembleChat/Locator/ClaudeShownSession.swift`
- `Sources/RafuApp/AgentTracking/AgentShownSessions.swift`
- `Sources/RafuCore/EnsembleChat/LiveFeed/ChatFileTail.swift`, `ChatFileSource.swift`
- [ADR 0078](../decisions/0078-one-value-for-the-session-that-a-terminal-shows.md)
- [Ensemble Chat](../plans/phases/ensemble-chat.md)

## Link and Resume after a stop (2026-12-30)

- The shown conversation also gets the Ensemble link, and the link goes back when the terminal no longer shows it
  ([bridge note](ensemble-bridge-resilience.md)).
- Resume of a stopped session has its own, less strict rule (`ClaudeStoppedSession`): only a real message of the user
  or of the model ends the `/resume` record, because Claude Code writes bookkeeping lines after it.
- The user passed the live test of `/resume` on `main`, **except Resume after a stop**, which is not tested by hand.

## Check against real files (2026-12-29, Debug build)

- The reader gave the correct conversation for the one real record.
- Real files, end window of 32 MB: 170 MB in 0.13 s (first rows 0.03 s), 524 MB in 0.14 s (first rows 0.05 s).
- All tests pass in both modes (1,809 and 6,802).
