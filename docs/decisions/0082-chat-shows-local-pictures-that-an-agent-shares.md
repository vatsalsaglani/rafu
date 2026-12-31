# ADR 0082: Chat shows a local picture that an agent shares

- **Status:** Accepted (2026-12-30, the coordinator for the user, who asked for it). Step one is built (2026-12-30,
  `main` at commit `a2ab265b`). Points 3 and 5 were corrected on the same day to say what the code does.
- **Date:** 2026-12-30
- **Amended by:** the decision record about Chat playing a local sound or video that an agent shares
  ([ADR 0087](0087-chat-plays-a-local-sound-or-video.md), 2026-12-31): sounds and videos play, and an allowed folder
  counts for them too.
- **Related:** narrows point 9 of [0080](0080-rich-views-in-chat-replies-made-with-a-tool.md), and keeps
  [0079](0079-views-in-chat-replies.md); prototype `docs/plans/look-and-feel/shared-files/`;
  [Ensemble Chat](../plans/phases/ensemble-chat.md).

## Context

Claude Code has a tool, `SendUserFile`, that gives files to the user. Rafu's chat showed only a step, so the user saw
none of the pictures. The rule "text of an agent loads no picture" exists because the address of a **remote** picture
can carry text of the conversation to a server. A local file sends nothing. Its risks are different: a macOS
permission question that the user did not cause, a private picture on a shared screen, a disk that does not answer,
and a bad file in a decoder.

## Decision

1. Chat shows pictures that an agent shares with an explicit act: the record of `SendUserFile`, and later one block
   kind that all agents can use. Markdown picture links of an agent still load nothing. No remote picture loads.
2. **Shown at once:** a file in a folder of the open workspace, in Rafu's folder for pasted files, in the temporary
   folders (only when the file belongs to the user), and in a folder that the user allowed.
3. **After a click:** each other visible place in the home folder, and network or external disks. The click offers
   "Show" for this conversation and "Always show from this folder". Settings lists the allowed folders and removes
   them. The home folder itself, `~/Library`, a hidden folder, a disk as a whole, and Desktop, Documents and Downloads
   as a whole cannot be allowed. No agent and no tool can allow a folder.
4. **Name only:** a hidden folder outside the workspace, `~/Library`, each other place, a path through a symbolic
   link, and a remote workspace.
5. The check runs immediately before each read, and Rafu decodes the bytes of the file that it checked. Limits:
   25 MiB, 40,000,000 pixels, 24 files. Only ten picture kinds decode (PNG, JPEG, HEIC, HEIF, AVIF, AVIS, GIF, WebP,
   TIFF, BMP); SVG, HTML, PDF and each other kind are never drawn in the chat, also with the name of a picture.
6. Small pictures stay in memory with a limit by bytes. No path, name or caption goes into a log or a database.
   Only the allowed folders are saved.
7. A click opens one tab, "Shared files", in the side panel. It makes no card on the board.

## Rejected

- **A board card for each shared file:** the board has a limit of 100 cards, and one call has up to 9 pictures.
- **Square tiles:** a picture of 2,500 x 550 shows only its middle.
- **A picture component for rich views:** a JSON spec is too much for a list of paths.
- **Each local path at once:** see the risks above.

## Consequences

- Rafu reads files outside the workspace, but only after a click of the user, or in a folder that the user allowed.
- Codex, Antigravity and Grok Build have no record of a shared file. They get the block in the next step.

## Amendment (2026-12-30): pictures in the text of a reply, and the folder of the conversation

The user asked Antigravity for screenshots in the chat. It saved them in its own folder for the conversation and wrote
normal Markdown pictures with `file://` addresses. Chat showed only their names, because of point 1 (Markdown pictures
load nothing) and point 4 (a hidden folder shows the name only). The user expects to see them. **Built on 2026-12-30.**

1. A Markdown picture with a **local** address in a reply is an explicit act too. Chat shows it in its place in the
   text, with the same place rule, safe read and limits. This replaces the sentence about Markdown picture links in
   point 1. A picture with a web address still loads nothing.
2. New place that shows **at once**: the folder that a program keeps for **this** conversation, for pictures only.
   Known from a real session: `~/.gemini/antigravity-cli/brain/<conversation id>/` of Antigravity. The ID must be the
   ID of the conversation that the reply is in. Each other hidden folder keeps the rule "name only". Another program
   gets such a folder only after a real session shows it.
3. The block kind `show` for all agents is built in the same step, for several pictures with captions and for a pair.

Reason: a local picture sends nothing, and the risks are the same as for `SendUserFile`, whose record an agent can also
write itself. So the path rule gives the protection, not the way in which the agent names the file.

## Amendment (2026-12-31): other file formats show beside the chat

A click on a file in the chat now opens it in one tab beside the chat, in its own format: Markdown, table, PDF,
picture or text. **Built on 2026-12-31.** The place rules and the safe read of this record stay.

1. The sentence in point 5 that SVG, HTML, PDF and each other kind are never drawn now applies to the picture tiles in
   the chat only. A PDF draws beside the chat. SVG shows as text.
2. Rafu never renders an HTML page of an agent. It shows the text, and "Open in Browser" on a press of the user. Reason:
   a rendered page runs scripts and can use the network, and one web view for each document is not permitted.
3. The allowed folders stay for pictures only. Another file outside the project needs one click.

Facts and limits: [`chat-shared-files.md`](../references/chat-shared-files.md).
