import Dispatch
import Foundation
import Testing

@testable import RafuApp

@Suite("Meetings speech worker system signals")
struct MeetingWorkerSystemSignalsTests {
    /// Regression for the 0.1.33-beta crash on critical memory pressure. The
    /// handler ran off the main thread but was inferred MainActor-isolated.
    /// If that comes back, the Swift runtime traps (SIGTRAP) and the whole
    /// test process stops; it is not a normal test failure.
    @Test("The memory-pressure handler runs on a global queue without a trap")
    func handlerRunsOffMainWithoutTrap() async {
        let source = DispatchSource.makeUserDataAddSource(queue: .global())
        await confirmation("The action runs once") { ran in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                MeetingWorkerSystemSignals.attach(to: source) {
                    ran()
                    continuation.resume()
                }
                source.resume()
                source.add(data: 1)
            }
        }
        // Keeps the source alive until the action has run.
        source.cancel()
    }
}
