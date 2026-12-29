import Foundation
import RafuWidgetShared

/// The sentence below each row of Settings ▸ Notch & Island, and why a row is
/// off. A sentence is there only when it adds a fact to the name and the
/// picture. `mac` is the kind of this Mac's screen, not of the example.
nonisolated enum NotchSettingsPresentation {
    typealias Values = MacTopEdge.Settings

    static let companionOff = "The companion is off."
    static let islandOff = "The Dynamic Island is off."

    // MARK: Companion

    static func companion(_ values: Values, mac: NotchCompanionSurface) -> String? {
        guard values.companion else { return "The alert of a terminal can still show." }
        let presence = CompanionPresence.resolve(
            surface: mac, position: values.position, isEnabled: true,
            allowsPill: values.floatingPill)
        return presence == .none
            ? "This Mac has no notch. Turn on the floating pill or choose the menu bar." : nil
    }

    static func position(_ values: Values, mac: NotchCompanionSurface) -> String? {
        if values.position == .menuBar { return "It shows how many agents need you." }
        return switch mac {
        case .notch: nil
        case .island: "A small pill. It shows usage."
        case .pill: "A small pill, if you turn it on."
        }
    }

    static func mascot(_ values: Values) -> String {
        if values.position == .menuBar { return "The menu bar item has no mascot." }
        return values.mascot ? "It reacts to your agents." : "The plain Rafu mark shows."
    }

    static func openOnHoverReason(_ values: Values, mac: NotchCompanionSurface) -> String? {
        if !values.companion { return companionOff }
        if values.position == .menuBar { return "The menu bar item opens with a click." }
        // The rule of the companion, not of this page.
        let canOpen = CompanionHoverPolicy.effectiveOpensOnHover(preference: true, surface: mac)
        return canOpen ? nil : "The pill below the Dynamic Island opens with a click."
    }

    static func floatingPillReason(_ values: Values) -> String? {
        if !values.companion { return companionOff }
        return values.position == .menuBar ? "The companion is in the menu bar." : nil
    }

    // MARK: Panel sections

    static func section(_ section: NotchSection) -> String {
        switch section {
        case .ensembles: "Windows, their Ensembles and the agents that run."
        case .upNext: "Agents that need you or have a reply."
        case .nowPlaying: "What plays on this Mac."
        case .usage: "Limits and token totals."
        case .meetings: "The meeting that records."
        }
    }

    static func sectionReason(_ section: NotchSection, _ values: Values) -> String? {
        // Only Meetings can be missing: macOS is too old for it.
        if !NotchSection.allCases.contains(section) { return "Meetings needs macOS 26 or later." }
        return values.companion ? nil : companionOff
    }

    static func nowPlayingAnyApp(_ isOn: Bool) -> String {
        isOn
            ? "Also browsers and video. No Automation prompt."
            : "Music and Spotify only. macOS asks for Automation."
    }

    // MARK: Alerts

    static func approvalPeek(_ values: Values) -> String? {
        values.approvalPeek ? nil : "Requests show only in Up next."
    }

    static func attention(_ surface: TerminalAttentionSurface) -> String? {
        switch surface {
        case .notification: nil
        case .hud, .both: "You can reply in the alert."
        case .none: "Look at the terminal tab."
        }
    }

    // MARK: Dynamic Island

    static func liveActivity(isOn: Bool, mac: NotchCompanionSurface) -> String? {
        isOn && mac != .island
            ? "This Mac has no Dynamic Island: macOS shows Rafu in the menu bar." : nil
    }

    static let order = "The first active state shows."

    static func requestText(isOn: Bool) -> String {
        guard !isOn else { return "One line of the request, and an Allow button." }
        let part = RafuActivityPresentation.requestPart(
            MacTopEdgeSample.request, slot: 0, showsText: false)
        return "Only “\(RafuActivityPresentation.requestHeadline(part))”, and no Allow button."
    }

    static func liveActivityReason(isSupported: Bool) -> String? {
        isSupported ? nil : LiveActivitySettingsModel.unavailableText
    }

    static func islandReason(isSupported: Bool, isEnabled: Bool) -> String? {
        liveActivityReason(isSupported: isSupported) ?? (isEnabled ? nil : islandOff)
    }

    static func requestTextReason(
        isSupported: Bool, isEnabled: Bool, scenes: RafuActivitySceneSettings
    ) -> String? {
        islandReason(isSupported: isSupported, isEnabled: isEnabled)
            ?? (scenes.isOn(.request) ? nil : "Agent requests is off in the list.")
    }

    /// `status` is the line of the controller; empty before it started.
    static func status(_ status: String, showsControls: Bool) -> String {
        let line = status.isEmpty ? "Not active." : status.hasSuffix(".") ? status : status + "."
        return showsControls ? line : line + " This build shows the island without buttons."
    }
}
