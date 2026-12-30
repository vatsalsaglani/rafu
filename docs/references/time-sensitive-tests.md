# Time-sensitive tests

- Applies to: any test that reads the real clock, sleeps, or polls with an
  iteration budget. Fixed in this pass: `VoiceSessionIntegrationTests`,
  `AgentActivityStoreTests`, and the `until` test helper. Related gates:
  [`../../AGENTS.md`](../../AGENTS.md) ("Triage a failing test by isolation").
- Last verified: Swift 6.4.2, Xcode with macOS 27.2 SDK (26B118), Darwin 27.2.0,
  Mac17,13, 2026-11-15 (commit ff189c4).

## Rule or observed behavior

These tests failed under machine load (load 55 to 78 from parallel worktree
builds) in at least three separate runs on 2026-11-15, and passed alone each
time. A test that fails across runs under load and passes alone is a
time-sensitive test, not a bug to grind on.

Rules:

1. A quiet gate or timer that reads the wall clock goes through an injectable
   clock. Do not let a test depend on how long the machine took.
2. Do not bound a polling loop by an iteration count. A yield-count budget has no
   wall-clock meaning: under load it ends early or runs far too long. Use a
   generous wall-clock deadline and short sleeps.
3. A failure-deadline sleep that races a real OS notification must be generous
   (120 s). The test still uses the real notification; only the failure
   deadline moves.

## What failed and why

