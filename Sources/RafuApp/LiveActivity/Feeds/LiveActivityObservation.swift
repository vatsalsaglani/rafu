import Foundation
import Observation

/// Watches the observable values that `read` reads and calls `apply` with
/// the new value after each change, until `stop()`.
///
/// `read` runs inside `withObservationTracking`; `apply` runs outside it, so
/// what `apply` reads (the controller's rebuild) is not tracked. The
/// tracking fires once for each registration, so it registers again on the
/// next main-actor turn (the `ApprovalPeekController.observe()` pattern).
@MainActor
final class LiveActivityObservation<Value> {
    private let read: @MainActor () -> Value
    private let apply: @MainActor (Value) -> Void
    private var generation = 0
    private var isRunning = false

    init(read: @escaping @MainActor () -> Value, apply: @escaping @MainActor (Value) -> Void) {
        self.read = read
        self.apply = apply
    }

    /// Reads and applies once now, then after each change.
    func start() {
        isRunning = true
        generation += 1
        observe(generation: generation)
    }

    func stop() {
        isRunning = false
        generation += 1
    }

    private func observe(generation: Int) {
        guard isRunning, generation == self.generation else { return }
        let value = withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe(generation: generation) }
        }
        apply(value)
    }
}
