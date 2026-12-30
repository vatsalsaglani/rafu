# Voice samples

One recording for each voice of `VoiceVoice`: `<voice>.m4a`. Settings ▸ Voice ▸ Voice plays it
when the user selects the voice. Rafu needs no network, no key and no voice session for it.

- **AI-generated.** No person speaks in these files.
- Model: `gpt-live-1.2` of OpenAI. Date: 2026-12-30.
- Sentence: "Hi, I'm <Voice>. This is how I sound in Rafu."
- Format: AAC, mono, 24 kHz, 2 to 5 seconds, at most 60 KB, equal loudness, silence cut at both ends.

## A new voice

1. Start a GPT-Live session with the voice, and with an instruction to say only the sentence above.
   Send silence as the input audio: a session that sent no audio and no mute does not speak.
2. Save the output (PCM16, mono, 24 kHz). Cut the silence and set the loudness of the other files.
3. Convert it: `afconvert -f m4af -d aac -c 1 voice.wav <voice>.m4a`. The name is the raw value of
   the voice in `Sources/RafuCore/Voice/VoiceSessionConfig.swift`, in lowercase letters.
4. Add the voice to `VoiceVoice` and the file here in the same change. `VoiceSampleTests` fails when a
   voice has no file, or a file has no voice.
