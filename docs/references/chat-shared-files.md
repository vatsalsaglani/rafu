# Shared pictures and files in Ensemble Chat

- Applies to: `Sources/RafuCore/EnsembleChat/ChatSharedFile*.swift`,
  `Sources/RafuCore/EnsembleChat/LiveFeed/ClaudeSharedFiles.swift`,
  `Sources/RafuApp/EnsembleChat/Shared/`, `Sources/RafuApp/EnsembleChat/Panel/ChatShared*.swift`,
  `Sources/RafuApp/Settings/SharedPictureFoldersSettingsSection.swift`.
- Last verified: macOS 27.3, Claude Code 2.1.358, 2026-12-30, on `main` at commit `a2ab265b`.

## Rule or observed behaviour

### 1. The record of Claude Code's `SendUserFile`

124 calls were examined on 2026-12-30 (Claude Code 2.1.358).

- The call has the input `{files: [path], caption, status, display}`.
- The result has `toolUseResult` = `{caption, display, attachments: [{path, isImage, media_type,
  size, image_width, image_height, content_sha256, …}]}`.
- **About half of the results have no `toolUseResult`.** Then only the paths of the call are known:
  no size, no pixel size, no checksum.
- Every one of the 124 calls shared a PNG picture. A file that is not a picture and a call that
  failed were **not** seen; the code paths for them use invented data, so they are unverified.

Because the recorded size is often absent, every part of the feature must work with a file whose
pixel size is unknown.

### 2. The rule for places lives in one pure type, with no file access

`ChatSharedFilePlace` and `ChatSharedFilePlaces` (RafuCore) decide the place from the **text of the
path alone**. This is deliberate: a look at a file in Documents can itself make macOS ask the user
for permission, so no check may touch the disk before the rule says it may.

- `atOnce`: `project`, `attachments`, `temporary`, `conversation` (pictures only, see section 7), `allowed`.
- `afterClick`: `home`, `disk`.
- `nameOnly`: `hidden`, `library`, `other`, `remote`.
- A project that has the home folder inside it is dropped from the project list, because it would
  also open `~/.ssh`.
- `/tmp` and `/var` are made canonical to `/private/…`, and a path with `.`, `..`, an empty part, a
  double slash or a trailing slash is `other`.
- Paths are split at the **byte** `/`. As a `Character`, a `/` with a combining mark behind it is
  not a `/`, and a folder name could hide inside another part.

### 3. The safe read

`ChatSharedFileAccess.open` is the only way to bytes.

- It opens the **root** of the place as a directory descriptor, then opens the rest with
  `openat(root, relativePath, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)`.
  `O_NOFOLLOW_ANY` refuses a symbolic link in **any** part of the path in one step, so nobody can
  change a folder into a link in between. `ELOOP` becomes the refusal `link`.
- `O_NONBLOCK` is there so that a named pipe cannot hold the thread.
- `fstat` runs on the **same descriptor**: the size and the bytes come from the same open file, and
  the file must be `S_IFREG`.
- In a temporary folder the file must belong to the user (`st_uid == getuid()`), else `notYours`.
- The rule and the file are examined immediately before each read; there is no stored permission.
- A decode only accepts ten picture types (PNG, JPEG, HEIC, HEIF, AVIF, AVIS, GIF, WebP, TIFF, BMP).
  SVG, PDF and each other kind never decode, also with the name of a picture.

### 4. Heights come from the recorded sizes, so a late picture never moves the page

`ChatSharedFileLayout.rows` turns the recorded aspect ratios plus the width into rows. A file with
no recorded size gets the standard shape 4:3. `ChatSharedGridSpace` is a `Layout` that reports that
height in the same layout step, before any picture loads, so the chat does not jump when a picture
arrives. A picture wider than 3:1 gets a row of its own; below 0.5 it shows only its top part, with
a "Tall picture" mark.

### 5. Memory limits

| Limit | Value |
|---|---|
| Bytes of one file | 25 MiB (`MarkdownImagePastePolicy.maximumImageBytes`) |
| Pixels of one picture | 40,000,000 |
| Files of one share | 24; the rest count in `droppedCount` |
| Caption | 500 UTF-8 bytes |
| Tile sizes in the chat | longest side 360, 720 or 1,400 pixels |
| All tiles together | 32 MiB; the oldest tile goes first |
| Side panel | 2,560 x 2,560 pixels; only the one or the two shown pictures are in memory |
| Allowed folders | 20 |

The byte limit for all tiles is deliberate: a count would not bound a very wide picture.

