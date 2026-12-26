import Foundation
import Testing

@testable import RafuApp

@MainActor
@Suite("Ensemble view mode")
struct CanvasViewModeTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = TestDefaultsSuite.name("ensemble-view-mode")
        defer { TestDefaultsSuite.remove(suite) }
        try body(try #require(UserDefaults(suiteName: suite)))
    }

    @Test("A board with no choice shows the board, also after chat was used elsewhere")
    func defaultMode() throws {
        try withDefaults { defaults in
            let store = CanvasViewModeStore(defaults: defaults)
            #expect(store.lastUsed == nil)
            #expect(store.mode(for: CanvasID()) == .board)
            store.set(.chat, for: CanvasID())
            #expect(store.lastUsed == .chat)
            #expect(store.mode(for: CanvasID()) == .board)
        }
    }

    @Test("Choices come back in a new store")
    func roundTrip() throws {
        try withDefaults { defaults in
            let first = CanvasID()
            let second = CanvasID()
            let store = CanvasViewModeStore(defaults: defaults)
            store.set(.chat, for: first)
            store.set(.chat, for: second)
            store.set(.board, for: second)
            let restored = CanvasViewModeStore(defaults: defaults)
            #expect(restored.mode(for: first) == .chat)
            #expect(restored.mode(for: second) == .board)
            #expect(restored.lastUsed == .board)
        }
    }

    @Test("The store keeps 64 boards and drops the one set longest ago")
    func boardLimit() throws {
        try withDefaults { defaults in
            let boards = (0..<CanvasViewModeStore.boardLimit).map { _ in CanvasID() }
            let store = CanvasViewModeStore(defaults: defaults)
            for board in boards { store.set(.chat, for: board) }
            // Setting the first board again makes the second one the oldest.
            store.set(.chat, for: boards[0])
            let extra = CanvasID()
            store.set(.chat, for: extra)
            for current in [store, CanvasViewModeStore(defaults: defaults)] {
                #expect(current.mode(for: boards[0]) == .chat)
                #expect(current.mode(for: boards[1]) == .board)
                #expect(current.mode(for: boards[2]) == .chat)
                #expect(current.mode(for: extra) == .chat)
            }
        }
    }

    @Test("Damaged saved values fall back to the board")
    func damagedValues() throws {
        try withDefaults { defaults in
            let board = CanvasID()
            let id = board.rawValue.uuidString
            defaults.set(
                ["modes": [id: "future"], "order": [id, "not-a-uuid"], "lastUsed": 3],
                forKey: CanvasViewModeStore.defaultsKey)
            let store = CanvasViewModeStore(defaults: defaults)
            #expect(store.mode(for: board) == .board)
            #expect(store.lastUsed == nil)
        }
    }

    @Test("The titles are Board and Chat")
    func titles() {
        #expect(CanvasViewMode.allCases.map(\.title) == ["Board", "Chat"])
    }
}
