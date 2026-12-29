import Foundation
import RafuCore

/// An order of usage providers as one text, for the preview of a move.
nonisolated struct UsageOrderChoice: RawRepresentable, Hashable, Sendable {
    let order: [UsageProviderID]

    init(_ order: [UsageProviderID]) { self.order = order }

    init?(rawValue: String) {
        order = rawValue.split(separator: ",").compactMap { UsageProviderID(rawValue: String($0)) }
    }

    var rawValue: String { order.map(\.rawValue).joined(separator: ",") }
}

/// What the picture of Settings ▸ Usage shows for one set of values. The rings,
/// the pace, the names and the order come from the policies of the notch and of
/// a terminal title bar. The numbers and the profiles are invented.
nonisolated struct UsageRingsDescription {
    struct Settings: Hashable {
        var mode = UsageDisplayMode.used
        var palette = UsageRingPalette.color
        var titleBarRings = true
        var profileNames = true
        /// The providers that are on, in the order of the user.
        var order: [UsageProviderID] = [.claude, .codex, .openCode, .openCodeGo]

        /// The same values with the one under the pointer. Nothing is stored.
        @MainActor
        func previewed(_ preview: SettingsPreviewModel) -> Settings {
            Settings(
                mode: preview.choice(.ringMode, mode),
                palette: preview.choice(.ringColours, palette),
                titleBarRings: preview.flag(.titleBarRings, titleBarRings),
                profileNames: preview.flag(.profileNames, profileNames),
                order: preview.choice(.notchOrder, UsageOrderChoice(order)).order)
        }
    }

    struct Account: Hashable, Identifiable {
        let provider: UsageProviderID
        let name: String
        let label: String
        let icon: AgentProfileIcon?
        var id: String { label }
    }

    let settings: Settings
    let cluster: UsageRingCluster?
    let pace: (text: String, warning: Bool)?
    let titleLayout: TerminalTitleRingsLayout
    let accounts: [Account]
    /// The start of the Usage list at the notch.
    let first: [UsageProviderID]
    /// The rest of the list.
    let later: [UsageProviderID]

    init(_ settings: Settings) {
        self.settings = settings
        cluster = UsageRingClusterBuilder.make(
            snapshot: Sample.claude, observedAt: Sample.now, mode: settings.mode,
            displayName: Self.name(.claude), now: Sample.now)
        pace = UsageCardPresentation.paceSummary(
            Sample.claude, observedAt: Sample.now, now: Sample.now)
        titleLayout = TerminalTitleRingsLayout.resolve(
            headerWidth: TerminalTitleRingsLayout.ringsMinimumWidth, showsReturnToBoard: false,
            scale: 1, isOn: settings.titleBarRings)
        accounts = [Sample.work, Sample.sideProject].map { profile in
            let provider = profile.kind.usageProvider
            let label = UsageAccountLabels.label(
                for: profile, profiles: Sample.profiles, showsNames: settings.profileNames)
            return Account(
                provider: provider,
                name: settings.profileNames ? "\(Self.name(provider)) · \(label)" : label,
                label: label, icon: settings.profileNames ? profile.icon ?? .fallback : nil)
        }
        let snapshots = UsageProviderID.allCases.filter(settings.order.contains).map {
            Sample.snapshot($0, used: 40)
        }
        let front = UsageDisplayPolicy.frontLine(from: snapshots, order: settings.order)
        first = front.map(\.providerID)
        later = UsageDisplayPolicy.overflow(from: snapshots, frontLine: front).map(\.providerID)
    }

    /// "5-hour session: 29% used".
    var lines: [String] {
        (cluster?.legend ?? []).map { "\($0.title): \($0.percentText) \(settings.mode.word)" }
    }

    var showsTitleBarRings: Bool { titleLayout != .hidden }

    /// "Then: Cursor, Warp", or a space so that the line keeps its height.
    var laterLine: String {
        if first.isEmpty { return "No provider is on" }
        return later.isEmpty ? " " : "Then: " + later.map(Self.name).joined(separator: ", ")
    }

    /// The picture in words, from the same values.
    var result: String {
        var parts = ["Example. \(Self.name(.claude)), " + lines.joined(separator: ", ") + "."]
        parts.append(
            settings.palette == .color
                ? "Each ring has its own colour." : "The rings have one ink at different strengths."
        )
        parts.append(
            showsTitleBarRings
                ? "A terminal title bar shows small rings."
                : "A terminal title bar shows no rings.")
        parts.append(
            "The notch names the profiles " + accounts.map(\.name).joined(separator: " and ") + ".")
        if first.isEmpty {
            parts.append("The Usage list at the notch is empty.")
        } else {
            parts.append(
                "The Usage list at the notch starts with "
                    + first.map(Self.name).joined(separator: ", ") + ".")
            if !later.isEmpty { parts.append(laterLine + ".") }
        }
        return parts.joined(separator: " ")
    }

    static func name(_ id: UsageProviderID) -> String {
        UsageProviderRegistry.descriptor(for: id)?.displayName ?? id.rawValue
    }

    /// Invented numbers, names and folders.
    enum Sample {
        static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        static let fiveHourUsed = 29.0
        static let weeklyUsed = 62.0

        static let claude = UsageSnapshot(
            providerID: .claude,
            windows: [
                UsageWindow(
                    label: "5h", percent: fiveHourUsed, tokens: nil,
                    resetsAt: now.addingTimeInterval(3 * 3_600), windowMinutes: 300),
                UsageWindow(
                    label: "7d", percent: weeklyUsed, tokens: nil,
                    resetsAt: now.addingTimeInterval(3 * 86_400), windowMinutes: 10_080),
            ], costLine: nil, identity: nil)

        static let title = TerminalTitleUsageRingsValue(
            fiveHourUsedPercent: fiveHourUsed, weeklyUsedPercent: weeklyUsed,
            terminalSharePercent: 40)

        static let work = AgentProfile(
            kind: .claude, name: "work", configDirectory: "/example/work",
            icon: AgentProfileIcon(kind: .symbol, value: "briefcase", tint: "info"))
        static let sideProject = AgentProfile(
            kind: .codex, name: "side-project", configDirectory: "/example/side-project",
            icon: AgentProfileIcon(kind: .symbol, value: "hammer", tint: "success"))
        static let profiles = [
            work,
            AgentProfile(kind: .codex, name: "home", configDirectory: "/example/home"),
            sideProject,
        ]

        static func snapshot(_ id: UsageProviderID, used: Double) -> UsageSnapshot {
            UsageSnapshot(
                providerID: id,
                windows: [UsageWindow(label: "5h", percent: used, tokens: nil, resetsAt: nil)],
                costLine: nil, identity: nil)
        }
    }
}
