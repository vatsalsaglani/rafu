import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Settings: the Ensemble page")
struct EnsembleSettingsPageTests {
    private typealias Words = EnsembleSettingsPresentation

    @Test("Each row has one sentence for each state")
    func sentences() {
        #expect(Words.agentControlValue == "Off, Ask or Allow")
        #expect(
            Words.channelPrompt(true)
                == "Only in an Ensemble set to Allow. Rafu presses Return one time.")
        #expect(Words.channelPrompt(false) == "You answer it each time.")
        #expect(
            Words.antigravityTrust(true)
                == "Rafu presses Return one time. In an Ensemble, only when it is set to Allow.")
        #expect(Words.antigravityTrust(false) == "You answer it each time.")
        #expect(Words.fullAccess(true) == "Rafu asks you each time.")
        #expect(Words.fullAccess(false) == "Rafu refuses each request.")
        #expect(
            CanvasRemoteImageMode.allCases.map(Words.webImages) == [
                "Views show a placeholder.", "One time for each Ensemble.",
                "From each public https host.",
            ])
        #expect(Words.trustedImageHosts(isEmpty: true) == "None yet.")
        #expect(Words.trustedImageHosts(isEmpty: false) == "They load with no question.")
        #expect(Words.haptics(true)?.contains("snaps to a guide") == true)
        #expect(Words.haptics(false) == nil)
        #expect(Words.correctViews(true, areViewsOn: true).contains("writes it again"))
        #expect(Words.correctViews(false, areViewsOn: true).contains("its text and the reason"))
        #expect(Words.correctViews(true, areViewsOn: false).contains("off in Appearance"))
        #expect(Words.savedViews(nil) == nil && Words.savedViews(0) == "None yet.")
        #expect(Words.savedViews(1) == "1 view that an agent made for a reply.")
        #expect(Words.savedViews(12) == "12 views that agents made for replies.")
        #expect(Words.value(true) == "On" && Words.value(false) == "Off")
    }

    /// The limits and the warnings of the old texts below the switches.
    @Test("The info button still has each limit and each warning")
    func limits() {
        func details(_ row: SettingsRowID, has parts: [String]) {
            let text = row.info.details ?? ""
            for part in parts { #expect(text.contains(part), "\(row): \(part)") }
        }
        details(
            .fullAccess,
            has: [
                "switch a Codex agent that it started", "no approval prompts and no sandbox",
                "Rafu asks you each time, also when Agent control is Allow", "Full access badge",
                "A saved Ensemble never starts it again by itself", "Rafu refuses each request",
                "keep it when they resume", "does not check a full-access flag",
                "codex resume, fork, exec or review",
            ])
        details(
            .antigravityTrust,
            has: [
                "Do you trust the contents of this project?", "Yes, I trust this folder",
                "hooks, MCP servers and plugins", "an Agent Terminal tab",
                "only while its Agent control is Allow", "never answers for an agy that you type",
                "tool permissions",
            ])
        details(
            .channelPrompt,
            has: [
                "server:rafu", "Loading development channels", "Agent control set to Allow",
                "I am using this for local development", "folder trust, new MCP servers",
                "tool permissions", "In Ask or Off, you answer",
            ])
        details(
            .webImages,
            has: [
                "sends no request", "one time for each Ensemble", "trusted host",
                "each public https host", "IP addresses, local names and private networks",
            ])
        details(.trustedImageHosts, has: ["*.example.com", "Only https loads", "from a prompt"])
        details(.haptics, has: ["Force Touch"])
        details(.agentControl, has: ["cannot change it", "ask each time", "no question"])
        #expect(SettingsRowID.fullAccess.info.standard == "Off")
        #expect(SettingsRowID.antigravityTrust.info.standard == "On")
        #expect(SettingsRowID.channelPrompt.info.standard == "On")
        #expect(SettingsRowID.webImages.info.standard == "Ask")
    }

    @Test("The risky rows are in view with their marks, and no standard value changed")
    func risks() throws {
        #expect(SettingsRowID.fullAccess.info.marks().contains(.risk("No sandbox")))
        #expect(SettingsRowID.antigravityTrust.info.marks().contains(.risk("Automatic trust")))
        for row in [SettingsRowID.fullAccess, .antigravityTrust, .webImages, .channelPrompt] {
            #expect(!row.info.isAdvanced)
        }
        let rules = try String(
            contentsOf: SettingsSourceRoot.url.appending(
                path: "Settings/EnsembleSettingsTab.swift"),
            encoding: .utf8)
        #expect(rules.contains("private var confirmsChannelPrompt = true"))
        #expect(rules.contains("private var allowsFullAccessAgents = false"))
        #expect(rules.contains("private var trustsAntigravityFolder = true"))
        #expect(rules.contains("title: \"Replace existing skill files?\""))
        let images = try String(
            contentsOf: SettingsSourceRoot.url.appending(
                path: "Settings/ImageTrustSettingsSection.swift"), encoding: .utf8)
        #expect(images.contains("title: \"Remove all trusted image hosts?\""))
    }

    /// The picture is above the rows. When its height changes, the row below
    /// the pointer moves, and the preview goes on and off.
    @Test("The picture has one height in each state", arguments: [660, 340])
    @MainActor
    func steadyHeight(width: CGFloat) async {
        // One example of each third card, and the start of Play.
        var examples: [(SmallEnsembleDescription, Int)] = [(SmallEnsembleDescription.all[0], 0)]
        for description in SmallEnsembleDescription.all
        where !examples.dropFirst().contains(where: { $0.0.card == description.card }) {
            examples.append((description, 3))
        }
        #expect(examples.count > 8)
        var heights: Set<CGFloat> = []
        for (description, step) in examples {
            let host = NSHostingView(
                rootView: SmallEnsembleDrawing(description: description, step: step)
                    .frame(width: width).rafuTheme(RafuThemeCatalog.indigo))
            heights.insert(host.fittingSize.height)
            await Task.yield()
        }
        #expect(heights.count == 1, "\(heights)")
    }
}

