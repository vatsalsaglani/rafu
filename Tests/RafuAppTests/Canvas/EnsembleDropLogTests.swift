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

    @Test("A proposal logs once per drag and again only when it changes")
    func proposalGate() {
        var gate = EnsembleDropProposalGate()
        let sequence: [(Int, CanvasDropAcceptance)] = [
            (3, .copy), (3, .copy), (3, .forbidden), (3, .forbidden), (3, .copy), (4, .copy),
            (4, .cancel),
        ]
        let results = sequence.map { gate.shouldLog(.init(drag: $0.0, proposal: $0.1)) }
        #expect(results == [true, false, true, false, true, true, true])
        gate.reset()
        let afterReset = gate.shouldLog(.init(drag: 4, proposal: .cancel))
        #expect(afterReset)
        #expect(EnsembleDropLog.proposalName(.copy) == "copy")
        #expect(EnsembleDropLog.proposalName(.forbidden) == "forbidden")
        #expect(EnsembleDropLog.proposalName(.cancel) == "cancel")
    }

    @Test("A press logs only when it moved 8 pt, was held 150 ms and started no drag")
    func pressNoLiftLimits() {
        func rule(_ moved: Double, _ held: Int, started: Bool = false, inColumn: Bool = true)
            -> Bool
        {
            EnsembleDropPressRule.shouldLog(
                movedPoints: moved, heldMilliseconds: held, dragStarted: started,
                inSidebarColumn: inColumn)
        }
        #expect(rule(8, 150))
        #expect(!rule(7, 150))
        #expect(!rule(7.9, 400))
        #expect(!rule(8, 149))
        #expect(rule(40, 2_000))
        #expect(!rule(40, 2_000, started: true))
        #expect(!rule(40, 2_000, inColumn: false))
    }

    @Test("The sidebar column is the rail and sidebar on the chosen edge")
    func sidebarColumn() {
        func inColumn(_ x: Double, _ width: Double?, _ edge: WorkbenchSidebarEdge) -> Bool {
            EnsembleDropPressRule.isInSidebarColumn(
                x: x, windowWidth: 1_000, columnWidth: width, edge: edge)
        }
        // Rail 38 + sidebar 300.
        #expect(inColumn(0, 338, .leading))
        #expect(inColumn(337, 338, .leading))
        #expect(!inColumn(338, 338, .leading))
        #expect(!inColumn(700, 338, .leading))
        #expect(inColumn(1_000, 338, .trailing))
        #expect(inColumn(663, 338, .trailing))
        #expect(!inColumn(662, 338, .trailing))
        #expect(!inColumn(100, 338, .trailing))
        // A collapsed sidebar (or Zen mode) has no column.
        #expect(!inColumn(10, nil, .leading))
        #expect(!inColumn(990, nil, .trailing))
    }

    @Test("Window and pointer state log numbers, booleans and class names only")
    func windowStateText() {
        let state = EnsembleDropWindowState(
            fullScreen: true, windowNumber: 42, isKey: false, onActiveSpace: true)
        #expect(state.logText == "fullScreen=true window=42 key=false activeSpace=true")
        let none = EnsembleDropWindowState(
            fullScreen: nil, windowNumber: nil, isKey: nil, onActiveSpace: nil)
        #expect(none.logText == "fullScreen=- window=- key=- activeSpace=-")
        #expect(EnsembleDropPointerWindow.className(windowNumber: 0, ownClassName: nil) == "none")
        #expect(
            EnsembleDropPointerWindow.className(windowNumber: 7, ownClassName: nil)
                == "other-process")
        #expect(
            EnsembleDropPointerWindow.className(windowNumber: 7, ownClassName: "NSWindow")
                == "NSWindow")
        let pointer = EnsembleDropPointerWindow(number: 7, className: "NSWindow", sameWindow: true)
        #expect(pointer.logText == "pointerWindow=7 pointerWindowClass=NSWindow sameWindow=true")
    }

    @Test("The hover branch names are fixed words")
    func branchNames() {
        #expect(CanvasBoardDropHoverKind.ensemble.logName == "ensemble")
        #expect(CanvasBoardDropHoverKind.editor.logName == "editor")
        #expect(CanvasBoardDropHoverKind.files.logName == "files")
        #expect(CanvasBoardDropHoverKind.none.logName == "none")
    }
}
