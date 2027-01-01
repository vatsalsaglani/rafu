import CoreGraphics
import Foundation
import RafuWidgetShared

/// What the top edge of a Mac shows with the settings of Notch & Island. It
/// has no rule of its own: each value is the answer of the policy that the
/// companion, the alerts or the Live Activity use, for a fixed sample. The
/// picture draws it and VoiceOver reads `result`.
nonisolated struct MacTopEdge: Equatable, Sendable {
    /// The part of the picture.
    enum Moment: String, CaseIterable, Sendable {
        case rest, hover, open, alerts, liveActivity

        var title: String {
            switch self {
            case .rest: "At rest"
            case .hover: "Pointer on it"
            case .open: "Open"
            case .alerts: "Alerts"
            case .liveActivity: "Live Activity"
            }
        }
    }

    struct LiveActivity: Equatable, Sendable {
        /// macOS is new enough.
        var isSupported = true
        var isEnabled = false
        var scenes = RafuActivitySceneSettings.default
        var showsRequestText = true
        var nameStyle = RafuActivityNameStyle.off
        var customName = ""
        /// This build can show buttons in the island.
        var showsControls = true
    }

    /// The values of the page. The defaults are those of a new Rafu.
    struct Settings: Equatable, Sendable {
        var companion = true
        var position = UsageGlancePosition.belowIsland
        var mascot = true
        var yarn = RafuMascotYarnLook.theme
        var opensOnHover = true
        var floatingPill = false
        /// A missing section is on.
        var sections: [NotchSection: Bool] = [:]
        var nowPlayingAnyApp = true
        var approvalPeek = true
        var attention = TerminalAttentionSurface.both
        var liveActivity = LiveActivity()
    }

    let mac: NotchCompanionSurface
    let moment: Moment
    let presence: CompanionPresence
    /// The mascot, or the plain mark. The item in the menu bar has neither.
    let showsMascot: Bool
    let yarn: RafuMascotYarnLook
    let hoverState: CompanionHoverState
    /// The panel or the card that is open.
    let host: CompanionHost?
    let sections: [NotchSection]
    let selected: NotchSection?
    let nowPlayingAnyApp: Bool
    let showsApprovalCard: Bool
    let showsAlert: Bool
    let showsNotification: Bool
    /// What macOS shows for Rafu, or `nil`.
    let island: RafuActivityState?
    let scenes: RafuActivitySceneSettings
    let result: String
    /// One line in the picture, only for a fact that it cannot show.
    let fact: String?

    /// - Parameter section: the tab of the section that the user points at.
    init(
        _ settings: Settings, mac: NotchCompanionSurface, moment: Moment,
        section: NotchSection? = nil
    ) {
        self.mac = mac
        self.moment = moment
        showsMascot = settings.mascot
        yarn = settings.yarn
        nowPlayingAnyApp = settings.nowPlayingAnyApp
        presence = CompanionPresence.resolve(
            surface: mac, position: settings.position, isEnabled: settings.companion,
            allowsPill: settings.floatingPill)

        let opensOnHover = CompanionHoverPolicy.effectiveOpensOnHover(
            preference: settings.opensOnHover, surface: mac)
        hoverState =
            switch moment {
            case .hover: CompanionHoverPolicy.onHoverEnter(.resting)
            case .open where mac == .island: CompanionHoverPolicy.onIslandTap(.resting)
            case .open: CompanionHoverPolicy.onClick(.resting)
            case .rest, .alerts, .liveActivity: .resting
            }
        let isPanelOpen =
            presence.showsPanel
            && CompanionHoverPolicy.isPanelOpen(hoverState, opensOnHover: opensOnHover)
        // Only a click opens the card of the menu bar item.
        let isMenuCardOpen = presence.showsMenuBarItem && moment == .open
        host = isPanelOpen ? .panel(on: mac) : isMenuCardOpen ? .menuBar : nil
        let visible = NotchSection.visible(flags: settings.sections)
        sections = host.map { NotchSection.offered(visible, host: $0) } ?? []
        selected =
            sections.isEmpty
            ? nil : NotchSection.selection(remembered: section, visible: sections)

        let isAlerts = moment == .alerts
        showsApprovalCard =
            isAlerts
            && ApprovalPeekPolicy.allowsCard(
                isEnabled: settings.approvalPeek, presence: presence, isPanelOpen: isPanelOpen,
                isMenuPopoverShown: isMenuCardOpen)
        let surfaces = NotchHUDPolicy.surfaces(for: settings.attention, authorized: true)
        let route = CompanionHoverPolicy.companionArbitration(
            hoverState: hoverState, peekShowsPanel: opensOnHover, feedAvailable: mac != .island,
            menuPopoverShown: isMenuCardOpen)
        showsAlert = isAlerts && surfaces.hud && route.showDropDown
        showsNotification = isAlerts && surfaces.notification

        scenes = settings.liveActivity.scenes.normalized()
        // With no island macOS uses the menu bar; only its own part shows it.
        island =
            mac == .island || moment == .liveActivity
            ? MacTopEdgeSample.state(
                settings.liveActivity, isActive: moment == .liveActivity) : nil

        let words = Words(
            settings: settings, mac: mac, moment: moment, presence: presence, host: host,
            sections: sections, card: showsApprovalCard, alert: showsAlert,
            notification: showsNotification, island: island)
        result = words.result
        fact = words.fact
    }
}

