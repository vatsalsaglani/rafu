import AppKit
import JSONRenderCore
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("A rich view in a reply", .serialized)
@MainActor
struct ChatRichViewRowTests {
    private func model(_ name: String) throws -> ChatRichViewModel {
        ChatRichViewModel(try ChatRichRig.view(spec(name)))
    }

    private func spec(_ name: String) throws -> Spec {
        try ChatRichCatalog.check(try #require(ChatRichSamples.specs[name])).spec
    }

    private func value(_ model: ChatRichViewModel, _ path: String) -> ChatRichValue? {
        model.render.stateSnapshot.state.value(at: JSONPointer(stringLiteral: path))
    }

    private func write(_ model: ChatRichViewModel, _ path: String, _ value: ChatRichValue) throws {
        model.render.write(try JSONPointer(path), value)
    }

    // MARK: The update rule

    @Test("A change of the agent keeps what the user chose")
    func updateRule() async throws {
        let model = try model("dash")
        try write(model, "/tab", "tests")
        model.sorts["table"] = .init(column: "seconds", ascending: false)

        // The agent changes a figure and one file, not the tab.
        let changed = try await ChatRichCatalog.applying(
            #"{"op":"add","path":"/state/files/-","value":{"path":"a.swift","added":1,"removed":0}}"#,
            to: try ChatRichCatalog.check(try #require(ChatRichSamples.specs["dash"])).text)
        model.show(try ChatRichRig.view(changed.spec, revision: 2))
        #expect(value(model, "/tab") == "tests")
        #expect(value(model, "/files")?.arrayValue?.count == 4)
        #expect(model.sorts["table"]?.column == "seconds")

        // The agent changes the start value of the tab itself.
        var other = changed.spec
        other.state = .object((other.state?.objectValue ?? [:]).merging(["tab": "files"]) { $1 })
        model.show(try ChatRichRig.view(other, revision: 3))
        #expect(value(model, "/tab") == "files")

        model.reset()
        #expect(value(model, "/tab") == "files")
        #expect(model.sorts.isEmpty)
        #expect(model.resetCount == 1)
    }

    @Test("The values of a form stay, also when the agent gave no place for them")
    func formValues() throws {
        let text = try ChatRichCatalogTests.spec(
            "Input", ["label": "Name", "name": "n", "value": "start"])
        let first = try ChatRichCatalog.check(text).spec
        let model = ChatRichViewModel(try ChatRichRig.view(first))
        let place = "/\(ChatRichSpec.controls)/x"
        #expect(value(model, place) == "start")
        try write(model, place, "typed")
        var second = first
        second.elements["x"]?.props["label"] = "The name"
        model.show(try ChatRichRig.view(second, revision: 2))
        #expect(value(model, place) == "typed")
        second.elements["x"]?.props["value"] = "new start"
        model.show(try ChatRichRig.view(second, revision: 3))
        #expect(value(model, place) == "new start")
        // The source text has no place of Rafu.
        #expect(!model.view.spec.sourceText.contains(ChatRichSpec.controls))
    }

    @Test("Each window has its own values, and a row finds its model again")
    func models() throws {
        let models = ChatRichViewModels()
        let view = try ChatRichRig.view(spec("dash"))
        let key = ChatRichViewModels.Key(
            reference: .init(
                place: view.envelope.place, session: "fixture", name: view.envelope.name),
            row: .event(.init(sessionID: "fixture", line: 1)), part: 0)
        let one = CanvasBoardState(document: CanvasDocument(title: "One"))
        let two = CanvasBoardState(document: CanvasDocument(title: "Two"))
        let model = models.model(for: key, view: view, on: one)
        #expect(models.model(for: key, view: view, on: one) === model)
        #expect(models.model(for: key, view: view, on: two) !== model)
    }

    // MARK: Copy as text

    @Test("Copy as text has what the view shows now")
    func plainText() throws {
        let dash = try model("dash")
        let start = dash.plainText
        #expect(start.hasPrefix("Release\n"))
        #expect(start.contains("Tab: Overview (of "), "\(start)")
        #expect(!start.contains("ChatRestore | "))
        try write(dash, "/tab", "tests")
        #expect(dash.plainText.contains("Tab: Failed tests (of "))

        let table = try model("table")
        let id = try #require(
            table.render.spec.elements.first { $0.value.type == "Table" }?.key)
        let all = table.plainText.split(separator: "\n").filter { $0.contains(" | ") }
        #expect(all.count == 9, "\(table.plainText)")
        table.sorts[id] = .init(column: "seconds", ascending: true)
        let sorted = table.plainText.split(separator: "\n").filter { $0.contains(" | ") }
        #expect(sorted[1].hasPrefix("Search"), "\(sorted)")
        try write(table, "/show", "failed")
        let rows = table.plainText.split(separator: "\n").filter { $0.contains(" | ") }
        #expect(rows.count == 3, "\(rows)")
        for text in [start, table.plainText] {
            #expect(!text.contains("$") && !text.contains("{"))
        }
    }

    // MARK: The row

    /// What left the view.
    private final class Effects {
        var files: [String] = []
        var links: [URL] = []
        var drafts: [ChatRichDraft] = []
        var count: Int { files.count + links.count + drafts.count }
    }

    private func row(
        _ rig: ChatRichToolRig, _ name: ChatViewName, turn: ChatRichViewRow.Turn = .init(),
        effects: Effects = Effects(), draws: Bool = false, isAnswered: Bool = false,
        now: Date = Date(), models: ChatRichViewModels = ChatRichViewModels()
    ) -> ChatRichViewRow {
        ChatRichViewRow(
            reference: .init(place: rig.place(), session: "s1", name: name), title: "In the reply",
            source: "```rafu\nview: In the reply\n\(name.rawValue)\n```", look: .tint,
            agentName: "Claude Code", program: .claudeCode,
            row: .event(.init(sessionID: "s1", line: 1)), part: 0, board: rig.board, turn: turn,
            openLink: { effects.links.append($0) }, openFile: { effects.files.append($0) },
            draft: draws ? { effects.drafts.append($0) } : nil, isAnswered: isAnswered,
            views: rig.views, models: models, now: now)
    }

    private func words(_ rig: ChatViewRig, with wanted: String) async -> [String] {
        var words: [String] = []
        for _ in 0..<40 {
            words = await rig.words()
            if words.contains(where: { $0.contains(wanted) }) { break }
        }
        #expect(words.contains { $0.contains(wanted) }, "\(words)")
        return words
    }

    private func made(_ name: String) async throws -> (ChatRichToolRig, ChatViewName) {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let made = try await rig.make(name)
        _ = await rig.source(made, session: "s1")
        return (rig, made)
    }

    @Test("VoiceOver gets the frame, the state of the view and its values")
    func frame() async throws {
        let (rig, name) = try await made("live")
        _ = try await rig.call(["name": name.rawValue, "patches": ChatRichSamples.patches[0]])
        let live = await words(
            ChatViewRig(width: 700, row(rig, name, turn: .init(isWorking: true))),
            with: "1 change")
        #expect(live.contains("Live. Claude Code can change this view"))
        #expect(live.contains("Steps left: 4"), "\(live)")
        #expect(live.contains("View from Claude Code: Release 0.1.41-beta, in work"), "\(live)")
        #expect(live.contains { $0.hasPrefix("Changed at ") })
        #expect(live.contains("Reset the view"))
        #expect(live.contains("Show the spec that Claude Code gave to Rafu"))
        let old = await words(
            ChatViewRig(width: 700, row(rig, name, turn: .init(isEarlier: true, isWorking: true))),
            with: "It does not change now.")
        #expect(!old.contains { $0.hasPrefix("Live") })
    }

    @Test("A draw does nothing outside the view, and a press opens a file")
    func noEffect() async throws {
        for sample in ChatRichSamples.specs.keys.sorted() where sample != "bad" {
            let (rig, name) = try await made(sample)
            let file = rig.folder.appending(path: "ChatViews")
            let before = try FileManager.default.subpathsOfDirectory(atPath: file.path).sorted()
            let effects = Effects()
            let window = ChatViewRig(
                width: 700, row(rig, name, effects: effects, draws: true))
            _ = await window.words()
            await PreviewRig.settle(window.hosting, 10)
            #expect(effects.count == 0, "\(sample)")
            #expect(
                try FileManager.default.subpathsOfDirectory(atPath: file.path).sorted() == before)
            #expect(rig.board.cards.count == 2)
        }
        let (rig, name) = try await made("dash")
        let effects = Effects()
        let models = ChatRichViewModels()
        let window = ChatViewRig(width: 700, row(rig, name, effects: effects, models: models))
        _ = await words(window, with: "Files")
        #expect(window.press("Files"))
        let files = await words(window, with: "ChatSendQueue.swift")
        let button = try #require(files.first { $0.contains("ChatSendQueue.swift") })
        #expect(window.press(button), "\(files)")
        #expect(await waitUntil { effects.count == 1 })
        #expect(effects.files == ["Sources/RafuApp/EnsembleChat/Messaging/ChatSendQueue.swift"])
    }

    @Test("A form makes a draft only with a place for it, and a closed one does not")
    func form() async throws {
        let (rig, name) = try await made("form")
        let label = try #require(
            try spec("form").elements.values.first(where: ChatRichSpec.makesDraft)?
                .props["label"]?.stringValue)
        func press(_ row: ChatRichViewRow, with wanted: String) async -> Bool {
            let window = ChatViewRig(width: 700, row)
            _ = await words(window, with: wanted)
            return window.press(label)
        }
        let asks = "Claude Code asks. Your answer goes into the message field. Nothing is sent."
        let effects = Effects()
        // No closure yet: the button is off.
        _ = await press(row(rig, name, effects: effects), with: asks)
        await PreviewRig.settle(ChatViewRig(width: 10, Text("A")).hosting, 5)
        #expect(effects.count == 0)
        // An old form, and one with an answer.
        _ = await press(
            row(rig, name, turn: .init(isEarlier: true), effects: effects, draws: true),
            with: "An earlier form. Type your answer if it is still necessary.")
        _ = await press(
            row(rig, name, effects: effects, draws: true, isAnswered: true),
            with: "Your answer is in your message. This form is closed.")
        #expect(effects.count == 0)
        #expect(await press(row(rig, name, effects: effects, draws: true), with: asks))
        #expect(await waitUntil { effects.count == 1 })
        let text = try #require(try? effects.drafts.first?.text.get())
        #expect(text.contains(ChatRichSamples.titles["form"] ?? "-"), "\(text)")
    }

