# Chat reply views and the message field

- Applies to: `rafu` blocks and rich views in Ensemble Chat replies, the text of an agent, and the message field.
- Last verified: 2026-12-30, source and unit tests, macOS 27.3, Swift 6.2 language mode. **No real agent and no
  real microphone.** Items marked "lane report" come from the build lanes and were not checked again in this note.
- Decisions: [ADR 0079](../decisions/0079-views-in-chat-replies.md),
  [ADR 0080](../decisions/0080-rich-views-in-chat-replies-made-with-a-tool.md).

## Rule or observed behavior

### Limits of a block

A reply over 24,000 bytes is plain text. 6 blocks in a reply (later ones stay text). 4,096 bytes and 24 rows in a
block, 200 bytes in a cell, 80 bytes in a title. The fence lines are exactly ` ```rafu ` and ` ``` ` at column 0.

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

## Why it matters

An address of a remote picture can carry text of the conversation to a server. The other items each caused a
control that the keyboard could not reach, a lost value or an unwanted send.

## Reproduction or evidence

The unit tests of the chat views and the message field, and the lane reports of 2026-12-29 and 30.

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
  install from Rafu Lightning, an agent in the release can read about `reply_view`, which it does not have there.
- Swift Charts on macOS 27.3 puts the label of a band on the y axis at the edge of the band, not at its centre, with
  each preset and anchor. `ChartProxy.position(forY:)` gives the centre. A number is centred on its grid line only with
  `AxisMarks(preset: .aligned)` and `AxisValueLabel(anchor: .top)`. The package draws its row names with this.
- The one-line `Input` of the package has the border of the system, which a style cannot remove. `ChatRichInput` draws
  its own field and gets the value through `\.chatRich`.
- `\.rafuDocumentFill` gives the document blocks (callout, checklist, code) the fill of the view in place of the opaque
  card colour. The board does not set it.
