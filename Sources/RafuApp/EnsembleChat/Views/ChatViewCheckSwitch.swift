import Foundation
import Observation
import RafuCore

/// The user wants Rafu to ask an agent to write a view again that Rafu cannot draw.
///
/// The hook helper is another program, so it cannot read the settings. While the
/// answer is yes, one empty file says so (`ReplyViewCheck`).
@Observable
@MainActor
final class ChatViewCheckSwitch {
    static let shared = ChatViewCheckSwitch(
        check: ReplyViewCheck(spool: AgentTrackingPaths(identity: .current).spool))
    nonisolated static let defaultsKey = "ensemble.correctsViews"

    var isOn: Bool {
        didSet { if isOn != oldValue { defaults.set(isOn, forKey: Self.defaultsKey) } }
    }

    /// With the views off, the chat shows the text of each block, so nothing is
    /// wrong.
    var areViewsOn: Bool { viewsAreOn() }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let check: ReplyViewCheck
    @ObservationIgnored private let viewsAreOn: () -> Bool
    @ObservationIgnored private var observation: LiveActivityObservation<Bool>?
    @ObservationIgnored private(set) var writing: Task<Void, Never>?

    init(
        check: ReplyViewCheck, defaults: UserDefaults = .standard,
        viewsAreOn: @escaping () -> Bool = {
            AppearanceSettings.shared.effective.chatReplyViews != .off
        }
    ) {
        self.check = check
        self.defaults = defaults
        self.viewsAreOn = viewsAreOn
        isOn = defaults.object(forKey: Self.defaultsKey) as? Bool ?? true
    }

    /// Writes the file now and after each change. Before this call, a change is
    /// only a setting.
    func start() {
        guard observation == nil else { return }
        observation = LiveActivityObservation { [weak self] in
            guard let self else { return false }
            return isOn && areViewsOn
        } apply: { [weak self] isWanted in
            self?.write(isWanted)
        }
        observation?.start()
    }

    /// In the order of the changes, away from the main actor.
    private func write(_ isWanted: Bool) {
        writing = Task(name: "Tell the hook helper about views") { [check, writing] in
            await writing?.value
            await Self.write(isWanted, check)
        }
    }

    @concurrent nonisolated private static func write(
        _ isWanted: Bool, _ check: ReplyViewCheck
    ) async {
        check.setOn(isWanted)
    }
}
