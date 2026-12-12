# Concurrency boundaries

- **Applies to:** Observation state, filesystem work, process I/O, syntax, SSH, Git, AI, and tests
- **Last verified:** Swift 6.3.3, Xcode 26.6, macOS 26.5.2 on 2026-08-17

## Module defaults

`RafuApp` uses Swift 6.2 default `MainActor` isolation because it is a UI/lifecycle module. `RafuCore` and `RafuCLI` remain nonisolated by default so shared value types and command parsing do not acquire accidental UI isolation.

This is a per-target setting. Never infer another target's isolation from app behavior.

## Boundary rules

- UI-visible coordination and `WorkspaceSession` are main-actor isolated.
- Prefer immutable `Sendable` structs/enums across boundaries.
- Use actors only for state that needs an independent serialization domain; do not create forwarding actors with no meaningful state.
- After every `await` inside an actor, revalidate assumptions about mutable actor state.
- Prefer structured concurrency and direct async APIs. Avoid `Task.detached`, fire-and-forget tasks, and broad GCD queues.
- CPU-heavy parsing may need an explicitly concurrent boundary; ordinary async I/O suspends and does not justify manual thread hopping.
- Long-running operations need cancellation ownership and stale-result rejection based on identity/revision.
- Subprocess wrappers must drain stdout and stderr concurrently without blocking an actor or the main thread.
- Never introduce `@unchecked Sendable` merely to silence strict-concurrency diagnostics.

## GCD DispatchSource handler isolation under default-MainActor

- Applies to: `Sources/RafuApp/Services/MemoryPressureMonitor.swift`, `MeetingWorkerSystemSignals` in `Sources/RafuApp/Meetings/Speech/Worker/MeetingsSpeechWorkerRegistration.swift`, and any closure passed to `DispatchSource.setEventHandler`, `setCancelHandler`, `dispatch_source_set_event_handler`, or similar C-callback APIs
- Last verified: Swift 6.4.2, macOS 27.2.1 on 2026-12-13 (first written with Swift 6.2.4, macOS 26.1 on 2026-07-16)

Under a target's default `MainActor` isolation (such as `RafuApp`), a bare closure passed to `DispatchSource.setEventHandler(_:)` is inferred to be `@MainActor`-isolated by the type checker. However, DispatchSource invokes the handler on its target queue (a private serial queue), NOT the main actor. At runtime, Swift 6's strict executor check (`swift_task_isCurrentExecutor`) trips `dispatch_assert_queue` and kills the process with `EXC_BREAKPOINT (SIGTRAP)`.

The compiler does not flag this because the Dispatch handler parameter is not strongly typed to reject a MainActor closure — the mismatch is only detected at runtime when the event fires. CI and unit tests typically miss it because they trigger handlers via testable seams (direct `broadcast()` calls) or do not wait long enough for real system events (memory pressure) to fire.

**Fix:** Mark the handler closure explicitly `@Sendable` (which makes it non-isolated) and hop to the main actor internally:

```swift
newSource.setEventHandler { @Sendable [weak newSource] in
  // Handler runs on the private queue; do non-blocking work here
  Task { @MainActor in
    // Transition to main actor to touch @MainActor state
    self.broadcast(...)
  }
}
```

**Contrast:** A `NotificationCenter.addObserver(forName:object:queue:using:)` block with `queue: .main` DOES run on the main thread, so `MainActor.assumeIsolated { }` there is safe and correct. The navigation-features implementation relies on exactly this (clip-view scroll observer on `.main` queue).

**Why it matters:** This is a platform-specific isolation trap that evades compile-time detection. Real memory pressure is not necessary to reproduce it: a synthetic event on a user-data source with the same handler also traps (verified 2026-12-13). Existing codebase grep for `DispatchSource.setEventHandler` is the verification method. `MemoryPressureMonitor` was the first instance. `MeetingWorkerSystemSignals` was the second (see "Second instance" below). The 2026-12-13 sweep found no other site.

### Second instance: the Meetings critical memory-pressure source (2026-12-13)

Rafu 0.1.33-beta (build 42) crashed on 2026-12-10 on a macOS 27.2.1 Mac (M4 Pro, 24 GB) while Ensemble terminals ran memory-heavy test suites.

