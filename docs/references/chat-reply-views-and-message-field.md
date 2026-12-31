# Chat reply views and the message field

- Applies to: `rafu` blocks and rich views in Ensemble Chat replies, the text of an agent, and the message field.
- Last verified: 2026-12-30, source and unit tests, macOS 27.3, Swift 6.2 language mode. **No real agent and no
  real microphone.** Items marked "lane report" come from the build lanes and were not checked again in this note.
- Decisions: [ADR 0079](../decisions/0079-views-in-chat-replies.md),
  [ADR 0080](../decisions/0080-rich-views-in-chat-replies-made-with-a-tool.md).

## Rule or observed behavior

### Limits of a block

A reply over 24,000 bytes is plain text. 6 blocks in a reply (later ones stay text). 4,096 bytes in a block. 48 rows
for most kinds, 24 for `show`, 12 for `choice`. A cell shows up to 600 bytes, a title up to 240. The fence lines are
exactly ` ```rafu ` and ` ``` ` at column 0.

### Repair and refusal (2026-12-31)

The reader (`ChatViewParser`, `ChatViewRow`, `ChatViewKindReader`, `ChatViewRepair`) repairs clear layout faults and
lists them in `ChatViewBlock.repairs`, as cases with no text of the agent. The source button shows the original text.
What it repairs and what it refuses is in the amendment of 2026-12-31 to the decision record about views in chat
replies ([ADR 0079](../decisions/0079-views-in-chat-replies.md)).

`ChatViewCensusTests` counts the blocks in past chats (numbers only). On the Mac of the user: 10 blocks, the old
reader drew 9 and the new one 10. This is too few to prove a rate.

A click on a link in a row that is not a reply, in the header, the composer or the side panel now shows its refusal in
the chat. Before, the notice went to the board, which the chat does not show.

### Pictures in text of an agent

- MarkdownUI loads remote pictures by default. Text of an agent must set `AgentPictureLinkProvider` (block
  pictures) and `MeetingNoInlineImageProvider` (inline pictures).
- Notes and file previews still load remote pictures.

### Keyboard and focus

- macOS gives Tab to a SwiftUI `Button` only when "Keyboard navigation" is on. `.focusable(false).focusable()`
  with `onKeyPress` is the way around (`ChatChoiceView`).
- Repeats of a held key go to the view that gets the focus. A Return that moves the focus to the message field
  must not send from its repeats (`stopsRepeatedReturn`).

### Text system

- A field that does not have the keyboard makes no undo step (`stringValue` is set). With the keyboard, one
  `insertText` over the whole range is one step.
- The field editor of `NSTextField` is TextKit 1 here (`layoutManager` and temporary attributes).
- `NSLayoutManager` does not keep its text storage. Keep a strong reference (`ChatTagText`).
- CRLF is one Swift `Character`. Split on a set that has `"\r\n"`, or work on bytes.
- A SwiftUI `TextEditor` needs a fixed vertical size (lane report).

### json-render

- A `JSONRenderView` with a kept model keeps the state (`ChatRichViewModel`).
- The definition of a package component can be stricter than its drawing code. `Table` draws `{key, label}`
  columns but its definition permits words only, so the chat has its own definition.
- A `remove` patch for a missing path is ignored (lane report).
- A control with no `$bindState` loses its value when the row scrolls away. `ChatRichSpec` gives each one a place.

### A session file that a program replaces (2026-12-30)

- Grok Build 2.0.25 replaces its session file (a new inode) each time it writes, up to about six times in 0.4 seconds. Claude Code and Codex only add lines. Seen in a screen recording of the user (12 full picture changes between seconds 8.9 and 9.3) and in the creation time of the file, which is the time of its last write.
- `ChatFileTail` gives `.reset` for each replaced file. A view must never show the state between `.reset` and the end of the new file. `ChatConversationModel` keeps the old events while `isCatchingUp` is true, and shows the new ones when `ChatFileSource.isAtEnd` says that the file is read. After a reset the source always gives an update at the end of the file, also with no events.
- The same rule joins the parts of a large file (1 MB for each read), so a long conversation shows one time and not in steps.
- An empty chat says "No messages yet" only when the file is read.

