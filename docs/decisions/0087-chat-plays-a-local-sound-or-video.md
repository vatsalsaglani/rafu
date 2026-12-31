# ADR 0087: Chat plays a local sound or video that an agent shares

- **Status:** Accepted (2026-12-31). Reviewed and merged on `main`. Not yet tried with real sound and video in the
  running app.
- **Date:** 2026-12-31
- **Related:** amends the decision record about Chat showing a local picture that an agent shares
  ([ADR 0082](0082-chat-shows-local-pictures-that-an-agent-shares.md)). Facts:
  [`../references/chat-shared-files.md`](../references/chat-shared-files.md). Phase:
  [`ensemble-chat.md`](../plans/phases/ensemble-chat.md).

## Context

An agent shares files with the `show` block. A shared sound or video must play in the chat, under the same rules for
places as a shared picture.

## Decision

The user approved the list of sounds, the start on a press, the small player, and the folder rule.

1. Sounds are a list in the reply (number, name, waveform, length). A video is a tile with a still picture. A press on
   a video opens the side panel and starts it there.
2. Nothing starts without a press. One sound or video plays in the whole app. It also stops the voice samples of
   Settings. Nothing plays while Rafu Voice is on or a meeting records.
3. When the row of a sound is out of view, a small player shows.
4. A video stops when the file, the tab, the panel, the conversation or the window changes, and when the file is
   written again. It has no Picture in Picture, no Now Playing entry (the file name must not show there) and no full
   screen button.
5. The player reads the file that Rafu examined, through its open descriptor.
6. "Always Show" for a folder counts for pictures, sounds and videos, and for no other file type.
7. "Answer with this" (or the key A) writes, for example, `Number 3 (cedar.wav)` in the message field and sends
   nothing. An agent chose the file name: when it holds an `@name`, an `@` path or a control character, the text is
   only `Number 3`.

## Alternatives considered

- `QLPreviewView`: it has its own controls, and there is no control of one sound at a time.
- A copy of the file in a temporary folder: large, and it is not the examined file.
- A web view: against the rule about web views.

## Consequences

- The descriptor must live as long as the player item. It closes only after `replaceCurrentItem(with: nil)`; else
  its number can name another file.
- A file that changed loses its kept position.
- For a file longer than 600 s, the waveform samples 72 windows, not each sample.

## What is not tested

Real sound and video in the running app, VoiceOver, a second window, a real external volume, iCloud files and
macOS 15.

## Revisit trigger

A hand test that shows a fault, or AVFoundation no longer opens `/dev/fd/<n>`.

## Related paths

`ChatMediaPlayback`, `ChatMediaSource`, `Sources/RafuApp/EnsembleChat/Shared/`.