- **Crash signature.** `EXC_BREAKPOINT` (`SIGTRAP`) on a `com.apple.root.default-qos` thread. Frames, from the top: `_dispatch_assert_queue_fail`, `dispatch_assert_queue`, `_swift_task_checkIsolatedSwift`, `swift_task_isCurrentExecutorWithFlagsImpl`, closure #1 in `MeetingWorkerSystemSignals.init(process:)`.
- **Cause.** The `@MainActor` `MeetingWorkerSystemSignals.init` passed a bare closure to `setEventHandler` of a critical memory-pressure `DispatchSource` on `.global()`. The Dispatch block parameter is not `@Sendable`. In the default-`MainActor` `RafuApp` target the closure therefore inherits `@MainActor` isolation. The Swift 6 runtime checks the executor at closure entry, so the trap happens when Dispatch runs the closure off the main thread.
- **Changing only the inner `Task` does not help.** The trap is at closure entry, before the body runs. The `@Sendable` mark must be on the outer closure.
- **Why a crash needs no meeting.** The source is installed when Meetings resolves its speech parts (the Meetings window or settings, a recording, or an agent meeting tool). It stays installed. Any later critical memory pressure then kills the app, also when no meeting is active.
- **Fix.** A `nonisolated static func attach(to:action:)` sets the handler as `{ @Sendable in Task { await action() } }`. The source queue stays `.global()`, because the main thread can be blocked during memory pressure.

```swift
// Load-bearing parts only. The full signature is in the source file.
nonisolated static func attach(to:action:)   // nonisolated, so no inherited MainActor
  ...setEventHandler { @Sendable in Task { await action() } }
```

- **Rule: when is a closure unsafe?** A closure is unsafe when the SDK block parameter is not `@Sendable`. `DispatchSource.setEventHandler` and `setCancelHandler` are such parameters. `Process.terminationHandler`, `readabilityHandler`, `DispatchQueue.async` and `NotificationCenter` block observers are `@Sendable` in the SDK, so their closures are not isolated and do not trap.
- **Test method.** `Tests/RafuAppTests/Meetings/Speech/Worker/MeetingWorkerSystemSignalsTests.swift` uses `DispatchSource.makeUserDataAddSource(queue: .global())` with the production `attach`. A user-data source needs no real memory pressure. A regression traps the whole test process (not a normal test failure), so the symptom is a crashed runner.
- **Evidence.**
  - A scratch repro compiled with `-swift-version 6 -default-isolation MainActor` exits 133 (`SIGTRAP`) without `@Sendable` and exits 0 with it.
  - An independent SIL check by Codex showed the executor check in the outer closure before the fix and not after it.
- **Fix location.** Commit bc4038b5 on branch `crash-fixes` (not merged when this note was written).

The verification run for this fix also saw one failure of a Meetings test, "After-Stop jobs run one at a time". It is recorded in [`time-sensitive-tests.md`](time-sensitive-tests.md) (section "Later cases (2026-12-13)"), not as a bug.

## FSEvents bridging under strict concurrency

- Applies to: `Sources/RafuApp/Services/WorkspaceLivenessService.swift`
- Last verified: Swift 6.2.4, macOS 26.1 on 2026-07-13

The FSEvents C callback cannot capture state and is not actor-isolated. The verified pattern: a `nonisolated final class` relay whose only stored property is an `AsyncStream<[String]>.Continuation` (honest `Sendable`, no `@unchecked`), passed through `FSEventStreamContext.info` via `Unmanaged.passUnretained` while the owning `@MainActor` service retains it until after `FSEventStreamInvalidate`. Deliver events with `FSEventStreamSetDispatchQueue` on a private serial queue; the `@MainActor` service consumes the stream with an inherited-isolation `Task`, so classification and UI refresh stay on the main actor without locks. In a default-`MainActor` target the callback must be a file-private `nonisolated func` — a closure literal would infer main-actor isolation and fail `@convention(c)` conversion. Use `kFSEventStreamCreateFlagIgnoreSelf` to suppress the app's own writes, but keep a modification-date guard beside it: a self-triggered buffer reload wipes undo history, and `IgnoreSelf` does not cover child processes (for example spawned `git`). FSEvents reports canonical paths (`/private/tmp`, not `/tmp`), so resolve the watched root once with `resolvingSymlinksInPath().standardizedFileURL` and compare raw event paths against it instead of resolving every event path. Do not write live FSEvents tests — they are timing-flaky; unit-test the pure classifier (`WorkspaceChangeClassifier`) and verify the stream manually.

## Testing rules

