import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The `agy` folder-trust kind of the prompt confirmer: gates, one key, the
/// bounded window, and the launch records. Driven by a fake clock and a
/// scripted terminal; no test starts the real `agy`.
@Suite("Antigravity trust confirmer")
@MainActor
struct AntigravityTrustConfirmerTests {
    /// Transcribed from a screenshot of `agy` 1.5.20.
    private static let dialog = [
        "Accessing workspace:", "", "/Users/example/project/new-folder", "",
        "Do you trust the contents of this project?", "",
        "Antigravity CLI requires permission to read, edit, and execute files here.", "",
        "> Yes, I trust this folder", "  No, exit", "",
        "  ↑/↓ Navigate · enter Confirm",
        "                                        auto · Gemini 4 Neon · high",
    ]
    private static let claudeChannel = [
        "WARNING: Loading development channels", "",
        "--dangerously-load-development-channels is for local channel development only.",
        "", "Channels: server:rafu", "",
        "❯ 1. I am using this for local development", "  2. Exit", "",
        "Enter to confirm · Esc to cancel",
    ]
    private static let ready = ["Antigravity CLI 1.5.20", "> "]

    @MainActor
    private final class Terminal {
        /// `nil`: the terminal is not on a board (an Agent Terminal tab).
        var mode: CanvasAgentControlMode? = nil
        var settingOn = true
        var rows: [String]? = ["$ agy"]
        var rowsAfterReturn: [String]? = AntigravityTrustConfirmerTests.ready
        var clock: TimeInterval = 0
        private(set) var reads = 0
        private(set) var returns = 0
        private(set) var notices: [(String, CanvasBoardNotice.Tone)] = []
        var onTick: ((TimeInterval) -> Void)?
        let id = UUID()

        var hooks: CanvasChannelPromptConfirmer.Hooks {
            .init(
                mode: { self.mode }, settingOn: { self.settingOn },
                read: {
                    self.reads += 1
                    return self.rows
                },
                sendReturn: {
                    self.returns += 1
                    if let after = self.rowsAfterReturn { self.rows = after }
                    return true
                },
                notice: { self.notices.append(($0, $1)) },
                kind: .antigravityTrust)
        }

        func confirmer() -> CanvasChannelPromptConfirmer {
            CanvasChannelPromptConfirmer(
                now: { self.clock },
                sleep: { duration in
                    self.clock +=
                        Double(duration.components.seconds)
                        + Double(duration.components.attoseconds) / 1e18
                    self.onTick?(self.clock)
                    await Task.yield()
                })
        }
    }

