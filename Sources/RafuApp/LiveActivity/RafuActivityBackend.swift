import Foundation
import RafuWidgetShared

/// The one place that talks to ActivityKit, behind a protocol so the
/// controller is tested with a fake. Rafu has at most one activity.
@MainActor
protocol RafuActivityBackend: AnyObject {
    /// `true` when this Mac and this build can show a Live Activity
    /// (macOS 27.3 or later, the feature compiled in).
    var isSupported: Bool { get }
    /// `true` while the backend holds a started activity that did not end.
    var hasActivity: Bool { get }
    /// Called when macOS or the user ended the activity (not on `end()`).
    var onSystemEnd: (@MainActor () -> Void)? { get set }

    /// Ends every activity of Rafu's type, also one that a killed process
    /// left on screen.
    func endAll() async
    /// Starts the activity. Throws when macOS does not accept it.
    func start(_ state: RafuActivityState, staleDate: Date?) throws(RafuActivityStartFailure)
    /// Sends a new state to the activity, with an optional alert.
    func update(_ state: RafuActivityState, staleDate: Date?, alert: RafuActivityAlert?) async
    /// Drops the activity at once (`hasActivity` is `false` on return) and
    /// gives the work that ends it on screen, or `nil` when there is none.
    /// The controller runs that work in a task, so a rebuild right after
    /// never sends to an activity that is ending.
    func detach() -> (@MainActor () async -> Void)?
}

/// The backend of a Mac or a build without the feature. Nothing starts.
@MainActor
final class UnsupportedActivityBackend: RafuActivityBackend {
    var isSupported: Bool { false }
    var hasActivity: Bool { false }
    var onSystemEnd: (@MainActor () -> Void)?

    func endAll() async {}
    func start(_ state: RafuActivityState, staleDate: Date?) throws(RafuActivityStartFailure) {
        throw .other("unsupported")
    }
    func update(_ state: RafuActivityState, staleDate: Date?, alert: RafuActivityAlert?) async {}
    func detach() -> (@MainActor () async -> Void)? { nil }
}

/// Makes the backend for this Mac and connects the App Intents.
@MainActor
enum RafuActivityBackends {
    /// `true` when this build has the feature (the macOS 27.3 SDK and no
    /// `RAFU_NO_LIVE_ACTIVITY`). Settings hides its section when `false`.
    static var isCompiledIn: Bool {
        #if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
            true
        #else
            false
        #endif
    }

    static func makeDefault() -> any RafuActivityBackend {
        #if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
            if #available(macOS 27.3, *) { return ActivityKitBackend() }
        #endif
        return UnsupportedActivityBackend()
    }

    /// Gives every island button (`RafuActivityIntents.swift`) to `handler`,
    /// by the intent type name.
    static func installIntentHandler(_ handler: @escaping @MainActor (String) async -> Void) {
        #if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
            RafuActivityIntentHook.handler = handler
        #endif
    }
}