## Why it matters

An address of a remote picture can carry text of the conversation to a server. The other items each caused a
control that the keyboard could not reach, a lost value or an unwanted send.

## Reproduction or evidence

The unit tests of the chat views (also `ChatViewRepairTests` and `ChatViewCensusTests`) and the message field, and
the lane reports of 2026-12-29 and 30.

## Verification

`./script/test.sh`. By hand (open): Tab to a choice with "Keyboard navigation" off, VoiceOver, an input method.

## Related code, ADRs, and phases

- `Sources/RafuCore/EnsembleChat/`, `Sources/RafuApp/EnsembleChat/Views/` and `Screen/`,
  `Sources/RafuApp/Markdown/AgentPictureLinkProvider.swift`.
- [Ensemble Chat](../plans/phases/ensemble-chat.md), [chat attachments](chat-attachments.md).

## Rich views: facts from the build (2026-12-30)

- A row reads its copy one time. A deleted view must stay in memory as "deleted", or the row keeps the old picture.
- A skill file can hold text for a part that is off: the lines between `<!-- rafu:reply-views -->` and
  `<!-- /rafu:reply-views -->` go into an install only while the switch is on. When the switch changes, installed
  skills show "Needs update".
- A test must not compare the counter of board changes, because all tests share it.
- The skill `rafu-view` is one file for the release and for Rafu Lightning (the folder of the agent program). After an
  install from a newer app, an agent in an older one can read about a tool that it does not have there.
- Swift Charts on macOS 27.3 puts the label of a band on the y axis at the edge of the band, not at its centre, with
  each preset and anchor. `ChartProxy.position(forY:)` gives the centre. A number is centred on its grid line only with
  `AxisMarks(preset: .aligned)` and `AxisValueLabel(anchor: .top)`. The package draws its row names with this.
- The one-line `Input` of the package has the border of the system, which a style cannot remove. `ChatRichInput` draws
  its own field and gets the value through `\.chatRich`.
- `\.rafuDocumentFill` gives the document blocks (callout, checklist, code) the fill of the view in place of the opaque
  card colour. The board does not set it.

## The column of the chat is not lazy (2026-12-30)

- **Fault:** at the end of a turn, `ChatRowMapper` folds many step rows into one row, and a tall reply comes in the
  same update. A `LazyVStack` in a `ScrollView` then has a content height that is about a quarter too small
  (3,042 instead of 4,171 points) and draws **no row at all**. It does not recover by itself, also not when the user
  scrolls. A new view with the same rows is correct, so a change of the agent brought the text back.
- **Evidence:** a replay of the last 9 writes of a real Grok Build session through `ChatFileSourceFactory`,
  `ChatConversationModel` and `ChatConversationView`, in a window that never shows: empty in each run (more than 20),
  with motion on and off. These did not help: no size-change anchor, no `scrollTo`, no `scrollTargetLayout`, no fade,
  no initial anchor, no `scrollPosition`, one container for each row, the status line outside. A new `.id` after a
  removed row, or a lazy list with the last 40 rows in one `VStack`, ended correct but was empty for a moment on the way.
  Rows made up for a test did not show the fault, so the regression test checks the source for `LazyVStack`.
- **Rule:** the column is a `VStack`. It lays out each row (debug build: 60 rows 0.2 s, 1,000 rows 3.4 s), so
  `ChatRowWindow` gives it the newest 40 rows, 40 earlier ones when the user is within 400 points of the top, and a
  small window again at the end when more than 80 show.
- When rows come in above, `ScrollView` keeps the distance to the **top**, also with
  `defaultScrollAnchor(.bottom, for: .sizeChanges)`, and right after a jump from the end it goes back to the **end**.
  `ChatColumn.keepPlace` scrolls to the last known place plus the growth. The height settles one frame later, and of two
  `scrollTo(y:)` calls in one frame only the first one counts, so it looks one more time.
- A row that comes in must be visible with no help from `onAppear` or an animation. `chatRise` starts at 0.3 and ends
  when `ChatConversationView` clears `arrivals`.
