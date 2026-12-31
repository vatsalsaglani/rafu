# A write to UserDefaults, the main thread and text recognition can wait for each other

- **Applies to:** `NotificationCenter` observers of `UserDefaults.didChangeNotification`, tests with Vision, `FileHandle.readabilityHandler`
- **Last verified:** 2026-12-31, macOS 27.3, Xcode 27.3, Swift 6.2

## What happens

1. **An observer with `queue: .main` makes the poster wait.** `NotificationCenter` runs the block as an operation and the
   post on another thread waits until the main thread has run it. `UserDefaults.set` posts `didChangeNotification` at once, so
   each background write of a setting stops while the main thread is busy.
2. **Vision waits for a thread of the cooperative pool.** `VNImageRequestHandler.perform` is synchronous and waits for work that
   needs a free thread there.
3. Together: a test on the main thread waited for Vision, Vision for a pool thread, and each pool thread (tests that write to
   `UserDefaults`) for the main thread. The parallel test run stood still for an hour with no failure and no output.
4. **A `readabilityHandler` runs again and again at the end of the output.** `availableData` is empty then, and the handler is
   called without a pause until it is `nil`. Normally that lasts some milliseconds; in the hung run it used two cores for an hour.

## Rules

- Observe `UserDefaults.didChangeNotification` with `queue: nil`, and go to the main actor with a `Task` when the post is on
  another thread (`RafuLiveActivitySettings`).
- Call a synchronous Vision request on a `DispatchQueue`, never on the main thread of a test or of the app.
- In each `readabilityHandler`: when the data is empty, set the handler to `nil` and return.

## Evidence and diagnosis

- `sample <pid of swiftpm-testing-helper>`: pool threads in `-[NSOperation waitUntilFinished]` below
  `_CFXNotificationPost`, and the main thread in `TextRecognition`.
- `LiveActivitySettingsObserverTests` holds the main thread during a background write. With `queue: .main` it fails after 20 s.

```bash
./script/test.sh --filter "LiveActivitySettingsObserver|EditorTabVisibility"
```

Related: `docs/references/ci-headless-test-hang.md` (a hang on the hosted runner with no named test; this circle is a possible
cause there, not proved), the rule for test modes in `AGENTS.md`.
