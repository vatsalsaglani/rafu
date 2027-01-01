# 0083. A second voice engine: speech on the Mac, text to OpenAI

- Status: Accepted, 2026-12-31. Merged on `main`, not released. The setting in
  Settings ▸ Voice is merged on `main` (commit 942bb0b5). Not proved with a
  live test (below).
- Amends: the decision record about voice through GPT-Live (ADR 0035), point 1
  ("GPT-Live only"), and its monthly limit.
- Amended by: the decision record about a natural voice for speech on this Mac
  ([ADR 0086](0086-a-natural-voice-for-speech-on-this-mac.md)): Supertonic 3 in the helper process can speak, and the
  Apple voice is the fallback.
- Amended by: the decision record that Nemotron English can hear the user ([ADR 0088](0088-nemotron-can-hear-the-user-in-voice.md)).
- Phase: [`../plans/phases/voice-control.md`](../plans/phases/voice-control.md)
- Reference: [`../references/voice-engine-on-this-mac.md`](../references/voice-engine-on-this-mac.md)

## Context

GPT-Live hears and speaks on the server, so the sound of the user leaves the
Mac, and the cost counts for each minute. The user wants a second choice.

## Decision

1. The user selects the engine in Settings ▸ Voice. GPT-Live stays the standard.
2. The second engine hears with Apple speech recognition and speaks with an
   Apple system voice, both on the Mac. It sends only text to the OpenAI
   Responses API with the user's key, `store: false` and a short history in
   memory.
3. It uses the same tools, the same Off / Ask / Allow rules and the same Confirm
   card.
4. No tool runs and no sentence is spoken before the commit point of a turn.
5. Rafu never changes the engine by itself and never downloads speech files by
   itself.
6. It needs macOS 26 and English.
7. The monthly limit is one limit for the two engines. It adds dollars by tokens
   to the minutes.
8. First version: GPT-6.1 Terra only. Stop by voice is built behind the switch
   `voice.local.bargeIn`, which is off as standard until the live echo test.

## Alternatives considered

- A local model in place of OpenAI (research by Astra):
  - AmphionLive 4B used up to 19 GB and did not stop when interrupted.
  - A small local text model made 11 unwanted tool calls in 64 requests.
- Neural voices on the Mac: they need a helper process or a GPL component.
- GPT-6 Luna for this engine: it called a tool in 15 of 24 requests that needed
  none.

## Consequences

- The words of each finished request, the instructions, the tool list, the last
  6 turns and tool results go to OpenAI. Sound and partial words do not. If the
  user goes on before the commit point, the first part goes two times.
- A request that Rafu stops has no token count, so the cost meter does not count
  it (see the reference note).
- macOS 15 to 25 cannot use the engine.

## Not proved

A live test by the user must show: a real microphone and room, echo with speakers
and with a headset, and enhanced and premium voices. `response.failed` was not
captured. On 2026-12-31 the whole engine answered three made spoken questions
through the real API, 1.1 to 2.0 s after the end of the speech (see the reference
note).

## Amendment, 2027-01-01: the stop is a real stop

Point 8 stays behind the switch `voice.local.bargeIn`. What the switch now does changed: words of the user end the
answer for good, and Rafu goes on only when it is sure that nobody spoke. Before, Rafu only became quieter and went
back to full volume. An interruption also sends one note to the text model with the sentences that had started, and
Rafu can play a short sound while the user waits (switch "Sound effects"). Facts and measurements: the reference note
about the voice engine of this Mac.

## Related

- Code: `Sources/RafuApp/Voice/`, `Sources/RafuCore/Voice/`.
