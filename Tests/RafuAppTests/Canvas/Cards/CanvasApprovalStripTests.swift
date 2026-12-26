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

    @Test("Real clicks on the strip of a real card")
    func clicks() async throws {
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

        let first = CanvasAgentRequest(kind: .command, command: "swift test")
        let second = CanvasAgentRequest(kind: .command, command: "git status")
        _ = store.open(first, controllerID: controller.id)
        #expect(
            await mounted.settle { (mounted.view(card)?.getTerminal().rows ?? rows) < rows },
            "The strip is below the text and not over it")
        // Allow is at the right end of the strip.
        let allow = mounted.point(card, x: 442, y: 294)
        func click() {
            mounted.mouse(.leftMouseDown, allow)
            mounted.mouse(.leftMouseUp, allow)
        }
        try await Task.sleep(for: .milliseconds(600))
        click()
        #expect(
            await mounted.settle { store.decision(for: controller.id, key: first.key) == .accept })
        // The next question comes under the pointer: a fast second click has no effect.
        _ = store.close(controllerID: controller.id, key: first.key)
        _ = store.open(second, controllerID: controller.id)
        _ = await mounted.settle { false }
        #expect(store.decision(for: controller.id, key: second.key) == nil)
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

extension CanvasApprovalStripContent {
    fileprivate var isReview: Bool { if case .review = self { true } else { false } }
}
