# 0067. Rafu saves pasted chat pictures in its app data and types file paths

- Status: Accepted (2026-12-26; built on `main`; hand tests in the running app are open). The coordinator chose the
  private folder under the user's general go-ahead for this work, and told the user before the build.
- Reference: [`../references/chat-attachments.md`](../references/chat-attachments.md).
- Phase: [`../plans/phases/ensemble-chat.md`](../plans/phases/ensemble-chat.md).
- Code: `Sources/RafuCore/Attachments/RafuAttachmentStore.swift`,
  `Sources/RafuCore/EnsembleChat/ChatAttachmentLine.swift` and `ChatAttachmentRef.swift`,
  `Sources/RafuApp/EnsembleChat/Screen/ChatAttachmentFiles.swift` and `ChatAttachmentIntake.swift`,
  `Sources/RafuApp/EnsembleChat/Messaging/ChatMessageSender.swift`.

## Context

The user wants to add pictures and other files to a message in Ensemble Chat, several at once, by paste or drop.
Rafu sends a message to an agent as one line that it types into the agent's terminal. That line can have at most
4,096 bytes. It cannot carry the bytes of a file.

A dropped file has a path. A pasted picture can have no file, so Rafu must save it first. The four programs
(Claude Code, Codex, Antigravity, Grok Build) read a file from a path that is outside the workspace.

## Decision

- A message names its files by path: `<text> Read these files first: "<path>", "<path>"`.
- A dropped or chosen file stays where it is. Rafu does not copy it.
- A pasted picture that has no file is saved as PNG in `Application Support/<app>/Attachments`. `<app>` is the
  folder of the running app copy, so the release app and Rafu Lightning have different folders.
- The folder has mode 0700 and each file mode 0600. A file name has a date and a random part, and no word of the
  user.
- Limits: 25 MiB for each picture, 500 MiB and 500 files in total, 30 days.
- Rafu refuses a path that has a quotation mark, a backslash, a control character or a line break. It does not
  change or escape a path.
- One message has at most 10 files. A line that is too long types nothing, and the message field keeps the text and
  the files.
- One store type (`RafuAttachmentStore`) takes a folder and a policy as values, so that another feature can use it
  with its own folder and limits.

## Alternatives considered

- **The project folder** (`.rafu/`). The user accepted this for pictures in NOTES (`.rafu/ensemble-assets`, see
  [`../plans/phases/look-and-feel.md`](../plans/phases/look-and-feel.md)). Its good side is that an agent reads the
  folder of its own workspace. Its bad side for chat is a change in the user's project tree and in Git. The live
  test with the private folder showed that each of the four programs reads a picture there, so chat uses the private
  folder.
- **Copy each dropped file into the store.** Not used. It doubles large files, needs a size limit, and the agent
  would read an old copy of a file that changes.
- **Send the bytes through the message bridge or in the typed line.** Not used. The typed line has a small limit.
- **Change or escape an unsafe path.** Not used. An agent can read an escape in a wrong way.
- **Split a long message into two lines.** Not used. The agent would get two turns.

## Consequences

- A paste of a picture makes no Git change and no file in the user's project.
- The store can remove a picture that an older message names: after 30 days, or when the folder is full. The chat
  then shows "File not found", and an agent that reads the old conversation again cannot open the file.
- The store does not remove a picture that the message field has, or that a held message names.
- The sweep for old pictures runs at the first use of Chat in a run of Rafu and at each save. It does not run at app
  start. A user who does not open Chat again keeps the old pictures on disk.
- A program can ask its own permission question for a file outside the workspace. The live tests did not watch for
  such a question.

## Privacy

- A pasted picture stays on disk on this Mac, private to the user's account, until the store removes it.
- The agent reads the named files. Their content then goes to the provider of that agent, the same as for any file
  that the agent reads. Rafu names only files that the user added.
- The paths are in the typed line, so the program records them in its own session file.
- Errors of the store and the short descriptions of attachment values have no path and no file name. The words that
  the user sees can have a file name, so they must not go to a log.

## Amendment 2026-12-30: tags in the message

The first point of the decision changes. Each file has a tag, `[Image 1]` or `[File 1]`, in the message text, and the
line is `<text> Read these files first: [Image 1] "<path>"`. A number never changes and is not used again in the same
message. Rafu still reads the old form. The new form is not proven with the four programs.

## Revisit trigger

A program that cannot read the private folder without a permission question that the user does not accept, or a
remote workspace (a path on this Mac has no meaning there).
