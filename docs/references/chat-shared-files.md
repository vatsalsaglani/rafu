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

**Still open:** Quick Look; and adding a shared file to the board. Sounds and videos are in the next section.

## Sounds and videos (2026-12-31)

An agent shares them with the `show` block. The rules for the user are in the decision record about Chat playing a
local sound or video ([ADR 0087](../decisions/0087-chat-plays-a-local-sound-or-video.md)). Merged on `main`.

### The open descriptor

- The player reads the file that Rafu examined: `AVURLAsset` of `/dev/fd/<n>`.
- AVFoundation can open that name again later. So the descriptor (`ChatMediaSource.Held`) must live as long as the
  player item. It closes only after `replaceCurrentItem(with: nil)`. Else the number can name another file.
- `Held` is `@unchecked Sendable` with a stated reason.
- A small app with the signature and entitlements of Rafu proved this for WAV, MP3, M4A, FLAC, MP4 and MOV
  (2026-12-31, macOS 27.3, Xcode 27.3).

### Player, caches and layout

- One sound or video plays in the whole app (`ChatMediaPlayback`).
- The position (20 times a second) is separate from "what plays", so that only the wave, the small player and the
  panel redraw.
- There are two caches. The last answer for a path is read at once. The real cache has the file stamp in its key. A
  changed file loses its kept position.
- For a file longer than 600 s, the waveform samples 72 windows, not each sample.
- The heights of all rows are known before the file is read, so the chat does not jump. A narrow row is 50 pt, a wide
  row is 40 pt.

### Text from a file name or a caption

- "Answer with this" (or the key A) writes `Number 3 (cedar.wav)` in the message field and sends nothing. When the
  name holds an `@name`, an `@` path or a control character, the text is only `Number 3`, because an agent chose the
  name.
- A caption divides at its first comma: "Cedar, low" gives the name "Cedar" and the note "low".

### Tests and open points

- Tests use an engine double. No test plays sound.
- A test that counts all open descriptors of the process fails in a parallel run. Examine the one descriptor.
- **Not tested:** real sound and video in the running app, VoiceOver, a second window, a real external volume, iCloud
  files and macOS 15.
- **Open:** a Markdown picture link to a video still shows "Picture: tour.mp4".

## Files beside the chat (2026-12-31)

A click on a file in Ensemble Chat (a link in a reply, or a file row of a view) opens it in one tab beside the chat,
in its own format. A file of the "Shared Files" tab that is not a picture draws with the same view. Code:
`Sources/RafuApp/EnsembleChat/Files/`, `Views/ChatFileOpening.swift`, `Panel/ChatSharedHold.swift`,
`Panel/ChatSharedViewer.swift`, `Sources/RafuCore/EnsembleChat/LiveFeed/ChatFileChanges.swift`.

### Formats and limits

The name decides the format, before a read (`ChatFileFormat`).

| File | What shows | Limit |
|---|---|---|
| Markdown | Drawn, or its text | Drawn: first 256 KB. Text: first 2 MB |
| CSV, TSV | Table, or its text | First 500 rows, 40 columns, 500 characters for each value, from the first 2 MB |
| PDF | Pages, read only | 25 MB |
| Picture | Picture with zoom | 25 MB |
| HTML | Its text, with "Open in Browser" | First 2 MB |
| Other text | Text with the colours and line numbers of the editor | First 2 MB |

- A file with a zero byte is not text, and shows as "other". UTF-16 text is such a file. SVG shows as text.
- "Open in Browser" examines the file again and gives it to the default browser only. The scripts of the page can run
  there.
- PDFKit gets the examined bytes, never a path. Only a web link of a PDF opens; a link to another file does nothing.

### Which file may open

The same place rules as for pictures (sections 2 and 3), before each read. Two places count **for pictures only**: a
folder that the user allowed, and the folder of the conversation. So another file outside the project (in the home
folder or on another disk) needs one click, also in an allowed folder. Links are not followed.

### A relative path and Git worktrees (2026-12-31)

`ChatFileFinder` looks only after a click, because a look into a folder can make macOS ask the user. The order:

1. The folder where the agent worked, and its checkout. Claude Code and Codex record the folder in their session
   files. For Antigravity and Grok Build, Rafu uses the folder of the shell.
2. The open folders, and their checkout.
3. The other checkouts of the repository. The file that changed last wins.

- `ChatWorktrees` reads the small files of Git with no process and follows no link. A worktree counts only when its
  `.git` file and the entry of the repository name each other.
- The panel says "In worktree <name>". "Edit" is off for a worktree outside the open folders.
- What the finder finds is no permission. The place rules decide immediately before the read. A worktree in a hidden
  folder outside the project, or in the Library folder, shows only its name.
- `standardizedFileURL` removes `/private` from `/private/tmp` and `/private/var` **only when the file exists**.
  Compare paths with one helper, `ChatFileLink.standard`.
- Tests: `ChatWorktreesTests`, `ChatWorktreeFileTests`. **Not proved:** a click in the running app, and the folder of
  the shell with a real Antigravity or Grok Build agent.

### Behaviour

- From the Ensemble board, a link still opens in the editor.
- A Command-click or Shift-click shows the file in Finder. A click on a folder does this too.
- The editor is one icon away ("Edit"), for a text file of the open folders. With more than one folder, "Edit" goes to the
  line only for the first folder.
- Unsaved text of an open editor wins over the disk.
- Back and Forward keep at most 20 places, with names only and no text. A table does not keep its scroll place on
  Back.
- The view owns the model, so the text is freed when the tab closes.
- A change of the file arrives from kernel file events (`ChatFileChanges`, on the file and its folder). There is no
  polling.

### Facts for later work

- A `PDFView` must not be its own delegate. It then calls itself without end and the process crashes with signal 11.
  `ChatFilePDFLinks` is a separate object.
- A scroll view with a line-number ruler has a clip origin x that is not 0. Keep `contentView.bounds.minX` when you
  scroll.
- PDFKit pages stay blank in off-screen pictures.
- A function on an `@Observable` model must read the observed value before an early return, or the view does not
  update (`ChatFilePreviewModel.state(of:)`).
- `./script/test.sh --filter` ends with exit 0 when no test matches. Look for the "Test run with" line.

### Evidence

210 focused tests passed on the joined tree. **Not checked by hand:** a real click, VoiceOver, a second window,
PDFKit's own drawing, and memory.

## Verification

```bash
./script/test.sh --filter "ChatShared"
./script/test.sh --filter "ChatFile"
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
