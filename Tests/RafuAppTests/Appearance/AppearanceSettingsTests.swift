import Foundation
import Testing

@testable import RafuApp

private let everyOption = Set(AppearanceOption.allCases)

@Suite("Appearance settings")
@MainActor
struct AppearanceSettingsTests {
    /// Runs `body` with a throwaway defaults suite.
    private func withDefaults(_ body: (UserDefaults, String) throws -> Void) throws {
        let name = TestDefaultsSuite.name("appearance")
        defer { TestDefaultsSuite.remove(name) }
        try body(#require(UserDefaults(suiteName: name)), name)
    }

    private func settings(
        _ defaults: UserDefaults, built: Set<AppearanceOption> = everyOption,
        system: AppearanceSystemSettings = .init()
    ) -> AppearanceSettings {
        AppearanceSettings(defaults: defaults, built: built, system: system)
    }

    // MARK: Keys and values

    @Test("The keys are the ones of the plan")
    func keys() {
        #expect(AppearanceLook.key == "appearance.look")
        #expect(
            AppearanceOption.allCases.map(\.key) == [
                "appearance.interfaceTextSize", "appearance.codeFontSize",
                "appearance.terminalFontSize", "appearance.readingTextSize", "appearance.density",
                "appearance.motion", "appearance.sidebar.style", "appearance.sidebar.pinned",
                "appearance.sidebar.mark", "appearance.sidebar.chatAgents",
                "appearance.chat.runningWork", "appearance.chat.replyViews",
                "appearance.board.cards", "appearance.board.focus",
                "appearance.board.unfocusedTerminals", "appearance.board.messageField",
                "appearance.board.mascot", "appearance.board.replies",
                "appearance.board.emptyState",
                "appearance.effort.control", "appearance.funMode", "appearance.effort.funControl",
                "appearance.notes.liveMarkdown", "appearance.notes.formatBar",
                "appearance.notes.covers",
            ])
    }

    @Test("With no stored value each option has the default of the plan")
    func defaults() throws {
        let plan: [AppearanceOption: AppearanceRaw] = [
            .interfaceTextSize: .text("standard"), .readingTextSize: .text("standard"),
            .density: .text("compact"), .motion: .text("full"), .sidebarStyle: .text("dock"),
            .sidebarPinned: .flag(true), .sidebarMark: .text("solid"),
            .sidebarChatAgents: .text("ownRail"), .chatRunningWork: .text("rows"),
            .chatReplyViews: .text("agent"),
            .boardCards: .text("quiet"),
            .boardFocus: .text("plain"), .boardUnfocusedTerminals: .text("flat"),
            .boardMessageField: .flag(false), .boardMascot: .flag(false),
            .boardReplies: .text("flow"),
            .boardEmptyState: .text("plain"), .effortControl: .text("slider"),
            .funMode: .flag(false), .effortFunControl: .text("gearLever"),
            .notesLiveMarkdown: .flag(false), .notesFormatBar: .flag(true),
            .notesCovers: .flag(true),
        ]
        try withDefaults { defaults, name in
            let settings = settings(defaults)
            #expect(settings.look == .custom)
            for option in AppearanceOption.allCases {
                #expect(option.field.read(settings.effective) == plan[option], "\(option)")
            }
            #expect(settings.changed.isEmpty && !settings.canUndo)
            #expect((defaults.persistentDomain(forName: name) ?? [:]).isEmpty)
        }
    }

    @Test("Each value of each option is stored and read again")
    func roundTrip() throws {
        try withDefaults { defaults, _ in
            for option in AppearanceOption.allCases {
                let raws: [AppearanceRaw] =
                    switch option.field.kind {
                    case .choice(let items): items.map { .text($0.raw) }
                    case .flag: [.flag(true), .flag(false)]
                    case .points: [.points(11), .points(14.5), .points(20)]
                    }
                for raw in raws + raws {
                    let store = settings(defaults)
                    store.set(option, to: raw)
                    #expect(option.field.read(store.chosen) == raw)
                    #expect(option.field.read(settings(defaults).chosen) == raw, "\(option)")
                }
            }
        }
    }

