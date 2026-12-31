import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The start of Claude Code in one terminal, with a fake clock and fake rows.
@Suite("When Claude Code can take the first message")
@MainActor
struct ChatTerminalReadinessTests {
    private final class World {
        var time = Date(timeIntervalSince1970: 1_000)
        var isConnected = true
        var isWatched = false
        var launch = 1
        var rows: [String]? = []
        var reads = 0
        var typed: [String] = []
    }

    private static let line = String(repeating: "─", count: 90)
    private static let box = [line, "❯ ", line, "  ⏵⏵ auto mode on (shift+tab to cycle)"]
    /// The texts are in the program; its screen was not recorded.
    private static let resume = [
        line, " Resuming the full session uses a lot of your usage limits.", "",
        " ❯ 1. Resume from summary (instant, recommended)", "   2. Resume full session as-is",
    ]

    private let world = World()
    private let readiness: ChatTerminalReadiness
    private let controller = WorkspaceTerminalController(
        index: 1, startingDirectory: "/tmp",
        shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))

    init() {
        var parts = ChatTerminalReadiness.Parts()
        parts.now = { [world] in world.time }
        parts.connectedProvider = { [world] _ in world.isConnected ? "claude" : nil }
        parts.isWatching = { [world] _ in world.isWatched }
        parts.launchCount = { [world] _ in world.launch }
        parts.rows = { [world] _ in
            world.reads += 1
            return world.rows
        }
        parts.send = { [world] _, line in
            world.typed.append(line)
            return true
        }
        readiness = ChatTerminalReadiness(parts: parts)
        controller.markRunningForTesting()
        controller.noteForeground(.agent(.claudeCode))
    }

    private func state(after seconds: TimeInterval = 0) -> ChatTerminalReadiness.State {
        world.time += seconds
        return readiness.state(of: controller, readsScreen: true)
    }

    @Test("The input box must show before the first message, also after the connection")
    func needsBox() {
        #expect(state() == .starting)
        world.rows = Self.box
        #expect(state(after: 1) == .ready)
        // The box is no proof by itself.
        world.isConnected = false
        #expect(state() == .starting)
    }

    @Test("A question after a resume holds the message, and gets its own reason after 10 s")
    func resumeQuestion() {
        world.rows = Self.resume
        #expect(state() == .starting)
        #expect(state(after: 9) == .starting)
        #expect(state(after: 1) == .question)
        #expect(state(after: 600) == .question)
        world.rows = Self.box
        #expect(state(after: 1) == .ready)
    }

    @Test("A known start question gets its reason after 2 s, also with no connection")
    func knownQuestion() {
        world.isConnected = false
        world.isWatched = true
        world.rows = CanvasChannelPromptLaunchTests.dialog
        #expect(state() == .starting)
        #expect(state(after: 2) == .question)
        // The user answered it, and Claude loads.
        world.rows = [""]
        #expect(state(after: 1) == .starting)
        #expect(state(after: 60) == .starting)
    }

    @Test("On a board with Ask or Off the box ends the wait, not the end of the watch")
    func watchWithoutAnswer() {
        world.isWatched = true
        #expect(state() == .starting)
        world.rows = Self.box
        #expect(state(after: 3) == .ready)
    }

    @Test("Nobody reads the rows when no message waits, and the old rule counts")
    func readsOnlyForAMessage() {
        world.rows = Self.resume
        #expect(readiness.state(of: controller) == .ready)
        world.isWatched = true
        #expect(readiness.state(of: controller) == .starting)
        #expect(world.reads == 0)
        #expect(!readiness.isNewStart(controller))
    }

    @Test("With no view to read, the old rule counts")
    func noView() {
        world.rows = nil
        #expect(state() == .ready)
        world.isWatched = true
        #expect(state() == .starting)
    }

    @Test("After the first message the rows are not read, until a new start")
    func firstMessageOnly() {
        world.rows = Self.box
        #expect(state() == .ready)
        #expect(readiness.isNewStart(controller))
        #expect(readiness.type("go", into: controller))
        #expect(world.typed == ["go"])
        #expect(!readiness.isNewStart(controller))
        let reads = world.reads
        // A menu of the user in the terminal.
        world.rows = ["/model"]
        #expect(state(after: 5) == .ready)
        #expect(world.reads == reads)

        // Claude starts again, and Rafu did not see the shell between.
        world.launch = 2
        world.rows = Self.resume
        #expect(state(after: 1) == .starting)

        // The same when the shell was in front.
        world.rows = Self.box
        #expect(state(after: 1) == .ready)
        #expect(readiness.type("go", into: controller))
        controller.noteForeground(.shell)
        #expect(state() == .noAgent)
        controller.noteForeground(.agent(.claudeCode))
        world.rows = Self.resume
        #expect(state() == .starting)
    }

    @Test("A start is new for 10 seconds")
    func newStart() {
        world.rows = Self.box
        #expect(state() == .ready && readiness.isNewStart(controller))
        #expect(state(after: 10) == .ready && !readiness.isNewStart(controller))
    }

    @Test("Another program is not read")
    func otherProgram() {
        world.isConnected = false
        controller.noteForeground(.agent(.codex))
        #expect(state() == .starting)
        #expect(world.reads == 0)
    }

    @Test("A turn since the start is a proof, an old one is not")
    func turn() {
        let start = Date(timeIntervalSince1970: 100)
        func hadTurn(
            _ state: AgentSessionState, replyAt: TimeInterval? = nil, updatedAt: TimeInterval
        ) -> Bool {
            ChatTerminalReadiness.hadTurn(
                TrackedAgentSession(
                    provider: .claude, sessionID: "a", state: state,
                    replyAt: replyAt.map(Date.init(timeIntervalSince1970:)), startedAt: start,
                    updatedAt: Date(timeIntervalSince1970: updatedAt)), since: start)
        }
        #expect(hadTurn(.working, updatedAt: 101))
        #expect(hadTurn(.finished, replyAt: 101, updatedAt: 101))
        #expect(!hadTurn(.finished, updatedAt: 101))
        #expect(!hadTurn(.finished, replyAt: 99, updatedAt: 101))
        #expect(!hadTurn(.working, updatedAt: 99))
    }
}