/// The fixed example: 3 agents, 1 asks for approval, a meeting that records.
nonisolated enum MacTopEdgeSample {
    static let attention = 1
    static let agents = 3
    static let windows = 2
    static let now = Date(timeIntervalSinceReferenceDate: 0)
    static let command = "npm test"
    static let glance = NotchIslandUsageGlance(
        fraction: 0.29, percentText: "29%", level: .normal, tone: .primary,
        spokenLabel: "Usage: Claude, 5-hour session 29%")

    static let request = RafuActivityPresentation.RequestFacts(
        agentID: "codex", terminalTitle: "build", kind: .command, text: command,
        terminalOnly: false, permitsAccept: true, permitsAcceptForSession: false,
        permitsDecline: true)
    static let meeting = RafuActivityState.MeetingPart(
        started: now.addingTimeInterval(-760))
    static let runs = RafuActivityState.RunsPart(
        rows: ["claudeCode", "codex", "antigravity"].map {
            .init(agentID: $0, terminalTitle: "", phase: .working, since: now)
        })
    static let usage = RafuActivityState.UsagePart(agents: [
        .init(id: "claude", name: "Claude", session: 29, weekly: 41),
        .init(id: "codex", name: "Codex", session: 2, weekly: 12),
    ])

    /// The state that the Live Activity sends with this sample: each state of
    /// the list has content, or none has. `nil`: there is no activity.
    static func state(_ settings: MacTopEdge.LiveActivity, isActive: Bool) -> RafuActivityState? {
        guard settings.isSupported, settings.isEnabled else { return nil }
        let request = RafuActivityPresentation.requestPart(
            request, slot: 0, showsText: settings.showsRequestText)
        let inputs =
            isActive
            ? RafuActivitySceneInputs(
                request: request, meeting: meeting, runs: runs, usage: usage) : .none
        guard
            let scene = RafuActivitySceneResolver.resolve(
                settings: settings.scenes, inputs: inputs,
                keepsAliveWhenIdle: RafuActivityPolicy.keepsAliveWhenIdle)
        else { return nil }
        return RafuActivityState(
            scene: scene, usage: scene == .usage ? usage : nil,
            request: scene == .request ? request : nil,
            meeting: scene == .meeting ? meeting : nil, runs: scene == .agents ? runs : nil,
            showsControls: settings.showsControls,
            wordmark: RafuActivityWordmark.resolve(
                style: settings.nameStyle, custom: settings.customName),
            writtenAt: now)
    }

    /// The screens that the geometry of the companion was checked on.
    static func screen(_ mac: NotchCompanionSurface) -> NotchScreenMetrics {
        switch mac {
        case .notch:
            NotchScreenMetrics(
                frame: CGRect(x: 0, y: 0, width: 1710, height: 1107),
                visibleFrame: CGRect(x: 0, y: 0, width: 1710, height: 1074), safeAreaTopInset: 33,
                auxiliaryTopLeft: CGRect(x: 0, y: 1074, width: 763, height: 33),
                auxiliaryTopRight: CGRect(x: 948, y: 1074, width: 762, height: 33),
                isBuiltin: true)
        case .island:
            NotchScreenMetrics(
                frame: CGRect(x: 0, y: 0, width: 1512, height: 993),
                visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 948), safeAreaTopInset: 40,
                auxiliaryTopLeft: CGRect(x: 0, y: 953, width: 726.5, height: 40),
                auxiliaryTopRight: CGRect(x: 785.5, y: 953, width: 726.5, height: 40),
                isBuiltin: true)
        case .pill:
            NotchScreenMetrics(
                frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1047), safeAreaTopInset: 0,
                auxiliaryTopLeft: nil, auxiliaryTopRight: nil, isBuiltin: true)
        }
    }
}

// MARK: - Words

