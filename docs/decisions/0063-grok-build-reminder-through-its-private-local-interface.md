# 0063. Grok Build gets the Ensemble reminder through its private local interface

- Status: Accepted (user decision, 2026-12-16). Source and unit tests; the session switch inside a running
  window (`/new`, `/resume`) and the recap screen with scrollback focus are not checked by hand yet (see
  "Known limit").
- Amends: the decision record about Grok Build receiving Ensemble messages
  ([ADR 0060](0060-grok-build-receives-ensemble-messages.md)), decision 7 "Typed line": the typed line is now the
  fallback for Grok Build.
- Reference: [`../references/grok-build-cli.md`](../references/grok-build-cli.md);
  [`../references/antigravity-message-delivery.md`](../references/antigravity-message-delivery.md).
- Code: `Sources/RafuCore/CanvasBridge/GrokDaemon/` (`GrokDaemonSchema`, `GrokDaemonWire`, `GrokDaemonHPACK`,
  `GrokDaemonHTTP2`, `GrokDaemonClient`, `GrokSessionLease`, `GrokDaemonDelivery`),
  `Sources/RafuApp/AgentTracking/GrokProtocolDelivery.swift`,
  `Sources/RafuApp/AgentTracking/AntigravityMessageNudge.swift`,
  `Sources/RafuApp/Terminal/WorkspaceTerminalController.swift` (`grokForegroundTarget`).

## Context

`grok` 2.0.21 starts one daemon for each window on an owner-only Unix socket
(`~/.grok/agent-host/daemon-<grok pid>.sock`) with no application authentication. The daemon speaks gRPC over
HTTP/2. All daemons read one shared session store, so each daemon lists the sessions of other windows also.
Typing the reminder line needs screen reading, and the automatic idle recap of 2.0.21 (keyboard focus in the
scrollback) broke that reading.

## Decision

1. **Route.** For the Grok versions on a verified list (`GrokDaemonSchema.verifiedVersions`, now `2.0.21` only),
   Rafu sends the fixed reminder line (`GrokMessageNote.typedLine`) with `SendAction` (delivery QUEUE) to the
   daemon of the `grok` process in the terminal foreground. Rafu finds the socket by that process id, never by
   folder. The message text stays in Rafu's inbox (`receive_messages`).
2. **Session binding.** Rafu reads the open files of that `grok` process in-process (`libproc`:
   `proc_pidinfo(PROC_PIDLISTFDS)` and `proc_pidfdinfo(PROC_PIDFDVNODEPATHINFO)`, no helper process). The session
   is the one whose lease file `~/.grok/agent-host/session-leases/<session id>.lock` that process holds open.
   Rafu sends only when the process holds exactly one such file, the daemon lists that id as a loaded
   (`last_event_id` above 0), idle session, and a second read immediately before the send gives the same id.
   Rafu never selects a session by count, by folder, or by recency. Example: two Grok windows in one folder each
   list two sessions; each window holds one lease; each gets only its own reminder.
3. **Two methods only.** Rafu calls only `ListSessions` (a lookup of that one id: `limit` 8, `all_workspaces`,
   an empty `local` filter, `session_id`) and `SendAction`. It sends no message text and no credential, and it
   never answers a dialog. It reads only the id, the status, the event counter and the turn ids of the one row.
4. **An idle session only.** QUEUE is safe during a turn or a dialog, but the turn-end note already covers a
   working agent, and a second turn would cost the user tokens. When the daemon reports a session that is not
   idle, Rafu types nothing, shows the notice and looks again later (`state=<number>`).
5. **Socket checks.** The socket and its folder must belong to the user with no group or other permission
   bits; after the connect, the peer user (`LOCAL_PEERCRED`) must be the user. Deadlines: connect 1 s, each call
   3 s, all of it 5 s. One connection for each delivery, one stream at a time, at most 1 MiB for each response.
6. **Own HTTP/2 client.** Rafu has a small HTTP/2 and HPACK client of its own (the decoder is complete: the
   daemon sends Huffman strings and uses its dynamic table). No new package.
7. **No compatibility promise.** This interface and the lease files are private. Each new Grok version needs
   the live checks (the scope rules of `ListSessions`, one lease for each process, the queued turn) before it
   goes on the list.
8. **Fallback.** The typed line with the screen check, for each reason that comes before a byte of
   `SendAction` leaves Rafu. An uncertain send (a byte left, no clean result) is never typed again: the batch
   is marked and the notice opens. A batch sent this way gets no second line from the confirmation.
9. **Log.** One line for each delivery in the `EnsembleDelivery` log: `nudge <terminal id> protocol sent`,
   `… protocol fallback <reason>` or `… protocol uncertain <reason>`. The reasons are fixed words. No line holds
   the text, a path or a session id.

## What breaks on drift

- A new version silently uses the typed line (log reason `version`).
- A moved socket gives `socket-missing`.
- No lease files or more than one gives `lease=0` or `lease=many`.
- A changed schema on a listed version gives `grpc-status` or `decode`.

## Known limit

A session switch inside a running window (`/new`, `/resume`) was not checked live. If the process then holds
only the old lease, a turn could go to a session that the window does not show; the event counter, the second
lease read and the confirmation (no newer status: the notice opens, no second send) reduce this. The result of
the hand check must be recorded here before release. The hook session id is not used, because its equality
with the daemon id is not proven.

## Alternatives

- Selection by session count or by the active filter: proven wrong. The daemons share the store, and the active
  filter leaves out idle sessions. Rejected.
- `lsof` for the open files: a hidden process. Rejected.
- SwiftNIO with swift-nio-http2: five or more new packages for one unary call. Rejected.
- A hidden `curl --http2-prior-knowledge --unix-socket`: a hidden process. Rejected.
- A proxy between the window and its daemon: it would carry the daemon's authentication traffic. Rejected.
- The same route for Antigravity: it needs a credential of `agy`. Rejected.

## Consequences

- An idle Grok Build gets the reminder with no key typed and no screen read, also on the recap screen.
- Rafu depends on a private interface. A new Grok version uses the typed line until it is checked.
- The blocking client holds one pool thread for at most 5 s, one run for each terminal.
- If Rafu becomes sandboxed, `proc_pidinfo` on another process fails; the result is `fds` and the typed line.

## Revisit trigger

Grok publishes a supported way to queue a turn; a listed version changes the lease files or the
`ListSessions` scope rule; the hand check of a session switch shows only the old lease.
