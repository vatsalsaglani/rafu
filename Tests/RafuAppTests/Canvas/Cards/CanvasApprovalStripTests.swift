import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Allow and Deny on a card", .serialized)
@MainActor
struct CanvasApprovalStripTests {
    private typealias Content = CanvasApprovalStripContent

    private func content(
        _ request: CanvasAgentRequest?, _ decision: CanvasAgentRequestDecision? = nil,
        asks: Bool = false, columns: Int = 40
    ) -> Content? {
        .resolve(request: request, decision: decision, asks: asks, columns: columns)
    }

    @Test("Allow and Deny only for a command that shows whole; else Review or Open terminal")
    func contents() throws {
        let command = CanvasAgentRequest(kind: .command, command: "swift test")
        guard case .answer(let shown, _, let actions) = content(command) else {
            Issue.record("No answer")
            return
        }
        #expect(shown == "swift test")
        // One time only: never the answer for the session.
        #expect(actions.primary?.decision == .accept)
        #expect(actions.deny?.decision == .decline)

        let long = CanvasAgentRequest(
            kind: .command, command: String(repeating: "x", count: 200))
        #expect(content(long)?.isReview == true)
        #expect(content(command, columns: 8)?.isReview == true)
        #expect(
            content(CanvasAgentRequest(kind: .toolCall, command: "{}", reason: "Notes: read"))?
                .isReview == true)
        // Grok Build has no plain Deny.
        #expect(
            content(
                CanvasAgentRequest(
                    kind: .command, command: "ls", offersSessionAllow: false, offersDecline: false)
            )?.isReview == true)
        // More access than the command says.
        #expect(
            content(
                CanvasAgentRequest(
                    kind: .command, command: "ls", permissions: ["Network: https example.com"]))?
                .isReview == true)
        #expect(content(command, .accept) == .sending)
        // Rafu can only show this one.
        #expect(
            content(CanvasAgentRequest(kind: .notice, reason: "Network request"))?.isTerminal
                == true)
        // The agent waits, and Rafu did not get the question.
        #expect(content(nil, asks: true) == .terminal(Content.asksText))
        #expect(content(nil) == nil)
    }

    @Test("A click answers only the question that it shows")
    func identity() {
        let store = AgentRequestStore.shared
        let controller = UUID()
        defer { store.clear(controllerID: controller) }
        let first = CanvasAgentRequest(kind: .command, command: "ls")
        let second = CanvasAgentRequest(kind: .command, command: "rm -rf build")
        _ = store.open(first, controllerID: controller)
        _ = store.open(second, controllerID: controller)
        #expect(store.current(for: controller)?.key == first.key)
        // The first question ends in the terminal; the click still has it.
        _ = store.close(controllerID: controller, key: first.key)
        let problem = CanvasApprovalStrip.choose(
            .accept, first, controllerID: controller, store: store)
        #expect(problem != nil)
        #expect(store.decision(for: controller, key: second.key) == nil)
        #expect(
            CanvasApprovalStrip.choose(.accept, second, controllerID: controller, store: store)
                == nil)
        #expect(store.decision(for: controller, key: second.key) == .accept)
        // One answer for one question.
        _ = CanvasApprovalStrip.choose(.decline, second, controllerID: controller, store: store)
        #expect(store.decision(for: controller, key: second.key) == .accept)
    }

    @Test("The strip of a real card has its own place below the terminal")
    func place() async throws {
        let mounted = try await MountedCardBoard(CanvasCardAppearance(), count: 2)
        defer { mounted.close() }
        try await mounted.start()
        let card = mounted.board.cards[1]
        guard case .terminal(let group) = card.content else { return }
        let pane = try #require(mounted.session.terminal.terminalGroup(group)?.panes.first?.id)
        let controller = try #require(mounted.session.terminal.terminalController(for: pane))
        let store = AgentRequestStore.shared
        defer { store.clear(controllerID: controller.id) }
        let rows = try #require(mounted.view(card)).getTerminal().rows
        mounted.board.backToBoard()

        let request = CanvasAgentRequest(kind: .command, command: "swift test")
        _ = store.open(request, controllerID: controller.id)
        #expect(
            await mounted.settle { (mounted.view(card)?.getTerminal().rows ?? rows) < rows },
            "The strip is below the text and not over it")
        // Allow is at the right end of the strip: the terminal does not get a
        // click there, and it gets one above the strip.
        func hit(_ y: Double) -> NSView? {
            mounted.window.contentView?.hitTest(mounted.point(card, x: 442, y: y))
        }
        #expect(!(hit(294) is RafuTerminalView))
        #expect(hit(200) is RafuTerminalView)
        // The answer ends the strip, and the terminal gets its rows back.
        _ = store.close(controllerID: controller.id, key: request.key)
        #expect(await mounted.settle { mounted.view(card)?.getTerminal().rows == rows })
        #expect(hit(294) is RafuTerminalView)
    }

    @Test("The exit code of a shell is converted one time")
    func exitCode() async throws {
        // 256 is the raw status of `exit 1`; a second conversion makes it 0.
        let mounted = try await MountedCardBoard(CanvasCardAppearance(), count: 1)
        defer { mounted.close() }
        try await mounted.start()
        guard case .terminal(let id) = mounted.board.cards[0].content else { return }
        let pane = try #require(mounted.session.terminal.terminalGroup(id)?.panes.first?.id)
        let controller = try #require(mounted.session.terminal.terminalController(for: pane))
        mounted.view(mounted.board.cards[0])?.send(txt: "exit 7\n")
        #expect(
            await mounted.settle {
                mounted.session.terminal.terminalGroup(id)?.panes.first?.status == .exited
            })
        #expect(controller.status == .exited(code: 7 << 8), "The controller keeps the raw status")
        #expect(controller.shellExitCode == 7)
    }
}

