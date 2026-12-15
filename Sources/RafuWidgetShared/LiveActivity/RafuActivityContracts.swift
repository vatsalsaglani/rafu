import Foundation

/// An alert sent with an activity update (`AlertConfiguration` in the
/// ActivityKit backend). Title and body only; build them with
/// `RafuActivityPresentation`'s alert functions. No meeting title, no agent
/// message, no request text.
public struct RafuActivityAlert: Hashable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

/// One source of content for the activity: the request, meeting, agent-run
/// or usage feed in `RafuApp`. The controller (the single writer of the
/// state) owns the feeds; a feed never sends to ActivityKit itself.
///
/// The controller calls `start(onChange:)` once. The feed calls `onChange`
/// each time its content changes, with an alert when the change deserves
/// one (a new request, a finished run, a ready summary). The controller
/// then reads `hasContent(now:)` of every feed, runs
/// `RafuActivitySceneResolver`, and asks each feed to `contribute` its part.
/// A time-limited flag (the 60-second "finished" and "summary ready") is the
/// feed's own: when it runs out, the feed calls `onChange(nil)`.
@MainActor
public protocol RafuActivityFeeding: AnyObject {
    /// The state this feed fills. One feed for each of the four states.
    var kind: RafuActivityScene.Kind { get }

    /// `true` when the feed has something to show at `now`.
    func hasContent(now: Date) -> Bool

    /// Writes this feed's part into `state` (`request`, `meeting`, `runs` or
    /// `usage`), or sets it to `nil`. Writes no other field.
    func contribute(to state: inout RafuActivityState, now: Date)

    /// Starts observing the app's models.
    func start(onChange: @escaping @MainActor (RafuActivityAlert?) -> Void)

    /// Stops observing. No `onChange` call after this returns.
    func stop()
}

/// What runs an island button. The app's `LiveActivityIntent` copies call
/// the handler the controller registers; the handler applies the rules
/// (the slot of the card on screen, the 0.5 s guard after it changed, the
/// state on, `showsControls`) and does nothing when one does not match.
@MainActor
public protocol RafuActivityIntentHandling: AnyObject {
    /// `true` when the action was applied, `false` when it was ignored.
    @discardableResult
    func perform(_ action: RafuActivityIntentAction) async -> Bool
}
