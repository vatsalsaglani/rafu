import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Settings: the list of rows and the search")
struct SettingsRegistryTests {
    private static func titles(_ query: String) -> [String] {
        SettingsSearch.results(for: query).map(\.title)
    }

    @Test("Each row is on exactly one page, in the page's own list")
    func eachRowHasOnePage() {
        let ids = SettingsRegistry.all.map(\.id)
        #expect(ids.count == 95)
        #expect(Set(ids) == Set(SettingsRowID.allCases))
        #expect(Set(ids).count == ids.count)
        let pages: [(SettingsPane, [SettingsRowInfo])] = [
            (.general, SettingsRowsGeneral.all), (.appearance, SettingsRowsAppearance.all),
            (.notch, SettingsRowsNotch.all), (.agents, SettingsRowsAgents.all),
            (.ensemble, SettingsRowsEnsemble.all), (.usage, SettingsRowsUsage.all),
            (.voice, SettingsRowsVoice.all), (.meetings, SettingsRowsMeetings.all),
            (.providers, SettingsRowsProviders.all),
            (.languageServers, SettingsRowsLanguageServers.all),
            (.permissions, SettingsRowsPermissions.all),
        ]
        #expect(pages.count == SettingsPane.allCases.count)
        for (page, rows) in pages {
            #expect(!rows.isEmpty && rows.allSatisfy { $0.page == page }, "\(page)")
        }
    }

    /// The old places of the design's table, with their new pages.
    @Test("The rows of each old place have a new page")
    func oldPlaces() {
        let places: [String: Set<SettingsPane>] = [
            "General › (top)": [.general],
            "General › Updates": [.general],
            "General › Workspace": [.general, .notch],
            "General › Markdown": [.general],
            "General › Notch": [.notch],
            "General › Live Activity": [.notch],
            "General › Ensemble": [.ensemble],
            "Appearance (whole page)": [.appearance],
            "Agents › (top)": [.agents],
            "Agents › Setup notices": [.agents],
            "Agents › Options": [.agents],
            "Agents › Agent History": [.agents],
            "Ensemble › Agent Skill": [.agents],
            "(header of each Ensemble)": [.ensemble],
            "Ensemble › Claude Code Prompt": [.ensemble],
            "Ensemble › Antigravity Prompt": [.ensemble],
            "Ensemble › Full Access Agents": [.ensemble],
            "Ensemble › Images from the web": [.ensemble],
            "Ensemble › Trusted image hosts": [.ensemble],
            "Usage › Display": [.usage],
            "Usage › Notch Strip Order": [.usage],
            "Usage › Providers": [.usage],
            "Voice › Talking to Rafu": [.voice],
            "Voice › Agent Updates": [.voice],
            "Voice › (Share terminal output)": [.voice],
            "Voice › Cost": [.voice],
            "Voice › Model and Voice": [.voice],
            "Voice › Microphone": [.voice],
            "Voice › Personalization": [.voice],
            "Voice › Debugging": [.voice],
            "Meetings › Engines": [.meetings],
            "Meetings › Models": [.meetings],
            "Meetings › Microphone": [.meetings],
            "Meetings › Keep audio": [.meetings],
            "Meetings › Summary": [.meetings],
            "Meetings › Agents": [.meetings],
            "Meetings › Voice": [.meetings],
            "Meetings › Diagnostics": [.meetings],
            "AI › Commit Message Providers": [.providers],
            "Language Servers › Curated Servers": [.languageServers],
            "Language Servers › Packs": [.languageServers],
            "Language Servers › Custom Servers": [.languageServers],
            "Language Servers › Workspace Trust": [.languageServers],
            "Permissions › Computer Use": [.permissions],
            "Permissions › Audio": [.permissions],
            "Permissions › Restart": [.permissions],
        ]
        for (place, pages) in places {
            let rows = SettingsRegistry.all.filter { $0.oldPlace == place }
            #expect(Set(rows.map(\.page)) == pages, "\(place)")
        }
        let known = Set(SettingsRegistry.all.filter { !$0.isNew }.map(\.oldPlace))
        #expect(known.subtracting(places.keys).isEmpty)
    }

    @Test("No text that the user sees says Canvas or Conductor")
    func words() {
        for info in SettingsRegistry.all {
            let shown = [
                info.title, info.section, info.leavesThisMac, info.cost?.text, info.risk,
                info.applies, info.details, info.standard,
            ].compactMap { $0 }
            #expect(!info.title.isEmpty)
            for text in shown {
                #expect(!text.localizedCaseInsensitiveContains("canvas"), "\(info.id)")
                #expect(!text.localizedCaseInsensitiveContains("conductor"), "\(info.id)")
            }
        }
    }

    @Test("The two names that agents read stay the same")
    func namesThatAgentsRead() {
        #expect(SettingsRowID.fullAccess.title == CanvasAgentFullAccess.switchName)
        #expect(CanvasAgentFullAccess.switchName == "Allow Full access agents")
        #expect(SettingsRowID.agentsReadMeetings.title == "Allow agents to read your meetings")
        #expect(SettingsRowID.fullAccess.info.page.title == "Ensemble")
        #expect(SettingsRowID.agentsReadMeetings.info.page.title == "Meetings")
    }

