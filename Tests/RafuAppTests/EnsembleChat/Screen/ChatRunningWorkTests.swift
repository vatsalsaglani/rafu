import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Running work at the message field")
@MainActor
struct ChatRunningWorkTests {
    private static let start = Date(timeIntervalSince1970: 1_798_000_000)
    private static let locale = Locale(identifier: "en_US")

    private static func event(
        _ id: String, _ state: ChatSubagent.State = .working, line: UInt64? = nil,
        date: Date? = start
    ) -> ChatEvent {
        let line = line ?? UInt64(id.unicodeScalars.first?.value ?? 0)
        return ChatEvent(
            id: .init(sessionID: "s", line: line), order: line, timestamp: date,
            kind: .subagent(
                ChatSubagent(callID: id, name: "Task \(id)", type: "advisor", state: state)))
    }

    private static func work(_ events: [ChatEvent], at seconds: Double = 0) -> ChatRunningWork {
        var work = ChatRunningWork()
        work.update(events, now: start + seconds)
        return work
    }

    // MARK: The list

    @Test("The items keep the order of the conversation, and three have a row")
    func order() {
        let work = Self.work(["a", "b", "c", "d"].map { Self.event($0) })
        #expect(work.items.map(\.title) == Array(repeating: "advisor", count: 4))
        #expect(work.items.map(\.subagent.callID) == ["a", "b", "c", "d"])
        #expect(work.shown.map(\.subagent.callID) == ["a", "b", "c"])
        #expect(work.hiddenCount == 1)
        #expect(work.nextLeave == nil)
        #expect(Self.work([]).isEmpty)
    }

    @Test("What ended before the user looked does not show")
    func oldEnds() {
        #expect(Self.work([Self.event("a", .done), Self.event("b", .failed)]).isEmpty)
    }

    @Test("A finished item stays 3 seconds")
    func finished() {
        var work = Self.work([Self.event("a"), Self.event("b")])
        let events = [Self.event("a", .done), Self.event("b", .stopped)]
        work.update(events, now: Self.start + 10)
        #expect(work.items.map(\.state) == [.done, .stopped])
        #expect(work.nextLeave == Self.start + 13)
        #expect(work.summary == "Nothing runs")
        // A new event does not start the time again.
        work.update(events, now: Self.start + 12)
        #expect(work.nextLeave == Self.start + 13)
        work.update(events, now: Self.start + 13)
        #expect(work.isEmpty)
        #expect(work.nextLeave == nil)
        work.update(events, now: Self.start + 14)
        #expect(work.isEmpty)
    }

    @Test("A failed item stays until the user looks at its row")
    func failed() throws {
        var work = Self.work([Self.event("a"), Self.event("b")])
        let events = [Self.event("a"), Self.event("b", .failed)]
        work.update(events, now: Self.start + 10)
        work.update(events, now: Self.start + 1_000)
        #expect(work.items.map(\.state) == [.working, .failed])
        #expect(work.nextLeave == nil)
        #expect(work.summary == "1 running · 1 failed")
        #expect(work.spoken == "Running work: 1 running, 1 failed")

        let row = try #require(work.items.last?.row)
        work.look(at: [row], now: Self.start + 1_000)
        #expect(work.items.count == 2)
        work.update(events, now: Self.start + 1_003)
        #expect(work.items.map(\.state) == [.working])
    }

    @Test("An item that works again stays, and one that left the conversation goes")
    func changes() {
        var work = Self.work([Self.event("a")])
        work.update([Self.event("a", .done)], now: Self.start + 1)
        work.update([Self.event("a")], now: Self.start + 2)
        #expect(work.nextLeave == nil)
        #expect(work.items.map(\.state) == [.working])
        work.update([], now: Self.start + 3)
        #expect(work.isEmpty)
    }

