import Foundation
import RafuCore

/// A macOS privacy permission that Rafu can read, request on click, reset
/// after an update, and guide the user through in a floating panel.
nonisolated enum ManagedPermission: String, CaseIterable, Identifiable, Hashable, Sendable {
    case accessibility
    case screenRecording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        }
    }

    var purposeText: String {
        switch self {
        case .accessibility:
            "Lets programs in Rafu terminals move the pointer, click, and type in other apps."
        case .screenRecording:
            "Lets programs in Rafu terminals capture screenshots of the screen."
        }
    }

    var symbolName: String {
        switch self {
        case .accessibility: "cursorarrow"
        case .screenRecording: "record.circle"
        }
    }

    var tccServiceName: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "ScreenCapture"
        }
    }

    var allowedInVersionDefaultsKey: String {
        "permissions.\(rawValue).allowedInVersion"
    }

    var requiresRestartAfterGrant: Bool {
        switch self {
        case .accessibility: false
        case .screenRecording: true
        }
    }
}

/// Every privacy pane that Settings ▸ Permissions can open in System Settings.
nonisolated enum SystemPermissionAnchor: String, CaseIterable, Identifiable, Hashable, Sendable {
    case accessibility
    case screenRecording
    case automation
    case microphone
    case systemAudio
    case notifications

    var id: String { rawValue }

    var settingsURL: URL {
        switch self {
        case .accessibility:
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .screenRecording:
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .automation:
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
        case .microphone:
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        case .systemAudio:
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
        case .notifications:
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        }
    }

    init(_ permission: ManagedPermission) {
        switch permission {
        case .accessibility: self = .accessibility
        case .screenRecording: self = .screenRecording
        }
    }
}

/// The state of the microphone or of the notifications, as macOS reports it.
nonisolated enum SystemMicrophoneAccess: Equatable, Sendable {
    case allowed
    case notAsked
    case denied
}

/// Evaluated state for a permission with a live macOS status check.
nonisolated enum PermissionRowStatus: Equatable, Sendable {
    case allowed
    case notAllowed
    case allowedForOlderCopy(previousVersion: String)

    var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }

    var isOlderCopy: Bool {
        if case .allowedForOlderCopy = self { return true }
        return false
    }
}

/// Visual tone for a permission badge. Always paired with a word and an icon.
nonisolated enum PermissionStatusTone: Equatable, Sendable {
    case positive
    case warning
    case muted
}

/// Accessible word, SF Symbol name, and semantic tone for a permission row.
/// Never communicates state with colour alone.
nonisolated struct PermissionStatusPresentation: Equatable, Sendable {
    let word: String
    let symbolName: String
    let tone: PermissionStatusTone
}

/// An executable path and argument array for a subprocess call.
nonisolated struct PermissionProcessCommand: Equatable, Sendable {
    let executableURL: URL
    let arguments: [String]
}

/// The steps of the floating permission guide, with the current one open.
nonisolated struct PermissionGuide: Equatable, Sendable {
    enum State: Equatable, Sendable { case done, current, next }

    enum Kind: Equatable, Sendable { case openList, addApp, restart }

    struct Step: Identifiable, Equatable, Sendable {
        let kind: Kind
        let number: Int
        let title: String
        let text: String
        let state: State
        /// Shows its text and its buttons.
        let isOpen: Bool

        var id: Int { number }

        var spokenTitle: String {
            let state =
                switch state {
                case .done: "done"
                case .current: "current step"
                case .next: "not done"
                }
            return "Step \(number), \(state): \(title)"
        }
    }

    let steps: [Step]
    let doneTitle: String
    let doneText: String

    var isComplete: Bool { steps.allSatisfy { $0.state == .done } }

    var progressText: String {
        let current = steps.first { $0.state == .current }?.number ?? steps.count
        return isComplete ? "All steps are done" : "Step \(current) of \(steps.count)"
    }
}

/// Confirmation copy for a destructive permission action.
nonisolated struct PermissionConfirmationCopy: Equatable, Sendable {
    let title: String
    let message: String
    let confirmButtonTitle: String
}

