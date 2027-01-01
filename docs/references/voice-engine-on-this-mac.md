# Voice engine of this Mac: Apple speech, Apple voice and the text request

- Applies to: the second voice engine (`Sources/RafuApp/Voice/VoiceTextEngine*.swift`,
  `VoiceApple*.swift`, `VoiceSpeechPacer.swift`, `VoiceResponsesClient.swift`,
  and the `VoiceText*` and `VoiceResponses*` files in `Sources/RafuCore/Voice/`).
- Last verified: macOS 27.3, Xcode 27.3 (27C47), 2026-12-31.

## Rule or observed behavior

### `AVSpeechSynthesizer.write`

- It takes one text at a time. A second `write` during the first gives one empty
  buffer and ends. So each text waits for the one before it.
- `stopSpeaking` does not stop a `write`.
- The only end is `didFinish`. A buffer with one frame also comes in the middle
  of a long text, so it is not an end.
- The first text takes about 1.2 s. Later texts take 15 to 45 ms to the first
  sound. So the engine makes one text first and drops it.
- Sound is made about 60 times faster than real time.
- The buffers come on the main thread, 22,050 Hz Float32. The block must not be
  isolated to an actor.

### `SpeechAnalyzer`

- With `.whileInUse` it starts in about 35 ms (175 ms the first time).
- The final text comes about 50 ms after the last frame. The first partial text
  comes after 1.1 s.
- The best format is 16 kHz Int16, also when 24 kHz is offered.
- Contextual strings changed none of 60 recorded commands. So the names of the
  agents go into the request.

### Voice list and speech files

- Old system voices, for example Eddy and Grandma, do not have the novelty mark
  of macOS. A filter on that mark does not remove them.
- The list has two voices with the names "Voice 1" and "Voice 2". One has a Siri
  identifier.
- `AssetInstallationRequest` gives a `progress` that can be observed. Not proved:
  a real download of the speech files.

### Sound and turns

- The playback ring keeps 2 s. So `VoiceSpeechPacer` gives the sound at real
  speed, 300 ms ahead, with 700 ms of silence after a reply.
- The commit point is 1,200 ms after the last loud frame, or at once when the
  key goes up. Before it no tool runs and nothing is spoken.
- Words before the commit point cancel the request and join it. A sound with no
  word only waits (at most 2.5 s).
- A tool that still runs after an interruption goes into the next request as
  "still runs, do not start it again" (tests).
- This engine does not send `.sessionClosed`.
- The session ends a local reply after one second of silence. The 700 ms of
  silence can arrive at one instant when the main thread was busy.

### Request and cost

- OpenAI sends the token numbers only at the end of an answer. So a stopped
  request is not counted.
- `VoiceResponsesClient` makes tasks and closes behind one lock. This assumes
  that a task on an invalidated `URLSession` raises an exception. That is not
  tested.

### Live answers of OpenAI (2026-12-31, GPT-6.1 Terra)

One run of the whole engine with the real API: made speech at real speed in, all tools of a session, the standard voice
of the Mac out. No microphone and no speaker.

| Question | From key up to the first sound | Cost |
|---|---|---|
| "How are you today?" | 1.6 s | $0.0006 |
| "What has voice cost this month?" (one tool call, two requests) | 2.0 s | $0.0013 |
| "And how much is left of the limit?" (answer from the history) | 1.1 s | $0.0007 |

- `response.incomplete` comes as the last event with the reason `max_output_tokens`, and it has the usage.
- An `assistant` item with plain text and the pairs of a tool call and its output are accepted in the history.
- `input_tokens_details` also has `cache_write_tokens`. These tokens are in `input_tokens` and have their own price in
  place of the normal one: $1.25 for one million (30 minutes), against $1.00 (price page of OpenAI, read on 2026-12-31).
  A fresh session writes about 8,600 tokens.

### First test by the user with a microphone (2026-12-31)

The turns, the tools and the sending worked. The recognition did not: the name of a chat and some short words came out
as other words. GPT-Live understood the same user. The standard voice of macOS sounds robotic to the user.

