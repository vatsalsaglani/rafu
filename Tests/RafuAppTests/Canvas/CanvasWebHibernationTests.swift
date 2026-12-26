import AppKit
import Foundation
import Testing

@testable import RafuApp

@Suite("Web pages that sleep")
@MainActor
struct CanvasWebHibernationTests {
    private typealias Policy = CanvasWebHibernationPolicy
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func entry(
        _ id: Int, minutesAgo: Double, onScreen: Bool = false, playing: Bool = false
    ) -> Policy.Entry<Int> {
        Policy.Entry(
            id: id, lastUsed: start.addingTimeInterval(-minutesAgo * 60), isOnScreen: onScreen,
            isPlaying: playing)
    }

    @Test("Twenty minutes with no use, off screen and silent")
    func idle() {
        let entries = [
            entry(1, minutesAgo: 19.9), entry(2, minutesAgo: 20),
            entry(3, minutesAgo: 90, onScreen: true), entry(4, minutesAgo: 90, playing: true),
        ]
        #expect(Policy.toHibernate(entries: entries, now: start) == [2])
    }

    @Test("Above the soft limit the oldest hidden page sleeps, and media is last")
    func cap() {
        var entries = (1...7).map { entry($0, minutesAgo: Double($0)) }
        #expect(Policy.toHibernate(entries: entries, now: start) == [7])
        entries[6] = entry(7, minutesAgo: 7, playing: true)
        #expect(Policy.toHibernate(entries: entries, now: start) == [6])
        // A page that the user sees never sleeps, also above the limit.
        let shown = (1...9).map { entry($0, minutesAgo: 60, onScreen: true) }
        #expect(Policy.toHibernate(entries: shown, now: start).isEmpty)
        let oneHidden = shown + [entry(10, minutesAgo: 0)]
        #expect(Policy.toHibernate(entries: oneHidden, now: start) == [10])
        // An old page counts first, so no newer page goes with it.
        entries = (1...6).map { entry($0, minutesAgo: 1) } + [entry(9, minutesAgo: 30)]
        #expect(Policy.toHibernate(entries: entries, now: start) == [9])
    }

    @Test("Memory pressure takes each page that the user does not see or hear")
    func pressure() {
        let entries = [
            entry(1, minutesAgo: 0), entry(2, minutesAgo: 0, onScreen: true),
            entry(3, minutesAgo: 0, playing: true),
        ]
        #expect(Policy.underMemoryPressure(entries: entries) == [1])
    }

    // MARK: Pages

    /// A board with web cards for a port where no server is.
    private func board(_ count: Int) async throws -> (CanvasTerminalStartFixture, [CanvasCardID]) {
        let fixture = try await CanvasTerminalStartFixture()
        let ids = try (0..<count).map { index in
            try fixture.board.add(
                title: "Page \(index)",
                content: .web(destination: CanvasWebDestination("http://localhost:1/\(index)")))
        }
        return (fixture, ids)
    }

    @Test("A page sleeps after its time with a false clock, keeps its place, and wakes")
    func sleepAndWake() async throws {
        let (fixture, ids) = try await board(1)
        let session = fixture.session
        let resources = try #require(session.canvasResources[fixture.board.id])
        let web = try #require(resources.web(for: fixture.board.cards[0]))
        var clock = start
        session.canvasWebSleeper.now = { clock }
        #expect(web.phase == .unloaded && web.webView == nil)

        session.connectCanvasWeb(ids[0], board: fixture.board.id)
        #expect(web.phase == .live)
        // Hiding the board does not end the page.
        resources.pause()
        #expect(web.phase == .live)
        clock += 19 * 60
        session.canvasWebSleeper.sweep()
        clock += 60
        session.canvasWebSleeper.sweep()
        // The second call does not wait for a picture that never comes.
        session.canvasWebSleeper.sweep()
        #expect(web.phase == .sleeping && web.webView == nil)
        #expect(web.stateWord == "Sleeping")

        // A board that nobody sees starts nothing.
        session.connectCanvasWeb(ids[0], board: fixture.board.id)
        #expect(web.phase == .sleeping)
        resources.windowBecameAvailable()
        session.connectCanvasWeb(ids[0], board: fixture.board.id)
        #expect(web.phase == .live)
        resources.stopAll()
        #expect(web.phase == .unloaded && web.webView == nil)
        session.teardownTerminalGroups()
    }

    @Test("Use of a page that falls asleep keeps it awake")
    func touchCancelsSleep() async throws {
        let (fixture, ids) = try await board(1)
        let web = try #require(
            fixture.session.canvasResources[fixture.board.id]?.web(for: fixture.board.cards[0]))
        fixture.session.connectCanvasWeb(ids[0], board: fixture.board.id)
        web.fallAsleep()
        web.touch()
        web.fallAsleep()
        #expect(web.phase == .live)
        web.fallAsleep()
        #expect(web.phase == .sleeping)
        fixture.session.teardownTerminalGroups()
    }

    @Test("The address bar saves the address, names the card, and Undo unloads the page")
    func typedAddress() async throws {
        let fixture = try await CanvasTerminalStartFixture()
        let (session, board) = (fixture.session, fixture.board)
        session.addCanvasWebPage(board.id)
        let card = try #require(board.cards.first)
        let resources = try #require(session.canvasResources[board.id])
        let web = try #require(resources.web(for: card))
        #expect(card.content == .web(destination: .blank))
        #expect(card.title == "Web Page")
        #expect(web.wantsAddressFocus)
        #expect(session.canvasWebAddressCard(on: board, viewMode: .board) == card.id)
        #expect(session.canvasDialog == nil)

        #expect(throws: CanvasError.invalidWebAddress) {
            try session.openCanvasWeb(card.id, board: board.id, typed: "javascript:alert(1)")
        }
        #expect(web.phase == .unloaded)
        try session.openCanvasWeb(card.id, board: board.id, typed: "localhost:1/a?b=c")
        #expect(web.phase == .live)
        #expect(board.cards.first?.title == "localhost:1")
        #expect(
            board.cards.first?.content
                == .web(destination: try CanvasWebDestination(typed: "http://localhost:1/a?b=c")))

        board.performUndo()
        resources.prune()
        #expect(web.phase == .unloaded)
        #expect(web.destination == .blank)
        session.teardownTerminalGroups()
    }
}