@Suite("An agent card in the far zoom")
struct CanvasFarAgentTests {
    private typealias Metrics = CanvasFarAgentMetrics

    @Test("The state has a word where it fits, and always a shape")
    func place() {
        // Cards of 440, 380, 280 and 120 pt at 18 %.
        #expect(Metrics.place(.working, width: 79, height: 54) == .line("Working"))
        #expect(
            Metrics.place(.needsYou(.approval), width: 120, height: 54) == .line("Needs approval"))
        #expect(
            Metrics.place(.needsYou(.approval), width: 68, height: 53) == .corner("Needs you"))
        #expect(Metrics.place(.stopped, width: 50, height: 53) == .corner("Stopped"))
        #expect(Metrics.place(.working, width: 22, height: 53) == .glyph)
        #expect(Metrics.place(.working, width: 79, height: 20) == .glyph)
        #expect(Metrics.mark(width: 79, height: 54) > 20)
        #expect(Metrics.mark(width: 10, height: 10) == 4)
    }
}

extension CanvasApprovalStripContent {
    fileprivate var isReview: Bool { if case .review = self { true } else { false } }
}

@MainActor @Suite("Approval strip contrast")
struct CanvasApprovalStripContrastTests {
    private static let themes = RafuThemeChoice.allCases.filter { $0 != .system }
        .map { RafuThemeCatalog.resolved(choice: $0, systemScheme: .dark) }

    @Test("The words of the strip are readable in all bundled themes")
    func words() {
        #expect(Set(Self.themes.map(\.name)).count == 10)
        for theme in Self.themes {
            let ink = CanvasCardPalette(theme: theme).strip
            let name = Comment(rawValue: theme.name)
            #expect(ink.command.contrast(with: ink.fill) >= 4.5, name)
            #expect(ink.folder.contrast(with: ink.fill) >= 4.5, name)
            #expect(ink.allowText.contrast(with: ink.allowFill) >= 4.5, name)
            #expect(ink.allowText.contrast(with: ink.allowHover) >= 4.5, name)
        }
    }

    @Test("A theme that is readable keeps its own colours")
    func unchanged() {
        for theme in Self.themes {
            let ui = theme.ui
            let ink = CanvasCardPalette(theme: theme).strip
            let name = Comment(rawValue: theme.name)
            let secondary = ChatTone(hex: ui.textSecondary)
            if secondary.contrast(with: ink.fill) >= 4.5 { #expect(ink.folder == secondary, name) }
            let accent = ChatTone(hex: ui.accent)
            if ink.allowText.contrast(with: accent) >= 4.5 {
                #expect(ink.allowFill == accent, name)
            }
            #expect(ink.allowText == ChatTone(hex: ui.onAccent ?? ui.appBackground), name)
        }
    }
}