    @Test("The host opens only https links and refuses wrong values")
    func host() throws {
        for (text, isPermitted) in [
            ("https://example.com/a", true), ("http://example.com", false),
            ("file:///etc/passwd", false), ("javascript:alert(1)", false),
            ("https://name:word@example.com", false), ("ssh://example.com", false),
        ] {
            #expect(
                ChatRichViewHost.isPermitted(try #require(URL(string: text))) == isPermitted,
                "\(text)")
        }
        let object: ChatRichValue = [["label": "A", "value": ["b": 1]]]
        #expect(ChatRichViewHost.text(title: "T", object) == .failure(.badValue))
        #expect(ChatRichViewHost.text(title: "T", nil) == .failure(.badFields))
    }

    @Test("A name with no view has its reason, and an old one says that the copy is gone")
    func missing() async throws {
        let rig = try await ChatRichToolRig()
        let name = try #require(ChatViewName(rawValue: "aaaaa-22222"))
        let wrong = await words(
            ChatViewRig(width: 700, row(rig, name, turn: .init(date: Date()))),
            with: "Rafu has no view with this name for this conversation.")
        #expect(wrong.contains { $0.contains("aaaaa-22222") })
        let old = await words(
            ChatViewRig(
                width: 700,
                row(rig, name, turn: .init(date: Date(timeIntervalSinceNow: -91 * 24 * 3_600)))),
            with: "Rafu no longer has this view.")
        #expect(old.contains("A view that Rafu no longer has"))
        #expect(old.contains("In the reply"))
    }

