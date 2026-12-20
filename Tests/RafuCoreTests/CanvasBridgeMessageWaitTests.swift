import Foundation
import Testing

@testable import RafuCore

/// A scripted bridge for the waiter loop: one answer (or error) for each
/// request, a manual monotonic clock, and the pauses the loop asked for.
private final class WaitScript {
    enum Step {
        case answer(CanvasBridgeResponse, seconds: TimeInterval)
        case failure
        case sandboxRefusal
    }

    var steps: [Step]
    var clock: TimeInterval = 100
    var parentAlive = true
    private(set) var requests: [CanvasBridgeRequest] = []
    private(set) var pauses: [TimeInterval] = []

    init(_ steps: [Step]) { self.steps = steps }

    func run(limit: TimeInterval = CanvasBridgeMessageWait.totalLimit) -> String {
        CanvasBridgeMessageWait.run(
            token: "private-token", clientID: "waiter-1",
            exchange: { request in
                self.requests.append(request)
                guard !self.steps.isEmpty else { throw CancellationError() }
                switch self.steps.removeFirst() {
                case .answer(let response, let seconds):
                    self.clock += seconds
                    return response
                case .failure:
                    throw CancellationError()
                case .sandboxRefusal:
                    throw LauncherIPCClientError.systemCall(name: "connect", code: EPERM)
                }
            },
            now: { self.clock }, parentAlive: { self.parentAlive },
            pause: { seconds in
                self.pauses.append(seconds)
                self.clock += seconds
            }, limit: limit)
    }
}

private func code(_ code: CanvasBridgeMessageWait.Code) -> CanvasBridgeResponse {
    CanvasBridgeResponse(code: code.rawValue)
}

@Suite("Antigravity message waiter")
struct CanvasBridgeMessageWaitTests {
    @Test("A waiting message ends the wait with the messages line")
    func messagesLine() {
        let script = WaitScript([
            .answer(code(.none), seconds: 12), .answer(code(.none), seconds: 12),
            .answer(code(.messages), seconds: 3),
        ])
        #expect(script.run() == CanvasBridgeMessageWait.messagesLine)
        #expect(script.requests.count == 3)
        // One client id for the process life, the waiter operation, `agy`.
        #expect(Set(script.requests.map(\.clientID)) == ["waiter-1"])
        #expect(script.requests.allSatisfy { $0.operation == "wait_messages" })
        #expect(script.requests.allSatisfy { $0.provider == "agy" && $0.token == "private-token" })
        // A held request needs no pause: one request each 12 s.
        #expect(script.pauses.isEmpty)
    }

    @Test("Each stop word ends the wait with the end line")
    func stopWords() {
        for stop in CanvasBridgeMessageWait.Code.allCases where stop.isFinal && stop != .messages {
            let script = WaitScript([.answer(code(stop), seconds: 0)])
            #expect(script.run() == CanvasBridgeMessageWait.endLine)
        }
        #expect(!CanvasBridgeMessageWait.Code.none.isFinal)
    }

