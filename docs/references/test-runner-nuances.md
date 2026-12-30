# Test-runner nuances: PTY `SIGTTIN`, dialog policy, and Python fake-client shutdown

- Applies to: `./script/test.sh`, `Tests/RafuAppTests/Canvas/CanvasTerminalBootstrapTests.swift`,
  `Tests/RafuAppTests/RafuDialogPolicyTests.swift`, and `Tests/RafuCoreTests/CanvasCodexApprovalTests.swift`.
- Last verified: macOS 27.2 / Xcode 27.2 / Swift 6.2, 2026-12-05.

## Rule or observed behavior

1. **Running `./script/test.sh` inside a tool that allocates a pseudo-terminal stops `CanvasTerminalBootstrapTests` on
   `SIGTTIN`.** When an agent tool runner allocates a PTY, the test process inherits a controlling terminal. Inside
   `CanvasTerminalBootstrapTests`, `zsh` and `dash` child processes stop on `SIGTTIN` until the 2-minute test timeout
   fires (the same mechanism documented for `script -q /dev/null` in
   [`ci-headless-test-hang.md`](ci-headless-test-hang.md)). Run `./script/test.sh` in a new session (`setsid` or
   Python's `start_new_session=True`) to detach the controlling terminal.
2. **The dialog policy test forbids `NSAlert` in `Sources/RafuApp`.** `Tests/RafuAppTests/RafuDialogPolicyTests.swift`
   scans `Sources/RafuApp` and fails on `.alert(`, `.confirmationDialog(`, `NSAlert(`, or `alert.runModal()` anywhere
   except the single no-window fallback inside `RafuPopupPresenter.swift` (enforcing the decision record about Rafu
   popups, ADR 0033). Use `RafuPopupPresenter`, `RafuConfirmPopup`, or `RafuMessagePopup` for every alert and
   confirmation sheet.
3. **The fake Python Codex client in `CanvasCodexApprovalTests` must exit with `os._exit(0)` under its output lock.**
   The fake client runs a daemon listener thread that writes to `stdout` when its socket closes. When the main thread
   exited normally, Python's interpreter shutdown collided with the daemon thread's buffered `stdout` write, aborting
   with `_enter_buffered_busy: could not acquire lock for stdout ... possibly due to daemon threads`, and macOS
   displayed a `"Python quit unexpectedly"` dialog during test runs. Joining the thread does not work because on macOS
   `close()` and `shutdown()` do not wake a thread blocked in `recv()`. Commit `471ebf40` fixed this by acquiring the
   output lock and calling `os._exit(0)`.
4. **`swift test --skip-build` after a failed build runs the OLD test program, and says nothing** (2026-12-26,
   macOS 27.3). The flag skips the build step, so the runner loads whatever binary is in `.build` from the last
   build that did succeed. There is no warning and no note in the output; the run looks like a normal pass of the
   code you just wrote. Use `--skip-build` only straight after a build that reported success in the same session.
5. **A time-limit failure at high machine load is not a failure** (2026-12-26). Round 1 of the look-and-feel plan
   ran the parallel gate on `main` while four builds ran at the same time (load above 80) and got 6 issues in 4
   suites; these suites passed when they ran without the others. Triage such a failure with the table in
   [`../../AGENTS.md`](../../AGENTS.md): re-run the single test alone first, because "alone" is the discriminator.
   Passes alone and passes serially means scheduler starvation — note it and change nothing; it is neither a
   failure nor a passing run. In the same Round 1 run, the test "Memory and first draw stay in the limits, and the
   sample goes at close" ended with SIGABRT in its **exit-test** process; that was a real fault, not
   load: a nil font from AppKit, corrected on 2026-12-27 (see
   [`monospaced-system-font-nil.md`](monospaced-system-font-nil.md)). So a signal is never explained by load. An exit test has a process of its own, so an abort there says nothing about the
   parent run (see [`customize-live-preview.md`](customize-live-preview.md) for why that test uses one).
6. **The launcher listener test fails now and then in a parallel run on a busy Mac.** "A stopped listener ends its
   accept thread and the same server listens again" then reports `systemCall(name: "read", code: 35)`: the client's
   read deadline ended before the server thread got processor time. Seen in several rounds with no change of that code
   (last on 2026-12-27, two other builds at the same time); it passes alone and serially.

7. **A test run can hang in `NSOpenPanel` or `NSPasteboard` because the macOS clipboard service is stuck**
   (2026-12-29). `pboard` waited without end for a Universal Clipboard item from another device. Signs:
   `pbpaste > /dev/null` with a 5 second limit does not return, and a `sample` of `pboard` shows
   `prepareDataForItemIdentifier` in a wait. Remedy: restart `pboard` (`killall pboard`). This deletes the
   clipboard content, so ask the user first.
8. **`swift test --filter` matches function and suite names, not the display title of a test.** A filter that
   matches nothing exits with 0. Check the number of tests that ran.
9. **A test off the main actor that calls a main-actor function gets only a warning, and can stop the test process
   with signal 5.** Mark such a test `@MainActor`.

## Why it matters

- A PTY-induced `SIGTTIN` timeout looks like a broken terminal test when the code is healthy.
- Three parallel work packages in the reconnect/permissions/updater fan-out introduced `NSAlert` before hitting
  `RafuDialogPolicyTests`; knowing the policy up front avoids rework.
- Unclean daemon-thread shutdown in embedded Python test fixtures triggers macOS crash reporter popups on developer
  machines during normal test runs.

## Reproduction or evidence

- **PTY `SIGTTIN`:** observed during the Permissions pane work package (`agy-wp2-permissions`) on macOS 27.2 when
  running `./script/test.sh` from a PTY-backed tool runner; re-running in a detached session (`start_new_session=True`)
  passed all 23 tests in `CanvasTerminalBootstrapTests` in 0.085 s.
- **Dialog policy:** `Tests/RafuAppTests/RafuDialogPolicyTests.swift` (5 tests) failed on `NSAlert(` across three
  work packages before each switched to `RafuPopupPresenter` / `RafuConfirmPopup`.
- **Python fake-client crash:** commit `471ebf40` (`Tests/RafuCoreTests/CanvasCodexApprovalTests.swift`), observed on
  macOS 27.2 with `_enter_buffered_busy` and macOS `"Python quit unexpectedly"` dialogs.

## Verification

```bash
python3 -c 'import subprocess; subprocess.run(["./script/test.sh", "--filter", "CanvasTerminalBootstrapTests"], start_new_session=True, check=True)'
swift test --filter "RafuDialogPolicyTests|CanvasCodexApprovalTests"
```

## Related code, ADRs, and phases

- Decision: [`0033-rafu-popup-language.md`](../decisions/0033-rafu-popup-language.md) (Rafu popup language).
- Related notes: [`ci-headless-test-hang.md`](ci-headless-test-hang.md),
  [`repository-policy-tests.md`](repository-policy-tests.md).
- Tests: `Tests/RafuAppTests/RafuDialogPolicyTests.swift`, `Tests/RafuCoreTests/CanvasCodexApprovalTests.swift`,
  `Tests/RafuAppTests/Canvas/CanvasTerminalBootstrapTests.swift`.

## Tests that fail only under load (2026-12-29)

- At the start of a full parallel run, one hop to the main actor or to the thread pool can wait 10 to 20 s. A test
  must set each product time limit that it can reach (`TestPolling.deadline`), or move time by hand (`HandClock`,
  `VoiceManualClock`). Only a test of the limit itself keeps a short one.
  Look for more than one limit on the same path: the code navigation tests met three (handshake 15 s, request 2 s,
  whole answer 3 s), and to raise only two of them did not help.
- A `URLProtocol` stub that reports a redirect must also give the 302 response and finish. Without this, a refused
  redirect ends only at the request time limit.
- `NSEvent.pressedMouseButtons` reads the mouse of the person at the Mac. A test gives its own value.
- `LauncherIPCClient` cannot wait longer than 30 s. A test that needs more reads the socket on a thread of its own.
- Swift does not open `any Clock<Duration>` for a generic function with `C.Duration == Duration`. A method in an
  extension of `Clock` does.
- `$TMPDIR/swiftpm-test-output-*/` has the live list of started and ended tests. It shows which test hangs.
- An empty part in a `--filter` pattern (`A|B|`) matches all tests.

Evidence: 10 of 10 runs of the changed suites passed with 24 load processes on 15 cores, and 3 full parallel runs and
1 full serial run passed. The causes for the format bar of a note and for the title of a new card are likely, not
proven; both tests now report more state when they fail.

## On battery the Mac sleeps in the middle of a test run (2026-12-30)

On this Mac `pmset -g` reports `sleep 1`: on battery the Mac goes to idle sleep after about one minute, **also while
`swift test` runs**. A test run does not hold the Mac awake.

What it looked like on 2026-12-30, a parallel run on `main`: 50 of 7,131 `RafuAppTests` failed. Most of them were
tests that talk to a helper process (language servers, live chat, agent messages), many failed after the same 17.4 s,
and the errors were `.transportEnded` and `CancellationError`. The reported test time was 162 s, but the run took
about 19 minutes on the clock. The same groups passed alone in 3 s. With `caffeinate -i` around the command the
failures did not come back.

- **The sign to look for: the clock time is much longer than the reported test time.** A sleep stops the processes but
  not the clock, so every deadline in flight expires at once when the Mac wakes.
- **The check:** `pmset -g log | grep -E "Entering Sleep|Wake from"` for the time of the run.
- **The remedy:** `caffeinate -i ./script/test.sh`. It changes no setting of the Mac, and it does **not** prevent
  sleep from a closed lid.
- Sleep as the cause is **very likely**, not proven: the lane did not run the suite a second time on battery without
  `caffeinate` to confirm it.

## A hosted CI Mac has other display settings (2026-12-29)

The first full run of these tests on the GitHub image `xcode-27` failed in 9 tests that passed on the developer Mac.
The failures of 7 of them appear at the same places when a test process gets these answers from macOS: Reduce
Transparency on, Reduce Motion on, scroll bars that always show. So the hosted Mac very likely has these settings.

- Rafu draws no glass and no frost with Reduce Transparency. A test of a glass style sets `allowsGlassInTests()` on its
  root view. The live preview of the Customize page is a view of its own and asks macOS; its test expects no glass then.
- A scroll bar that always shows takes 17 pt of the width when the scroll view tiles, which can be after the first
  layout of the text. A rig calls `tile()` once.
- A test that waits for "another picture" can pass only because something else moves. With Reduce Motion nothing moves:
  the spotlight without a focused card changed nothing, and the test had passed on the animation of the agent mark.
- After another text size, letters can stay a part of a pixel beside their first place. The number of such pixels
  differs between Macs, so the limit of a picture check needs room.
- An install with a file that is not there can fail before the test reads its progress. Use `GatedFixtureDownloader`.

Run it before a push that changes a drawing test:
`RAFU_TEST_HOSTED_MAC=1 ./script/test.sh --filter "<suites>"` (`Tests/RafuAppTests/HostedMac.swift`; it changes only the
test process, and only tests with a rig that calls `HostedMac.simulateIfAsked()`).

## Before a push: run the tests with the settings of the hosted Mac (2026-12-30)

- The hosted CI Mac has Reduce Transparency and Reduce Motion on, and scroll bars that always show. Rafu then draws solid
  tones and stronger edges on purpose. A test that names a tone of the normal look passes here and fails there: 5 tests,
  13 issues, found only after 60 minutes of CI.
- `RAFU_TEST_HOSTED_MAC=1 caffeinate -i ./script/test.sh --no-parallel` gives these answers to the test process
  (`Tests/RafuAppTests/HostedMac.swift`). It repeated each of the failures. Run it one time before a push that changes
  a drawing or a test of a drawing.
- A test rig that draws calls `HostedMac.simulateIfAsked()` first. `ChatViewRig` did not.
- A test that names a tone sets `allowsGlassInTests()` **outside** `chatStyled()`, because that modifier reads the setting.
