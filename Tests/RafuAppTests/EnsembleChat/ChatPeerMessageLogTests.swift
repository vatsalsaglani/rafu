import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Log of messages between agents")
@MainActor
struct ChatPeerMessageLogTests {
    private let lead = ChatPeerMessageLog.Party(
        controllerID: UUID(), cardID: CanvasCardID(), name: "Lead")
    private let peer = ChatPeerMessageLog.Party(
        controllerID: UUID(), cardID: CanvasCardID(), name: "Reviewer")

    private func add(
        _ log: ChatPeerMessageLog, _ text: String, id: UUID = UUID(),
        state: ChatPeerMessage.State = .delivered, date: Date = Date(timeIntervalSince1970: 1)
    ) {
        log.record(id: id, date: date, text: text, state: state, from: lead, to: peer)
    }

    @Test("At most 200 entries for each terminal; the oldest go first")
    func entryLimit() {
        let log = ChatPeerMessageLog()
        for index in 0..<203 { add(log, "\(index)") }
        for end in [lead, peer] {
            let entries = log.entries(controllerID: end.controllerID)
            #expect(entries.count == 200)
            #expect(entries.first?.message.text == "3")
            #expect(entries.last?.message.text == "202")
        }
    }

    @Test("At most 1 MiB of text for each terminal")
    func byteLimit() {
        let log = ChatPeerMessageLog()
        let text = String(repeating: "x", count: 16 * 1_024)
        for _ in 0..<70 { add(log, text) }
        let entries = log.entries(controllerID: lead.controllerID)
        // 64 full texts are 1 MiB; the names take the place of one.
        #expect(entries.count == 63)
    }

    @Test("A held message keeps its place, id and date when it is delivered")
    func delivery() {
        let log = ChatPeerMessageLog()
        let id = UUID()
        add(log, "held", id: id, state: .held)
        add(log, "later")
        let revision = log.revision
        add(log, "held", id: id, date: Date(timeIntervalSince1970: 9))
        #expect(log.revision > revision)
        let entries = log.entries(controllerID: peer.controllerID)
        #expect(entries.map(\.message.text) == ["held", "later"])
        #expect(entries.first?.id == id)
        #expect(entries.first?.date == Date(timeIntervalSince1970: 1))
        #expect(entries.first?.message.state == .delivered)
    }

    @Test("Clearing one terminal keeps the other; discarding removes both entries")
    func clearing() {
        let log = ChatPeerMessageLog()
        let id = UUID()
        add(log, "one", id: id)
        add(log, "two")
        log.discard([id])
        #expect(log.entries(controllerID: lead.controllerID).map(\.message.text) == ["two"])
        log.clear(controllerID: lead.controllerID)
        #expect(log.entries(controllerID: lead.controllerID).isEmpty)
        #expect(log.entries(controllerID: peer.controllerID).count == 1)
    }

    @Test("A terminal that is gone gets no entry")
    func goneTerminal() {
        let log = ChatPeerMessageLog()
        var gone = peer
        gone.keepsLog = false
        log.record(
            id: UUID(), date: Date(), text: "x", state: .delivered, from: lead, to: gone)
        #expect(log.entries(controllerID: gone.controllerID).isEmpty)
        #expect(log.entries(controllerID: lead.controllerID).count == 1)
    }
}
