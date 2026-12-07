import Foundation

/// What the user did in Sparkle's update alert.
public enum AppUpdateUserChoice: Equatable, Sendable {
    case install
    case skip
    /// "Remind Me Later" (Sparkle's `dismiss` choice).
    case remindLater
}

/// One small event from the update engine. It holds only a version string,
/// never an appcast item.
public enum AppUpdateEvent: Equatable, Sendable {
    /// A check found a valid update with this display version.
    case found(version: String)
    /// A check found no update.
    case notFound
    case userChose(AppUpdateUserChoice)
    /// The update session ended (also after "Remind Me Later" and Skip).
    case cycleFinished
}

/// Whether an update was found that the user did not install, so the
/// status bar can show "Update available". Pure: the store feeds it engine
/// events and keeps `pendingVersion` in the user defaults.
public struct AppUpdatePendingState: Equatable, Sendable {
    /// The defaults key that keeps the pending version over a restart.
    public static let defaultsKey = "appUpdate.pendingVersion"

    /// The found version that is not installed, or nil.
    public private(set) var pendingVersion: String?
    /// True after the user clicked Install, until the session ends.
    public private(set) var isInstalling: Bool

    /// The version that the status bar shows, or nil.
    public var visibleVersion: String? { isInstalling ? nil : pendingVersion }

    /// Keeps `storedVersion` only when it is higher than the running
    /// version. After an install, the new build drops its own version.
    public init(storedVersion: String?, runningVersion: String) {
        isInstalling = false
        guard let storedVersion,
            let stored = SemanticVersion(storedVersion),
            let running = SemanticVersion(runningVersion),
            stored > running
        else {
            pendingVersion = nil
            return
        }
        pendingVersion = storedVersion
    }

    public mutating func apply(_ event: AppUpdateEvent) {
        switch event {
        case .found(let version):
            let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            pendingVersion = trimmed
            isInstalling = false
        case .notFound:
            pendingVersion = nil
            isInstalling = false
        case .userChose(.skip):
            pendingVersion = nil
        case .userChose(.remindLater):
            isInstalling = false
        case .userChose(.install):
            isInstalling = true
        case .cycleFinished:
            // Never clears the version: it also follows "Remind Me Later".
            // A failed or cancelled install shows the item again.
            isInstalling = false
        }
    }
}
