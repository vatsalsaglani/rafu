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

## Why it matters

A second `write` loses the sentence. Sound given faster than real time is
dropped by the ring. A wait on the wrong end signal cuts or blocks a reply. The
cost meter can show less than the OpenAI account.

## Reproduction or evidence

The observations come from the implementation work of 2026-12-31. The tests use
made sound and a fake server.

Not proved, needs a live test by the user: a real answer of OpenAI through this
client, `response.incomplete` and `response.failed`, the assistant items in the
history, echo with speakers and with a headset, the real time to the first sound,
and enhanced and premium voices.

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