    @Test("An error answer, an unknown word or no word ends the wait")
    func errorAnswers() {
        for response in [
            CanvasBridgeResponse(error: "This terminal session is no longer available."),
            CanvasBridgeResponse(code: "later"), CanvasBridgeResponse(),
        ] {
            #expect(
                WaitScript([.answer(response, seconds: 0)]).run() == CanvasBridgeMessageWait.endLine
            )
        }
    }

    @Test("A transport error is tried once more after 2 s; a second one ends the wait")
    func transportErrors() {
        let once = WaitScript([.failure, .answer(code(.messages), seconds: 0)])
        #expect(once.run() == CanvasBridgeMessageWait.messagesLine)
        #expect(once.pauses == [2])
        let twice = WaitScript([.failure, .failure, .answer(code(.messages), seconds: 0)])
        #expect(twice.run() == CanvasBridgeMessageWait.endLine)
        #expect(twice.requests.count == 2)
        // A good answer between two errors resets the count.
        let apart = WaitScript([
            .failure, .answer(code(.none), seconds: 12), .failure,
            .answer(code(.messages), seconds: 0),
        ])
        #expect(apart.run() == CanvasBridgeMessageWait.messagesLine)
    }

    @Test("A quick none never makes a busy loop")
    func quickNonePauses() {
        let script = WaitScript([
            .answer(code(.none), seconds: 0.1), .answer(code(.messages), seconds: 0),
        ])
        #expect(script.run() == CanvasBridgeMessageWait.messagesLine)
        #expect(script.pauses.count == 1)
        #expect(abs(script.pauses[0] - 0.9) < 0.000_1)
    }

    @Test("A dead parent or the time limit ends the wait with the end line")
    func parentAndLimit() {
        let orphan = WaitScript([.answer(code(.messages), seconds: 0)])
        orphan.parentAlive = false
        #expect(orphan.run() == CanvasBridgeMessageWait.endLine)
        #expect(orphan.requests.isEmpty)
        let long = WaitScript(Array(repeating: .answer(code(.none), seconds: 12), count: 10))
        #expect(long.run(limit: 30) == CanvasBridgeMessageWait.endLine)
        #expect(long.requests.count == 3)
        #expect(CanvasBridgeMessageWait.totalLimit == 6 * 60 * 60)
    }

    @Test("A sandbox refusal ends at once with the sandbox line, with no retry")
    func sandboxRefusal() {
        let script = WaitScript([.sandboxRefusal, .answer(code(.messages), seconds: 0)])
        #expect(script.run() == CanvasBridgeMessageWait.sandboxLine)
        #expect(script.requests.count == 1)
        #expect(script.pauses.isEmpty)
        // Another transport error still retries once.
        let other = WaitScript([.failure, .answer(code(.messages), seconds: 0)])
        #expect(other.run() == CanvasBridgeMessageWait.messagesLine)
    }

    @Test("The texts are fixed, short, single lines with no internal names")
    func fixedTexts() {
        let texts = [
            CanvasBridgeMessageWait.messagesLine, CanvasBridgeMessageWait.endLine,
            CanvasBridgeMessageWait.armText, CanvasBridgeMessageWait.receiveArmText,
            CanvasBridgeMessageWait.instructionClause, CanvasBridgeMessageWait.sandboxLine,
        ]
        for text in texts {
            #expect(!text.contains("Canvas") && !text.contains("Conductor"))
            #expect(!text.contains("\n"))
            #expect(text.utf8.count < 200)
        }
        #expect(CanvasBridgeMessageWait.armText.contains("rafu-wait-messages"))
        #expect(CanvasBridgeMessageWait.armText.contains("end your turn"))
        // agy's command sandbox blocks the Rafu socket: every start request
        // names the bypass.
        for text in [
            CanvasBridgeMessageWait.armText, CanvasBridgeMessageWait.receiveArmText,
            CanvasBridgeMessageWait.sandboxLine,
        ] {
            #expect(text.contains("BypassSandbox set to true"))
        }
        // The receive answer can come in the middle of a task.
        #expect(!CanvasBridgeMessageWait.receiveArmText.contains("end your turn"))
        #expect(
            CanvasBridgeMessageWait.holdSeconds
                < Double(LauncherIPCClient.canvasBridgeTimeoutSeconds))
    }
}

@Suite("Antigravity waiter arm budget")
struct CanvasBridgeMessageWaitBudgetTests {
    private let start = Date(timeIntervalSince1970: 50_000)

    @Test("At most 1 arm request in 10 minutes and 3 in 1 hour")
    func armLimits() {
        var budget = CanvasBridgeMessageWait.ArmBudget()
        #expect(budget.permitsArm(at: start, agentClientID: "a"))
        budget.noteArm(at: start)
        #expect(!budget.permitsArm(at: start.addingTimeInterval(599), agentClientID: "a"))
        #expect(budget.permitsArm(at: start.addingTimeInterval(600), agentClientID: "a"))
        budget.noteArm(at: start.addingTimeInterval(600))
        budget.noteArm(at: start.addingTimeInterval(1_200))
        // Three in the hour.
        #expect(!budget.permitsArm(at: start.addingTimeInterval(1_900), agentClientID: "a"))
        #expect(!budget.permitsArm(at: start.addingTimeInterval(3_599), agentClientID: "a"))
        #expect(budget.permitsArm(at: start.addingTimeInterval(3_600), agentClientID: "a"))
    }

    @Test("A normal end clears the arm history")
    func normalEndClears() {
        var budget = CanvasBridgeMessageWait.ArmBudget()
        budget.noteArm(at: start)
        #expect(!budget.permitsArm(at: start.addingTimeInterval(60), agentClientID: "a"))
        budget.noteNormalEnd()
        #expect(budget.permitsArm(at: start.addingTimeInterval(60), agentClientID: "a"))
    }

    @Test("Two early losses in 1 hour: typed line only until a new tool-server client")
    func earlyLosses() {
        var budget = CanvasBridgeMessageWait.ArmBudget()
        let first = budget.noteLoss(at: start, agentClientID: "a")
        #expect(!first)
        // A loss older than 1 hour does not count.
        let late = budget.noteLoss(at: start.addingTimeInterval(3_600), agentClientID: "a")
        #expect(!late)
        let second = budget.noteLoss(at: start.addingTimeInterval(4_000), agentClientID: "a")
        #expect(second)
        #expect(budget.isTypedOnly(agentClientID: "a"))
        #expect(!budget.permitsArm(at: start.addingTimeInterval(90_000), agentClientID: "a"))
        // The same client keeps the state.
        budget.noteAgent("a")
        #expect(budget.isTypedOnly(agentClientID: "a"))
        // The agent connects again.
        budget.noteAgent("b")
        #expect(!budget.isTypedOnly(agentClientID: "b"))
        #expect(budget.permitsArm(at: start.addingTimeInterval(90_000), agentClientID: "b"))
        #expect(budget.losses.isEmpty)
    }
}
