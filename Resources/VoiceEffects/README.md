# Sound effects of the natural voice

One laugh, sigh and breath for each of the ten natural voices: `<effect>-<voice ID>.wav`
(`VoiceEffectClips`). Rafu plays one before a sentence.

- **AI-generated.** No person speaks in these files. They are output of Supertonic 3 (Supertone Inc.,
  licence BigScience Open RAIL-M, which claims no rights in the output). Date: 2026-12-31.
- Format: WAV, 24 kHz, mono, PCM16, 0.2 to 1 second.
- Level: the peak is 0.45 (laugh), 0.30 (sigh) or 0.18 (breath) of a speech peak of 1.0. Rafu multiplies it by
  the usual speech peak of the voice.
- Why files: Supertonic can say the word "laugh" when it gets the tag. Each of these clips was checked with the sound
  classifier of macOS, and the user listened to them. A new clip needs the same checks.