extension MacTopEdge {
    fileprivate nonisolated struct Words {
        let settings: Settings
        let mac: NotchCompanionSurface
        let moment: Moment
        let presence: CompanionPresence
        let host: CompanionHost?
        let sections: [NotchSection]
        let card: Bool
        let alert: Bool
        let notification: Bool
        let island: RafuActivityState?

        static let noCompanionHere =
            "This display shows no companion. Turn on the floating pill or choose the menu bar."

        var result: String {
            switch moment {
            case .rest: companion
            case .hover: [companion, opening].compactMap { $0 }.joined(separator: " ")
            case .open: openCard
            case .alerts: requestAlert + " " + terminalAlert
            case .liveActivity: liveActivity
            }
        }

        var fact: String? {
            switch moment {
            case .rest: presence == .none && settings.companion ? Self.noCompanionHere : nil
            case .hover: presence == .none ? noCompanion : opening
            case .open: openFact
            case .alerts:
                if card, alert {
                    "The card and the alert never show at the same time."
                } else if settings.approvalPeek, presence == .none {
                    settings.companion
                        ? "This display shows no companion: no card when an agent asks."
                        : "The companion is off: no card when an agent asks."
                } else {
                    nil
                }
            case .liveActivity: liveActivityFact
            }
        }

        // MARK: The companion

        private var noCompanion: String {
            settings.companion
                ? Self.noCompanionHere
                : "No companion shows. The alert of a terminal can still show."
        }

        private var companion: String {
            if presence.showsMenuBarItem {
                return "An item in the menu bar shows your usage and how many agents need you."
            }
            guard presence.showsPanel else { return noCompanion }
            let mark = settings.mascot ? "the mascot" : "the Rafu mark"
            return switch mac {
            case .notch: "A strip at the notch shows \(mark) and your agents."
            case .island: "A small pill below the Dynamic Island shows \(mark) and your usage."
            case .pill: "A small pill below the menu bar shows \(mark) and your agents."
            }
        }

        /// What the pointer does.
        private var opening: String? {
            if presence.showsMenuBarItem { return "The menu bar item opens with a click." }
            guard presence.showsPanel else { return nil }
            if mac == .island { return "The pill opens with a click." }
            return host == nil
                ? "It only becomes wider. A click opens the panel."
                : "The panel opens when the pointer rests on it."
        }

        private var openCard: String {
            guard let host else { return noCompanion }
            let names = sections.map(\.title).joined(separator: ", ")
            let what =
                switch host {
                case .notchPanel:
                    "The panel has \(sections.count) section\(sections.count == 1 ? "" : "s"): \(names)."
                case .islandCard: "The pill opens the usage details."
                case .menuBar: "The card of the menu bar item has: \(names)."
                }
            return [what, openFact].compactMap { $0 }.joined(separator: " ")
        }

        private var openFact: String? {
            guard let host else { return noCompanion }
            let isOn = { (section: NotchSection) in settings.sections[section] ?? true }
            if host == .islandCard {
                return
                    "The pill opens usage only. The sections are for a notch or the menu bar item."
            }
            if !NotchSection.allCases.contains(where: isOn) {
                return host == .menuBar
                    ? "Agents and Usage stay on when each section is off."
                    : "Agents stays on when each section is off."
            }
            guard host == .menuBar else { return nil }
            if !isOn(.usage) { return "Usage always shows in the card of the menu bar item." }
            return isOn(.nowPlaying)
                ? "The card of the menu bar item has no Now Playing." : nil
        }

        // MARK: Alerts

        private var place: String {
            if presence.showsMenuBarItem { return "the menu bar item" }
            return mac == .notch ? "the notch" : "the pill"
        }

        private var requestAlert: String {
            if card { return "When an agent asks for approval, a card shows below \(place)." }
            return presence == .none
                ? "When an agent asks for approval, no card shows. Answer it in the terminal."
                : "When an agent asks for approval, no card shows. The request is in Up next."
        }

        private var terminalAlert: String {
            let below = mac == .notch ? "the notch" : "the menu bar"
            let what =
                switch (alert, notification) {
                case (true, true): "an alert shows below \(below), and macOS shows a notification."
                case (true, false): "an alert shows below \(below)."
                case (false, true): "macOS shows a notification."
                case (false, false): "nothing shows. Look at the terminal tab."
                }
            return "When a terminal needs you, \(what)"
        }

        // MARK: Live Activity

        private static let unsupported =
            "Not available on this Mac: the Dynamic Island needs macOS 27.3 or later."

        private var liveActivityFact: String? {
            let live = settings.liveActivity
            if !live.isSupported { return Self.unsupported }
            guard live.isEnabled else { return nil }
            guard let island else { return "Each state is off: the island shows nothing." }
            if mac != .island {
                return "A Mac with no Dynamic Island shows Rafu in the menu bar."
            }
            return island.scene == .request && !island.showsControls
                ? "This build shows the island without buttons." : nil
        }

        private var liveActivity: String {
            let live = settings.liveActivity
            guard live.isSupported else { return Self.unsupported }
            guard live.isEnabled else { return "Rafu is not in the Dynamic Island." }
            guard let island else { return "Each state is off: the island shows nothing." }
            let place = mac == .island ? "The Dynamic Island" : "The menu bar"
            var sentences = [
                "\(place) shows the first active state of the list: "
                    + "\(RafuActivityPresentation.sceneTitle(island.scene)).",
                RafuActivityPresentation.accessibilityLabel(
                    for: island, now: MacTopEdgeSample.now) + ".",
            ]
            if mac == .island, let part = island.request {
                let names = MacTopEdge.buttonNames(part, showsControls: island.showsControls)
                if !names.isEmpty {
                    sentences.append("Buttons: \(names.joined(separator: ", ")).")
                }
            }
            if let name = island.wordmark { sentences.append("“\(name)” is beside the mascot.") }
            return sentences.joined(separator: " ")
        }
    }

