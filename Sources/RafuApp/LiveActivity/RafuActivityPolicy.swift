import Foundation
import RafuWidgetShared
import Security

/// Why macOS did not start the Live Activity (`Activity.request` threw).
nonisolated enum RafuActivityStartFailure: Error, Equatable, Hashable, Sendable {
    /// Rafu was not the front app (`ActivityAuthorizationError.visibility`).
    case visibility
    /// The user turned Live Activities off for Rafu in System Settings.
    case denied
    /// macOS does not know this copy of Rafu (for example, it is not in an
    /// Applications folder).
    case unsupportedTarget
    /// Too many activities exist.
    case tooMany
    /// Another error, by its name. Never the state text.
    case other(String)
}

/// The pure rules of the Live Activity controller: when to send, when to
/// alert, when the buttons show, and the texts of each status.
nonisolated enum RafuActivityPolicy {
    /// macOS refuses `Activity.request` while Rafu is not the front app (the
    /// device check of 2026-12-15), so the activity stays as a quiet face
    /// while at least one state is on and none has content.
    static let keepsAliveWhenIdle = true

    /// Usage-only changes are sent at most once in this time.
    static let usageInterval: TimeInterval = 30
    /// With no change, the state is sent again after this time.
    static let keepAliveInterval: TimeInterval = 15 * 60
    /// The usage scene is stale this long after it was written.
    static let usageStaleAge: TimeInterval = 20 * 60
    /// At most one alert in this time.
    static let alertInterval: TimeInterval = 10
    /// "Finished" and "Summary ready" show this long.
    static let flagDuration: TimeInterval = 60
    /// Quit waits at most this long for the activity to end.
    static let quitLimit: Duration = .seconds(1)

    // MARK: Buttons

    /// The island shows buttons only when the system can run them: the app
    /// is signed with a Team ID (ad-hoc signing makes `linkd` refuse the
    /// intents) and the bundle has its App Intents metadata.
    static func showsControls(teamIdentifier: String?, hasIntentsMetadata: Bool) -> Bool {
        guard let teamIdentifier, !teamIdentifier.isEmpty else { return false }
        return hasIntentsMetadata
    }

    // MARK: Sending

    /// The date after which macOS shows the activity as stale: only for the
    /// usage scene, `writtenAt` plus 20 minutes.
    static func staleDate(for state: RafuActivityState) -> Date? {
        state.scene == .usage ? state.writtenAt.addingTimeInterval(usageStaleAge) : nil
    }

    /// `true` when the two values show the same thing (`writtenAt` is not
    /// compared).
    static func sameContent(_ lhs: RafuActivityState, _ rhs: RafuActivityState) -> Bool {
        var lhs = lhs
        lhs.writtenAt = rhs.writtenAt
        return lhs == rhs
    }

    /// `true` when only the usage part differs.
    static func isUsageOnlyChange(from old: RafuActivityState, to new: RafuActivityState) -> Bool {
        guard old.usage != new.usage else { return false }
        var old = old
        old.usage = new.usage
        return sameContent(old, new)
    }

    /// When to send `new`.
    enum SendTiming: Equatable, Sendable {
        /// Nothing changed and the keep-alive is not due.
        case skip
        case now
        /// A usage-only change inside the usage interval: send at this date.
        case at(Date)
    }

    /// Equal content sends nothing, except the keep-alive after 15 minutes.
    /// A usage-only change waits until 30 seconds after the last send. Every
    /// other change (scene, request, meeting, runs, page, controls) is
    /// immediate.
    static func sendTiming(
        new: RafuActivityState, lastSent: RafuActivityState?, lastSentAt: Date?, now: Date
    ) -> SendTiming {
        guard let lastSent, let lastSentAt else { return .now }
        let elapsed = now.timeIntervalSince(lastSentAt)
        if sameContent(new, lastSent) {
            return elapsed >= keepAliveInterval - 0.001 ? .now : .skip
        }
        if isUsageOnlyChange(from: lastSent, to: new), elapsed < usageInterval - 0.001 {
            return .at(lastSentAt.addingTimeInterval(usageInterval))
        }
        return .now
    }

    /// At most one alert in `alertInterval`.
    static func allowsAlert(lastAlertAt: Date?, now: Date) -> Bool {
        guard let lastAlertAt else { return true }
        return now.timeIntervalSince(lastAlertAt) >= alertInterval - 0.001
    }

    // MARK: Texts

    /// The reason in the Settings status line. `retryFailed`: the one retry
    /// also failed, so Rafu does not try again by itself.
    static func failureText(_ failure: RafuActivityStartFailure, retryFailed: Bool = false)
        -> String
    {
        switch failure {
        case .visibility:
            retryFailed
                ? "Rafu was not the front app. Use Start Again."
                : "Rafu was not the front app. Rafu tries again when you go to Rafu."
        case .denied:
            "Live Activities are off for Rafu in System Settings."
        case .unsupportedTarget:
            "macOS does not show Live Activities for this copy of Rafu. Move Rafu to the Applications folder."
        case .tooMany:
            "Too many Live Activities are open."
        case .other(let name):
            "macOS did not accept the Live Activity (\(name))."
        }
    }
}

/// Reads the facts for `RafuActivityPolicy.showsControls` from the running
/// app: its Team ID and its App Intents metadata.
nonisolated enum RafuActivitySigningProbe {
    /// The Team ID of the running app's signature, or `nil` (ad-hoc, not
    /// signed, or the read failed).
    static func teamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
            let staticCode
        else { return nil }
        var information: CFDictionary?
        guard
            SecCodeCopySigningInformation(
                staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess,
            let values = information as? [String: Any]
        else { return nil }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// `true` when `Contents/Resources/Metadata.appintents` is in the bundle.
    static func hasIntentsMetadata(bundle: Bundle = .main) -> Bool {
        guard let resources = bundle.resourceURL else { return false }
        return FileManager.default.fileExists(
            atPath: resources.appending(path: "Metadata.appintents").path)
    }

    static func showsControls(bundle: Bundle = .main) -> Bool {
        RafuActivityPolicy.showsControls(
            teamIdentifier: teamIdentifier(), hasIntentsMetadata: hasIntentsMetadata(bundle: bundle)
        )
    }
}
