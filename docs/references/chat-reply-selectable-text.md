# The selectable text of a chat reply (TextKit 2)

- Applies to: `ChatReplyTextBuilder`, `ChatReplyTextView`, `ChatReplySelectableText` and `ChatReplyTextRun`, which
  draw a reply of Ensemble Chat so that the user can select across paragraphs, and to the parts over that text: the
  bar at a selection, the comment card, the marks and their numbers.
- State: the new text is the standard in the chat. The one place to turn it off is `ChatSelectableReplies.isOn`
  (`ChatReplySelectableText.swift`); then the chat draws MarkdownUI and has no quotes. Replies on the board keep
  MarkdownUI. A reply above the byte limit for Markdown is plain `Text` and has no quotes.
- Last verified: 2026-12-31, macOS 27.3, Xcode 27.3 (Swift 6.4.4), MarkdownUI 2.4.1.

## Rule or observed behavior

### Space and line height

- **TextKit 2 adds `lineSpacing` above the first line of each paragraph, but not of the first paragraph**, and not
  below the last line. `paragraphSpacingBefore` does nothing on the first paragraph. For a space of exactly `gap`,
  the builder sets `paragraphSpacingBefore = gap - lineSpacing`; a value below zero is correct.
- **A SwiftUI line of the system font is one point higher than a TextKit line at some sizes** (10, 11, 15, 16, 19, 20
  and 21 points: 19 and not 18 at 15 points). The point is below the letters. `ChatReplyFonts.extra` measures it, and
  it goes to the line spacing and to the space below a paragraph. In a line with more than one font, measure all fonts
  together: code of 16 points in a text of 17 points gives no more points.
- `lineBreakStrategy = .standard` gives the same line ends as SwiftUI's `Text`.
- MarkdownUI rounds each font size and each margin. The space between two blocks is the larger one of the lower margin
  above and the upper margin below. A list, an item and a quote take the largest margin of their parts, and a tight
  list has no lower margin between its parts.
- In a chat reply MarkdownUI has its basic theme (`hasBlockStyles: false`). Thus code has **no box, header or copy
  button**, and a quote has **no bar**. The new text follows this look. Only a long line of code is different: it wraps.

### Selection

- `selectedTextAttributes` has a text colour by default. In a dark appearance it shows the clear letters that
  are below the drawn marks of a list. The view sets only the background colour.
- A theme colour of code (a grey comment) can be hard to read on the colour of the selection. `paint()` gives the
  selected text and the marked text the main text colour. Both are **rendering attributes** of the
  `NSTextLayoutManager`, so no height changes and the text storage stays the same. A test checks a contrast of at least
  4.5:1 in all bundled themes.
- `paint()` runs again after each change of the text, the marks, the selection or the theme.
- When a reply only gets longer, `show(_:)` replaces the whole text and sets the old selected ranges again. When letters
  before the end change, the selection goes away.
- AppKit draws a selection in grey when the app is not active or when another view has the keyboard. A picture of a test
  needs `ScriptedWindow.looksActive`.
- The item "Open Link" of the context menu has the selector `_openLinkFromMenu:`. The view replaces it with its own item,
  which uses the link path of the chat. The submenu "Open With" of AppKit stays.

### The parts over the text

- The bar, the card, the numbers and the frame are **one layer over the whole column** (`ChatReplyFloats`). A row reports
  only anchors in a preference, so no part changes the height of a row. A part inside a row would do that, or the next
  row would cover it.
- One board window has one `ChatReplySelection`. A new selection in one reply takes away the one of another reply.
- A place of a mark is a row, a part and a range of letters. When the text at that place is not the same any more, the
  mark goes and the quote stays in the message.

### Undo in a window with fields that go away

`NSWindow` sends Undo to its **own** undo manager. An undo manager that a field editor gives itself is not used. AppKit
empties a field editor when its field loses the keyboard, but the undo steps of that editor stay in the window. A later
Undo then raises `NSRangeException` and **stops the app**. `ChatMessageField.stopEditing()` removes the steps of its text
storage from the undo manager of the window. The message field had this fault before there were quotes.