    @Test("The words of a row")
    func words() throws {
        let item = try #require(Self.work([Self.event("a")]).items.first)
        let step = ChatStep(callID: nil, toolName: "Bash", summary: "swift test")
        #expect(item.detail(lastStep: step) == "Bash swift test")
        #expect(item.detail(lastStep: nil) == "Task a")
        #expect(item.figure(seconds: 307, locale: Self.locale) == "5m 7s")
        // Grok Build records no time.
        #expect(item.figure(seconds: nil) == "working")
        let failed = try #require(ChatRunningWork.Item(Self.event("a", .failed)))
        #expect(failed.detail(lastStep: step) == "Task a")
        #expect(failed.figure(seconds: 5) == "failed")
        #expect("\(failed)".contains("Task") == false)
    }

    @Test("The line below a turn that is over")
    func turnIsOver() {
        #expect(
            ChatRunningWork.turnIsOver(
                name: "Claude", work: .init(subagents: 1, commands: 1), count: 2)
                == "The turn of Claude is over. 1 subagent, 1 command still run.")
        #expect(
            ChatRunningWork.turnIsOver(name: "Claude", work: .init(), count: 1)
                == "The turn of Claude is over. 1 subagent still runs.")
    }

    // MARK: The screen model

    @Test("A press opens the row, asks for it, and lets a failed item go")
    func show() throws {
        let model = ChatScreenModel()
        let card = CanvasCardID()
        model.updateRunningWork([Self.event("a")], of: card, now: Self.start)
        model.updateRunningWork([Self.event("a", .failed)], of: card, now: Self.start + 1)
        let item = try #require(model.runningWork[card]?.items.first)
        model.show(item, on: card, now: Self.start + 2)
        #expect(model.openRows == [item.row])
        #expect(model.reveal?.row == item.row)
        #expect(model.runningWork[card]?.nextLeave == Self.start + 5)
        // A second press is a new request.
        let first = model.reveal
        model.show(item, on: card, now: Self.start + 2)
        #expect(model.openRows == [item.row])
        #expect(model.reveal != first)
    }

    @Test("Up goes to the strip only from an empty field with something above it")
    func keyboard() {
        let model = ChatScreenModel()
        let card = CanvasCardID()
        #expect(!model.enterRunningWork(of: card))
        model.updateRunningWork([Self.event("a")], of: card, now: Self.start)
        model.draft = "Hello"
        #expect(!model.enterRunningWork(of: card))
        model.draft = ""
        model.isWorkListHidden = true
        #expect(model.enterRunningWork(of: card))
        #expect(!model.isWorkListHidden)
        #expect(model.answerWorkFocusRequest())
        #expect(!model.answerWorkFocusRequest())
    }

    @Test("A closed group opens for the row that the user asks for")
    func closedGroup() {
        let events = [Self.event("a"), Self.event("b")]
        let group = ChatRow.ID.activity(events[0].id)
        var mapper = ChatRowMapper(events: events, groupChoices: [group: false])
        #expect(mapper.content().rows.map(\.id) == [group])
        mapper.revealed = .event(events[1].id)
        #expect(mapper.content().rows.count == 3)
    }

    // MARK: Pictures

    private struct Scene {
        let name: String
        var events: [ChatEvent.Kind]
        var place = AppearanceRunningWork.rows
        var status = AgentCardStatus.working
        var isListHidden = false
        var failed: String?
        var steps: [String: ChatStep] = [:]
    }

    private static func subagent(
        _ id: String, _ type: String, _ name: String, model: String
    ) -> ChatEvent.Kind {
        .subagent(
            ChatSubagent(
                callID: id, agentID: id, name: name, type: type, model: model, state: .working)
        )
    }

    private static let advisor = subagent(
        "a1", "advisor", "Prototype running work", model: "fable-5-2")
    private static let implementor = subagent(
        "a2", "implementor", "Build the strip", model: "opus-5-6")
    private static let documentor = subagent(
        "a3", "documentor", "Update the notes", model: "sonnet-5")
    private static let steps = [
        "a1": ChatStep(callID: "1", toolName: "Bash", summary: "node check-contrast.mjs"),
        "a2": ChatStep(callID: "2", toolName: "Edit", summary: "ChatConversationModel.swift"),
        "a3": ChatStep(callID: "3", toolName: "Read", summary: "chat-subagent-records.md"),
    ]

    private static func intro(_ text: String) -> [ChatEvent.Kind] {
        [
            .userMessage(
                text: "Show the running work at the message field, and plan the build.",
                attachments: []),
            .agentReply(text: text),
        ]
    }

    private static let scenes: [Scene] = [
        Scene(
            name: "none",
            events: intro(
                "The strip and the plan are ready. You can open the page in the side panel."),
            status: .done),
        Scene(
            name: "one",
            events: intro("I give this to the advisor. It looks at the code first.") + [advisor]),
        Scene(
            name: "three",
            events: intro(
                "Three subagents work at the same time: the plan, the code and the notes.")
                + [advisor, implementor, documentor]),
        Scene(
            name: "one-line",
            events: intro(
                "Three subagents work at the same time: the plan, the code and the notes.")
                + [advisor, implementor, documentor], isListHidden: true),
        Scene(
            name: "failed",
            events: intro("The advisor plans. The implementor builds.") + [advisor, implementor],
            status: .background(1), failed: "a2"),
        Scene(
            name: "idle",
            events: intro(
                "The advisor continues in the background. I tell you when it ends.") + [advisor],
            status: .background(1)),
        Scene(
            name: "line",
            events: intro(
                "Three subagents work at the same time: the plan, the code and the notes.")
                + [advisor, implementor, documentor], place: .line),
        Scene(
            name: "off", events: intro("The advisor plans.") + [advisor], place: .off),
    ]

    /// Set `RAFU_CHAT_PICTURES` to a folder to keep the pictures.
    @Test("The strip draws in each form and theme")
    func pictures() async throws {
        var images: [String: Data] = [:]
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for scene in Self.scenes {
                let name = "\(scene.name)-\(theme.isDark ? "indigo" : "khadi")"
                images[name] = try await image(scene, theme: theme, name: name)
            }
        }
        #expect(images["one-indigo"] != images["none-indigo"])
        #expect(images["three-indigo"] != images["one-line-indigo"])
        #expect(images["three-indigo"] != images["line-indigo"])
        #expect(images["failed-khadi"] != images["idle-khadi"])
    }

    private func image(_ scene: Scene, theme: RafuTheme, name: String) async throws -> Data {
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode, status: scene.status)
        let ages = ["a1": 307.0, "a2": 95, "a3": 41]
        let now = Date()
        let events = scene.events.enumerated().map { index, kind in
            var age = 400.0
            if case .subagent(let subagent) = kind { age = ages[subagent.callID] ?? 0 }
            return ChatEvent(
                id: .init(sessionID: "fixture", line: UInt64(index)), order: UInt64(index),
                timestamp: now - age - 0.5, kind: kind)
        }
        let conversation = ChatFixtureConversation(
            events: events, capabilities: .verified(for: .claudeCode))
        for (id, step) in Self.steps {
            conversation.activities[.init(sessionID: "fixture", callID: id)] =
                ChatSubagentActivity(steps: [step])
        }
        let model = ChatScreenModel()
        model.isWorkListHidden = scene.isListHidden
        if let failed = scene.failed {
            model.updateRunningWork(events, of: agent.id, now: now)
            conversation.events = events.map { event in
                guard case .subagent(var subagent) = event.kind, subagent.callID == failed else {
                    return event
                }
                subagent.state = .failed
                subagent.durationMs = 63_000
                return ChatEvent(
                    id: event.id, order: event.order, timestamp: event.timestamp,
                    kind: .subagent(subagent))
            }
        }
        var values = AppearanceValues()
        values.chatRunningWork = scene.place
        let view = NSHostingView(
            rootView: EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(
                    directory: ChatFixtureDirectory([agent]),
                    conversations: ChatFixtureConversations([agent.id: conversation])),
                keptModel: model
            )
            .environment(\.rafuSidebar, WorkbenchSidebarAppearance(values))
            // The picture shows the end of each motion.
            .environment(\.rafuMotionAllowed, false)
            .environment(\.rafuTheme, theme))
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(x: 0, y: 0, width: 760, height: 620)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        try await until("the strip") {
            view.layoutSubtreeIfNeeded()
            return model.conversations[agent.id] != nil
        }
        for _ in 0..<20 { await Task.yield() }
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        if let folder = ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] {
            try data.write(to: URL(filePath: folder).appending(path: name + ".png"))
        }
        return data
    }
}