/// Pure policy for permission states, words, System Settings links, guide
/// steps, and subprocess argument arrays.
nonisolated enum PermissionGuidePolicy {
    /// Mandatory risk warning shown on the Accessibility and Screen Recording
    /// rows and inside the guide panel.
    static let terminalRiskNotice =
        "Each program that runs in a Rafu terminal can use this permission."

    /// Explains how macOS attributes permissions for terminal programs and
    /// separate helper apps launched with `open`.
    static let helperAppNote =
        "Programs started in a Rafu terminal use the entry of Rafu. An agent that opens its own helper app gets its own entry."

    /// Explains why Screen Recording needs a restart.
    static let screenRecordingRestartNote =
        "Screen Recording takes effect after you restart Rafu."

    static let restartNote =
        "Screen Recording applies after a restart. It stops all terminals and agents in Rafu."

    /// Above the page, after Screen Recording was turned on.
    static let needsRestartNote =
        "Screen Recording is on in System Settings. Restart Rafu to use it. A restart stops all terminals and agents."

    /// Note for Automation (no public macOS status API).
    static let automationDescription =
        "Lets Rafu control Music and Spotify for Now Playing, and lets programs in Rafu terminals control other apps. macOS has no status check for Automation."

    /// Note for Microphone.
    static let microphoneDescription =
        "Used by Voice and Meetings only when you start them."

    /// Note for System Audio (no public macOS status API).
    static let systemAudioDescription =
        "Used by Meetings to record call audio when you start a recording. macOS has no status check for System Audio."

    /// Evaluates the displayed status from the live macOS check, the version in
    /// which this app copy last saw the permission allowed, and the launch
    /// version change.
    static func status(
        isAllowed: Bool,
        allowedInVersion: String?,
        versionChange: AppVersionChange
    ) -> PermissionRowStatus {
        if isAllowed {
            return .allowed
        }
        if let allowedInVersion, !allowedInVersion.isEmpty,
            versionChange.isUpdate || allowedInVersion != versionChange.current
        {
            return .allowedForOlderCopy(previousVersion: allowedInVersion)
        }
        return .notAllowed
    }

    /// True when the user revoked the permission inside the current version
    /// (not after an update), so the stored allowed version should be cleared.
    static func shouldClearStoredVersion(
        isAllowed: Bool,
        allowedInVersion: String?,
        versionChange: AppVersionChange
    ) -> Bool {
        guard !isAllowed, let allowedInVersion, !allowedInVersion.isEmpty else { return false }
        return !versionChange.isUpdate && allowedInVersion == versionChange.current
    }

    static func presentation(
        for status: PermissionRowStatus, needsRestart: Bool = false
    ) -> PermissionStatusPresentation {
        switch status {
        case .allowed where needsRestart:
            PermissionStatusPresentation(
                word: "Restart needed",
                symbolName: "arrow.clockwise",
                tone: .muted)
        case .allowed:
            PermissionStatusPresentation(
                word: "Allowed",
                symbolName: "checkmark.circle.fill",
                tone: .positive)
        case .notAllowed:
            PermissionStatusPresentation(
                word: "Not allowed",
                symbolName: "xmark.circle",
                tone: .muted)
        case .allowedForOlderCopy:
            PermissionStatusPresentation(
                word: "Allowed for an older copy of Rafu",
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning)
        }
    }

    static func microphonePresentation(
        for access: SystemMicrophoneAccess
    ) -> PermissionStatusPresentation {
        switch access {
        case .allowed:
            PermissionStatusPresentation(
                word: "Allowed",
                symbolName: "checkmark.circle.fill",
                tone: .positive)
        case .notAsked:
            PermissionStatusPresentation(
                word: "Not requested",
                symbolName: "questionmark.circle",
                tone: .muted)
        case .denied:
            PermissionStatusPresentation(
                word: "Not allowed",
                symbolName: "xmark.circle",
                tone: .muted)
        }
    }

    static let managedInSystemSettingsPresentation = PermissionStatusPresentation(
        word: "Check in System Settings",
        symbolName: "info.circle",
        tone: .muted)

    /// The steps of the guide. `hasOpenedList`: the user opened the list or
    /// asked macOS from the guide.
    static func guide(
        for permission: ManagedPermission,
        status: PermissionRowStatus,
        needsRestart: Bool,
        hasOpenedList: Bool,
        appName: String
    ) -> PermissionGuide {
        let isOlder = status.isOlderCopy
        var steps: [(PermissionGuide.Kind, String, String)] = [
            (
                .openList, "Open the \(permission.title) list",
                isOlder
                    ? "macOS has an entry for an older copy of \(appName). Click Remove Old Entry… to clear it first, or remove it in the list."
                    : "System Settings opens at the correct list. Ask macOS shows the question of macOS."
            ),
            (
                .addApp, "Add \(appName) and turn on its switch",
                isOlder
                    ? "Select \(appName) in the list and click the minus button. Then drag this icon into the list."
                    : "Drag this icon into the list, or click the plus button and select \(appName)."
            ),
        ]
        if permission.requiresRestartAfterGrant {
            steps.append(
                (
                    .restart, "Restart Rafu",
                    "Screen Recording applies after a restart. A restart stops all terminals and agents in Rafu."
                ))
        }
        let current =
            status.isAllowed
            ? (needsRestart ? steps.count - 1 : steps.count) : hasOpenedList ? 1 : 0
        return PermissionGuide(
            steps: steps.enumerated().map { index, step in
                PermissionGuide.Step(
                    kind: step.0, number: index + 1, title: step.1, text: step.2,
                    state: index < current ? .done : index == current ? .current : .next,
                    // macOS can keep the old answer until the restart, thus the
                    // restart is in reach as soon as the switch can be on.
                    isOpen: index == current || (step.0 == .restart && current == 1))
            },
            doneTitle: "\(appName) has \(permission.title) permission.",
            doneText: "Programs in Rafu terminals can use it now.")
    }

    /// Builds `/usr/bin/tccutil reset <Accessibility|ScreenCapture> <bundleID>`.
    /// Returns `nil` when `bundleIdentifier` is missing or empty so Rafu never
    /// runs a broad or malformed reset.
    static func tccResetCommand(
        for permission: ManagedPermission,
        bundleIdentifier: String?
    ) -> PermissionProcessCommand? {
        guard
            let bundleIdentifier = bundleIdentifier?.trimmingCharacters(
                in: .whitespacesAndNewlines),
            !bundleIdentifier.isEmpty
        else {
            return nil
        }
        return PermissionProcessCommand(
            executableURL: URL(fileURLWithPath: "/usr/bin/tccutil"),
            arguments: ["reset", permission.tccServiceName, bundleIdentifier]
        )
    }

    /// Builds the relaunch command of `AppRelauncher`: a fixed script that
    /// waits until the process `processIdentifier` has exited, then opens the
    /// bundle. The bundle path is an argument, never part of the script. The
    /// quit can take longer than one second (it can wait for a save), so a
    /// fixed sleep is not safe. Returns `nil` when the URL does not point to
    /// an `.app` bundle.
    static func relaunchCommand(
        bundleURL: URL,
        processIdentifier: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> PermissionProcessCommand? {
        guard bundleURL.isFileURL, bundleURL.pathExtension == "app", !bundleURL.path.isEmpty else {
            return nil
        }
        return PermissionProcessCommand(
            executableURL: AppRelauncher.executable,
            arguments: AppRelauncher.arguments(
                processIdentifier: processIdentifier, appURL: bundleURL)
        )
    }

    static func resetConfirmation(
        for permission: ManagedPermission,
        appName: String
    ) -> PermissionConfirmationCopy {
        PermissionConfirmationCopy(
            title: "Remove the old \(permission.title) entry?",
            message:
                "Rafu removes the old \(permission.title) entry for \(appName) from macOS. Then open the guide to add \(appName) again.",
            confirmButtonTitle: "Remove Old Entry")
    }

    static func restartConfirmation() -> PermissionConfirmationCopy {
        PermissionConfirmationCopy(
            title: "Restart Rafu?",
            message: "All terminals and agents in Rafu stop.",
            confirmButtonTitle: "Restart Rafu")
    }

    static func resetSuccessMessage(
        for permission: ManagedPermission,
        appName: String
    ) -> String {
        "Old \(permission.title) entry removed. Open the guide and drag \(appName) into System Settings to add it again."
    }

    static func resetFailureMessage(
        for permission: ManagedPermission,
        exitStatus: Int32?,
        appName: String
    ) -> String {
        let detail = exitStatus.map { " (exit \($0))" } ?? ""
        return
            "Rafu could not remove the old \(permission.title) entry\(detail). Open System Settings, select \(appName) in the list, and click the minus button."
    }
}
