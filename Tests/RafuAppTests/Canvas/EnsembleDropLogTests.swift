import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble drop diagnostics")
struct EnsembleDropLogTests {
    @Test("A hover logs once on entry and again only when its accept result changes")
    func gate() {
        var gate = EnsembleDropLogGate()
        var results: [Bool] = []
        for (drag, valid) in [(7, true), (7, true), (7, true), (7, false), (7, false), (8, false)] {
            results.append(gate.shouldLog(.init(drag: drag, valid: valid)))
        }
        // A new drag logs again, also with the same result.
        #expect(results == [true, false, false, true, false, true])
        gate.reset()
        let afterReset = gate.shouldLog(.init(drag: 8, valid: false))
        #expect(afterReset)
    }

    @Test("A load outcome names a decode failure by case, never by content")
    func decodeFailureNames() throws {
        let tooLarge = Data(repeating: 0x20, count: CanvasBoardDragPayload.maximumEncodedBytes + 1)
        #expect(
            EnsembleDropLoadOutcome.resolve(data: tooLarge, error: nil)
                == .decodeFailed("tooLarge"))

        let unsafe = try CanvasBoardDragPayload.agentSession(
            provider: .claudeCode, sessionID: "a b; rm -rf"
        ).encodedData()
        let unsafeOutcome = EnsembleDropLoadOutcome.resolve(data: unsafe, error: nil)
        #expect(unsafeOutcome == .decodeFailed("unsafeIdentifier"))
        #expect(!unsafeOutcome.logText.contains("rm"))

        #expect(
            EnsembleDropLoadOutcome.resolve(data: Data("{".utf8), error: nil)
                == .decodeFailed("malformed"))
        #expect(EnsembleDropLog.decodeFailureName(CocoaError(.fileNoSuchFile)) == "malformed")
    }

    @Test("A load outcome with no data reports the error domain and code, or noData")
    func loadErrors() {
        let error = NSError(domain: "NSItemProviderErrorDomain", code: -1_000)
        let outcome = EnsembleDropLoadOutcome.resolve(data: nil, error: error)
        #expect(outcome == .loadError(domain: "NSItemProviderErrorDomain", code: -1_000))
        #expect(outcome.logText == "loadError domain=NSItemProviderErrorDomain code=-1000")
        #expect(EnsembleDropLoadOutcome.resolve(data: nil, error: nil) == .noData)
        #expect(outcome.payload == nil)
    }

    @Test("A decoded payload logs its case name only, never the session id")
    func decodedCaseName() throws {
        let payload = CanvasBoardDragPayload.agentSession(
            provider: .claudeCode, sessionID: "secret-session-1")
        let outcome = EnsembleDropLoadOutcome.resolve(
            data: try payload.encodedData(), error: NSError(domain: "x", code: 1))
        #expect(outcome == .decoded(payload))
        #expect(outcome.logText == "decoded agentSession")
        #expect(EnsembleDropLog.caseName(.terminalGroup(id: TerminalGroupID())) == "terminalGroup")
        #expect(
            EnsembleDropLog.caseName(.rosterAgentStart(cli: .claudeCode)) == "rosterAgentStart")
        #expect(EnsembleDropFinalOutcome.refused("notAccepted").logText == "refused notAccepted")
        #expect(EnsembleDropFinalOutcome.added("agentSession").logText == "added agentSession")
    }

    @Test("Type lists are sorted, unique and bounded")
    func typeList() {
        #expect(EnsembleDropLog.typeList(["b", "a", "b"]) == "a,b")
        let many = (0..<40).map { String(format: "t%02d", $0) }
        let text = EnsembleDropLog.typeList(many)
        #expect(text.hasSuffix(",+8"))
        #expect(!text.contains("t32"))
    }

    @Test("The hover branch names are fixed words")
    func branchNames() {
        #expect(CanvasBoardDropHoverKind.ensemble.logName == "ensemble")
        #expect(CanvasBoardDropHoverKind.editor.logName == "editor")
        #expect(CanvasBoardDropHoverKind.files.logName == "files")
        #expect(CanvasBoardDropHoverKind.none.logName == "none")
    }
}