- **`VoiceSessionIntegrationTests` agent-update tests** ("A reply gives exactly
  one commentary, after the quiet gate", "Approval and waiting are spoken; two
  agents share one sentence", "A spoken agent update becomes the card's agent
  line"). They read the real session clock. The quiet gate needs 1.5 s since the
  last local speech. Under load more than 1.5 s passed between session open and
  the scan, so the update was spoken at once and the wait for "queued" never
  held. The `until` helper had a 200,000-yield budget and no wall-clock bound; it
  timed out at about 23.6 s.
- **`AgentActivityStoreTests` "A native directory notification drains..."**
  raced a 5 s failure sleep against the real directory notification.
- **`LauncherRequestRouterTests` "A stopped listener..."** needed no change. It
  already uses the 20 s `canvasBridgeTimeoutSeconds`; the read code 35 in the
  failing runs came from an older 2 s default.

## Fixes (commit ff189c4)

- An internal `VoiceSession.Dependencies.now` seam. Default is
  `ContinuousClock.now`, so live behavior is unchanged. Tests use
  `VoiceManualClock`. All 8 agent-update tests use it.
- `until` has a 120 s wall-clock deadline and sleeps 1 ms between checks after
  1,000 yields. It covers 81 uses.
- The directory-notification failure deadline is 120 s. The test still waits
  for the real notification.

## Shared polling helper (commit b4ed608, 2026-11-15)

The "same pattern, not failing yet" suites are now fixed. One shared file,
`Tests/RafuAppTests/PollingSupport.swift`, replaces the private copies. Do not add
private copies.

- `TestPolling` holds the constants: 120 s deadline; up to 1,000 yields, then 1 ms
  sleeps; it stops early on cancellation.
- `waitUntil(timeout:isolation:_:) -> Bool`: the predicate runs on the caller's
  actor (`#isolation`).
- `until(_ label, ...) async throws`: on timeout it records an issue and throws
  `CancellationError`.
- `waitUntilOnMain(...)`: for tests that are not `@MainActor` and read
  `@MainActor` state.

Suites moved to the helper: `LSPNavigationProviderTests`,
`LanguageServerSessionTests`, `TerminalAttentionTests`, `CanvasLiveBridgeTests`,
`CanvasAgentActionsTests`, `ViewToolsPolicyTests`, `CanvasAgentConfigureTests`,
`CanvasChannelPromptLaunchTests`, `VoiceSessionIntegrationTests`,
`VoiceShowViewTests`, `TerminalEditorTabTests`, `LanguageServerManagerTests`,
`LanguageIntelligenceCoordinatorTests`, `LanguageServerTrustFlowTests`,
`LanguageServersCatalogModelTests`, `WorkspaceTrustSettingsModelTests`.

- Negative assertions keep a bounded yield drain (`drainPendingTasks`,
  `holdsAfterDrain`, and the two `Task.yield()` calls in the Voice closed-session
  test), because "nothing happens" has no event to wait for.
- A fixed 20 ms `Task.sleep` that waited for a subscriber raced the subscription
  task. Wait on observable state instead. The seam is
  `EditorDocument.editDeltaSubscriberCountForTesting` (read-only).

**Real-time timer tests left unchanged** (the delay is the behaviour under test):
`LanguageServerManagerTests` idle timeout (60 ms with 30, 45 and 120 ms sleeps),
`LanguageIntelligenceCoordinatorTests` 50 and 100 ms negative waits,
`MultiCaretUndoDiagnosticTests`, `LauncherRequestRouterTests` (2 s connection
count) and `CanvasBoardDropRoutingTests` (10 ms). Fix one of them when it fails
under load.

Stress evidence (Swift 6.4.2, Xcode with macOS 27.2 SDK 26B118, Darwin 27.2.0,
Mac17,13): 3 parallel runs with 30 `yes` processes plus ambient load of about 70 to
95, each 495 tests and 3850 tests, all green. Main gate after the later merges:
495 tests in 36 suites and 3870 tests in 314 suites, parallel and `--no-parallel`.

## Later cases (2026-11-29)

- **Meetings live-helper test: a test race, product code correct.** The test "Two tracks that start at once share one live helper" (`MeetingWorkerLiveAndEngineTests`, concurrent start) did not wait for the helper's request line before it checked. The test now awaits the request line. The product code did not change.
- **Launcher IPC listener tests (time-sensitive, not changed).** Tests that use the launcher IPC listener fail **only under heavy parallel load** and pass alone and serially. They recurred across rounds with no code change between them, so they are time-sensitive tests and not code bugs. Nothing was changed. Test files: `Tests/RafuAppTests/LauncherRequestRouterTests.swift` and `Tests/RafuAppTests/Canvas/CanvasBridgeIPCTests.swift` (the handoff did not give the exact test names). The rule stays: re-run the single test alone, then serial; do not edit the test to make a gate green. This is scheduler starvation, so it is not recorded as a failing run or as a passing run.

## Later cases (2026-11-30)

- **A different set fails on each parallel run under load.** With several worktrees building (load average about 40 to 50), the parallel suite failed a different set of time-based tests on each run: remote image redirects, the launcher listener cap, the language-server transport, the meeting process group and the sidebar single click. Each passed alone. The handoff names the groups, not exact test names or counts, and no code changed between the runs. Verdict by the triage table: scheduler starvation. Nothing was changed, and none of it is recorded as a failing or a passing run. Judge only on a quiet machine. The launcher listener cap is the same family as the launcher IPC listener tests in "Later cases (2026-11-29)".
- **A test must not read `NSEvent.modifierFlags`.** It is the live keyboard of the whole login session, so the result depends on the keys held on the machine. The sidebar activation tests now pass their own flags to `activateRow(flags:)`.

## Later cases (2026-12-13)

- **"After-Stop jobs run one at a time" (`Tests/RafuAppTests/Meetings/Speech/Worker/MeetingWorkerClientTests.swift`): a possibly time-sensitive test to watch, not a bug.** It failed once in a parallel run (`launcher.maximumRunning == 1` did not hold). It passed alone and in the next parallel run. No code changed there between those runs. By the triage table in `AGENTS.md` this is scheduler starvation until it recurs. It is not recorded as a failing run or as a passing run. If it fails again across rounds with no code change, treat it as a time-sensitive test and do not grind on it as a product bug. The handoff did not give the test counts of that parallel run or the machine load. Last verified: Swift 6.4.2, macOS 27.2.1, 2026-12-13.

## Later cases (2026-12-28)

Each of these failed one time in a full run while other work used the Mac, and passed alone and in a later full run. The likely cause is load; it is not proven. No test was changed.

- The redirect tests of `RemoteImageLoaderTests` (`Tests/RafuAppTests/RemoteImages/RemoteImageLoaderTests.swift`).
- "A stopped listener ends its accept thread and the same server listens again" (`Tests/RafuAppTests/LauncherRequestRouterTests.swift`): the read gave `EAGAIN`.
- Tests of the note menu, the note caret and clicks on cards (their exact names were not kept).
- "After a pan a card shows a new title, colour, content, size, selection and focus" (`CanvasViewportStepTests`): the rename field was not drawn yet.

## Later cases (2026-12-30)

Lane reports, last checked on macOS 27.3:

- **A random generator that always returns 0 makes `Int.random(in:using:)` loop forever**, because it draws again
  for some values. Use a seeded generator such as SplitMix64 (`ChatViewReferenceTests`).
- **Wait on a real event, not on time.**
- **The board viewport tests (save count) and the permission guide title row test can reach their 60 s limit** when
  the Mac is loaded (load average near 30). They pass alone. On `main` at the voice speech rule commit, the serial
  run passed 8,920 tests; the parallel run had 4 such timeouts. Not recorded as a failing or a passing run.
- **Measure main-actor work around an `await`**, so that the wait is not counted as main-actor time.
- **Headless Chrome has a minimum window width of 500** (prototype checks).

## A board note-menu test that failed one time, with no known cause (2026-12-30)

- **`CanvasNoteMenuStaysTests` "A menu stays over its own edit and the save of it"** (board, the "`@`" menu) failed
  **once in about 60 full runs** on 2026-12-30, in a parallel run, with the Mac awake. Alone it passed 5 of 5, and the
  serial run passed. No notes code changed that day.
  **The cause is not known.** One possible cause: the menu closes on purpose when `boardPlace` (the viewport or the
  card rect) changes, and on a busy Mac the mounted board can still be settling. Nothing was changed.
  By the triage table this is not a bug to grind on, and the run is recorded neither as a failing nor as a passing
  run. If it comes back across rounds with no code change, it is a time-sensitive test.
- **"A pan of one second makes at most four saves"** has a limit of 60 s and took **57.6 s** in a loaded parallel run.
  It can reach its limit on a busy Mac: later that day it did so in two parallel runs (64 s), and alone it took 3 s.
  Nothing was changed. (Same family as the board viewport save-count timeouts
  above.)

Gate on `main` at commit `a2ab265b`: serial passed 1,994 and 7,131 tests. Parallel, with the Mac awake, passed 1,994
and 7,130 of 7,131; the one failure is the note-menu test above. For the battery-sleep failures of the same day, see
[`test-runner-nuances.md`](test-runner-nuances.md).

## Why it matters

CI runs serial, but a parallel run under load is the only mode that exposes a
timing assumption. A test that fails like this wastes rounds: the failure reads
as a code bug, and the advisor-implementor loop is bounded at two rounds. If the
single test passes alone and serial passes, the verdict is scheduler starvation;
see the triage table in `AGENTS.md`.

## Reproduction or evidence

Stress recipe: start 2 `yes > /dev/null` processes per core from a script with a
`trap` that kills them on exit, then run the parallel suite 3 times.

Evidence: 30 `yes` processes on a 15-core machine (ambient load about 27); three
full parallel runs were green (469 tests + 3771 tests each, as reported). Main
after the merges: both modes green, 470 tests in 33 suites and 3801 tests in 308
suites each; the parallel run was the first green parallel run that day.

## Verification

```bash
./script/test.sh                 # parallel
./script/test.sh --no-parallel   # serial, the CI gate
swift test --filter "<exact test name>"   # isolation
```

## Related code, ADRs, and phases

- `VoiceSession.Dependencies.now` (the voice session sources) and
  `VoiceManualClock` plus the `until` helper (the test target); search with
  `rg -n "VoiceManualClock|func until" Tests`
- `Tests/RafuAppTests/PollingSupport.swift` (`TestPolling`, `waitUntil`, `until`,
  `waitUntilOnMain`)
- [`concurrency.md`](concurrency.md),
  [`ensemble-headless-test-rigs.md`](ensemble-headless-test-rigs.md) (bound
  awaits; real-socket flows)
- Phase: [`voice-control.md`](../plans/phases/voice-control.md)
