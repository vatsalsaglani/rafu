# ADR 0084: An agent corrects its own view that Rafu cannot draw

- **Status:** Accepted (2026-12-31). The full loop is proved in the running app with Codex only.
- **Date:** 2026-12-31
- **Related:** the decision record about views in chat replies ([0079](0079-views-in-chat-replies.md)),
  [`../references/chat-view-self-correction.md`](../references/chat-view-self-correction.md),
  [`../references/agent-hooks-and-now-playing.md`](../references/agent-hooks-and-now-playing.md),
  [Ensemble Chat](../plans/phases/ensemble-chat.md).

## Context

A `rafu` view block of a reply can have a fault that Rafu cannot repair. The user then sees the source text, and the
agent does not know it. The user wants the agent to correct the view, with no additional message in the chat.

## Decision

1. At `Stop`, the hook helper reads the last reply with the Rafu view parser. If a block cannot be drawn, it asks the
   agent one time, in the same turn, to write only the corrected blocks. The programs are Claude Code, Codex and Grok
   Build.
2. Claude Code gets the note as `hookSpecificOutput.additionalContext`, which its terminal shows as a quiet line. Codex
   and Grok Build get `{"decision":"block","reason":…}`.
3. The chat puts the new block in the place of the broken block. It reads this from the session file only, so an old
   conversation reads the same after a restart.
4. The button "Ask to fix" at a broken block types the same note. Antigravity has only this button, because the input of
   its `Stop` hook has no reply text.
5. The switch "Let the agent correct a view" (Settings ▸ Ensemble ▸ Views in replies) is on as the standard.

Hand check of the user in Rafu Lightning, 2027-01-01, with a block that was wrong on purpose: the agents corrected their
own view, also Grok Build; Antigravity did not, as planned, and "Ask to fix" worked there.

## Safety rules

- Only a terminal of this app: the canvas token is present, and the canvas socket is in the folder of this app. Rafu and
  Rafu Lightning thus do not both answer.
- `stop_hook_active` must be exactly `false`. A program that does not send it gets no note. This is the loop guard.
- Not for a subagent (`agent_id` or `subagentType` in the input).
- For Grok Build, only at the end of a turn.
- The helper gives up after 600 ms, so the end of a turn does not wait.
- The switch: the app writes one empty file while the switch and "Views in replies" are on. With no file, the helper
  does nothing. Hidden Rafu runs (`RAFU_AGENT_EVENTS_IGNORE=1`) get no note.
- The note has no text of the agent. It has block numbers, line numbers and fixed words of Rafu. It is at most
  1,024 bytes.
- No note for too many views in one reply, or for a block with no end line that has other text after an empty line.
- For Grok Build, a waiting Ensemble message goes first and alone. The helper does not look for a broken view in that
  run.

## Alternatives considered

- **A silent hint in the next user turn.** Not used now: the broken block stays for one turn, or for all time.
- **A check tool that the agent calls before its reply.** Not used now: one tool call for each view, also when the view
  is good, and an agent can skip it.
- **A Rafu message over the Ensemble channel.** Rejected: a new turn with a visible message, and it needs a link.
- **A repair by a local model.** Rejected: more tokens, and it guesses the meaning.

## Consequences

- An accepted `Stop` hook entry has a new behaviour, and no hook file changes. Before this record the helper printed
  nothing at `Stop` for Claude Code and Codex.
- A broken view costs one more model step.
- Code that reads `Stop` as the end of a turn must look at `continuesTurn`.
- A user text that has the first and the last sentence of the note is read as the note. The chat hides it.
- Only the last text of a turn is checked. The button covers an earlier broken block.

## Not proved

- The full loop in the running app with Claude Code. With Codex 0.180.0 it passed on 2026-12-31 (1.9 s, real model).
- Grok Build, version 2.0.31: that it sends `stop_hook_active: false` at the first `Stop`, and the form of the note in
  its session file. **If the live check of Grok Build fails, remove it from the automatic check.**

## Revisit trigger

A program changes how it records a hook note, or counts show many broken blocks that this does not reach.
