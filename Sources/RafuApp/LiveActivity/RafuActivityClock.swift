import Foundation

/// The time source of the Live Activity controller and its feeds: the
/// current date and one-shot timers. Injected, so the tests move the time
/// by hand and never sleep.
@MainActor
protocol RafuActivityClock: AnyObject {
    var now: Date { get }

    /// Calls `action` once, `delay` seconds from now, unless the returned
    /// timer is cancelled first.
    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void)
        -> RafuActivityTimer
}

/// One scheduled call. `cancel()` stops it; a fired timer does nothing on
/// `cancel()`.
@MainActor
final class RafuActivityTimer {
    private var onCancel: (() -> Void)?

    init(onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    func cancel() {
        onCancel?()
        onCancel = nil
    }
}

/// The real clock: `Date()` and a sleeping task on the main actor.
@MainActor
final class RafuActivitySystemClock: RafuActivityClock {
    var now: Date { Date() }

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void)
        -> RafuActivityTimer
    {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(delay, 0)))
            guard !Task.isCancelled else { return }
            action()
        }
        return RafuActivityTimer { task.cancel() }
    }
}
