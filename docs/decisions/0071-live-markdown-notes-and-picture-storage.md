# ADR 0071: Live Markdown in notes, and where a note's pictures live

- **Status:** Accepted (2026-12-26) on the user's explicit direction. Built in
  Round 3 of the look and feel work, merged on `main` 2026-12-27.
- **Date:** 2026-12-26

## Context

An Ensemble note is shared memory between the user and the agents: agents read
and write it with `note_read`, `note_write` and `note_create`. The user asked
for a note that looks like formatted text while it is edited, and for pictures
in a note. Neither may break the plain-text contract the agents depend on.

## Decision

**A note stays plain Markdown.** The stored text is at most 64 KiB and it never
changes for the look. The signs (`**`, `#`, list markers) hide while the caret
is away from them and come back on the line with the caret, in **one** TextKit 2
text view. The option is `notes.liveMarkdown`, **off by default**.

With the option off, Edit mode shows the source, with two exceptions (2026-12-28,
the user's direction): a picture or its empty frame is drawn below its line, and a
link to an agent or a card (`rafu://node/`) is one pill, because its address tells
the user nothing. A link to a card that is gone shows only its name.

**Pictures are files in the workspace.** A picture goes to
`.rafu/ensemble-assets` through `RafuAttachmentStore`
(`Sources/RafuCore/Attachments/RafuAttachmentStore.swift`), which has its own
policy: at most 20 pictures at one time, 500 files and 500 MiB in the folder; a
full folder refuses the new picture instead of deleting an old one. The note
itself holds only the short path, so the text an agent reads stays small and
readable.

**Clean-up is narrow.** It removes only files that Rafu made in this run and
that no open board, no saved board and no Undo step still uses. When a board
cannot be read, it removes nothing. Consent for a picture that comes from
outside the workspace stays as it is.

**The icon and the cover** (added 2026-12-28, on the user's explicit direction).

- An emoji icon is the emoji at the start of the note's title, so it is in the
  Markdown and an agent can set it. A symbol icon is an SF Symbol name in
  `CanvasCard.noteIcon`. When a note has both, the emoji wins. A symbol that this
  macOS does not have shows nothing.
- A cover is `CanvasCard.noteCover`: the name of one of the 12 drawn covers, or
  `file:` and a path in the workspace. A value that Rafu does not know, or a path
  that leaves the workspace, shows no cover. Both fields are optional, so an older
  file opens, and an older Rafu ignores a value that it does not know.
- A cover picture follows the rules above for a picture: the same folder, the same
  limits and the same consent. The clean-up reads the covers of the boards and of
  the Undo steps as well as the texts.
- Each choice is one Undo step of the note and of the board.
- An agent cannot set a symbol or a cover in this version.

**An agent's change to a note the user has open.**

- An addition goes in and is marked as new.
- A replacement is one Undo step and shows a diff.
- While the user edits, a replacement waits for the user's "Keep mine" or "Apply".
  After 5 s the agent gets `pending_approval` with a `request_id`, so it can ask
  `action_status` later instead of blocking.

## Alternatives considered

- **A block database** (each paragraph a record). Rejected: an agent could no
  longer read or write the note as one plain text.
- **A web view for the formatted look.** Rejected: it breaks the "no web view
  per document" product rule and the native Markdown boundary.
- **Pictures in private app storage.** Rejected: the user and the agents could
  not see or use them from the workspace, and a saved board would point at a
  path outside the repository.

## Consequences

- Live Markdown is off by default, so a user who changes nothing keeps the plain
  text view.
- A full `.rafu/ensemble-assets` folder is a refusal the user sees, not a silent
  deletion.
- The 5 s wait means an agent can hold a `request_id` for a change that the user
  never answers.

## Related

- Reference:
  [`notes-textkit2-live-markdown.md`](../references/notes-textkit2-live-markdown.md)
- Phase: [`look-and-feel.md`](../plans/phases/look-and-feel.md)
- Code: `Sources/RafuApp/Canvas/Notes/`,
  `Sources/RafuCore/Attachments/RafuAttachmentStore.swift`
