import Foundation
import Testing

@testable import RafuApp

@Suite("Live Activity settings and a write on another thread")
@MainActor
struct LiveActivitySettingsObserverTests {
    @Test("A background write does not wait for a busy main thread, and arrives later")
    func backgroundWrite() async throws {
        let name = TestDefaultsSuite.name("dev.rafu.live-activity-observer")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let settings = RafuLiveActivitySettings(defaults: defaults)
        #expect(!settings.isEnabled)

        #expect(writeWhileMainThreadIsBusy(name) == .success)
        for _ in 0..<500 where !settings.isEnabled {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(settings.isEnabled)
    }

    /// Holds the main thread until the write is done, for at most 20 seconds.
    private func writeWhileMainThreadIsBusy(_ name: String) -> DispatchTimeoutResult {
        let done = DispatchSemaphore(value: 0)
        let key = RafuLiveActivitySettings.enabledKey
        DispatchQueue(label: "dev.rafu.test.defaults-write").async {
            UserDefaults(suiteName: name)?.set(true, forKey: key)
            done.signal()
        }
        return done.wait(timeout: .now() + 20)
    }
}
