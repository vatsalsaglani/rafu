# Images, files and quotes in Ensemble Chat

- Applies to: the composer of Ensemble Chat, the typed line, the store for pasted pictures and long quotes, and the
  pictures in the timeline.
- Last verified: 2026-12-26, live tests in visible terminals with Claude Code 2.1.358, Codex 0.180.0,
  Antigravity 1.6.x and Grok Build 2.0.25; unit tests in both test modes. Swift 6.2 language mode. Checked on macOS 27.3, Xcode 27.3 (Swift 6.4.4), Claude Code 2.1.358, Codex 0.180.0, Antigravity 1.6.4, Grok Build 2.0.25.
- Decision record: Rafu saves pasted chat pictures in its app data and types file paths
  ([ADR 0067](../decisions/0067-chat-pictures-in-app-data-and-typed-paths.md)).

## Rule or observed behavior

### The typed line

`<text> Read these files first: [Image 1] "<path>", [File 1] "<path>"`

- Changed 2026-12-30: each file has a tag, `[Image 1]` or `[File 1]`, in the text of the user and before its path.
  The older form `"<path>", "<path>"` still parses. `ChatMessageSender.programsWithoutTags` (empty now) gives one
  program the old form, with "the first file" for a tag. The new form is **not proven with the four programs**;
  the live tests below used the old form.
- A number never changes and is not used again in the same message (`ChatMessageFiles`).
- At most 10 files and 4,096 bytes. A longer line types nothing; the text and the files stay, the Send button is
  off, and the reason gives the number of bytes.
- `ChatAttachmentLine.make` builds the line and `parse` reads it back. `parse` takes the last marker that fits. In
  any doubt the chat shows the line as it is.
- Refused paths: not absolute, longer than 1,024 bytes, or with a quotation mark, a backslash, a control character
  or a line break. A folder, a missing or unreadable file and a thing that is not a regular file are also refused.
  A symbolic link to a file keeps the path that the user gave.
- A file above 10 MiB gets a warning on its chip. Rafu does not copy it, so there is no size limit.

### Quotes in the typed line

`[Quote 1: "A difference of one is a warning."] This must stop the run.`
`[Quote 2: file "<path>"] Write this again.`

- The user sees `[Quote 1]` in the message field; `ChatQuoteLine` puts the text in the place of the first tag. A quote
  is one line of plain text: `"` becomes `'`, and line breaks become spaces.
- Order: quotes, then the frame, then the files. The chat reads the line in the other order. In any doubt it shows the
  line as it is.
- A quote goes as a file when its plain text is longer than 600 bytes, or when it has an `@` with a letter after it (a
  program opens its list of files for that). When the whole line is above 4,096 bytes, the longest quote goes as a file
  until the line fits. The send waits for the save. When a save fails, the quote is not in the message, and the user
  reads why.
- A held message keeps its quotes, and the queue keeps their files from the sweep. Put back gives the text and the
  quotes back, and the marks too while the reply is the same.
- The voice does not send a message with quotes, as with files. The user sends it.
- No log has the text of a quote.

### Paste and drop

- File URLs win, also over the names that Finder adds as text.
- Picture data with no real text is saved as a picture. All other pastes are a normal text paste.
- The paperclip button opens a file panel. This is the keyboard path.

### The store

- `Application Support/<app>/Attachments`. A process with no app bundle (a test) gets a temporary folder.
- Folder 0700, file 0600. Name: `pasted-<date>-<time>-<8 hex>.png`, or `quote-<date>-<time>-<8 hex>.md` for a quote.
  Quotes have the same limits and the same sweep as pictures.
- A file is written under a temporary name and then renamed with `RENAME_EXCL`, so it appears whole and never
  replaces a file. The folder is opened with `O_NOFOLLOW` and must belong to the current user.
- The store counts and removes only files with its own form of name.
- Limits: 25 MiB for each picture as PNG, 500 MiB and 500 files, 30 days. When it is full the oldest go first.
  It keeps the files of the message field and of held messages.