### 6. Only a click of the user can add a folder

`ChatSharedFolderList.allowByClick(_:)` is the one way in. `ChatSharedPolicyTests` reads the sources
and fails when any file other than the two views with the button calls it, so no tool, agent or
voice call can add a folder. The list is in `ensembleChat.sharedFolders`; Settings ▸ Ensemble ▸
Pictures in Chat only shows and removes. "Show" for one file is memory only, for one conversation.

### 7. Pictures in the text of a reply (all four programs)

`ChatReplyPictures` (RafuCore) finds Markdown pictures with a local address: `file://`, an absolute path, `~/`, or a
path relative to the primary workspace folder. It marks each one and lets the Markdown parser say if it is code. It then
replaces it with an address of the private scheme `rafu-shared:`, which `ChatReplyImageProvider` draws with the tiles of
section 4. Pictures that follow each other are one group.

- **Seen in real sessions of 2026-12-30:** Antigravity saves its pictures in
  `~/.gemini/antigravity-cli/brain/<conversation id>/` and writes both `file://` addresses and plain absolute paths. The
  place `conversation` is that folder. The ID comes from the session of the reply, never from the path, and must be a UUID.
  The root of this place opens with `O_NOFOLLOW_ANY` too, because the agent can write there.
- Codex and Grok Build wrote no local Markdown picture in the records of the last 30 days, so no folder is known for them.
- **Sizes.** Text has no recorded size. The reader takes it from the first 256 KiB through the same safe open, off the
  main actor, before the reply shows. It skips a file that is only in iCloud and an allowed folder on another disk. When a
  reply grows, its pictures keep the size of the first read, so no height changes.
- The kind `show` of the `rafu` block makes the same value. `~` on exactly two pictures is a pair and opens in Compare.
- A web address still loads nothing.

## Differences from the prototype

The prototype is `docs/plans/look-and-feel/shared-files/`.

- The slider between two pictures is only in the side panel. In the chat the comparable pair shows as
  two tiles.
- No Quick Look yet.
- No "Switch" form. The panel has "Slider" and "Two Pictures".
- A tile is labelled with the file name, not with a made name.
- In a narrow chat the cards for files that are not pictures fall back to one column.

## Where the code and the decision record disagree

The decision record about Chat showing a local picture that an agent shares (ADR 0082) is wider than
the code in two places. The record now carries the code's rules:

1. The record said only the home folder itself, `~/Library` and a disk as a whole cannot be allowed.
   `ChatSharedFolders.canAllow` also refuses a hidden folder and Desktop, Documents and Downloads as
   a whole.
2. The record said SVG and HTML are never drawn. The decoder works from an allow-list of ten picture
   types, so every other kind is refused too.

## Why it matters

A shared file is the one place where Rafu reads bytes that an agent named. The rule-before-read
order and `O_NOFOLLOW_ANY` are what keep an agent from naming a path that points somewhere else by
the time Rafu opens it, and the path-text-only rule is what keeps a permission question from
appearing without a user act.

## Reproduction or evidence

- The `SendUserFile` record above comes from 124 calls in the user's own Claude Code sessions, read
  on 2026-12-30.
- Test suites: `Tests/RafuAppTests/EnsembleChat/Shared/ChatSharedPolicyTests.swift` and the chat
  shared-file suites beside it.

**Not checked yet:** the real app with a real conversation, VoiceOver, a trackpad pinch on the
panel, a second window, and an SSH workspace.

**Still open:** Quick Look; previews of PDF, CSV, Markdown, source and video; and adding a shared file to the board.

## Verification

```bash
./script/test.sh --filter "ChatShared"
./script/test.sh                 # parallel
./script/test.sh --no-parallel   # serial, the CI gate
```

## Related code, ADRs, and phases

- Decision: the record about Chat showing a local picture that an agent shares
  ([ADR 0082](../decisions/0082-chat-shows-local-pictures-that-an-agent-shares.md)); it narrows the
  record about rich views in chat replies made with a tool
  ([ADR 0080](../decisions/0080-rich-views-in-chat-replies-made-with-a-tool.md)).
- Notes: [`chat-attachments.md`](chat-attachments.md) (pictures the user sends),
  [`remote-image-consent-and-trust.md`](remote-image-consent-and-trust.md) (why a remote picture is
  different), [`chat-reply-views-and-message-field.md`](chat-reply-views-and-message-field.md).
- Phase: [`ensemble-chat.md`](../plans/phases/ensemble-chat.md).
