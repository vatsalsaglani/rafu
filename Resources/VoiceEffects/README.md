# Sound effects of the natural voice

One laugh, sigh and breath for each of the ten natural voices: `<effect>-<voice ID>.wav`
(`VoiceEffectClips`). Rafu plays one before a sentence.

- **AI-generated.** No person speaks in these files. They are output of Supertonic 3 (Supertone Inc.,
  licence BigScience Open RAIL-M, which claims no rights in the output). Date: 2026-12-31.
- Format: WAV, 24 kHz, mono, PCM16, 0.2 to 1 second.
- Level of these 30: the peak is 0.45 (laugh), 0.30 (sigh) or 0.18 (breath) of a speech peak of 1.0. Rafu multiplies it by
  the usual speech peak of the voice.
- Why files: Supertonic can say the word "laugh" when it gets the tag. Each of these clips was checked with the sound
  classifier of macOS, and the user listened to them. A new clip needs the same checks.

## Sounds for the wait

`<hmm|okay|see|check|moment>-<voice ID>.wav`: 50 more files of the same model and voices, made on 2027-01-01. The
user listened to all of them and accepted them. Ten files with "uh" are gone: in a conversation it was unpleasant. Their peak is 0.9. `fills.json` says when Rafu can play each one
(`VoiceFill`), and the breath of above is in it too:

- `kind`: "thinking" (the text model has no word yet) or "tool" (a tool starts).
- `texts`: what a speech recognition can hear in it, so that Rafu does not take its own sound for the user. "hmm" can
  sound like "mm" or "um".
- `level`: times the speech level of the voice. "hmm" has 0.6: a hum is about two times as loud as words with
  the same peak.
- `soundsLikeYes`: never after a question of Rafu, and not near a Confirm card.

To remove a sound, delete its line. No code changes.
