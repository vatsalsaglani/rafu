# `SO_NOSIGPIPE` fails with `EINVAL` on an accepted socket whose peer has closed

- Applies to: any code that calls `setsockopt(SO_NOSIGPIPE)` on a socket **after** `accept`, and any fake or real Unix-socket server in a test. Seen in `Tests/RafuCoreTests/Support/FakeGrokDaemon.swift`. Also relevant to `Sources/RafuApp/Launcher/LauncherIPCServer.swift` (see "Open question") and the client socket of `Sources/RafuCore/CanvasBridge/GrokDaemon/GrokDaemonClient.swift`.
- Last verified: Swift 6.2, macOS 27.3, 2026-12-16. The observation was confirmed with a small C program by the implementor. Other macOS versions were not tested.

## Rule or observed behavior

1. On macOS 27.3, `setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, …)` **fails with `EINVAL` on an accepted socket whose peer has already closed its end** before the call.
2. The option is then **not set**. A later `write` to that socket raises `SIGPIPE`, and the default disposition **stops the whole process**. In a test run this ends the test process, not one test.
3. **Set the option before the socket can lose its peer.**
   - Client socket: call `setsockopt` after `socket()` and before `connect()` (`GrokDaemonClient` does).
   - Accepted socket: the call after `accept` is the weak point. Check its result. If it fails, treat the connection as dead: close it and do not write to it.
4. **In a fake server**, when `setsockopt(SO_NOSIGPIPE)` fails on an accepted socket, close the socket without a write (`FakeGrokDaemon.serve` does this). The cancelled-client test is the case: the client closes before the server accepts.
## Why it matters

The failure is silent at the call site (the return value is easy to ignore) and fatal later, at a `write`. It looked like a test crash with no failing assertion. The same ordering rule applies to production servers that accept short-lived local connections.

## Reproduction or evidence

- The cancelled-client test of the Grok daemon client closes its socket before the fake server accepts. The server's `setsockopt` after `accept` returned -1 with `EINVAL`, and the next `write` stopped the test process with `SIGPIPE`.
- A small C program (accept a connection whose client has closed, then `setsockopt(SO_NOSIGPIPE)`) reproduced the `EINVAL` on macOS 27.3. The program is not in the repository.

## Verification

```bash
swift test --filter "GrokDaemon"
./script/test.sh
```

After the merge to `main` both test modes passed (serial and parallel: RafuCore 1,630 tests, RafuApp 5,562 tests).

## Open question

`LauncherIPCServer.configureConnection` sets `SO_NOSIGPIPE` after `accept` and **logs and ignores** a failure (its doc comment calls this the safer direction). If the `EINVAL` of this note also happens there, a write to a connection whose peer closed early could raise `SIGPIPE` in the app. This was **not tested**. Check it before relying on that comment.

## Related code, ADRs, and phases

- Code: `Tests/RafuCoreTests/Support/FakeGrokDaemon.swift`, `Sources/RafuCore/CanvasBridge/GrokDaemon/GrokDaemonClient.swift`, `Sources/RafuApp/Launcher/LauncherIPCServer.swift`.
- Decision record about the Grok Build reminder through its private local interface (ADR 0063); [`grok-build-cli.md`](grok-build-cli.md) items 22 to 28.
- Phase: [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), status 2026-12-16 (later).
