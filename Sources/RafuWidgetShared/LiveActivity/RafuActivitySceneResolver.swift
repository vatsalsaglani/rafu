import Foundation

/// Which of the four states have something to show now.
///
/// "Has content": request = a request the island can show; meeting = the
/// recorder records or is paused, or the summary-ready flag is set; agents =
/// at least one agent works, or the finished flag is set; usage = at least
/// one agent with a percentage.
public struct RafuActivitySceneInputs: Equatable, Hashable, Sendable {
    public var withContent: Set<RafuActivityScene.Kind>

    public init(withContent: Set<RafuActivityScene.Kind>) {
        self.withContent = withContent.filter(\.isChoosable)
    }

    public init(
        request: RafuActivityState.RequestPart?, meeting: RafuActivityState.MeetingPart?,
        runs: RafuActivityState.RunsPart?, usage: RafuActivityState.UsagePart?
    ) {
        var kinds = Set<RafuActivityScene.Kind>()
        if request != nil { kinds.insert(.request) }
        if meeting?.hasContent == true { kinds.insert(.meeting) }
        if runs?.hasContent == true { kinds.insert(.agents) }
        if usage?.hasContent == true { kinds.insert(.usage) }
        self.init(withContent: kinds)
    }

    public static let none = RafuActivitySceneInputs(withContent: [])

    public func has(_ kind: RafuActivityScene.Kind) -> Bool { withContent.contains(kind) }
}

/// Picks the state the activity shows. Pure.
public enum RafuActivitySceneResolver {
    /// The first state in the user's order that is on and has content.
    ///
    /// - A state that is off is never returned, also when it is the only one
    ///   with content.
    /// - All four off: `nil` (end the activity).
    /// - At least one on, none with content: `.idle` when
    ///   `keepsAliveWhenIdle` (the shipped behaviour: macOS refuses to start
    ///   an activity while Rafu is not the front app, so the activity stays
    ///   as a quiet face), else `nil`.
    public static func resolve(
        settings: RafuActivitySceneSettings, inputs: RafuActivitySceneInputs,
        keepsAliveWhenIdle: Bool = true
    ) -> RafuActivityScene.Kind? {
        let enabled = settings.enabledOrder
        guard !enabled.isEmpty else { return nil }
        if let kind = enabled.first(where: inputs.has) { return kind }
        return keepsAliveWhenIdle ? .idle : nil
    }
}