    @Test("A row with a risk is never in Advanced")
    func risksAreInView() {
        let risky = SettingsRegistry.all.filter { $0.risk != nil }
        #expect(
            Set(risky.map(\.id)) == [
                .antigravityTrust, .fullAccess, .accessibility, .screenRecording,
            ])
        #expect(risky.allSatisfy { !$0.isAdvanced })
    }

    @Test("The marks say what leaves this Mac, who pays, the risk and when it applies")
    func marks() {
        #expect(SettingsRowID.fullAccess.info.marks() == [.risk("No sandbox")])
        #expect(SettingsRowID.meetingSummary.info.marks() == [.leavesThisMac, .agentPlan])
        #expect(SettingsRowID.meetingSummary.info.marks(leavesNow: false) == [.agentPlan])
        #expect(SettingsRowID.monthlyLimit.info.marks() == [.costsMoney])
        #expect(SettingsRowID.liveModel.info.marks() == [.applies("Next voice session")])
        #expect(SettingsRowID.voice.info.marks() == [.applies("Next voice session")])
        #expect(SettingsRowID.mascot.info.marks().isEmpty)
    }

    // MARK: Search

    @Test(
        "A new or an old name finds its row first",
        arguments: [
            ("canvas", SettingsRowID.keepOrb), ("approval peek", .approvalPeek),
            ("terminal attention", .terminalAttention), ("ring colors", .ringColours),
            ("development-channel", .channelPrompt), ("monthly cap", .monthlyLimit),
            ("Claude Code's channel", .channelPrompt), ("show the orb", .keepOrb),
            ("when a terminal needs you", .terminalAttention),
        ])
    func names(query: String, row: SettingsRowID) {
        #expect(SettingsSearch.results(for: query).first?.target == .row(row))
    }

    @Test(
        "The live model of voice is found by the words of OpenAI", arguments: ["gpt-live", "model"])
    func liveModel(query: String) {
        let found = SettingsSearch.results(for: query).map(\.target)
        #expect(found.contains(.row(.liveModel)))
        let rows = SettingsRowsVoice.all.map(\.id)
        #expect(rows.firstIndex(of: .liveModel)! + 1 == rows.firstIndex(of: .voice)!)
    }

    @Test(
        "The engine with speech on this Mac is found by its words, also by words that Rafu avoids",
        arguments: [
            ("local", [SettingsRowID.voiceEngine, .speechFiles, .macVoice, .stopByVoice]),
            ("offline voice", [.voiceEngine, .speechFiles, .macVoice, .stopByVoice]),
            ("apple voice", [.voiceEngine, .macVoice]),
            ("microphone", [.voiceEngine, .voiceMicrophone, .stopByVoice]),
            ("download speech", [.speechFiles]), ("nemotron", [.localHearing]),
            ("recognition", [.localHearing, .speechFiles]), ("supertonic", [.naturalVoice]),
            ("laugh", [.soundEffects]), ("mira", [.macVoice, .naturalVoice]),
            ("gpt-live", [.voiceEngine, .liveModel]),
        ])
    func localEngine(query: String, rows: [SettingsRowID]) {
        let found = SettingsSearch.results(for: query).map(\.target)
        for row in rows { #expect(found.contains(.row(row)), "\(query): \(row)") }
    }

    @Test("Each built row is found by its own new name and by its old one")
    func everyRowIsFound() {
        for info in SettingsRegistry.all where info.isBuilt {
            for name in [info.title, info.oldTitle] where !name.isEmpty {
                let found = SettingsSearch.results(for: name).contains {
                    $0.target == .row(info.id)
                }
                #expect(found, "\(info.id): \(name)")
            }
        }
    }

    @Test("All words must match, in any order and any case")
    func allWords() {
        #expect(Self.titles("MASCOT rafu show").contains("Show the Rafu mascot"))
        #expect(SettingsSearch.results(for: "mascot zebra").isEmpty)
        #expect(SettingsSearch.results(for: "  ").isEmpty)
    }

    @Test("Rows in Advanced and the words of a page or a section count")
    func advancedAndPlaces() throws {
        let debug = try #require(SettingsSearch.results(for: "debug transcript").first)
        #expect(debug.target == .row(.debugTranscript) && debug.place.hasPrefix("Voice › "))
        let alerts = SettingsSearch.results(for: "alerts notch").map(\.target)
        #expect(alerts.contains(.row(.approvalPeek)))
    }

    @Test("A row that no page shows yet is not found")
    func rowsToCome() {
        let missing = SettingsRegistry.all.filter { !$0.isBuilt }
        #expect(missing.map(\.id) == [.fullDiskAccess])
        for info in missing {
            let found = SettingsSearch.results(for: info.title).contains {
                $0.target == .row(info.id)
            }
            #expect(!found)
        }
    }

    @Test("Each option of the Appearance page is found, also Replies on the board")
    func appearanceOptions() throws {
        let content = CustomizeContent(built: AppearanceBuiltOptions.list)
        let rows = content.groups.flatMap(\.rows) + content.more
        for row in rows {
            let found = SettingsSearch.results(for: row.title).contains {
                $0.target == .appearance(row)
            }
            #expect(found, "\(row.title)")
        }
        let replies = try #require(SettingsSearch.results(for: "replies on the board").first)
        #expect(replies.target == .appearance(.option(.boardReplies)))
        #expect(replies.place == "Appearance › Ensemble")
    }

    @Test("The found words in a name have a line below them")
    func foundWords() {
        let title = "Show the Rafu mascot"
        let found = SettingsSearch.ranges(of: "RAFU mas", in: title).map { String(title[$0]) }
        #expect(found == ["Rafu", "mas"])
    }
}