- `en_IN` does not help on made speech: with 16 sentences of two Indian English voices, `SpeechTranscriber` gave the same
  text for `en_US` and `en_IN`, also with contextual strings (13 of 140 words wrong). `DictationTranscriber` with
  `en_IN` was worse (21 of 140).
- `gpt-transcribe` of OpenAI with the agent names as `keywords`: 6 of 140 words wrong, 0.7 s for a whole file. It sends
  the sound to OpenAI. $0.0045 a minute (price page, 2026-12-31). Made speech cannot replace a test with a real voice.
- The speech models of OpenAI (`tts-1`, `tts-1-hd`, `gpt-4o-mini-tts`) shut down on 2027-01-06 (guide of OpenAI, read on
  2026-12-31). Do not build on them.

## Natural voice: Supertonic 3 (2026-12-31)

Decision: the record about a natural voice for speech on this Mac
([ADR 0086](../decisions/0086-a-natural-voice-for-speech-on-this-mac.md)).

### Helper and wire

- The helper is `RafuMeetingsWorker --mode voice --protocol 1`. FluidAudio 0.18.4, package trait `TTS`.
- The wire is one JSON line, then binary frames: 1 byte type, 4 bytes length, at most 64 KiB. No text goes in a log.
- The end of a session closes the input of the helper. Rafu terminates it after 10 s.

### Memory and time

Measured on 2026-12-31 with macOS 27.3 and Xcode 27.3, on one Mac with Apple silicon.

- Peak RSS 102.7 MB, peak footprint 44.4 MB, no growth over 200 pieces.
- First sound 58 ms when warm. A warm start takes 0.12 s. The first load after a new build takes some seconds, and
  Apple speaks until then.

### Install

- Only "Agree and Download" installs: 37 files, 171,674,825 bytes, a pinned revision, each file checked by SHA-256.
- Folder: `<app support>/Voice/Models/supertonic-3/<revision>/`. Licence BigScience Open RAIL-M, text in
  `Resources/Licences/`.
- The helper never downloads. It checks that each file is there before it calls the library.
- The install code is shared: `ModelInstallJob` in `MeetingModelInstaller.swift`. A source test permits the download
  call only there.

### Fallback

- One voice speaks each reply. A piece plays whole or not at all.
- When the helper ends, it starts again one time. The text that was not made goes to the Apple voice.

### Text preparation

- `VoiceSpokenText` prepares numbers, money, versions and file names. Then `VoiceSpeechChunker` cuts to 70
  characters.
- A cut comes only after an end mark or a comma with white space after it, so "3.5" is not cut.

### Sounds, and why live tags are rejected

- The tags of the maker (`<laugh>`) are not given to the voice, because the voice can say the word. In 250 takes for
  each tag alone, a check with the sound classifier of macOS and speech recognition flagged 15 (laugh), 122 (sigh) and
  67 (breath).
- So the text model writes the tag, Rafu takes it out and plays one of 30 checked clips (`Resources/VoiceEffects/`,
  accepted by the user). Setting `voice.local.soundEffects`, default on.
- Speech recognition alone is a bad check: it drops one short word at the start. The control with spoken words was
  flagged in 149 of 150 by the two checks together.

### Test with the real model

Set `RAFU_VOICE_MODEL_DIR` to the folder that contains `supertonic-3/`.

### Not tested

Speakers and a headset by hand, a real download in the app, VoiceOver for the new rows.

## Nemotron as the ears (2026-12-31)

Decision: the record that Nemotron English can hear the user
([ADR 0088](../decisions/0088-nemotron-can-hear-the-user-in-voice.md)). Verified with macOS 27.3 and Xcode 27.3.

### Model behaviour (FluidAudio 0.18.4)

- Nemotron streaming gives text only for full 1,120 ms chunks, so its text is about one second late. So only the
  loudness of the sound ends a turn (`isStepped`).
- `finish()` fills the last chunk with silence and needs `reset()` after it.
- An empty final text does not mean that the user said nothing. Nemotron alone gave no text for "No" with four of four
  made voices, and often none for "Stop" and "Cancel".
