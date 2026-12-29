import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// An open Ensemble, a terminal card, and a store in a temporary folder. The calls
/// go into the same entry that the bridge uses after it examined the token.
@MainActor
final class ChatRichToolRig {
    let folder = FileManager.default.temporaryDirectory.appending(
        path: "rafu-rich-\(UUID().uuidString)", directoryHint: .isDirectory)
    let session: WorkspaceSession
    let board: CanvasBoardState
    let views: ChatRichViews
    let controllerID = UUID()
    /// The session that the chat shows for each card.
    final class Feed { var sessions: [CanvasCardID: String] = [:], isOn = true }
    let feed = Feed()

    init(
        mode: CanvasAgentControlMode = .allow, policy: ChatViewStorePolicy = .init(),
        time: ChatRichViews.Time = .init(), now: @escaping @Sendable () -> Date = { Date() }
    ) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.rich-view-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(directory: folder.appending(path: "state"))))
        #expect(await session.canvas.configure(root: folder))
        board = try #require(await session.canvas.create(title: "Rich views"))
        try board.add(title: "Lead", content: .note(snapshot: ""))
        try board.add(title: "Other", content: .note(snapshot: ""))
        board.setAgentControlMode(mode)
        views = ChatRichViews(
            store: ChatViewStore(
                root: folder.appending(path: "ChatViews"), policy: policy, now: now),
            time: time, sessionID: { [feed] in feed.sessions[$1] }, areOn: { [feed] in feed.isOn })
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func place(_ card: Int = 0) -> ChatViewPlace {
        ChatViewPlace(board: board.id.rawValue, card: board.cards[card].id.rawValue)
    }

    func caller(_ card: Int = 0, provider: String = "claude") -> CanvasAgentCaller {
        var caller = CanvasAgentCaller(
            session: session, board: board, card: board.cards[card], controllerID: controllerID,
            provider: provider,
            sendMessage: { _, _ in CanvasBridgeResponse(error: "No link.") })
        caller.replyViews = views
        return caller
    }

    func call(_ arguments: [String: Any], card: Int = 0, provider: String = "claude") async throws
        -> CanvasBridgeResponse
    {
        let call = try CanvasAgentToolCall.parse(
            tool: "reply_view", arguments: arguments, offered: CanvasAgentTool.allCases)
        return await CanvasAgentActions.handle(
            call, caller: caller(card, provider: provider), offered: CanvasAgentTool.allCases)
    }

    static func object(_ name: String) throws -> Any {
        try JSONSerialization.jsonObject(
            with: Data(try #require(ChatRichSamples.specs[name]).utf8))
    }

    /// Makes a view of the prototype and gives its name.
    @discardableResult
    func make(_ name: String, card: Int = 0) async throws -> ChatViewName {
        let response = try await call(
            ["title": ChatRichSamples.titles[name] ?? name, "spec": try Self.object(name)],
            card: card)
        #expect(response.error == nil)
        return try #require(response.toolResult?.viewName.flatMap(ChatViewName.init(rawValue:)))
    }

    /// What a row of this conversation gets.
    func source(_ name: ChatViewName, session: String, card: Int = 0) async -> ChatRichViewSource {
        let source = views.source(
            for: .init(place: place(card), session: session, name: name))
        await views.load(source)
        return source
    }
}

@Suite("The tool reply_view in the app", .serialized)
@MainActor
struct ChatRichToolTests {
    private static let missing = "Rafu has no view with this name for this conversation."

    @Test(
        "While the switch is off, the app refuses a call",
        .enabled(if: !CanvasAgentTool.offersReplyView))
    func notOffered() async throws {
        let rig = try await ChatRichToolRig()
        let call = try CanvasAgentToolCall.parse(
            tool: "reply_view",
            arguments: ["title": "A", "spec": try ChatRichToolRig.object("plan")],
            offered: CanvasAgentTool.allCases)
        let response = await CanvasAgentActions.handle(call, caller: rig.caller())
        #expect(response.error == CanvasAgentToolError.notAvailable.message)
    }

    @Test("Ask and Allow make the view with no question, and Off refuses it")
    func policy() async throws {
        for mode in [CanvasAgentControlMode.ask, .allow] {
            let rig = try await ChatRichToolRig(mode: mode)
            let response = try await rig.call([
                "title": "Release", "spec": try ChatRichToolRig.object("dash"),
            ])
            let name = try #require(response.toolResult?.viewName)
            #expect(
                response.toolResult?.message
                    == "View \(name) is ready (17 elements). In your reply write a rafu block with two lines: \"view: <title>\" and \"\(name)\"."
            )
            #expect(CanvasAgentCenter.shared.approvals(for: rig.board.id).isEmpty)
            // The board did not change: no card, no undo step, no notice, no entry.
            #expect(rig.board.cards.count == 2)
            #expect(rig.board.notice == nil)
            #expect(
                CanvasAgentCenter.shared.boardChanges.entries(controllerID: rig.controllerID)
                    .isEmpty)
            let log = CanvasAgentCenter.shared.log(for: rig.board.id)
            #expect(log.map(\.outcome) == ["View made"])
            #expect(log.map(\.action) == ["Make a view for a reply"])
        }
        let off = try await ChatRichToolRig(mode: .off)
        let response = try await off.call([
            "title": "Release", "spec": try ChatRichToolRig.object("dash"),
        ])
        #expect(response.error == CanvasAgentPolicy.offMessage)
        #expect(await off.views.store.openView(at: off.place()) == nil)
    }

    @Test("The setting of the user, a voice call and a closed Ensemble refuse the tool")
    func otherRefusals() async throws {
        let rig = try await ChatRichToolRig()
        let arguments: [String: Any] = [
            "title": "Release", "spec": try ChatRichToolRig.object("plan"),
        ]
        #expect(
            try await rig.call(arguments, provider: CanvasAgentCaller.voiceProvider).error
                == CanvasAgentToolError.notAvailable.message)
        rig.feed.isOn = false
        #expect(try await rig.call(arguments).error == CanvasAgentActions.replyViewsOffMessage)
        rig.feed.isOn = true
        let closed = CanvasBoardState(document: CanvasDocument(title: "Closed"))
        try closed.add(title: "Lead", content: .note(snapshot: ""))
        var caller = CanvasAgentCaller(
            session: rig.session, board: closed, card: closed.cards[0], controllerID: UUID(),
            provider: "claude", sendMessage: { _, _ in CanvasBridgeResponse(error: "No link.") })
        caller.replyViews = rig.views
        let call = try CanvasAgentToolCall.parse(
            tool: "reply_view", arguments: arguments, offered: CanvasAgentTool.allCases)
        let response = await CanvasAgentActions.handle(
            call, caller: caller, offered: CanvasAgentTool.allCases)
        #expect(response.error == CanvasAgentActions.hiddenMessage)
    }

    @Test("The calls count in the limit of one minute")
    func rateLimit() async throws {
        let rig = try await ChatRichToolRig()
        let name = try await rig.make("live")
        var refused: String?
        for value in 0..<40 {
            let response = try await rig.call([
                "name": name.rawValue,
                "patches": #"{"op":"replace","path":"/state/ran","value":\#(value)}"#,
            ])
            if let error = response.error {
                refused = error
                #expect(value == 29)
                break
            }
        }
        #expect(refused == "Too many Ensemble changes. Wait one minute.")
    }

    @Test("A view shows only in its terminal and its conversation")
    func place() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1", rig.board.cards[1].id: "s1"]
        let name = try await rig.make("plan")
        #expect(await rig.source(name, session: "s1").newestView != nil)
        // Another conversation, another terminal, a name that nobody made.
        #expect(await rig.source(name, session: "s0").content == .missing)
        #expect(await rig.source(name, session: "s1", card: 1).content == .missing)
        let invented = try #require(ChatViewName(rawValue: "aaaaa-22222"))
        #expect(await rig.source(invented, session: "s1").content == .missing)

        // The tool gives one answer for all of them.
        let patch = #"{"op":"replace","path":"/elements/p/props/value","value":2}"#
        for (word, card) in [(name.rawValue, 1), (invented.rawValue, 0), ("../../etc", 0)] {
            do {
                let response = try await rig.call(["name": word, "patches": patch], card: card)
                #expect(response.error == Self.missing)
            } catch let error as CanvasAgentToolError {
                #expect(error.message == Self.missing)
            }
        }
        rig.feed.sessions[rig.board.cards[0].id] = "s2"
        #expect(
            try await rig.call(["name": name.rawValue, "patches": patch]).error == Self.missing)
    }

    @Test("A view with no known conversation belongs to the first reply that names it")
    func firstReply() async throws {
        let rig = try await ChatRichToolRig()
        let name = try await rig.make("plan")
        #expect(await rig.source(name, session: "s1").newestView?.isOpen == true)
        #expect(await rig.source(name, session: "s2").content == .missing)
        // The chat still does not know the conversation: the terminal is sufficient
        // while the view is open.
        let change: [String: Any] = [
            "name": name.rawValue, "spec": try ChatRichToolRig.object("after"),
        ]
        #expect(try await rig.call(change).error == nil)
        #expect(try await rig.call(change, card: 1).error == Self.missing)
        await rig.views.closeAll(at: rig.place())
        #expect(try await rig.call(change).error != nil)
    }

    @Test("Patches change the view, and a refused call changes nothing")
    func patches() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let name = try await rig.make("live")
        let source = await rig.source(name, session: "s1")
        let response = try await rig.call([
            "name": name.rawValue, "patches": ChatRichSamples.patches[0],
        ])
        #expect(
            response.toolResult?.message
                == "View \(name.rawValue) changed. Ensemble Chat shows the new state.")
        #expect(source.newestView?.envelope.revision == 2)
        #expect(source.newestView?.spec.original.state?["done"] == .number(1))

        let refused = try await rig.call([
            "name": name.rawValue,
            "patches":
                #"{"op":"add","path":"/elements/stop","value":{"type":"Dialog","props":{"title":"A","openPath":"/a"},"children":[]}}"#,
        ])
        #expect(
            refused.error?.hasPrefix(
                "Invalid value for \"patches\": Element \"stop\": \"Dialog\" is not available")
                == true)
        #expect(source.newestView?.envelope.revision == 2)
        let kept = try await rig.views.store.read(at: rig.place(), name: name, session: "s1")
        #expect(kept.revision == 2)
        let bad = try await rig.call([
            "title": "Plan", "spec": try ChatRichToolRig.object("bad"),
        ])
        #expect(bad.error?.hasPrefix("Invalid value for \"spec\": ") == true)
        // A refused new view does not close the open one.
        #expect(await rig.views.store.openView(at: rig.place()) == name)
        #expect(
            CanvasAgentCenter.shared.log(for: rig.board.id).last?.outcome
                == "Failed: Rafu refused the view")
    }

    @Test("Two calls at one time lose no change")
    func concurrent() async throws {
        let rig = try await ChatRichToolRig()
        let name = try await rig.make("live")
        async let one = rig.call([
            "name": name.rawValue, "patches": #"{"op":"replace","path":"/state/ran","value":5}"#,
        ])
        async let two = rig.call([
            "name": name.rawValue, "patches": #"{"op":"replace","path":"/state/failed","value":6}"#,
        ])
        #expect(try await [one.error, two.error] == [nil, nil])
        let view = try #require(await rig.source(name, session: "s1").newestView)
        #expect(view.spec.original.state?["ran"] == .number(5))
        #expect(view.spec.original.state?["failed"] == .number(6))
        #expect(view.envelope.revision == 3)
    }

    @Test("A new view and the closing rules close a view, and it stays closed")
    func closing() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let first = try await rig.make("live")
        let source = await rig.source(first, session: "s1")
        #expect(source.newestView?.isOpen == true)
        let second = try await rig.make("after")
        #expect(source.newestView?.isOpen == false)
        let patch = ["name": first.rawValue, "patches": ChatRichSamples.patches[0]]
        #expect(try await rig.call(patch).error == "This view is closed. Make a new view.")
        let other = await rig.source(second, session: "s1")
        await rig.views.closeAll(at: rig.place())
        #expect(other.newestView?.isOpen == false)
        #expect(
            try await rig.call([
                "name": second.rawValue, "spec": try ChatRichToolRig.object("plan"),
            ])
            .error == "This view is closed. Make a new view.")
    }

    /// A clock that moves only when the test says so.
    private final class Clock: Sendable {
        private struct State {
            var now = ContinuousClock.now
            var waits: [CheckedContinuation<Void, Never>] = []
        }
        private let state = Mutex(State())
        var time: ChatRichViews.Time {
            ChatRichViews.Time(
                now: { self.state.withLock(\.now) },
                sleep: { _ in
                    await withCheckedContinuation { wait in
                        self.state.withLock { $0.waits.append(wait) }
                    }
                })
        }
        func move(_ duration: Duration) {
            let waits = state.withLock { state in
                state.now += duration
                defer { state.waits = [] }
                return state.waits
            }
            for wait in waits { wait.resume() }
        }
        var waitCount: Int { state.withLock(\.waits.count) }
    }

    @Test("At most four changes draw in a second, and the last one always does")
    func drawnChanges() async throws {
        let clock = Clock()
        let rig = try await ChatRichToolRig(time: clock.time)
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let name = try await rig.make("live")
        let source = await rig.source(name, session: "s1")
        func shown() -> Int? {
            if case .view(let view) = source.content { view.envelope.revision } else { nil }
        }
        #expect(shown() == 1)
        for value in 1...10 {
            _ = try await rig.call([
                "name": name.rawValue,
                "patches": #"{"op":"replace","path":"/state/ran","value":\#(value)}"#,
            ])
        }
        #expect(shown() == 1)
        #expect(source.newestView?.envelope.revision == 11)
        #expect(await waitUntil { clock.waitCount == 1 })
        clock.move(.milliseconds(250))
        #expect(await waitUntil { shown() == 11 })
        // After a pause a change shows at once.
        clock.move(.seconds(1))
        _ = try await rig.call([
            "name": name.rawValue, "patches": #"{"op":"replace","path":"/state/ran","value":99}"#,
        ])
        #expect(shown() == 12)
        #expect(ChatRichViewSource.shortestTime == .milliseconds(250))
    }

    @Test("A changed file does not draw: no copy, or the line for an earlier Rafu")
    func corruptCopy() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        func file(_ name: ChatViewName) -> URL {
            rig.folder.appending(
                path:
                    "ChatViews/\(rig.place().board.uuidString)/\(rig.place().card.uuidString)/\(name.rawValue).json"
            )
        }
        // A second registry has nothing in memory, as after a start of Rafu.
        func afterStart(_ name: ChatViewName) async -> ChatRichViewSource.Content? {
            let views = ChatRichViews(
                store: ChatViewStore(root: rig.folder.appending(path: "ChatViews")))
            let source = views.source(for: .init(place: rig.place(), session: "s1", name: name))
            await views.load(source)
            return source.content
        }
        let name = try await rig.make("plan")
        guard case .view(let view)? = await afterStart(name) else {
            Issue.record("The copy did not load")
            return
        }
        #expect(!view.isOpen)

        let text = try String(contentsOf: file(name), encoding: .utf8)
        func write(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: file(name))
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }
        // A component that this Rafu refuses.
        try write(
            text.replacing("\\\"type\\\":\\\"Progress\\\"", with: "\\\"type\\\":\\\"Dialog\\\""))
        guard case .earlierRafu(let envelope)? = await afterStart(name) else {
            Issue.record("A refused spec was drawn")
            return
        }
        #expect(envelope.title == "Plan of the work")
        try write(String(text.prefix(200)))
        #expect(await afterStart(name) == .missing)
    }

    @Test("The deletion of the copies shows in an open row")
    func removal() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let name = try await rig.make("plan")
        let source = await rig.source(name, session: "s1")
        try await rig.views.remove(source.reference)
        #expect(source.content == .deleted)
        #expect(await rig.source(name, session: "s1").content == .deleted)
    }

    @Test("A close goes in order with the calls: a later view stays open")
    func closeInOrder() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1", rig.board.cards[1].id: "s2"]
        let old = try await rig.make("plan")
        let other = try await rig.make("plan", card: 1)
        rig.views.close(for: rig.board.cards[0].id, on: rig.board.id)
        // The call starts after the message, so its view is the open one.
        let new = try await rig.make("table")
        func isClosed(_ name: ChatViewName, _ session: String, card: Int = 0) async -> Bool? {
            // The row can draw the last state a short time later.
            await rig.source(name, session: session, card: card).newestView
                .map { !$0.isOpen }
        }
        #expect(await isClosed(old, "s1") == true)
        #expect(await isClosed(new, "s1") == false)
        #expect(await isClosed(other, "s2", card: 1) == false)
        let patch = ["name": old.rawValue, "patches": #"{"op":"add","path":"/state/a","value":1}"#]
        #expect(try await rig.call(patch).error != nil)
    }

    @Test("One view, the views of an Ensemble, and all views can go, and each row says it")
    func deletion() async throws {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let first = try await rig.make("plan")
        let second = try await rig.make("table")
        let one = await rig.source(first, session: "s1")
        let two = await rig.source(second, session: "s1")
        #expect(await rig.views.savedCount() == 2)
        try await rig.views.remove(one.reference)
        #expect(one.content == .deleted)
        guard case .view = two.content else {
            Issue.record("The other view went too")
            return
        }
        // The row gets the same source again, and a read finds nothing.
        #expect(await rig.source(first, session: "s1") === one)
        #expect(one.content == .deleted)

        try await rig.views.remove(board: UUID())
        #expect(await rig.views.savedCount() == 1)
        try await rig.views.remove(board: rig.board.id.rawValue)
        #expect(two.content == .deleted)
        #expect(await rig.views.savedCount() == 0)

        // A change that already started does not write after the deletion.
        try await rig.make("plan")
        rig.views.close(for: rig.board.cards[0].id, on: rig.board.id)
        try await rig.views.removeAll()
        #expect(await rig.views.savedCount() == 0)
    }
}