### Size

- The height comes only from `sizeThatFits`: it sets the width of the container, calls `ensureLayout` for the **whole**
  document, and reads `usageBoundsForTextContainer`. The layout of the visible part alone gives a wrong height.
- SwiftUI asks for more than one width. The view must set the container back to the width of its frame in `layout()`.
- Never read `layoutManager`: AppKit then changes the view to TextKit 1 for good. A test checks that
  `textLayoutManager` is not nil after each step.

### The Markdown parser of Foundation

`AttributedString(markdown:)` with `.full` and `appliesSourcePositionAttributes` does **not** give:

- a task list: `[ ] ` stays in the text;
- if a list is loose or tight: the builder looks for an empty line in the source;
- an item with no text: it is not there at all. The builder puts a letter that does not show (U+2060) in such an item
  before it parses, and takes it out again;
- the source position of `***`, of a soft break and of an empty table cell.

### Test of the page

- `ScrollView` keeps the end in view while it is at the end. A test that reads above must scroll away from the end first
  and must prove it with the same steps on the MarkdownUI text (`readingAbove` runs with both).
- See [`appkit-click-tracking-and-synthetic-events.md`](appkit-click-tracking-and-synthetic-events.md) for a click that
  stops the test runner with exit 0.
- A press on text that is selected already looks at the next event, or takes it out and puts it back. A window of a test
  must do both (`nextEvent` with `dequeue: false`, and `postEvent`), or AppKit waits for ever (`ScriptedWindow`).

## Why it matters

The height of a row decides where the text of the chat is. A height that is some points wrong in each paragraph moves the
chat when a row goes from one view to the other, and a height that comes late can bring back the empty page
([`chat-reply-views-and-message-field.md`](chat-reply-views-and-message-field.md), "The column of the chat is not lazy").

## Reproduction or evidence

- `ChatReplyTextBuilderTests`, "The height is the one of MarkdownUI": 17 texts, two widths, three reading sizes, not more
  than one point of difference.
- `ChatReplyTextShots` makes pictures with MarkdownUI on the left and the new text on the right, and prints times.
- `ChatReplyReplayTests` writes the last nine steps of a session file again, 20 times for each view. With the `VStack`
  each run is correct, for both views. **Limit of this proof:** the replay does not show the empty page of 2026-12-30 any
  more. With a `LazyVStack` and all rows (a local edit, not in Git) the page had a wrong height at one step (1,603 points,
  and about 3,000 at the steps before it), but it always had text. The rule that the column is a `VStack` stays.

- `ChatQuoteTests` runs the whole chat in a window: the bar, the card, the marks, the send, Undo and two boards.

## Verification

```bash
./script/test.sh --filter "ChatReplyText|ChatQuote"
RAFU_CHAT_PICTURES=<folder> ./script/test.sh --filter ChatQuotePictures
RAFU_SELECT_PICTURES=<folder> ./script/test.sh --filter ChatReplyTextShots
RAFU_CHAT_REPLAY=<copy of a session file> ./script/test.sh --filter ChatReplyReplayTests
```

Use a copy of a session file with other letters in its texts, and keep it out of Git.

## Related code, ADRs, and phases

- `Sources/RafuApp/EnsembleChat/Views/ChatReplyTextBuilder.swift`, `ChatReplyTextView.swift`,
  `ChatReplySelectableText.swift`, `ChatReplySelection.swift`, `ChatReplyFloats.swift`;
  `Sources/RafuApp/EnsembleChat/Screen/ChatQuoteViews.swift`, `ChatScreenModel+Quotes.swift`, `ChatQuoteMenu.swift`;
  `Sources/RafuCore/EnsembleChat/ChatReplyTextRun.swift`.
- [`chat-attachments.md`](chat-attachments.md): the quotes in the typed line and their files.
- [`notes-textkit2-live-markdown.md`](notes-textkit2-live-markdown.md): the other TextKit 2 view with Markdown.
- Phase: [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md).
