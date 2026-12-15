import Foundation
import RafuWidgetShared

/// The newest credential-free widget snapshot, handed over by the
/// companion's usage refresh (`NotchCompanionModel.publishWidgetSnapshot`).
/// The usage feed reads it; nothing else does.
@MainActor
final class LiveActivityUsageInbox {
    static let shared = LiveActivityUsageInbox()

    private(set) var latest: WidgetUsageSnapshot?
    /// The usage feed's hook, while it runs.
    var onReceive: (@MainActor () -> Void)?

    func receive(_ snapshot: WidgetUsageSnapshot) {
        guard snapshot != latest else { return }
        latest = snapshot
        onReceive?()
    }
}

/// The usage state: percentages and reset dates of at most four agents,
/// from the widget snapshot (`RafuActivityState.UsagePart.make`). No email,
/// no account handle, no token.
@MainActor
final class LiveActivityUsageFeed: RafuActivityFeeding {
    let kind: RafuActivityScene.Kind = .usage

    private let inbox: LiveActivityUsageInbox

    init(inbox: LiveActivityUsageInbox = .shared) {
        self.inbox = inbox
    }

    func hasContent(now: Date) -> Bool {
        part(now: now) != nil
    }

    func contribute(to state: inout RafuActivityState, now: Date) {
        state.usage = part(now: now)
    }

    func start(onChange: @escaping @MainActor (RafuActivityAlert?) -> Void) {
        inbox.onReceive = { onChange(nil) }
    }

    func stop() {
        inbox.onReceive = nil
    }

    private func part(now: Date) -> RafuActivityState.UsagePart? {
        guard let snapshot = inbox.latest else { return nil }
        return RafuActivityState.UsagePart.make(snapshot: snapshot, now: now)
    }
}
