import SwiftUI

/// The ten Settings panes, in toolbar order.
///
/// The standard `Settings` scene hosts them as a `TabView`, which macOS
/// renders as toolbar-style panes (symbol above label). Lifted out of
/// `RafuSettingsView`'s view builder so the set is assertable from a test.
/// `nonisolated` on the primary declaration: the pane list is inert data with
/// no UI of its own, and the target's default `MainActor` isolation would
/// otherwise make even a key path to `title` unformable from a test.
nonisolated enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case general
    case appearance
    case ai
    case voice
    case languageServers
    case usage
    case agents
    case ensemble
    case permissions
    case meetings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .ai: "AI"
        case .voice: "Voice"
        case .languageServers: "Language Servers"
        case .usage: "Usage"
        case .agents: "Agents"
        case .ensemble: "Ensemble"
        case .permissions: "Permissions"
        case .meetings: "Meetings"
        }
    }

    var systemImage: RafuGlyph {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .ai: "sparkles"
        case .voice: "waveform"
        case .languageServers: "server.rack"
        case .usage: "gauge.medium"
        case .agents: "person.2.badge.gearshape"
        case .ensemble: CanvasBoardState.ensembleSymbol
        case .permissions: "lock.shield"
        case .meetings: "waveform.and.person.filled"
        }
    }
}

/// Pure layout constants for the Settings window. Every pane shares one
/// width so switching toolbar panes never jumps horizontally.
nonisolated enum SettingsPresentationLayout {
    /// Wide enough for all ten toolbar panes. At 680 the tenth pane
    /// (Meetings) went into the toolbar's overflow menu, where a Settings
    /// pane item is shown but cannot be chosen.
    static let windowWidth: CGFloat = 780
    static let minimumPaneHeight: CGFloat = 460
    /// With options on the Appearance page, its left column needs more height.
    static let idealPaneHeight: CGFloat = AppearanceBuiltOptions.list.isEmpty ? 560 : 678
    static let maximumPaneHeight: CGFloat = 760
    /// Popup buttons size to their content but never narrower than this.
    static let minimumPopupWidth: CGFloat = 140
}

/// A one-shot request to show a Settings pane, for entry points outside the
/// Settings window (for example, the notch's "Connect for exact usage…").
/// The caller sets the request and then opens Settings; `RafuSettingsView`
/// takes the request when it appears or when the request changes.
@MainActor
@Observable
final class SettingsPaneRouter {
    static let shared = SettingsPaneRouter()

    private(set) var requestedPane: SettingsPane?

    func request(_ pane: SettingsPane) {
        requestedPane = pane
    }

    /// Returns and clears the pending request.
    func takeRequest() -> SettingsPane? {
        defer { requestedPane = nil }
        return requestedPane
    }
}