- 400 ms of silence before the sound finds more short words and brings the first text about 400 ms earlier. Wrong words
  stayed the same (48 against 49 of 354).

### Helper and fallback

- One helper process (`VoiceWorkerSession`) serves the voice and the ears, or one of them. If one part cannot load, the
  other goes on. At most two starts for a session.
- The session does not wait for Nemotron, unless there are no Apple speech files. The change from Apple comes only
  between utterances.
- The sound of the open utterance stays in memory only (at most 5 minutes). Apple gets it from the first frame when the
  helper ends, gives no final text in 1 s, has no free recognizer, or finds no word.
- Two recognizers load at the start and a third one on demand. A fourth open utterance gets "no free recognizer".
- Without Apple speech files a short "No" is lost.
- `exit` in the middle of a Core ML load can crash, so the helper waits for the load.

### Measurements with made speech

| Measure | Result |
|---|---|
| Wrong words | 18 of 177 (10 %) |
| First text, median | 740 ms |
| Last frame to final text | median 19 ms, max 22 ms |
| The same with a meeting at the same time | median 25 ms, max 31 ms |
| Peak memory | 129 MB (ears), 123 MB (both) |
| Ready | about 8.3 s in the first run after a new build, then about 0.3 s |
| Helper stopped in a sentence | Apple gave the whole sentence, 33 ms after the end |

### Test with the real model

Set `RAFU_VOICE_EARS_DIR`, `RAFU_VOICE_SPEECH_DIR` and `RAFU_VOICE_MODEL_DIR`. The speech folder must also hold yes,
no, stop and cancel as `.wav` files. `~/.cache/fluidaudio/Models` has no LICENSE file, so the helper refuses the natural
voice from there.

### Not tested

A real microphone, a second window, VoiceOver.

## A real stop when the user speaks, and the sounds in the wait (2027-01-01)

Merged on `main` (merge cab05ba4; commits 5296523b, 8c41c0e1, 937f2c0a, 53fb67b2, 4dbb6724). Code:
`VoiceTextTurnMachine`, `VoiceHearingFacts`, `VoiceSecondLook`, `VoiceOwnVoiceFilter`, `VoiceTextNotes`,
`VoiceTextHistory` and `VoiceFill` in `Sources/RafuCore/Voice/`, `VoiceSpeechPacer`, `VoiceTextEngine` and
`VoiceNemotronHearing` in `Sources/RafuApp/Voice/`, and `Resources/VoiceEffects/fills.json`. Switch
`voice.local.bargeIn`.

### The stop

- 10 loud frames of the last 15 (200 ms of loud sound in 300 ms, `bargeInFrames`, `bargeInWindow`) start a hold: no
  more sound plays and the ring of the session is emptied.
- Words of the user end the answer for good. Before this change Rafu only became quieter and went back to full volume
  when it found no word.
- Rafu goes on only when it is sure that nobody spoke: the sound ended and a recognition that finds short words found
  no word, or only words of Rafu.
- An unclear sound stops the answer and Rafu stays silent. "Go on" brings the rest.

### The second look by Apple speech

- Apple speech hears each utterance with 800 ms or less of loud sound (`VoiceSecondLook.longestSound`), and each
  spoken yes that Nemotron heard. The 800 ms are a first value, not a measured limit.
- If the two texts differ, the text model gets a note and must ask before any action.
- A Confirm card takes one no from one recognition. A yes needs both, except when only Apple speech heard it: a
  session with no Nemotron, or its helper ended (`VoiceHeard.canApprove`).
- Made voices, 2027-01-01: 19 of 24 short phrases right with Nemotron alone, 23 of 24 with the two together.

### Rafu's own voice

- The old rule counted words in common (60 %) with every sentence, also sentences that had not played. The new rule
  takes only what really played, in order.
- A short echo is compared by letters, one wrong letter of five permitted, because the hold cuts a word: "Codex runs"
  came back as "X runs".
