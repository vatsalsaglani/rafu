# ADR 0085: Chat replies are read-only TextKit 2 text, and a quote is typed in the line as a tag with its text

- **Status:** Accepted (2026-12-31). On `main`: the text view is the standard in the chat, with the selection bar, the
  comment card under the text, the quote rows and the marks. Not yet used by hand in the running app. The board keeps
  the text of MarkdownUI. A drawn view (test result, steps, files and the others) has its own
  quote icon, also for one row; a drag that selects text through a view is not built.
- **Date:** 2026-12-31
- **Related:** [`../references/chat-reply-selectable-text.md`](../references/chat-reply-selectable-text.md),
  [`../references/chat-attachments.md`](../references/chat-attachments.md),
  [Ensemble Chat](../plans/phases/ensemble-chat.md).

## Context

MarkdownUI makes one SwiftUI `Text` for each block, so a selection stays in one block, and SwiftUI gives the app no
selection range. The user wants to select across paragraphs and then add the text to the chat, comment on it or ask
about it.

## Decision

1. A read-only TextKit 2 `NSTextView` draws each run of text of a reply. A run is the text between two things that are
   not text (a view, a file row, a picture row, a table). No web view.
2. A selection is in one run. The replies above the message field of the board stay MarkdownUI.
3. A quote is one tag in the message field, for example `[Quote 1]`. In the typed line the tag has the text of the
   quote: `[Quote 1: "the selected words"] my comment`.
4. The actions only write a draft. The user always sends.
5. A drawn view is not text, so it is quoted as a whole or by one row, with an icon in its head and at the end of the
   row. The quote holds the plain text of the view or of the row, by the same rules of the typed line.

### Rules of the typed line

- The message is one line, at most 4,096 bytes.
- In a quote, line breaks and control characters become one space, a double quote becomes a single quote, and format
  characters are removed (the joiner of an emoji stays).
- A quote goes in the line when it is at most 600 bytes, has no `@` before a letter, a digit, `/` or `.`, and the line
  stays in its limit. Other quotes go to a Markdown file in the private attachment folder of Rafu (30 days), and the
  tag names the file: `[Quote 1: file "<path>"]`.
- Each quote is written one time. The quote part comes before the frame part and before `Read these files first:`.
- The line never starts with text of the agent, so a quote cannot be a command of the program.
- In doubt, the chat shows the line as it is.

## Alternatives considered

- **(a) One read-only TextKit 2 text view for each run of text.** Chosen: a free selection with an exact range.
- **(b) One text view for the whole reply, with views and pictures as attachments.** Rejected: their late height
  changes would change the text layout and the row height, which is the class of fault of the empty chat page.
- **(c) MarkdownUI with a selection of whole blocks by a drag.** Rejected: a half sentence cannot be selected.
- **(d) SwiftUI of macOS 27.** Not possible: in SDK 27.3 no API gives the range of a selected `Text`, and no container
  selects across more than one `Text`.

## Consequences

- Rafu has a second way to draw Markdown beside the MarkdownUI boundary. The look can differ a little, and a long code
  line wraps.
- A selection stops at a table, a picture row, a view or a diagram. For a view, the quote icon takes its place.
- Control-Command-E and the arrow keys go only through text; the quote icon of a view is a button that Tab reaches.

## Evidence for the typed line

Live test on 2026-12-31 with Claude Code (Haiku), Codex 0.180.0, Antigravity and Grok Build, in visible terminals with
real models. One line had two quotes in the line, with `'`, `[`, `]`, `#`, `\` and a quote that starts with `/clear`.
The other had one quote as a file with a space in its path. Each program recorded the line with no change (Antigravity
puts it in `<USER_REQUEST>`), ran no command, read the file and gave the right answer. Not tested: a permission question
of a program with stricter settings.

## Revisit trigger

A program changes a typed line, or SwiftUI gives a selection range for `Text`.
