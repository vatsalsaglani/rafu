# ADR 0086: A natural voice for speech on this Mac: Supertonic 3 in the helper process

- **Status:** Accepted (2026-12-31). Reviewed and merged on `main`. Not yet tried by hand with speakers and a headset.
- **Date:** 2026-12-31
- **Amended by:** the decision record that Nemotron English can hear the user
  ([ADR 0088](0088-nemotron-can-hear-the-user-in-voice.md)): the same helper process also hears.
- **Related:** amends the decision record about a second voice engine with speech on the Mac
  ([ADR 0083](0083-a-second-voice-engine-speech-on-the-mac.md)) and the decision record about meeting capture and
  on-device speech ([ADR 0048](0048-meeting-capture-and-on-device-speech.md)). Facts:
  [`../references/voice-engine-on-this-mac.md`](../references/voice-engine-on-this-mac.md). Phase:
  [`voice-control.md`](../plans/phases/voice-control.md).

## Context

The voice engine "Speech on this Mac" spoke only with the Apple system voices. The user found them "too robotic".

## Decision

1. The engine can speak with Supertonic 3 (Supertone Inc., Core ML files by Fluid Inference), through FluidAudio
   0.18.4 with the package trait `TTS`. The user approved the voices, the names and the licence step.
2. The model runs in the helper process: `RafuMeetingsWorker --mode voice --protocol 1`.
3. Only "Agree and Download" installs it: 37 files, 171,674,825 bytes, a pinned revision, each file checked by
   SHA-256. The licence is BigScience Open RAIL-M, and its text is in the app. The helper never downloads.
4. The Apple voice is the fallback. One voice speaks each reply, and a piece plays whole or not at all.
5. Sounds (laugh, sigh, breath) are 30 checked clips, which the user accepted. The tags of the maker are not given to
   the voice. The setting `voice.local.soundEffects` is on as standard.
6. GPT-Live stays the standard engine.

## Alternatives considered

- Only the Apple voices: too robotic for the user.
- sherpa-onnx with ONNX Runtime: a second runtime, and larger.
- A cloud voice: it costs money, and sound leaves the Mac.
- The tags of the maker, for example `<laugh>`: the voice can say the word (numbers in the reference note).

## Consequences

- The user downloads 171,674,825 bytes and accepts a licence before the natural voice can be used.
- The first load after a new build takes some seconds. Apple speaks until then.
- If the helper ends, it starts again one time. The text that was not made goes to the Apple voice.
- Numbers, money, versions and file names need preparation before the voice reads them.

## What is not tested

Speakers and a headset by hand, a real download in the app, and VoiceOver for the new rows.

## Amendment, 2027-01-01: short sounds in the wait

Beside the 30 clips for the tags of the text model, the natural voice has 6 short sounds that Rafu plays while the
user waits (`Resources/VoiceEffects/fills.json`, one recording for each voice; the user accepted the recordings on
2027-01-01, and "uh" went again after the first real conversation). They come only with the natural voice, never with a voice of macOS, and the same switch "Sound effects"
turns them off. A new line or a line that goes needs no code.

## Revisit trigger

A hand test that rejects the voice, or a change of the model, its licence or the FluidAudio version.

## Related paths

`RafuMeetingsWorker`, `MeetingModelInstaller.swift`, `VoiceSpokenText`, `VoiceSpeechChunker`, `Resources/Licences/`,
`Resources/VoiceEffects/`.