- The strict word rule gave 18 false stops in 30 runs with echo at -10 dB.
- stop, wait, no and cancel in a hold are always the user.
- Known limit: a very short word that is no command, "what" for example, can count as echo when Rafu just said nearly
  the same.

### The note for the text model

`VoiceTextNotes.interruption` gives the sentences that had started and says that the rest was not said. It goes one
time, on the next item of the user.

Proved on 2027-01-01 with 16 real requests to GPT-6.1 Terra, all tools and invented texts (8 cases, two times each):
stop, another question, "go on", a correction, an action, and three cases with a doubt note. 16 of 16 correct; the
model never spoke the note and never acted in a doubt case.

### The small sounds in the wait

`Resources/VoiceEffects/fills.json` is data: a new line or a line that goes needs no code.

- **None in the first answer of a session** (`turnsWithoutFills`). The user, 2027-01-01: a hum as the answer to a spoken
  "Hey" was "very off putting". So "uh" is gone too.
- Thinking (breath, hmm): 1.5 s after the commit point when the model has no word. Never for a request of one or two
  words. Before that day it was 400 ms.
- Tool (okay, let me see, let me check, one moment): 150 ms after the first tool call, so that a Confirm card can come
  first.
- At most one of each kind in a turn, no thinking sound in two turns in a row, at most 24 in a session
  (`VoiceFillPicker.maximumInSession`).
- Never "Okay" after a question of Rafu, or with a Confirm card in this turn or the turn before.
- The first sentence with sound ends the small sound: 80 ms at most, then a fade-out of 40 ms (`VoiceSpeechPacer`).
- None with the voices of macOS, and none with a latched microphone that has no stop by voice.
- The switch "Sound effects" (`voice.local.soundEffects`) turns them off.
- The level of hmm is 0.6 of the speech; the others are 1.
- The user accepted the recordings on 2027-01-01.

### Measurements with the real models

Made voices, in memory, echo at -30 / -20 / -10 dB:

| Measure | -30 dB | -20 dB | -10 dB | Target |
|---|---|---|---|---|
| Hold, maximum | 241 ms | 242 ms | 189 ms | 250 ms |
| Decision for one word, median | 937 ms | 917 ms | 922 ms | 1,200 ms |
| Decision for one word, maximum | 999 ms | 1,001 ms | 1,005 ms | 1,200 ms |
| "No, the other one", maximum | 1,683 ms | 1,683 ms | 1,323 ms | not met |
| Went on over the user | 0 of 12 | 0 of 12 | 0 of 36 | — |
| False stops in 30 runs of echo alone | 0 | 0 | 3 (6 in an earlier run) | — |

The target for "No, the other one" is not met because the phrase itself lasts more than one second and Rafu is silent
while it runs. A cough: Rafu goes on in 5 of 5. A fan louder than the echo stopped Rafu one time in each run.

Not proved: a real room, because mixed echo is not what the echo removal of macOS leaves. The debug transcript shows
it after a session of the user: the lines `barge_in` and `utterance_dropped` hold numbers and decision names only, no
text.

## Why it matters

A second `write` loses the sentence. Sound given faster than real time is
dropped by the ring. A wait on the wrong end signal cuts or blocks a reply. The
cost meter can show less than the OpenAI account.

## Reproduction or evidence

The observations come from the implementation work of 2026-12-31. The tests use
made sound and a fake server.

Not proved, needs a live test by the user: a real microphone and room, echo with
speakers and with a headset, and enhanced and premium voices. `response.failed` was
not captured.

## Verification

`./script/test.sh` runs the voice tests (`VoiceTextEngineTests`,
`VoiceTextEngineSessionTests`, `VoiceTextTurnMachineTests`,
`VoiceAppleSpeechTests`, `VoiceResponsesClientTests`,
`VoiceSpeechPacerTests`). This note records no test count.

## Related code, ADRs, and phases

- The decision record about a second voice engine with speech on the Mac
  ([ADR 0083](../decisions/0083-a-second-voice-engine-speech-on-the-mac.md)).
- The phase plan for voice control
  ([`voice-control.md`](../plans/phases/voice-control.md)).