Use Swift Testing async test functions and await production APIs directly. Do not synchronize with arbitrary sleeps. When UI models require it, mark the focused test `@MainActor` rather than weakening production isolation.

### Actor test fakes for an imported `nonisolated protocol`

Apple Swift 6.3.3 rejects an actor whose primary declaration directly conforms
to an imported `nonisolated protocol`: the protocol modifier is applied to the
actor's synchronous initializer, where it is invalid. An explicit initializer
does not correct the diagnostic. Keep the actor declaration plain and put the
conformance in a separate extension instead:

```swift
actor SavedLayoutStoreFake {
    // Isolated state and async witnesses.
}

extension SavedLayoutStoreFake: TerminalGroupSavedLayoutStoring {}
```

This keeps the actor's synthesized initializer valid and preserves strict
checking for every async protocol witness. Do not use an `@preconcurrency`
import for this case because it weakens checking for the complete imported
module.

### RafuApp nuances found with the menu bar card (2026-11-15)

- Applies to: `Sources/RafuApp/Notch/`, `Sources/RafuApp/Terminal/NotchCompanionModel.swift`,
  `Sources/RafuApp/Notch/UsageMenuBarItem.swift`, `Tests/RafuAppTests`
- Last verified: Xcode with the macOS 27.2 SDK (26B118), Swift 6 language mode,
  Darwin 27.2.0 (Mac17,13). Build OK; 466 tests in 33 suites (parallel) and 3726
  tests in 301 suites (`--no-parallel`) passed on `main`.

1. **A pure static on a `@MainActor` class needs `nonisolated`.** In the
   `RafuApp` target (default `MainActor`), a pure `static func` declared on a
   `@MainActor` class stays main-actor isolated. A nonisolated test cannot call
   it. Write `nonisolated` before the function. (Types that are `nonisolated`
   as a whole, like `CompanionHost`, need nothing.)
2. **Swift Testing `#expect` cannot hold a mutating call.** Assign the result of
   the mutating call to a local first, then `#expect` the local.
3. **`NSPopoverDelegate.popoverDidClose` is nonisolated.** Sending
   `notification.object` into `MainActor.assumeIsolated` fails region isolation.
   Read the identity first, as an `ObjectIdentifier` (a `Sendable` value), and
   compare it inside `MainActor.assumeIsolated`. The site is
   `UsageMenuBarItem` (`popoverDidClose`).

### Cancellable work owned by a session, and event-driven waiting (D1, 2026-11-15)

- Applies to: `WorkspaceSession` symbol-index tasks, `waitForSymbolIndexBuild()`.
  Last verified: Swift 6.4.2, Xcode with macOS 27.2 SDK (26B118), Darwin 27.2.0,
  Mac17,13. On `main` both modes passed: 495 tests in 36 suites and 3870 tests in
  314 suites.

1. **`Task { [weak self] in guard let self ...; await longWork() }` keeps `self`
   alive for the whole await**, so `deinit` cannot cancel the work. Capture the
   actor (`[weak self, symbolIndex]`), await the work on it, and take `self` only
   after the await. Then closing the window (deinit) cancels the build. Before the
   fix the task kept the session alive for the whole build. The file-name index
   still has this strong-self problem (not fixed).
2. **A task tail must check `Task.isCancelled` after its last `await`**, so a
   superseded task cannot clear state that a newer task now owns.
3. **Event-driven waiter on `@MainActor`:** keep a dictionary of continuations and
   wrap the wait in `withTaskCancellationHandler`. `onCancel` hops back with
   `Task { @MainActor in ... }` to remove and resume the entry. It is race-safe
   because registration runs in one main-actor job. No polling; shed, reset and
   build end wake the waiters.
4. **Timing-free cancellation test:** a child added to an already cancelled
   `TaskGroup` starts cancelled.

See [`workspace-symbol-index.md`](workspace-symbol-index.md) ("Lazy build").

## Verification

```bash
swift build
swift test
rg -n 'Task\.detached|@unchecked Sendable|DispatchQueue|withCheckedContinuation|AsyncStream' Sources Tests
```

Any match is a review target, not automatically a bug. Apply the project-local `swift-concurrency-pro` skill and load only the references relevant to the matched construct.

## Related material

- `Package.swift`
- `Sources/RafuApp/Models/WorkspaceSession.swift`
- `.agents/skills/swift-concurrency-pro/SKILL.md`
- Phase 0 and later process/remote plans
