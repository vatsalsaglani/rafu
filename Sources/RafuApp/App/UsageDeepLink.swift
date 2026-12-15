import AppKit
import OSLog

/// Which surface a `rafu://usage` widget link shows. Pure, so each rule has
/// a test.
nonisolated enum UsageDeepLinkTarget: Equatable, Sendable {
    /// The usage glance is a menu bar status item: open its card.
    case menuBarCard
    /// The notch or island panel exists and offers Usage: pin it open on
    /// that section.
    case companionPanel
    /// No companion surface (turned off, or a plain display without the
    /// pill): Settings ▸ Usage.
    case settings

    static func resolve(hasMenuBarItem: Bool, hasPanel: Bool, panelOffersUsage: Bool)
        -> UsageDeepLinkTarget
    {
        if hasMenuBarItem { return .menuBarCard }
        if hasPanel, panelOffersUsage { return .companionPanel }
        return .settings
    }
}

/// The surface a widget or Live Activity link asks for. Pure, so the
/// parser has a test.
nonisolated enum RafuDeepLinkKind: Equatable, Sendable {
    /// `<scheme>://usage`: the usage surface.
    case usage
    /// `<scheme>://requests`: the waiting agent requests (Up next).
    case requests

    /// The kind of an exact link in `scheme`, or `nil` for every other URL.
    static func of(_ url: URL, scheme: String) -> RafuDeepLinkKind? {
        if RafuDeepLink.isUsageLink(url, scheme: scheme) { return .usage }
        if RafuDeepLink.isRequestsLink(url, scheme: scheme) { return .requests }
        return nil
    }
}

/// Receives the widget's and the Live Activity's URLs (`RafuDeepLink`).
/// Accepts exactly `<scheme>://usage` and `<scheme>://requests` for this
/// variant's scheme and ignores every other URL: no parameters, no paths,
/// no files, no processes, no answers. A link that arrives while the app is
/// still launching waits until launch finishes, so the companion's
/// surfaces exist when it is shown.
///
/// Two delivery paths, both ending in `handle(_:)`: an
/// `NSAppleEventManager` `kAEGetURL` handler (installed by the app
/// delegate), and `application(_:open:)`, which AppKit uses when no such
/// handler is installed.
@MainActor
enum UsageDeepLink {
    private static let log = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "deep-link")
    private static var launchFinished = false
    private static var pendingReveal: RafuDeepLinkKind?

    /// This variant's scheme: `rafu` or `rafu-lightning`.
    static var scheme: String {
        RafuDeepLink.scheme(forBundleIdentifier: Bundle.main.bundleIdentifier)
    }

    /// `true` when `url` uses this app's scheme, so the caller takes it out
    /// of the folder-open path whether or not it is accepted.
    static func owns(_ url: URL) -> Bool {
        RafuDeepLink.usesScheme(url, scheme: scheme)
    }

    /// Shows the surface of an exact link; ignores anything else. Never
    /// logs the URL, which a caller controls.
    static func handle(_ url: URL) {
        guard let kind = RafuDeepLinkKind.of(url, scheme: scheme) else {
            log.notice("Ignored a link that is not a Rafu widget link")
            return
        }
        guard launchFinished else {
            pendingReveal = kind
            return
        }
        reveal(kind)
    }

    /// Call once from `applicationDidFinishLaunching`, after the companion
    /// activates. Shows a link that arrived during launch.
    static func launchDidFinish() {
        launchFinished = true
        guard let kind = pendingReveal else { return }
        pendingReveal = nil
        // The next main-actor turn: the status item and panel are created
        // in the same launch pass.
        Task { @MainActor in reveal(kind) }
    }

    private static func reveal(_ kind: RafuDeepLinkKind) {
        NSApp.activate()
        switch kind {
        case .usage:
            NotchCompanionModel.shared.revealUsage(openSettings: openUsageSettings)
        case .requests:
            revealRequests()
        }
    }

    /// The Live Activity's "Open Rafu": Up next (the menu bar card, the
    /// pinned notch or pill panel, or the island card), as the approval
    /// peek's "Answer in Up next". With no surface that shows Up next, the
    /// terminal of the oldest waiting request. Presentation only: nothing
    /// is answered.
    private static func revealRequests() {
        let model = NotchCompanionModel.shared
        if model.canRevealUpNext {
            model.revealUpNext()
            return
        }
        let store = AgentRequestStore.shared
        let oldest = model.allAgentRows
            .compactMap { row in store.current(for: row.id).map { (row, $0.receivedAt) } }
            .min { $0.1 < $1.1 }
        if let row = oldest?.0 { model.focusAgent(row) }
    }

    /// Settings ▸ Usage. SwiftUI's `openSettings` action exists only in a
    /// view, so this performs the app menu's "Settings…" item, which calls
    /// it (`RafuAppCommands`).
    private static func openUsageSettings() {
        SettingsPaneRouter.shared.request(.usage)
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
            let index = appMenu.items.firstIndex(where: {
                $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command
            })
        else { return }
        appMenu.performActionForItem(at: index)
    }
}
