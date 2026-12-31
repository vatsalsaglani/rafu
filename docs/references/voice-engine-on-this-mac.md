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
