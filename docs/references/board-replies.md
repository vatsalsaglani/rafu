# Replies on the board: limits of the data and of the drawing

- Applies to: `Sources/RafuApp/Canvas/Replies/`, replies in Chat, and views that
  draw cards, shadows, Markdown or off-screen pictures.
- Last verified: 2026-12-29, read in the code on `main` at `228ca8e7`, and items 11
  to 13 with tests. The drawing observations were made on macOS 27.3.

## Rule or observed behavior

**The conversation data.**

1. No supported agent program records partial reply text (`ChatEvent.Kind.agentReply`).
   A reply thus appears one block at a time. Do not simulate a stream.
2. The session file does not name who wrote a prompt. Rafu records the author
   when it types the line (`ChatPendingMessage.author`), also when an agent tool
   starts a terminal with a task or sends text or a command. A prompt that Rafu
   did not record counts as one of the user. The fixed lines of Rafu itself are
   left out.
3. In a full command, `CanvasAgentLaunch.prompt(inCommand:)` finds the task only
   when it is certain. For a positional task (Claude Code, Codex, Grok Build) it
   records nothing for a one-word task, for a task that is not the last argument,
   or for a last argument that can be the value of an option. For Antigravity it
   reads the argument after `-i` or `--prompt-interactive`. A task that is not
   recorded thus looks like a prompt of the user.
4. Grok Build records have no times. A reply in what Rafu reads first for a
   session shows only if it follows a prompt that Rafu recorded in that file, and
   that prompt addresses the agent only under the same rule
   (`CanvasReplyReader`). Later lines count as new.

**Drawing and views.**

5. Off-screen pictures of SwiftUI views have no glass or blur, and their shadows
   are upside down (see [`offscreen-view-pictures.md`](offscreen-view-pictures.md)).
6. A `.shadow` on a card whose background is a separate view draws a shadow behind
   each inner view. Put the shadow on the background shape only
   (`whatsNewCard` in `WhatsNewScenes.swift`, `CanvasReplyShadow`).
7. An overlay at the bottom of a card needs a full-size frame on the content
   before it. Without the frame the overlay sits at the bottom of the content.
8. TextKit 2 gives no paragraph space below the last line when no line break
   follows it (item 7 of
   [`notes-textkit2-live-markdown.md`](notes-textkit2-live-markdown.md)).
9. The board removes the view of a card outside the visible area (the board plus
   40 pt, `WorkspaceCanvasView.visibleCards`). A card with the keyboard is not an
   exception, so a board move can take the keyboard focus.

**Requests, messages and the board.**

11. A request in `AgentRequestStore` can be open for some milliseconds only. Example:
    Rafu typed its line for a waiting message, and a second message comes before the
    agent reports its turn. `AntigravityMessageNudge` then opens its notice and closes
    it when the report comes. A new message also gives the open notice a new key. A
    view that shows each request at once makes a flash, and VoiceOver speaks it.
12. `ChatPeerMessageLog` has each message between agents two times, one at each end,
    with one `id`. It has only the messages of this run of Rafu. Use it, and not the
    session files, for "what is new": a file gives two events with other ids, and a
    session that an agent resumes brings the old ones.
13. A read of `CanvasBoardState.viewport` in a tracked block runs that block for each
    step of a move. To look only when the board rests, observe it one time, then
    compare `CanvasBoardState.stamp` with a timer (`CanvasReplyStore.watchBoard`).
    A card that goes out of view can lose the keyboard before the board rests
    (item 9), so keep the last card and look at its place then.

**Known open fault.**

10. The shared Markdown styles for tables, links and code blocks in
    `RafuMarkdownStyling` have no effect by default: `.markdownTheme(.basic)` is
    inside them and replaces them. This holds in Chat and in each other caller.
    Only the replies on the board pass `hasBlockStyles: true`.

## Why it matters

Items 1 to 4 and 11 to 13 set what can show. Items 5 to 10 give wrong pictures or
wrong layout with no compiler warning.

## Reproduction or evidence

The code named above. Items 5 to 7 were seen while the look-and-feel work was
built; this note has no separate test for them. Items 11 to 13:
`CanvasReplyReplayTests` (with the real `AntigravityMessageNudge`) and
`CanvasReplyStoreTests`.

## Verification

```bash
./script/test.sh --filter CanvasReply
```

## Related code, ADRs, and phases

The record about replies on the board (ADR 0075);
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