    @Test("The menu deletes one view, and the row says that the user did it")
    func deleteOne() async throws {
        let (rig, name) = try await made("plan")
        let row = row(rig, name)
        let window = ChatViewRig(width: 700, row)
        let before = await words(window, with: "More for this view")
        #expect(before.contains { $0.contains("Plan of the work") })
        row.delete()
        let after = await words(window, with: "You deleted this view.")
        #expect(!after.contains("More for this view"))
        #expect(after.contains("A view that you deleted"))
        #expect(await rig.views.savedCount() == 0)
    }

    @Test("A view of an earlier turn that is not there is not a fault of the agent")
    func missingEarlier() async throws {
        let rig = try await ChatRichToolRig()
        let name = try #require(ChatViewName(rawValue: "aaaaa-22222"))
        let row = row(rig, name, turn: .init(isEarlier: true, date: Date()))
        let words = await words(
            ChatViewRig(width: 700, row), with: "Rafu does not have this view.")
        #expect(!words.contains { $0.contains("aaaaa-22222") })
    }

    @Test("Numbers for 40 rich views in one conversation")
    func numbers() async throws {
        let clock = ContinuousClock()
        let agent = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        let place = ChatViewPlace(board: board.id.rawValue, card: agent.id.rawValue)
        let dash = try #require(ChatRichSamples.specs["dash"])
        var kinds: [ChatEvent.Kind] = []
        var last: ChatViewName?
        let views = ChatRichViews.shared
        let make = try await clock.measure {
            for index in 0..<40 {
                let view = try await views.create(
                    at: place, session: "fixture", title: "View \(index)", spec: dash)
                last = view.envelope.name
                kinds += [
                    .userMessage(text: "Next", attachments: []),
                    .agentReply(
                        text:
                            "Words.\n\n```rafu\nview: View \(index)\n\(view.envelope.name.rawValue)\n```"
                    ),
                ]
            }
        }
        let before = Self.footprint()
        let conversation = ChatFixtureConversation(events: ChatFixtures.events(kinds))
        let rig = ChatViewRig(
            width: 760, height: 900,
            ChatConversationView(
                agent: agent, agents: [agent], conversation: conversation,
                model: ChatScreenModel(), panel: ChatPanelSelection(), board: board,
                session: WorkspaceSession()))
        await PreviewRig.settle(rig.hosting, 30)
        func scrollView(_ view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        let scroll = try #require(scrollView(rig.hosting))
        let start = scroll.contentView.bounds.minY
        var steps: [Duration] = []
        // Bounded: up to the first reply, or 160 steps.
        while steps.count < 160, scroll.contentView.bounds.minY > 0 {
            steps.append(
                clock.measure {
                    scroll.contentView.scroll(
                        to: CGPoint(x: 0, y: max(0, scroll.contentView.bounds.minY - 300)))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    rig.hosting.layoutSubtreeIfNeeded()
                })
            await PreviewRig.settle(rig.hosting, 1)
        }
        #expect(start > 3_000 && steps.count > 10, "\(start) \(steps.count)")
        let after = Self.footprint()
        let end = Int(scroll.contentView.bounds.minY)
        let name = try #require(last)
        let change = try await clock.measure {
            _ = try await views.update(
                at: place, name: name, session: "fixture",
                change: .patches(#"{"op":"replace","path":"/state/tab","value":"tests"}"#))
        }
        steps.sort()
        print(
            "RAFU-NUMBERS 40 rich views: 40 calls \(make); from \(Int(start)) to \(end); \(steps.count) steps of 300 points, median \(steps[steps.count / 2]), worst \(steps[steps.count - 1]); one change \(change); memory +\((after - before) / 1_048_576) MB"
        )
        #expect(make < .seconds(20))
        try await views.remove(board: place.board)
    }

    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
