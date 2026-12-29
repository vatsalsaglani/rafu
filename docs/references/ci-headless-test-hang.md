# A test hang on the hosted CI runner, and how to name it

- Applies to: `script/test.sh`, `.github/workflows/ci.yml`, and any test that
  starts a process, opens a socket or waits on a continuation.
- Last verified: Xcode 27.2 / Swift 6.4.2 on macOS 27.2 (local). The runner
  (`macos-26`) has an older toolchain. 2026-11-30.

## What happened

CI run 46298185999 (commit 12237f40, `swift test --no-parallel`) printed no
line for 26 minutes and then hit the 45-minute job timeout. No "Test run with N
tests" line came. The run before it (commit be1e1494, 2026-11-23) passed.

## Why the log did not name the test

`swift test` writes its log to a pipe on CI. The test host writes 64 KB at a
time. The last burst ended with "Non-Markdown and untitled documents keep the
default paste" (19:17:37). A hung test is therefore up to about 64 KB (about 350
tests) after the last line, and its own "started" line is lost. The order of the
tests in the log equals the order of a local serial run (3,000 tests in a row),
so the stall is in the next 64 KB of a local log: the Meetings suites (the Codex
tool-list capture on a loopback socket, the agent probe with fake processes,
the process-group test with real `/bin/sh` and `/bin/cat`, the real
`RafuMeetingsWorker` helper, the `ditto` export).

## What was ruled out (it did not reproduce)

Serial full runs on a developer Mac with: an empty `HOME`, `env -i` with
`PATH=/usr/bin:/bin:/usr/sbin:/sbin`, `TMPDIR` in a new folder, no agent CLI, no
`~/.claude`; the same with `ulimit -n 256`; and the same as a launchd job in the
`Background` session type (no window server). All three passed (5,063 tests,
145 to 175 s). So an empty home, a small `PATH`, a low file limit and no
window server do not cause the stall.

Not reproducible from a laptop: the older runner toolchain, a 3-core virtual
machine (3 threads in the Swift cooperative pool), no audio hardware, a locked
or absent login keychain. The most likely class is a test that needs more than
3 pool threads or a service the runner VM lacks.

## Do not use a pseudo-terminal to unbuffer the log

`script -q /dev/null swift test` gives line-buffered output, but it gives the
tests a controlling terminal. `CanvasTerminalBootstrapTests` then starts
`zsh -l -i -c ...`; an interactive zsh in a background process group is stopped
by SIGTTIN and the test waits for ever (reproduced: zsh state `T`). That is a
hang that CI does not have today.

## What the repository does now

- `script/test.sh` with `RAFU_TEST_WATCHDOG_SECONDS=N` (set to 3000 in
  `ci.yml`): after N seconds it prints the last events of SwiftPM's live event
  file (`--event-stream-output-path`, written event by event: the last
  `testStarted` with no later `testEnded` is the hung test), the process list
  (a stopped or waiting child process shows) and a stack sample of the test host,
  then stops the run. One `sleep`, no polling. It kills only test hosts that are
  children of its own `swift test`.
- `.timeLimit(.minutes(2))` on the suites and tests that start a real process,
  a socket or a helper: the Codex capture, process group, system process,
  real helper, diagnostics export, and terminal bootstrap tests. A hang fails
  with the test name.

## Verify

`RAFU_TEST_WATCHDOG_SECONDS=12 ./script/test.sh --no-parallel --skip-build
--filter RemoteImageLoaderTests` must print the event lines, the process list and
exit 143. Related: [`time-sensitive-tests.md`](time-sensitive-tests.md),
[`build-and-run.md`](build-and-run.md).

## The limits must cover a compile with an old cache (2026-12-29)

A cancelled CI run is not always a hang. The run of commit `7b43754f` spent about 38 minutes on compiling (the test
build alone took 1,200 s) and reached the 45 minute job limit when the tests had just started. A cancelled run does not
save its cache, so a restart is as slow. The watchdog also counts the compile, because `swift test` builds first. The job
limit is now 100 minutes and the watchdog 3,000 s. Evidence: the `Build complete!` lines of the log
(`gh run view <id> --log`) and the annotation "The job has exceeded the maximum execution time".