@Suite("Settings: the Agents page")
struct AgentsSettingsPageTests {
    private typealias Words = AgentsSettingsPresentation

    @Test("Each row has one sentence for each state")
    func sentences() {
        #expect(Words.setupNotices(true) == "One time for each agent.")
        #expect(Words.setupNotices(false).contains("Agents pane"))
        #expect(Words.setupNoticesAgainReason(cardDismissed: true, hasShownNotices: false) == nil)
        #expect(Words.setupNoticesAgainReason(cardDismissed: false, hasShownNotices: true) == nil)
        #expect(
            Words.setupNoticesAgainReason(cardDismissed: false, hasShownNotices: false)
                == "No notice was shown or dismissed.")
        #expect(Words.accountEmail(false) == nil)
        #expect(Words.accountEmail(true)?.contains("another account") == true)
        #expect(Words.history(true, path: "~/.codex/sessions", exists: true) == "~/.codex/sessions")
        #expect(Words.history(false, path: "~/.codex/sessions", exists: true) == nil)
        for isOn in [false, true] {
            #expect(
                Words.history(isOn, path: "~/.codex/sessions", exists: false)
                    == "~/.codex/sessions · Not found")
            #expect(Words.history(isOn, path: nil, exists: false) == nil)
        }
        #expect(Words.historyNote.contains("never changes, uploads or logs"))
    }

    @Test("The picture of the notice has the strip of a real terminal, or none")
    func notice() throws {
        let on = AgentNoticeDescription(isOn: true)
        let notice = try #require(on.notice)
        #expect(notice.text == AgentConnectNoticePolicy.text(for: notice))
        #expect(notice.needs == [.setup] && notice.actionTitle == "Connect…")
        #expect(on.result.contains(notice.text))
        let off = AgentNoticeDescription(isOn: false)
        #expect(off.notice == nil && off.result.contains("No strip"))
        #expect(
            AgentConnectNoticePolicy.unshownNeeds(
                cli: AgentNoticeDescription.cli, isEnsemble: true, hasProfile: false, shown: [],
                enabled: false
            ).isEmpty)
    }

    @Test("The picture of the email shows an invented one, and only with the switch on")
    func email() {
        #expect(!AgentEmailDescription(isOn: false).tooltip.contains("@"))
        #expect(!AgentEmailDescription(isOn: false).result.contains("@"))
        #expect(AgentEmailDescription(isOn: true).tooltip.contains("r.okafor@example.com"))
        #expect(AgentEmailDescription(isOn: true).tooltip.hasPrefix("~/.claude-work"))
        let suite = TestDefaultsSuite.name("agents-page")
        defer { TestDefaultsSuite.remove(suite) }
        #expect(!AgentProfileEmailPreference.isOn(UserDefaults(suiteName: suite)!))
        #expect(SettingsRowID.accountEmail.info.standard == "Off")
        #expect(SettingsRowID.accountEmail.info.details?.contains("in memory only") == true)
    }

    @Test("The details of the notices and the history keep their limits")
    func limits() {
        let notice = SettingsRowID.setupNotices.info.details ?? ""
        for part in ["reads the configuration and skill files", "changes nothing", "Agents pane"] {
            #expect(notice.contains(part))
        }
        for (row, variable) in [
            (SettingsRowID.historyClaudeCode, "CLAUDE_CONFIG_DIR"), (.historyCodex, "CODEX_HOME"),
            (.historyGrokBuild, "GROK_HOME"), (.historyAntigravity, "no folder setting"),
        ] {
            #expect(row.info.details?.contains(variable) == true)
        }
    }
}