- The sweep runs one time for each run of Rafu, when a chat composer first shows, and at each save.
- The app checks the picture before the save (PNG conversion, at most 40 megapixels). The store does not decode.

### SwiftUI's text field does not report a paste of a file or a picture

In a small test program, SwiftUI's `TextField` did not report a paste of a file or a picture: its field editor takes
the paste, and `onPasteCommand` is not called. The window of that test program was not the active one, so this is not
proven for an active window.

The message field is a native `NSTextField` with its own `NSTextView` field editor (`ChatMessageField.swift`). The
editor:

- overrides `paste(_:)`, which is in the responder chain, so Command-V and Edit > Paste both use it;
- turns Paste on in the menu for a picture (`validateMenuItem`, `validateUserInterfaceItem`), because a plain text
  field turns it off;
- takes a file drop itself. It is the deepest view that accepts a file, so the drop target of the composer does not
  get a file that is over the field;
- does not take over a paste while marked text (an input method) is open.

### Thumbnails

ImageIO makes a small picture off the main actor, without a full decode. The cache has 64 entries, in memory only. A
picture above 25 MiB or 40 megapixels shows an icon. A missing file shows "File not found".

## Why it matters

The line is the only thing that the agent and the session file have. The chat finds a sent message and its files
again from that line, also after a restart. A path with a quotation mark could end the path early or add words of its
own to the line.

## Reproduction or evidence

The coordinator typed the lines into visible terminals. These tests did not use the chat composer.

- Test 1: a PNG in the private folder of Rafu Lightning and a PDF in another folder outside the workspace, paths
  with spaces, one line. All four programs read the picture and answered with its text. Claude Code, Antigravity and
  Grok Build read the PDF directly. Codex read the picture with `view_image` and the PDF with a shell command
  (`pdftotext` was not installed; its answer was still correct).
- Test 2: eight files in one line of 513 bytes (txt, csv, json, a Markdown file with brackets in its name, swift,
  an HTML file with `&` in its name, pdf, png). All four read all eight and answered in the right order.
- In both tests the recorded user text was identical to the typed line in all four programs. There was no
  `[Image #1]` form. Claude Code records it as a plain string; the others in their usual wrappers.
- Quotes, 2026-12-31: two lines in visible terminals of Claude Code, Codex 0.180.0, Antigravity and Grok Build. One had
  two quotes in the line (with `'`, `[`, `]`, `#`, `\` and a start of `/clear`), the other a quote as a file in the
  private folder, with a space in its path. Each program recorded the line with no change, ran no command, read the file
  and gave the right answer. Not tested: a permission question of a program with stricter settings.
- Nobody watched for a permission question, so these tests do not prove that none shows.
- Codex can cite an attached file inside a reply line:
  `:codex-file-citation{path="…" purpose="source"}`. The chat shows the file name in place of it, and leaves code
  blocks and backtick text alone.

## Verification

- `swift test --filter RafuAttachmentStoreTests`, `--filter ChatAttachment`, `--filter ChatMessagingTests` and
  `--filter ChatQuote`.
- By hand (open): a real paste (Command-V and Edit > Paste), a drop from Finder, a send to a running and to a
  stopped agent, a second window, VoiceOver, an input method, and macOS 15.

## Related code, ADRs, and phases

- `Sources/RafuCore/Attachments/RafuAttachmentStore.swift`,
  `Sources/RafuCore/EnsembleChat/ChatAttachmentLine.swift`, `ChatAttachmentRef.swift`, `ChatQuoteLine.swift`,
  `ChatMessageQuotes.swift`,
  `Sources/RafuApp/EnsembleChat/Screen/`, `Sources/RafuApp/EnsembleChat/Messaging/`.
- [Markdown image paste](markdown-image-paste.md): the paste policy, the PNG check and the size limits that chat
  uses again.
- [Ensemble Chat phase](../plans/phases/ensemble-chat.md).
