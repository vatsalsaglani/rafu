import SwiftUI

/// The eleven Settings pages. The order of the sidebar is in
/// `SettingsPaneGroup`. `nonisolated` on the primary declaration: the list is
/// inert data, and the target's default `MainActor` isolation would otherwise
/// make even a key path to `title` unformable from a test.
nonisolated enum SettingsPane: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case appearance
    case notch
    case agents
    case ensemble
    case usage
    case voice
    case providers
    case languageServers
    case permissions
    case meetings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .notch: "Notch & Island"
        case .agents: "Agents"
        case .ensemble: "Ensemble"
        case .usage: "Usage"
        case .voice: "Voice"
        case .providers: "Providers & keys"
        case .languageServers: "Language Servers"
        case .permissions: "Permissions"
        case .meetings: "Meetings"
        }
    }

    /// The line beside the title of the page.
    var summary: String {
        switch self {
        case .general: "About, updates, files and Markdown"
        case .appearance: "Looks, theme, text size and layout"
        case .notch: "The companion at the top of the screen, alerts, the Dynamic Island"
        case .agents: "Setup notices, accounts, history, skills"
        case .ensemble: "What agents may do on the board, images, haptics"
        case .usage: "Rings, the order at the notch, providers"
        case .voice: "Talk to Rafu, what goes to OpenAI, cost"
        case .providers: "Keys for commit messages, voice and theme design"
        case .languageServers: "Servers that you install, and the workspaces that you trust"
        case .permissions: "Which feature needs which permission, and the next step"
        case .meetings: "Engines, models, audio, what agents may read"
        }
    }

    var systemImage: RafuGlyph {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .notch: "menubar.rectangle"
        case .agents: "person.2"
        case .ensemble: CanvasBoardState.ensembleSymbol
        case .usage: "gauge.medium"
        case .voice: "waveform"
        case .providers: "key"
        case .languageServers: "server.rack"
        case .permissions: "checkmark.shield"
        case .meetings: "waveform.and.person.filled"
        }
    }
}

/// The groups of the sidebar, from top to bottom.
nonisolated enum SettingsPaneGroup: String, CaseIterable, Identifiable, Sendable {
    case rafu, agents, voice, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rafu: "Rafu"
        case .agents: "Agents"
        case .voice: "Voice"
        case .system: "System"
        }
    }

    var panes: [SettingsPane] {
        switch self {
        case .rafu: [.general, .appearance, .notch]
        case .agents: [.agents, .ensemble, .usage]
        case .voice: [.voice, .meetings]
        case .system: [.providers, .languageServers, .permissions]
        }
    }

    static let orderedPanes = allCases.flatMap(\.panes)
}

/// Pure layout constants for the Settings window.
nonisolated enum SettingsPresentationLayout {
    static let windowWidth: CGFloat = 900
    static let minimumWindowWidth: CGFloat = 640
    /// The fixed width before the sidebar. macOS keeps the frame of the
    /// window, thus a window of this width comes back once after an update.
    static let widthBeforeSidebar: CGFloat = 780
    static let minimumPaneHeight: CGFloat = 460
    /// With options on the Appearance page, its left column needs more height.
    static let idealPaneHeight: CGFloat = AppearanceBuiltOptions.list.isEmpty ? 560 : 678
    static let maximumPaneHeight: CGFloat = 760
    /// The title row, which the page draws in the zone of the traffic lights.
    static let titleRowHeight: CGFloat = 32
    /// Popup buttons size to their content but never narrower than this.
    static let minimumPopupWidth: CGFloat = 140

    /// Below the full width the sidebar shows icons only.
    static func isNarrow(_ width: CGFloat) -> Bool { width < windowWidth }

    /// The sidebar grows with the text, but it leaves the Appearance page its
    /// two columns at each text size.
    static func sidebarWidth(scale: CGFloat, isNarrow: Bool) -> CGFloat {
        isNarrow ? (44 * scale).rounded() : min((174 * scale).rounded(), 200)
    }
}

/// A page and, if the caller knows it, the row to show there.
nonisolated struct SettingsPaneRequest: Equatable, Sendable {
    let pane: SettingsPane
    var row: SettingsRowID?
}

/// A one-shot request to show a Settings page, for entry points outside the
/// Settings window (for example, the notch's "Connect for exact usage…") and
/// for link rows inside it. The caller sets the request and then opens
/// Settings; `RafuSettingsView` takes the request when it appears or when the
/// request changes.
@MainActor
@Observable
final class SettingsPaneRouter {
    static let shared = SettingsPaneRouter()

    private(set) var request: SettingsPaneRequest?

    /// With a row, Settings opens Advanced when the row is there, goes to the
    /// row and marks it one time.
    func request(_ pane: SettingsPane, row: SettingsRowID? = nil) {
        request = SettingsPaneRequest(pane: pane, row: row)
    }

    /// Returns and clears the pending request.
    func takeRequest() -> SettingsPaneRequest? {
        defer { request = nil }
        return request
    }
}