    /// The buttons of the request in the island, in their order.
    nonisolated static func buttonNames(
        _ part: RafuActivityState.RequestPart, showsControls: Bool
    ) -> [String] {
        let buttons = RafuActivityPresentation.requestButtons(
            for: part, showsControls: showsControls)
        return [
            buttons.deny ? "Deny" : nil,
            buttons.openRafu ? RafuActivityPresentation.openButtonTitle(for: part) : nil,
            buttons.allow ? "Allow" : nil,
        ].compactMap { $0 }
    }
}

// MARK: - Rows

nonisolated extension MacTopEdge {
    /// The part that a row changes.
    static func moment(of row: SettingsRowID) -> Moment? {
        switch row {
        case .companion, .companionPosition, .mascot, .mascotYarn, .floatingPill: .rest
        case .openOnHover: .hover
        case .panelAgents, .panelUpNext, .panelNowPlaying, .panelUsage, .panelMeetings,
            .nowPlayingAnyApp:
            .open
        case .approvalPeek, .terminalAttention: .alerts
        case .liveActivity, .liveActivityOrder, .liveActivityRequestText, .liveActivityName,
            .liveActivityCustomName, .liveActivityStatus:
            .liveActivity
        default: nil
        }
    }

    /// The tab that a row changes.
    static func section(of row: SettingsRowID) -> NotchSection? {
        if row == .nowPlayingAnyApp { return .nowPlaying }
        return NotchSection.settingsRows.first { $0.settingsRow == row }
    }
}

nonisolated extension NotchSection {
    /// The sections that have a row in Settings. `allCases` leaves Meetings out
    /// on a macOS that is too old for it; its row stays, with the reason.
    static let settingsRows: [NotchSection] = [.ensembles, .upNext, .nowPlaying, .usage, .meetings]

    /// The row of this section in Settings.
    var settingsRow: SettingsRowID {
        switch self {
        case .ensembles: .panelAgents
        case .upNext: .panelUpNext
        case .nowPlaying: .panelNowPlaying
        case .usage: .panelUsage
        case .meetings: .panelMeetings
        }
    }
}

/// The list of states as a value of the preview.
nonisolated struct LiveActivityScenesChoice: RawRepresentable {
    let rawValue: String
    let scenes: RafuActivitySceneSettings

    init?(rawValue: String) {
        self.rawValue = rawValue
        scenes = .decode(Data(rawValue.utf8))
    }

    init(_ scenes: RafuActivitySceneSettings) {
        rawValue = String(decoding: scenes.encoded(), as: UTF8.self)
        self.scenes = scenes
    }
}

extension MacTopEdge.Settings {
    /// These values with the one under the pointer in its place.
    func previewed(_ preview: SettingsPreviewModel) -> Self {
        var next = self
        next.companion = preview.flag(.companion, companion)
        next.position = preview.choice(.companionPosition, position)
        next.mascot = preview.flag(.mascot, mascot)
        next.yarn = preview.choice(.mascotYarn, yarn)
        next.opensOnHover = preview.flag(.openOnHover, opensOnHover)
        next.floatingPill = preview.flag(.floatingPill, floatingPill)
        for section in NotchSection.settingsRows {
            next.sections[section] = preview.flag(section.settingsRow, sections[section] ?? true)
        }
        next.nowPlayingAnyApp = preview.flag(.nowPlayingAnyApp, nowPlayingAnyApp)
        next.approvalPeek = preview.flag(.approvalPeek, approvalPeek)
        next.attention = preview.choice(.terminalAttention, attention)
        next.liveActivity.isEnabled = preview.flag(.liveActivity, liveActivity.isEnabled)
        next.liveActivity.scenes =
            preview.choice(
                .liveActivityOrder, LiveActivityScenesChoice(liveActivity.scenes)
            ).scenes
        next.liveActivity.showsRequestText = preview.flag(
            .liveActivityRequestText, liveActivity.showsRequestText)
        return next
    }
}
