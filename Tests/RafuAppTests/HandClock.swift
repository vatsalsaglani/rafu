import Foundation
import Synchronization

/// Time that moves only when the test moves it.
final class HandClock: Clock {
    struct Instant: InstantProtocol {
        var offset = Duration.zero
        func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
        func duration(to other: Self) -> Duration { other.offset - offset }
        static func < (left: Self, right: Self) -> Bool { left.offset < right.offset }
    }
    private struct State {
        var now = Instant()
        var sleepers: [UUID: (deadline: Instant, wake: CheckedContinuation<Void, any Error>)] = [:]
        var cancelled: Set<UUID> = []
        var sleeps = 0
    }
    private let state = Mutex(State())
    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    var isAwaited: Bool { state.withLock { !$0.sleepers.isEmpty } }
    /// How many times a task asked this clock to wait.
    var sleeps: Int { state.withLock { $0.sleeps } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                let error: (any Error)?? = state.withLock {
                    $0.sleeps += 1
                    if $0.cancelled.remove(id) != nil { return .some(CancellationError()) }
                    if deadline <= $0.now { return .some(nil) }
                    $0.sleepers[id] = (deadline, wake)
                    return nil
                }
                guard let error else { return }
                if let error { wake.resume(throwing: error) } else { wake.resume() }
            }
        } onCancel: {
            let wake = state.withLock {
                let sleeper = $0.sleepers.removeValue(forKey: id)
                if sleeper == nil { $0.cancelled.insert(id) }
                return sleeper?.wake
            }
            wake?.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { value in
            value.now = value.now.advanced(by: duration)
            let due = value.sleepers.filter { $0.value.deadline <= value.now }
            for id in due.keys { value.sleepers[id] = nil }
            return due.values.map(\.wake)
        }
        for wake in due { wake.resume() }
    }
}
