import RafuCore
import SwiftUI

/// The check state of one profile row: not checked, checking, or a status
/// with its check time. A plain value, so any view can show it.
nonisolated enum AgentProfileCheckState: Equatable, Sendable {
    case notChecked
    case checking
    case checked(AgentProfileStatus, at: Date)

    var status: AgentProfileStatus? {
        guard case .checked(let status, _) = self else { return nil }
        return status
    }
}

/// The words and symbols of a row state (section 14.7 of the plan). Pure, so
/// a test can read each text. Colour is a second signal only.
nonisolated enum AgentProfileStatusPresentation {
    enum Tone: Equatable {
        case good
        case neutral
        case warning
        case bad
    }

    static func symbol(_ state: AgentProfileCheckState) -> String? {
        switch state {
        case .notChecked: "circle.dotted"
        case .checking: nil
        case .checked(let status, _): symbol(status.state)
        }
    }

    static func symbol(_ state: AgentProfileStatus.State) -> String {
        switch state {
        case .signedIn: "checkmark.circle"
        case .signedOut: "circle"
        case .expired: "clock.badge.exclamationmark"
        case .folderMissing: "folder.badge.questionmark"
        case .folderNotConfirmed: "exclamationmark.triangle"
        case .notInstalled: "xmark.circle"
        case .couldNotCheck: "questionmark.circle"
        }
    }

    static func word(_ state: AgentProfileCheckState) -> String {
        switch state {
        case .notChecked: "Not checked"
        case .checking: "Checking"
        case .checked(let status, _): word(status.state)
        }
    }

    static func word(_ state: AgentProfileStatus.State) -> String {
        switch state {
        case .signedIn: "Signed in"
        case .signedOut: "Signed out"
        case .expired: "Sign-in expired"
        case .folderMissing: "Folder is missing"
        case .folderNotConfirmed: "Folder not confirmed"
        case .notInstalled: "Not installed"
        case .couldNotCheck: "Could not check"
        }
    }

    static func tone(_ state: AgentProfileCheckState) -> Tone {
        guard case .checked(let status, _) = state else { return .neutral }
        switch status.state {
        case .signedIn: return .good
        case .signedOut: return .neutral
        case .expired, .couldNotCheck: return .warning
        case .folderMissing, .folderNotConfirmed, .notInstalled: return .bad
        }
    }

    /// The help line under the row. `nil` while a check runs.
    static func help(
        _ state: AgentProfileCheckState,
        kind: AgentProfileKind,
        folder: String?,
        home: String,
        expectedSignIn: AgentProfileSignInKind?,
        now: Date
    ) -> String? {
        switch state {
        case .notChecked:
            return "Select Check."
        case .checking:
            return nil
        case .checked(let status, let at):
            switch status.state {
            case .signedIn:
                let checked = "Checked \(relative(at, now: now))."
                return isOtherKind(status, expected: expectedSignIn)
                    ? "\(checked) Not the sign-in kind you selected." : checked
            case .signedOut:
                return expectedSignIn == .gateway
                    ? "Sign in to use this profile. A company gateway can need a sign-in in the terminal."
                    : "Sign in to use this profile."
            case .expired:
                return "Sign in again."
            case .folderMissing:
                let path = folder.map { AgentProfileSignIn.abbreviated($0, home: home) } ?? "it"
                return "Rafu cannot find \(path). Connect the disk or remove the profile."
            case .folderNotConfirmed:
                return
                    "The agent reported a different folder than this profile. Do not use this profile until you know why."
            case .notInstalled:
                return "\(kind.displayName) is not installed on this Mac."
            case .couldNotCheck:
                return "The agent gave no answer in 5 seconds. Try again."
            }
        }
    }

    /// The tooltip of a compact row: the folder, the email and the help, each
    /// on its own line.
    static func tooltip(
        _ state: AgentProfileCheckState, kind: AgentProfileKind, folder: String, home: String,
        email: String?, expectedSignIn: AgentProfileSignInKind?, now: Date
    ) -> String {
        let help = help(
            state, kind: kind, folder: folder, home: home, expectedSignIn: expectedSignIn, now: now)
        return [AgentProfileSignIn.abbreviated(folder, home: home), email, help]
            .compactMap { $0 }.joined(separator: "\n")
    }

    /// A known kind word that does not match the kind the user selected.
    static func isOtherKind(_ status: AgentProfileStatus, expected: AgentProfileSignInKind?)
        -> Bool
    {
        guard let expected, let word = status.kindWord else { return false }
        switch word {
        case "Subscription": return expected != .subscription
        case "ChatGPT": return expected != .chatGPT && expected != .chatGPTDeviceCode
        default: return false
        }
    }

    /// "Personal, Claude Code profile, Signed in, folder ~/.claude-personal".
    /// With no folder (the compact sidebar row, which gives the folder as the
    /// accessibility value): "Personal, Claude Code profile, Signed in".
    static func accessibilityLabel(
        name: String, kind: AgentProfileKind, state: AgentProfileCheckState, email: String?,
        folder: String?
    ) -> String {
        var parts = ["\(name)", "\(kind.displayName) profile", word(state)]
        if let kindWord = state.status?.kindWord { parts.append(kindWord) }
        if let email { parts.append(email) }
        if let folder { parts.append("folder \(folder)") }
        return parts.joined(separator: ", ")
    }

    static func relative(_ date: Date, now: Date) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// The status of one row: an SF Symbol and a word, with a border. Not a
/// separate accessibility element; the row label holds the word.
struct AgentProfileStatusChip: View {
    @Environment(\.rafuTheme) private var theme
    let state: AgentProfileCheckState

    var body: some View {
        HStack(spacing: 4) {
            if let symbol = AgentProfileStatusPresentation.symbol(state) {
                Image(systemName: symbol)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(AgentProfileStatusPresentation.word(state))
        }
        .font(.rafu(.caption).weight(.semibold))
        .foregroundStyle(colour)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .overlay(Capsule().strokeBorder(colour.opacity(0.7), lineWidth: 1))
        .fixedSize()
        .accessibilityHidden(true)
    }

    private var colour: Color {
        switch AgentProfileStatusPresentation.tone(state) {
        case .good: theme.palette.success
        case .neutral: theme.palette.textSecondary
        case .warning: theme.palette.warning
        case .bad: theme.palette.error
        }
    }
}
