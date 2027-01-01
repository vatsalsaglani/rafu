# ADR 0088: Nemotron English can hear the user in the engine Speech on this Mac

- **Status:** Accepted (2026-12-31). Reviewed and merged on `main`. Not tried with a real microphone.
- **Date:** 2026-12-31
- **Related:** amends the decision record about a second voice engine with speech on the Mac
  ([ADR 0083](0083-a-second-voice-engine-speech-on-the-mac.md)) and extends the decision record about a natural voice
  for speech on this Mac ([ADR 0086](0086-a-natural-voice-for-speech-on-this-mac.md)): one helper process serves both.
  Facts: [`../references/voice-engine-on-this-mac.md`](../references/voice-engine-on-this-mac.md). Phase:
  [`voice-control.md`](../plans/phases/voice-control.md).

## Context

The user said that the voice engine "Speech on this Mac" misses some sentences. It heard only with Apple speech
recognition. Meetings can already install Nemotron English.

## Decision

1. Settings ▸ Voice ▸ "Recognition" has the choices Automatic, Nemotron English and Apple.
2. Automatic means Nemotron English when it is installed, and Apple until then. (Changed on 2027-01-01: until then it
   meant Apple. The user tested both with a real microphone and found Nemotron better.)
3. Voice and Meetings share one install (626 MB). Meetings does not remove the files while a voice session uses them.
4. One helper process (`RafuMeetingsWorker --mode voice`) serves the voice and the ears, or one of them. If one part
   cannot load, the other goes on. A session starts it at most two times, and the end of the session closes it.
5. The session never waits for Nemotron: Apple hears until it is ready, and the change comes only between utterances.
   With no Apple speech files, the session waits for Nemotron.
6. Rafu keeps the sound of the open utterance in memory only (at most 5 minutes). Apple gets it from the first frame
   when the helper ends, gives no final text in 1 s, has no free recognizer, or finds no word.

## Alternatives considered

- Nemotron as the standard now: there is no proof with a real voice.
- Nemotron and Apple at the same time for each utterance: twice the work.
- A second helper process for the ears: more memory.

## Consequences

- Nemotron streaming gives text only for full 1,120 ms chunks, so its text is about one second late. Only the loudness
  of the sound ends a turn.
- Nemotron alone can give no text for a short word, for example "No". The Apple fallback covers this. Without Apple
  speech files a short "No" is lost.
- All measurements use made speech (in the reference note).

## What is not tested

A real microphone, a second window, and VoiceOver.

## Amendment, 2027-01-01: a second look by Apple speech

Nemotron stays the ears, and Apple speech now hears the same sound again for each utterance with 800 ms or less of
loud sound and for each spoken yes. With made voices the two together had 23 of 24 short phrases right, against 19
with Nemotron alone. If the texts differ, the text model gets a note and asks first. A Confirm card takes one no from
one recognition; a yes needs both, except in a session with Apple speech alone.

## Revisit trigger

A streaming recognition that hears short commands better than Nemotron in the same test. The comparison of 2027-01-01
(made voices, 156 clips) found none: Parakeet Ultra hears a whole command better, but gives its text only at the end.