    @Test func anAgentTerminalTabIsAnsweredOnceWithOneReturn() async {
        let terminal = Terminal()
        let confirmer = terminal.confirmer()
        terminal.onTick = { time in
            if time >= 3, terminal.returns == 0 { terminal.rows = Self.dialog }
        }
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.returns == 1)
        #expect(terminal.notices.map(\.0) == [AntigravityTrustPrompt.confirmedNotice])
        #expect(!confirmer.isWatching(terminal.id))
    }

    @Test func aBoardInAllowIsAnsweredWithANotice() async {
        let terminal = Terminal()
        terminal.mode = .allow
        terminal.rows = Self.dialog
        let confirmer = terminal.confirmer()
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.returns == 1)
        #expect(terminal.notices.first?.0 == "Rafu trusted this folder for Antigravity.")
        #expect(terminal.notices.first?.1 == .info)
    }

    @Test(arguments: [CanvasAgentControlMode.off, .ask])
    func aBoardInAskOrOffNeverReads(mode: CanvasAgentControlMode) async {
        let terminal = Terminal()
        terminal.mode = mode
        terminal.rows = Self.dialog
        let confirmer = terminal.confirmer()
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.reads == 0)
        #expect(terminal.returns == 0)
        #expect(terminal.notices.isEmpty)
    }

    @Test func theSwitchOffNeverReads() async {
        let terminal = Terminal()
        terminal.settingOn = false
        terminal.rows = Self.dialog
        let confirmer = terminal.confirmer()
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.reads == 0)
        #expect(terminal.returns == 0)
    }

    @Test func noLaunchRecordMeansNoWatch() async {
        let terminal = Terminal()
        terminal.rows = Self.dialog
        let confirmer = terminal.confirmer()
        // A hand-typed `agy` gets no record.
        #expect(!confirmer.isWatching(terminal.id))
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.reads == 0)
        #expect(terminal.returns == 0)
    }

    @Test func aDialogThatStaysGetsOneReturnAndAWarning() async {
        let terminal = Terminal()
        terminal.rows = Self.dialog
        terminal.rowsAfterReturn = nil
        let confirmer = terminal.confirmer()
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.returns == 1)
        #expect(
            terminal.notices.map(\.0)
                == [
                    "Rafu could not answer Antigravity's folder question; answer it in the terminal."
                ])
        #expect(terminal.notices.first?.1 == .warn)
    }

    @Test func theWatchEndsSoonWhenAgyShowsItsPrompt() async {
        let terminal = Terminal()
        terminal.mode = .allow
        let prompt = [
            "> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)", "",
            "? for shortcuts                         auto · Gemini Neon · medium", "",
        ]
        // The prompt that shows for one moment before the dialog does not count.
        terminal.onTick = { time in
            guard terminal.returns == 0 else { return }
            terminal.rows = time < 2 ? ["$ agy"] : time < 2.5 ? prompt : Self.dialog
        }
        terminal.rowsAfterReturn = prompt
        let confirmer = terminal.confirmer()
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.returns == 1)

        // A folder that is trusted already has no dialog.
        let trusted = Terminal()
        trusted.mode = .allow
        trusted.onTick = { time in if time >= 3 { trusted.rows = prompt } }
        let second = trusted.confirmer()
        second.recordLaunch(controllerID: trusted.id, hooks: trusted.hooks)
        await second.finishedWatching(trusted.id)
        #expect(trusted.returns == 0 && trusted.notices.isEmpty)
        #expect(trusted.clock >= 4 && trusted.clock <= 5)
        #expect(!second.isWatching(trusted.id))
    }

    @Test func theAgyWatchNeverAnswersClaudesChannelDialog() async {
        let terminal = Terminal()
        terminal.mode = .allow
        terminal.rows = Self.claudeChannel
        let confirmer = terminal.confirmer()
        confirmer.recordLaunch(controllerID: terminal.id, hooks: terminal.hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.returns == 0)
        // No folder-trust extension for agy: the window ends at 60 s.
        #expect(terminal.clock <= CanvasChannelPromptWatch.window + 1)
    }

    @Test func theClaudeWatchNeverAnswersTheAgyDialog() async {
        let terminal = Terminal()
        terminal.mode = .allow
        terminal.rows = Self.dialog
        let confirmer = terminal.confirmer()
        var hooks = terminal.hooks
        hooks.kind = .claudeChannel
        confirmer.recordLaunch(controllerID: terminal.id, hooks: hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.returns == 0)
    }

    @Test func aClaudeWatchWithNoBoardReadsAsOff() async {
        let terminal = Terminal()
        terminal.mode = nil
        terminal.rows = Self.claudeChannel
        let confirmer = terminal.confirmer()
        var hooks = terminal.hooks
        hooks.kind = .claudeChannel
        confirmer.recordLaunch(controllerID: terminal.id, hooks: hooks)
        await confirmer.finishedWatching(terminal.id)
        #expect(terminal.reads == 0)
        #expect(terminal.returns == 0)
    }

    @Test func theSwitchDefaultsOn() throws {
        let name = TestDefaultsSuite.name("dev.rafu.antigravity-trust-preference")
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { TestDefaultsSuite.remove(name) }
        #expect(AntigravityFolderTrustPreference.key == "agents.antigravity.trustFolder")
        #expect(AntigravityFolderTrustPreference.isOn(defaults))
        defaults.set(false, forKey: AntigravityFolderTrustPreference.key)
        #expect(!AntigravityFolderTrustPreference.isOn(defaults))
    }

    // MARK: Launch records

    @Test func onlyAnAgyLineIsALaunchRecord() {
        #expect(CanvasAgentLaunch.startsAntigravity(agent: "agy", command: nil))
        #expect(CanvasAgentLaunch.startsAntigravity(agent: "antigravity", command: nil))
        #expect(CanvasAgentLaunch.startsAntigravity(agent: nil, command: ["agy", "-i", "x"]))
        #expect(
            CanvasAgentLaunch.startsAntigravity(agent: nil, command: ["/Users/x/.local/bin/agy"]))
        #expect(!CanvasAgentLaunch.startsAntigravity(agent: "claude", command: nil))
        #expect(!CanvasAgentLaunch.startsAntigravity(agent: nil, command: ["echo", "agy"]))
        #expect(!CanvasAgentLaunch.startsAntigravity(agent: nil, command: ["antigravity"]))
        #expect(!CanvasAgentLaunch.startsAntigravity(agent: nil, command: nil))
    }

    @Test func typingAQueuedAgyLineReportsIt() {
        let board = CanvasBoardState(document: CanvasDocument(title: "Agy"))
        let card = CanvasCardID()
        #expect(board.queueTerminalLine("cd sub", for: card))
        #expect(board.queueTerminalLine("agy -i 'Fix tests'", for: card, startsAntigravity: true))
        var typed: [PendingTerminalLine] = []
        let count = board.drainPendingTerminalLines(
            for: card, send: { _ in true }, typed: { typed.append($0) })
        #expect(count == 2)
        #expect(typed.map(\.startsAntigravity) == [false, true])
        // A refused line is not reported.
        #expect(board.queueTerminalLine("agy", for: card, startsAntigravity: true))
        typed = []
        #expect(
            board.drainPendingTerminalLines(
                for: card, send: { _ in false }, typed: { typed.append($0) }) == 0)
        #expect(typed.isEmpty)
    }

    /// The folder rule already holds for the sheet path: a start folder outside
    /// the workspace is refused before any process (and any launch record).
    @Test func theSheetRefusesAFolderOutsideTheWorkspace() {
        let root = URL(fileURLWithPath: "/tmp/rafu-agy-root", isDirectory: true)
        let option = AgentTerminalOption(
            id: .antigravity,
            displayName: ConductorCLIID.antigravity.displayName,
            icon: ConductorCLIIcons.icon(for: .antigravity),
            availability: .ready(URL(fileURLWithPath: "/Users/test/.local/bin/agy")),
            curatedModels: [],
            defaultModel: nil,
            launchVerificationNote: nil)
        #expect(throws: AgentTerminalLaunchError.startingDirectoryOutsideWorkspace) {
            try AgentTerminalLaunchService(workspaceRoot: root).specification(
                option: option, model: nil,
                startingDirectory: URL(fileURLWithPath: "/tmp/elsewhere", isDirectory: true))
        }
    }
}
