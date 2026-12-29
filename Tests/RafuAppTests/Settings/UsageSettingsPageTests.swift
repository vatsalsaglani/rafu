import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Settings: the Usage page")
@MainActor
struct UsageSettingsPageTests {
    private typealias Words = UsageSettingsPresentation

    @Test("Each row has one sentence for each state")
    func sentences() {
        #expect(Words.ringColours(.color) == nil)
        #expect(Words.ringColours(.monochrome) == "One ink at different strengths.")
        #expect(Words.titleBarRings(true) == "Small rings on a terminal in an Ensemble.")
        #expect(Words.titleBarRings(false).contains("Show Usage"))
        #expect(Words.profileNames(true) == "In the notch, the menu bar and widgets.")
        #expect(Words.profileNames(false).contains("“Claude 1” or “Codex 2”, with no icon"))
        #expect(Words.order(isEmpty: false).contains("first 4 that have data"))
        #expect(Words.order(isEmpty: true).hasPrefix("Turn on a provider"))
        #expect(Words.afterFirst == "After the first 4")
        #expect(UsageDisplayPolicy.frontLineCap == 4)
    }

    /// The limits and the warnings of the old texts below the settings.
    @Test("The info button still has each limit")
    func limits() {
        func details(_ row: SettingsRowID, has parts: [String]) {
            let text = [row.info.details, row.info.leavesThisMac]
                .compactMap { $0 }.joined(separator: " ")
            for part in parts { #expect(text.contains(part), "\(row): \(part)") }
        }
        details(.ringMode, has: ["Warnings follow the used share"])
        details(.ringColours, has: ["Warning symbols and text keep"])
        details(
            .titleBarRings,
            has: ["estimate for this Mac", "5-hour and weekly", "only when a number", "Show Usage"])
        details(.profileNames, has: ["email never shows"])
        details(.notchOrder, has: ["come after them", "no data"])
        details(
            .usageProviders,
            has: [
                "Never message or prompt content", "only in the Keychain of Rafu",
                "only when you ask", "after an agent turn ends", "each few minutes",
                "api.anthropic.com", "chatgpt.com",
            ])
    }

    @Test("The state of a provider has an icon and words, and only a good state has a tick")
    func states() {
        for good in ["Connected", "Local", "Key stored", "Session imported"] {
            #expect(Words.stateMark(good).symbol == "checkmark")
        }
        for other in ["Not connected", "Off", "No key", "No session", "Unavailable", "Connecting…"]
        {
            #expect(Words.stateMark(other).symbol != "checkmark")
            #expect(Words.stateMark(other).text == other)
        }
        #expect(Words.stateMark("Connection failed").tone == .risk)

        func profile(
            _ connection: UsageSettingsModel.ConnectionState, _ check: AgentProfileCheckState,
            eligible: Bool = false, missing: Bool = false
        ) -> String {
            Words.profileState(
                connection: connection, check: check, isEligible: eligible, isMissing: missing)
        }
        let checked = AgentProfileCheckState.checked(.init(state: .signedIn), at: Date())
        #expect(profile(.connected, .notChecked) == "connected")
        #expect(profile(.connected, .notChecked, missing: true) == "connect again")
        #expect(profile(.connecting, checked) == "connecting")
        #expect(profile(.failed(.cancelled), checked) == "connection failed")
        #expect(profile(.disconnected, .notChecked) == "needs a sign-in check")
        #expect(profile(.disconnected, checked, eligible: true) == "not connected")
        #expect(profile(.disconnected, checked) == "local numbers")
    }

    @Test("A closed row shows the same percent as the rings")
    func numbers() throws {
        let snapshot = UsageRingsDescription.Sample.claude
        for mode in UsageDisplayMode.allCases {
            let card = UsageProviderCardModel(
                snapshot: snapshot, observedAt: nil, isStale: false, hasNetworkConsent: true)
            let line = try #require(Words.numbers(card, mode: mode))
            let cluster = try #require(
                UsageRingClusterBuilder.make(
                    snapshot: snapshot, observedAt: nil, mode: mode, displayName: "Claude",
                    now: UsageRingsDescription.Sample.now))
            for arc in cluster.legend {
                #expect(line.contains("\(arc.shortLabel) \(arc.percentText)"))
            }
            #expect(line.hasSuffix(mode.word))
        }
        let cost = UsageSnapshot(
            providerID: .amp, windows: [], costLine: "$3 of $12", identity: nil)
        #expect(
            Words.numbers(
                UsageProviderCardModel(
                    snapshot: cost, observedAt: nil, isStale: true, hasNetworkConsent: true),
                mode: .used) == "$3 of $12 · last good update")
    }

    // MARK: What Rafu reads and sends

    /// Each server in the source of a provider is in its words, and no other.
    @Test("The words of each provider name each server that its code asks")
    func hosts() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/RafuApp/Usage/Providers")
        let files: [UsageProviderID: [String]] = [
            .claude: ["Claude"], .codex: ["Codex"], .cline: ["Cline"], .openCode: ["OpenCode"],
            .openCodeGo: ["OpenCodeGo"], .cursor: ["Cursor"], .antigravity: ["Antigravity"],
            .grokBuild: ["GrokBuild"], .geminiCLI: ["GeminiCLI"], .kiloCode: ["KiloCode"],
            .copilot: ["Copilot"], .windsurf: ["Windsurf"], .amp: ["Amp"],
            .factoryDroid: ["FactoryDroid"], .openRouter: ["OpenRouter"], .kimi: ["Kimi"],
            .warp: ["Warp"], .qwen: ["Qwen"], .qoder: ["Qoder"],
        ]
        // A source link, the Origin header of Factory, and names of sign-ins in
        // the file of Grok: no request goes there.
        let noRequest: Set<String> = [
            "github.com", "app.factory.ai", "auth.x.ai", "accounts.x.ai",
        ]
        let pattern = /https:\/\/([a-z0-9.\-]+)/
        for id in UsageProviderID.allCases {
            var hosts = Set<String>()
            for name in try #require(files[id]) {
                let source = try String(
                    contentsOf: folder.appending(path: "\(name)Provider.swift"), encoding: .utf8)
                hosts.formUnion(source.matches(of: pattern).map { String($0.1) })
            }
            hosts.subtract(noRequest)
            let words = UsageProviderWords.of(id)
            #expect(Set(words.hosts) == hosts, "\(id)")
            for host in words.hosts { #expect(words.sends?.contains(host) == true, "\(id)") }
            #expect((words.sends == nil) == hosts.isEmpty, "\(id)")
        }
    }

    @Test("The words say when a provider waits for Connect, and which key can come from outside")
    func consent() throws {
        for descriptor in UsageProviderRegistry.all {
            let words = UsageProviderWords.of(descriptor.id)
            switch descriptor.authPattern {
            case .localSessionPiggyback:
                #expect(words.reads.hasPrefix("After Connect"), "\(descriptor.id)")
                #expect(words.sends?.hasPrefix("After Connect") == true, "\(descriptor.id)")
            case .piggybackNetwork:
                #expect(words.reads.contains("After Connect also"), "\(descriptor.id)")
                #expect(words.sends?.hasPrefix("After Connect") == true, "\(descriptor.id)")
            case .localZeroConfig, .unavailable:
                #expect(words.sends == nil, "\(descriptor.id)")
            case .apiKey:
                #expect(words.reads.contains("from the environment"), "\(descriptor.id)")
            case .cookieImport:
                #expect(words.reads.contains("that you import here"), "\(descriptor.id)")
            }
        }
        // The two background runs, with their limits.
        #expect(UsageProviderWords.of(.antigravity).reads.contains("agy -p /usage"))
        #expect(UsageProviderWords.of(.antigravity).reads.contains("once in 5 minutes"))
        #expect(UsageProviderWords.of(.grokBuild).reads.contains("grok usage --json"))
        #expect(UsageProviderWords.of(.grokBuild).reads.contains("once in 15 minutes"))
    }

    @Test("“Leaves this Mac” shows only while a request can go out")
    func leaves() throws {
        #expect(try !UsageSettingsFixture(enabled: [.claude]).model.sendsRequests(accounts: []))
        #expect(try !UsageSettingsFixture(enabled: [.openCode]).model.sendsRequests(accounts: []))
        #expect(
            try UsageSettingsFixture(enabled: [.claude], connected: [.claude]).model
                .sendsRequests(accounts: []))
        #expect(
            try !UsageSettingsFixture(enabled: [], connected: [.claude]).model
                .sendsRequests(accounts: []))
        #expect(try UsageSettingsFixture(enabled: [.amp]).model.sendsRequests(accounts: []))
        let fixture = try UsageSettingsFixture(enabled: [.claude], connectedProfiles: true)
        let accounts = fixture.profiles.store.profiles.map { UsageAccountProfile($0).accountID }
        #expect(fixture.model.sendsRequests(accounts: accounts))
    }

    // MARK: No new read

    /// The page asks for the usage one time and for the state of each key and
    /// each session one time, as before. The fixture fails on each other read.
    @Test("The page, the pointer and the open rows read nothing more than before")
    func reads() async throws {
        _ = NSApplication.shared
        let fixture = try UsageSettingsFixture()
        let everything = UsageSettingsPage.Open(
            more: true, providers: Set(UsageProviderID.allCases))
        let host = NSHostingView(
            rootView: fixture.page(open: everything).frame(width: 700, height: 4_000)
                .rafuTheme(RafuThemeCatalog.indigo)
                .defaultAppStorage(try #require(UserDefaults(suiteName: fixture.suite))))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 700, height: 4_000), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        await PreviewRig.settle(host, 20)
        await fixture.companion.refreshUsage(force: true)?.value
        // The same calls with no page: the model asks one time only.
        await fixture.model.loadInputStatuses()

        let patterns = UsageProviderRegistry.all.map { ($0.id.rawValue, $0.authPattern) }
        var expected = Set<String>()
        for (id, pattern) in patterns {
            if pattern == .apiKey { expected.insert("key \(id)") }
            if pattern == .cookieImport { expected.insert("session \(id)") }
        }
        let calls = fixture.calls.list.filter { $0 != "usage" }
        #expect(Set(calls) == expected)
        #expect(calls.count == expected.count)

        let before = fixture.calls.list
        for (row, value) in hovers {
            fixture.preview.hover(row, value: value, isInside: true)
            await PreviewRig.settle(host, 2)
            fixture.preview.leave(row)
        }
        #expect(fixture.calls.list == before)
        window.contentView = nil
        window.close()
    }

    private let hovers: [(SettingsRowID, SettingsPreviewValue)] = [
        (.ringMode, .choice("remaining")), (.ringColours, .choice("monochrome")),
        (.titleBarRings, .flag(false)), (.profileNames, .flag(false)),
        (.notchOrder, .choice("codex,claude")),
    ]

    @Test("The pointer changes the picture and no stored value")
    func hoverStoresNothing() throws {
        let fixture = try UsageSettingsFixture(enabled: [.claude, .codex])
        let defaults = try #require(UserDefaults(suiteName: fixture.suite))
        let stored = UsageRingsDescription.Settings(order: [.claude, .codex])
        let before = defaults.persistentDomain(forName: fixture.suite)?.keys.sorted()
        for (row, value) in hovers {
            fixture.preview.hover(row, value: value, isInside: true)
            let shown = UsageRingsDescription(stored.previewed(fixture.preview))
            #expect(shown.result != UsageRingsDescription(stored).result, "\(row)")
            fixture.preview.leave(row)
            #expect(stored.previewed(fixture.preview) == stored)
        }
        #expect(defaults.persistentDomain(forName: fixture.suite)?.keys.sorted() == before)
        #expect(fixture.model.stripOrderedEnabledRows().map(\.id) == [.claude, .codex])
        #expect(fixture.companion.usageDisplayMode == .used)
        #expect(fixture.companion.usageRingPalette == .color)
    }

    // MARK: The order

    @Test("A drop puts the provider in the place of the other one")
    func drop() throws {
        let order = [1, 2, 3, 4, 5]
        func moved(_ id: Int, onto target: Int) -> [Int]? {
            guard let move = Words.move(id, onto: target, in: order) else { return nil }
            return Words.reordered(
                full: order, displayed: order, fromOffsets: move.source,
                toOffset: move.destination)
        }
        #expect(moved(1, onto: 3) == [2, 3, 1, 4, 5])
        #expect(moved(5, onto: 1) == [5, 1, 2, 3, 4])
        #expect(moved(2, onto: 2) == nil)
        #expect(moved(9, onto: 2) == nil)
        let choice = UsageOrderChoice([.codex, .claude])
        #expect(UsageOrderChoice(rawValue: choice.rawValue) == choice)
    }
}

@Suite("Settings: the picture of the Usage page")
@MainActor
struct UsageRingsPictureTests {
    private typealias Description = UsageRingsDescription

    private static let orders: [[UsageProviderID]] = [
        [], [.codex], [.claude, .codex, .openCode, .openCodeGo],
        [.grokBuild, .qoder, .codex, .factoryDroid, .cursor, .claude, .antigravity],
        UsageProviderID.allCases,
    ]

    private static var all: [Description.Settings] {
        var all: [Description.Settings] = []
        for mode in UsageDisplayMode.allCases {
            for palette in UsageRingPalette.allCases {
                for rings in [true, false] {
                    for names in [true, false] {
                        for order in orders {
                            all.append(
                                .init(
                                    mode: mode, palette: palette, titleBarRings: rings,
                                    profileNames: names, order: order))
                        }
                    }
                }
            }
        }
        return all
    }

    @Test("The picture shows what the policies say, in each combination")
    func parity() throws {
        #expect(Self.all.count == 80)
        for settings in Self.all {
            let shown = Description(settings)
            let cluster = try #require(shown.cluster)
            let isUsed = settings.mode == .used
            #expect(
                cluster.legend.map(\.percentText) == (isUsed ? ["29%", "62%"] : ["71%", "38%"]))
            #expect(
                shown.lines[0] == "5-hour session: \(isUsed ? "29% used" : "71% remaining")")
            // The warning follows the used share in both modes.
            #expect(shown.pace?.warning == true)
            #expect(
                shown.titleLayout
                    == TerminalTitleRingsLayout.resolve(
                        headerWidth: 400, showsReturnToBoard: false, scale: 1,
                        isOn: settings.titleBarRings))
            #expect(shown.showsTitleBarRings == settings.titleBarRings)
            #expect(
                shown.accounts.map(\.name)
                    == (settings.profileNames
                        ? ["Claude · work", "Codex · side-project"] : ["Claude 1", "Codex 2"]))
            #expect(shown.accounts.allSatisfy { ($0.icon != nil) == settings.profileNames })
            #expect(shown.first == Array(settings.order.prefix(4)))
            #expect(shown.first.count + shown.later.count == settings.order.count)
            #expect(Set(shown.first + shown.later) == Set(settings.order))
            for line in shown.lines + shown.accounts.map(\.name) {
                #expect(shown.result.contains(line))
            }
        }
        // The rest of the list keeps the order of the registry, as at the notch.
        let shown = Description(.init(order: Self.orders[3]))
        #expect(shown.later == [.claude, .cursor, .antigravity])
    }

    /// The picture has the order of the real list, with the same data.
    @Test("The order in the picture is the order of the Usage list at the notch")
    func notchOrder() async throws {
        let ids: [UsageProviderID] = [.claude, .codex, .antigravity, .grokBuild]
        let fixture = try UsageSettingsFixture(enabled: ids, connected: ids)
        let order: [UsageProviderID] = [.grokBuild, .claude, .antigravity, .codex]
        await fixture.companion.refreshUsage(force: true)?.value
        let front = UsageDisplayPolicy.frontLine(
            from: fixture.companion.usageSnapshots, order: order)
        #expect(Description(.init(order: order)).first == front.map(\.providerID))
        #expect(front.count == 4)
    }

    @Test("The picture keeps its height in each state", arguments: [660.0, 340])
    func steady(width: CGFloat) {
        let heights = Set(
            Self.all.map { settings in
                NSHostingView(
                    rootView: UsageRingsPicture(settings: settings).frame(width: width)
                        .environment(\.settingsIsNarrow, width < 400)
                        .rafuTheme(RafuThemeCatalog.indigo)
                ).fittingSize.height
            })
        #expect(heights.count == 1, "\(heights)")
    }

    @Test("Only a provider with an agent icon has one, as on its usage card")
    func icons() {
        #expect(UsageProviderMark.cli(.claude) == .claudeCode)
        #expect(UsageProviderMark.cli(.antigravity) == .antigravity)
        #expect(UsageProviderMark.cli(.grokBuild) == .grokBuild)
        #expect(UsageProviderMark.cli(.openRouter) == nil)
        let card = try? String(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
                .appending(path: "Sources/RafuApp/Views/UsageProviderCardView.swift"),
            encoding: .utf8)
        for id in UsageProviderID.allCases {
            guard let cli = UsageProviderMark.cli(id) else { continue }
            #expect(card?.contains("case .\(id.rawValue): .\(cli.caseName)") == true, "\(id)")
        }
    }
}

extension ConductorCLIID {
    fileprivate var caseName: String { String(describing: self) }
}