    @Test("An unknown stored value gives the default and stays stored")
    func unknownValues() throws {
        try withDefaults { defaults, _ in
            let unknown: [String: Any] = [
                AppearanceLook.key: "neon",
                AppearanceOption.sidebarStyle.key: "hologram",
                AppearanceOption.boardMascot.key: "yes",
                AppearanceOption.sidebarPinned.key: 0,
                AppearanceOption.codeFontSize.key: 400,
                AppearanceOption.terminalFontSize.key: true,
                AppearanceOption.density.key: ["comfortable"],
            ]
            for (key, value) in unknown { defaults.set(value, forKey: key) }
            let store = settings(defaults)
            #expect(store.look == .custom)
            #expect(store.chosen == AppearanceValues())
            #expect(store.changed.isEmpty)
            // Another change does not touch them, and Undo does not lose them.
            store.set(.motion, to: .text("calm"))
            store.choose(.playful)
            store.undo()
            #expect(store.look == .custom && store.chosen.motion == .calm)
            for (key, value) in unknown {
                #expect(
                    (defaults.object(forKey: key) as? NSObject) == (value as? NSObject), "\(key)")
            }
            #expect(!store.set(.sidebarStyle, to: .text("hologram")))
            #expect(!store.set(.codeFontSize, to: .points(400)))
            #expect(!store.set(.funMode, to: .text("true")))
        }
    }

    @Test("The sidebar styles in their order, and Top is stored as header")
    func sidebarStyles() throws {
        #expect(AppearanceSidebarStyle.allCases.map(\.title) == ["Float", "Grow", "Top", "Dock"])
        try withDefaults { defaults, _ in
            #expect(settings(defaults).chosen.sidebarStyle == .dock)
            #expect(settings(defaults).set(.sidebarStyle, to: .text("header")))
            #expect(defaults.string(forKey: AppearanceOption.sidebarStyle.key) == "header")
            #expect(settings(defaults).chosen.sidebarStyle == .header)
        }
    }

    // MARK: Looks

    @Test("The looks have the values of the plan")
    func looks() {
        var quiet = AppearanceValues()
        quiet.motion = .calm
        quiet.boardMessageField = true
        quiet.boardEmptyState = .thread
        var rafu = AppearanceValues()
        rafu.sidebarStyle = .float
        rafu.boardCards = .stateEdge
        rafu.boardFocus = .glow
        rafu.boardUnfocusedTerminals = .glassSlab
        rafu.boardMessageField = true
        rafu.boardMascot = true
        rafu.boardEmptyState = .pocket
        rafu.effortControl = .ladder
        var playful = rafu
        playful.boardFocus = .spotlight
        playful.funMode = true
        #expect(AppearanceLook.custom.values == AppearanceValues())
        #expect(AppearanceLook.quiet.values == quiet)
        #expect(AppearanceLook.rafu.values == rafu)
        #expect(AppearanceLook.playful.values == playful)
        // A look changes only the options that a look can set.
        for look in AppearanceLook.allCases {
            for option in AppearanceOption.allCases where !option.isSetByLook {
                #expect(
                    option.field.read(look.values) == option.field.read(AppearanceValues()),
                    "\(look) \(option)")
            }
        }
    }

    @Test("A look keeps text sizes and density, and each change of it is marked")
    func changedMarks() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            store.set(.density, to: .text("comfortable"))
            store.set(.codeFontSize, to: .points(15))
            store.set(.sidebarStyle, to: .text("grow"))
            #expect(store.look == .custom)
            #expect(store.changed == [.density, .codeFontSize, .sidebarStyle])
            #expect(store.changesOfLook == 1)

            #expect(store.choose(.rafu))
            #expect(store.chosen.sidebarStyle == .float)
            #expect(store.chosen.density == .comfortable && store.chosen.codeFontSize == 15)
            #expect(store.changed == [.density, .codeFontSize] && store.changesOfLook == 0)

            store.set(.boardFocus, to: .text("plain"))
            #expect(store.look == .rafu && store.changed.contains(.boardFocus))
            // The value of the look, chosen by hand or with "go back", is no change.
            store.set(.boardFocus, to: .text("glow"))
            #expect(!store.changed.contains(.boardFocus))
            store.set(.boardFocus, to: .text("plain"))
            store.set(.boardFocus, to: nil)
            #expect(store.changesOfLook == 0)
            #expect(defaults.object(forKey: AppearanceOption.boardFocus.key) == nil)

            #expect(!store.choose(.rafu), "nothing to change")
            #expect(!store.choose(.custom), "nobody picks Custom")
        }
    }

    @Test("Undo takes back one change, also a look, in one step")
    func undo() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            #expect(!store.undo())
            store.set(.boardCards, to: .text("stateEdge"))
            store.set(.motion, to: .text("off"))
            let before = store.chosen
            store.choose(.playful)
            #expect(store.chosen == AppearanceLook.playful.values)
            #expect(store.undo())
            #expect(store.chosen == before && store.look == .custom)
            #expect(defaults.object(forKey: AppearanceLook.key) == nil)
            // One level only.
            #expect(!store.canUndo && !store.undo())
            #expect(store.chosen == before)
            // A change that changes nothing keeps the entry of the last one.
            store.set(.motion, to: .text("calm"))
            #expect(!store.set(.motion, to: .text("calm")))
            store.undo()
            #expect(store.chosen.motion == .off)
        }
    }

    @Test("Edit > Undo takes back only the last change")
    func undoManager() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            let manager = UndoManager()
            for motion in ["calm", "off"] {
                store.set(.motion, to: .text(motion))
                store.registerUndo(in: manager)
            }
            #expect(manager.undoActionName == "Appearance Change")
            manager.undo()
            #expect(store.chosen.motion == .calm)
            #expect(!manager.canUndo && !store.canUndo)
        }
    }

    @Test("Undo takes back an older setting of the page, and nothing that changed elsewhere")
    func undoOtherSettings() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            let edge = WorkbenchLayoutPreferences.sidebarEdgeKey
            #expect(store.changeOther { $0.set("moss", forKey: "themeChoice") })
            #expect(!store.changeOther { $0.set("moss", forKey: "themeChoice") })
            store.undo()
            #expect(defaults.object(forKey: "themeChoice") == nil)
            store.set(.motion, to: .text("calm"))
            defaults.set("trailing", forKey: edge)  // The View menu, for example.
            store.undo()
            #expect(store.chosen.motion == .full)
            #expect(defaults.string(forKey: edge) == "trailing")
        }
    }

    @Test("Reset goes back to the look and keeps text sizes and density")
    func reset() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            #expect(!store.reset())
            store.choose(.rafu)
            #expect(!store.reset())
            store.set(.interfaceTextSize, to: .text("large"))
            store.set(.boardMascot, to: .flag(false))
            store.set(.motion, to: .text("off"))
            #expect(store.reset())
            #expect(store.look == .rafu && store.changesOfLook == 0)
            #expect(store.chosen.boardMascot && store.chosen.motion == .full)
            #expect(store.chosen.interfaceTextSize == .large)
            store.undo()
            #expect(!store.chosen.boardMascot && store.chosen.motion == .off)
        }
    }

    // MARK: The resolver

    @Test("Each macOS setting changes only its options, and says why")
    func macOSSettings() {
        let chosen = AppearanceLook.playful.values
        func resolve(_ system: AppearanceSystemSettings) -> AppearanceValues {
            AppearanceResolver.resolve(chosen, built: everyOption, system: system)
        }
        func notes(_ system: AppearanceSystemSettings) -> Set<AppearanceOption> {
            let effective = resolve(system)
            return everyOption.filter {
                AppearanceResolver.note(
                    for: $0, chosen: chosen, effective: effective, system: system)?.isFromMacOS
                    == true
            }
        }
        #expect(resolve(.init()) == chosen)
        #expect(notes(.init()).isEmpty)

        var calm = chosen
        calm.motion = .calm
        #expect(resolve(.init(reduceMotion: true)) == calm)
        #expect(notes(.init(reduceMotion: true)) == [.motion])

        var solid = chosen
        solid.boardUnfocusedTerminals = .flat
        #expect(resolve(.init(reduceTransparency: true)) == solid)
        #expect(notes(.init(reduceTransparency: true)) == [.boardUnfocusedTerminals])

        var contrast = solid
        contrast.boardFocus = .plain
        contrast.funMode = false
        #expect(resolve(.init(increaseContrast: true)) == contrast)
        #expect(
            notes(.init(increaseContrast: true)) == [
                .boardUnfocusedTerminals, .boardFocus, .boardCards, .funMode,
            ])
    }

    @Test("Reduce Motion gives Calm at most")
    func calmAtMost() {
        for (stored, result) in [
            (RafuMotionLevel.full, RafuMotionLevel.calm), (.calm, .calm), (.off, .off),
        ] {
            var chosen = AppearanceValues()
            chosen.motion = stored
            let effective = AppearanceResolver.resolve(
                chosen, built: everyOption, system: .init(reduceMotion: true))
            #expect(effective.motion == result)
        }
    }

    @Test("A macOS change reaches the value in effect, not the choice")
    func systemChange() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            store.systemChanged(to: .init(reduceMotion: true))
            #expect(store.effective.motion == .calm && store.chosen.motion == .full)
            #expect(store.note(for: .motion)?.isFromMacOS == true)
            store.systemChanged(to: .init())
            #expect(store.effective.motion == .full && store.note(for: .motion) == nil)
        }
    }

    @Test("No mascot without the message field, and the choice comes back with it")
    func mascotRule() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            store.choose(.rafu)
            #expect(store.effective.boardMascot)
            store.set(.boardMessageField, to: .flag(false))
            #expect(!store.effective.boardMascot && store.chosen.boardMascot)
            #expect(!AppearanceResolver.isAvailable(.boardMascot, effective: store.effective))
            #expect(store.note(for: .boardMascot)?.isFromMacOS == false)
            store.set(.boardMessageField, to: .flag(true))
            #expect(store.effective.boardMascot)
            // The other choice comes back also.
            store.set(.boardMascot, to: .flag(false))
            store.set(.boardMessageField, to: .flag(false))
            store.set(.boardMessageField, to: .flag(true))
            #expect(!store.effective.boardMascot)
        }
    }

    // MARK: The built list

    @Test("With nothing built, no look and no stored value changes Rafu")
    func nothingBuilt() throws {
        try withDefaults { defaults, _ in
            let everything = AppearanceSystemSettings(
                reduceMotion: true, reduceTransparency: true, increaseContrast: true)
            for system in [AppearanceSystemSettings(), everything] {
                let store = settings(defaults, built: [], system: system)
                store.choose(.playful)
                store.set(.interfaceTextSize, to: .text("larger"))
                store.set(.density, to: .text("comfortable"))
                store.set(.motion, to: .text("off"))
                #expect(store.effective == AppearanceValues())
                #expect(store.changed.isEmpty)
            }
        }
    }

    @Test("The replies on the board show with the message field, and no look sets them")
    func boardReplies() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults)
            #expect(store.effective.boardReplies == .flow)
            #expect(CanvasCardAppearance(store).replyMode(wasHidden: false) == nil)
            #expect(CanvasCardAppearance(store).replyMode(wasHidden: true) == .flow)
            #expect(!AppearanceResolver.isAvailable(.boardReplies, effective: store.effective))
            #expect(store.note(for: .boardReplies)?.text == "Shows with the message field.")
            store.set(.boardMessageField, to: .flag(true))
            #expect(CanvasCardAppearance(store).replyMode(wasHidden: false) == .flow)
            #expect(store.note(for: .boardReplies) == nil)
            store.set(.boardReplies, to: .text("slips"))
            store.choose(.rafu)
            #expect(store.effective.boardReplies == .slips)
            #expect(CanvasCardAppearance(store).replyMode(wasHidden: false) == .slips)
            store.set(.boardReplies, to: .text("off"))
            #expect(CanvasCardAppearance(store).replyMode(wasHidden: true) == nil)
            store.undo()
            #expect(store.effective.boardReplies == .slips)
        }
    }

    @Test("Only a built option of a look applies")
    func partlyBuilt() throws {
        try withDefaults { defaults, _ in
            let store = settings(defaults, built: [.boardCards, .boardMascot])
            store.choose(.rafu)
            var expected = AppearanceValues()
            expected.boardCards = .stateEdge
            // The mascot is built, its field is not: no mascot.
            #expect(store.effective == expected)
        }
    }

    // MARK: New install

    @Test("Only a Mac with no trace of Rafu is a new install")
    func newInstallRule() {
        #expect(AppearanceFirstLaunch.isNewInstall(storedKeys: nil, hasSupportFolder: false))
        #expect(AppearanceFirstLaunch.isNewInstall(storedKeys: [], hasSupportFolder: false))
        #expect(!AppearanceFirstLaunch.isNewInstall(storedKeys: nil, hasSupportFolder: true))
        #expect(
            !AppearanceFirstLaunch.isNewInstall(
                storedKeys: ["NSWindow Frame workspace-AppWindow-1"], hasSupportFolder: false))
    }

    @Test("A new install gets the Rafu look, an update keeps Custom")
    func firstLaunch() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        func run(
            _ defaults: UserDefaults, _ domain: String?, folder: URL,
            built: Set<AppearanceOption> = everyOption
        ) -> Bool {
            AppearanceFirstLaunch.run(
                defaults: defaults, domain: domain, supportFolder: folder, built: built)
        }
        try withDefaults { defaults, name in
            #expect(!run(defaults, name, folder: FileManager.default.temporaryDirectory))
            #expect(!run(defaults, nil, folder: missing))
            // No option of a look is built: today's look, and nothing stored.
            #expect(!run(defaults, name, folder: missing, built: []))
            #expect(!run(defaults, name, folder: missing, built: [.density]))
            #expect(settings(defaults).look == .custom)

            #expect(run(defaults, name, folder: missing))
            #expect(settings(defaults).look == .rafu)
            // The second launch, after the user picked another look.
            settings(defaults).choose(.quiet)
            #expect(!run(defaults, name, folder: missing))
            #expect(settings(defaults).look == .quiet)
        }
        // An update from a version that stored no version number.
        try withDefaults { defaults, name in
            defaults.set("0 0 900 600", forKey: "NSWindow Frame workspace-AppWindow-1")
            #expect(!run(defaults, name, folder: missing))
            #expect(settings(defaults).look == .custom)
        }
    }

    @Test("The app looks for a new install before its first write to the defaults")
    func firstLaunchOrder() throws {
        let source = try AppearanceSource.read("App/RafuApp.swift")
        let first = try #require(source.range(of: "AppearanceFirstLaunch.run("))
        for later in ["migrateFrostSpike(", "GrokBuildRosterMigration.run("] {
            #expect(try first.lowerBound < #require(source.range(of: later)).lowerBound)
        }
    }

    @Test("Text size and density come from the store")
    func interfaceScale() {
        #expect(
            RafuInterfaceScale.textSize == AppearanceSettings.shared.effective.interfaceTextSize)
        #expect(RafuInterfaceScale.textSize == .standard)
        #expect(RafuInterfaceScale.density == .compact)
    }
}

/// Source files of the app, for the policy tests.
enum AppearanceSource {
    static func root(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/RafuApp", directoryHint: .isDirectory)
    }

    static func read(_ path: String) throws -> String {
        try String(contentsOf: root().appending(path: path), encoding: .utf8)
    }
}
