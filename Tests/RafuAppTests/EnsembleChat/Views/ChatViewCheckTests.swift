import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Invented text. The kind of the wrong block is not a kind.
private enum Sample {
    static let good =
        "```rafu\nsteps: Plan of a small garden\n+ Dig the ground | 2 h\n> Plant the seeds | 1 h\n- Water the bed\n```"
    static let wrong = good.replacing("steps:", with: "todo:")
    static let wrongToo =
        "```rafu\nchoice\nground | Dig the ground first\nseeds | Plant the seeds first\n```"
    static let before = "The garden needs three steps.\n\n"
    static let after = "\n\nI start with the ground."
    static let first = ChatEvent.Kind.agentReply(text: before + wrong + after)
    static let check = ChatEvent.Kind.viewCheck(blocks: [1])

    @MainActor
    static func rig(
        _ kinds: [ChatEvent.Kind], status: AgentCardStatus = .done, height: CGFloat = 900,
        theme: RafuTheme = RafuThemeCatalog.indigo, model: ChatScreenModel = ChatScreenModel(),
        sender: (any ChatMessageSending)? = ChatFixtureSender()
    ) -> (rig: ChatViewRig, conversation: ChatFixtureConversation, agent: ChatAgentEntry) {
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode, status: status)
        let conversation = ChatFixtureConversation(
            events: ChatViewCorrection.applied(to: ChatFixtures.events(kinds)))
        let view = ChatConversationView(
            agent: agent, agents: [agent], conversation: conversation, model: model,
            panel: ChatPanelSelection(),
            board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
            session: WorkspaceSession(), sender: sender)
        return (
            ChatViewRig(width: 760, height: height, theme: theme, view), conversation, agent
        )
    }
}

@Suite("The chat while an agent corrects a view", .serialized)
@MainActor
struct ChatViewCheckTests {
    private func words(_ rig: ChatViewRig, with wanted: String) async -> [String] {
        var words: [String] = []
        for _ in 0..<60 {
            words = await rig.words()
            if words.contains(where: { $0.contains(wanted) }) { break }
        }
        #expect(words.contains { $0.contains(wanted) }, "\(words)")
        return words
    }

    @Test("While the agent writes the view again, a quiet line shows and no fault")
    func writing() async {
        let words = await words(
            Sample.rig([Sample.first, Sample.check], status: .working).rig,
            with: "Rafu asked Claude Code to write this view again.")
        #expect(!words.contains { $0.contains("Not a view") || $0.contains("Dig the ground") })
        #expect(!words.contains("Ask to fix"))
    }

    @Test("The turn ended with no new view, so the reason is back")
    func gaveUp() async {
        let words = await words(
            Sample.rig([Sample.first, Sample.check]).rig, with: "Not a view, so Rafu shows")
        #expect(words.contains("Ask to fix"))
    }

    @Test("The corrected view is in the reply, and nothing tells of a correction")
    func corrected() async {
        let rig = Sample.rig([Sample.first, Sample.check, .agentReply(text: Sample.good)]).rig
        let shown = await words(rig, with: "Steps from Claude Code")
        #expect(!shown.contains { $0.contains("Not a view") || $0.contains("again") })
        #expect(shown.contains { $0.contains("I start with the ground.") })
        // The first text is behind the source button.
        #expect(rig.press("Show the text that Claude Code wrote"))
        let source = await words(rig, with: "First text, before Claude Code corrected it")
        #expect(source.contains { $0.contains("todo: Plan of a small garden") })
    }

    @Test("Ask to fix sends the note, and the message field keeps its text")
    func ask() async throws {
        let model = ChatScreenModel()
        model.draft = "My next question"
        let sender = ChatFixtureSender()
        let (rig, conversation, agent) = Sample.rig(
            [Sample.first, Sample.check, .agentReply(text: Sample.wrongToo)], model: model,
            sender: sender)
        let shown = await words(rig, with: "wrote this again, and it is still not a view")
        #expect(shown.contains { $0.contains("A choice must have its question") })
        #expect(rig.press("Ask to fix"))
        let sent = try #require(sender.sent.first)
        #expect(sender.sent.count == 1 && sent.card == agent.id)
        #expect(ChatViewCheckNote.blocks(in: sent.text) == [1])
        #expect(!sent.text.contains("garden") && !sent.text.contains("seeds"))
        #expect(model.draft == "My next question")

        // The terminal has the line, and the session file not yet.
        conversation.pending = [ChatPendingMessage(text: sent.text, sentAt: ChatFixtures.time(99))]
        let waits = await words(rig, with: "to write this view again.")
        #expect(!waits.contains { $0.contains("Rafu could not draw") || $0 == "Ask to fix" })
    }

    @Test("A refusal shows its reason")
    func refused() async {
        let sender = ChatFixtureSender()
        sender.refusal = "The agent does not run."
        let rig = Sample.rig([Sample.first], sender: sender).rig
        _ = await words(rig, with: "Ask to fix")
        #expect(rig.press("Ask to fix"))
        _ = await words(rig, with: "The agent does not run.")
    }

    @Test("No button while the agent works, below an old reply, or with no way to send")
    func noButton() async {
        let old: [ChatEvent.Kind] = [Sample.first, .userMessage(text: "Thanks", attachments: [])]
        for rig in [
            Sample.rig([Sample.first], status: .working).rig, Sample.rig(old).rig,
            Sample.rig([Sample.first], sender: nil).rig,
        ] {
            let words = await words(rig, with: "Not a view, so Rafu shows the text.")
            #expect(!words.contains("Ask to fix"))
        }
    }

    @Test("A held or lost line shows as each other message")
    func otherStates() throws {
        let events = ChatFixtures.events([Sample.first])
        guard case .agentReply(let text) = events[0].kind else { return }
        let reply = ChatReadReply(source: text, program: .claudeCode)
        let note = try #require(reply.note)
        func rows(_ state: ChatPendingMessage.State) -> [ChatRow] {
            ChatRowMapper(
                events: events,
                pending: [
                    ChatPendingMessage(text: note, sentAt: ChatFixtures.time(99), state: state)
                ], program: .claudeCode
            ).content(replies: [events[0].id: reply]).rows
        }
        #expect(rows(.waiting).count == 1 && rows(.waiting)[0].isFixAsked)
        for state in [
            ChatPendingMessage.State.held(.stopped), .unconfirmed, .notSent("It stopped."),
        ] {
            let rows = rows(state)
            #expect(rows.count == 2 && !rows[0].isFixAsked)
        }
    }

    @Test("A corrected view is no new message")
    func unread() {
        let model = ChatConversationModel()
        let session = ChatSessionRef(
            program: .claudeCode, sessionID: "s", fileURL: URL(filePath: "/tmp/s.jsonl"))
        func event(_ line: UInt64, _ kind: ChatEvent.Kind) -> ChatEvent {
            ChatEvent(
                id: .init(sessionID: "s", line: line), order: line, timestamp: Date(), kind: kind)
        }
        model.restore(.init(sessionID: "s", line: 0))
        model.apply(.sessionChanged(session, .started))
        model.apply(.appended([event(1, Sample.first)]))
        #expect(model.unreadCount == 1)
        model.apply(.appended([event(2, Sample.check)]))
        #expect(model.events.count == 1)
        #expect(model.events[0].viewCheck == .asked(blocks: [1]))
        model.apply(.appended([event(3, .agentReply(text: Sample.good))]))
        #expect(model.unreadCount == 1)
        #expect(
            model.events.map(\.kind) == [
                .agentReply(text: Sample.before + Sample.good + Sample.after)
            ])
        // The next reply is a message of its own.
        model.apply(.appended([event(4, .agentReply(text: "More."))]))
        #expect(model.unreadCount == 2 && model.events.count == 2)
    }

    @Test("Above the message field of the board, the view changes in its place")
    func board() throws {
        let card = CanvasCardID()
        let start = ChatFixtures.time(0)
        var reader = CanvasReplyReader(firstLook: start, appStart: start)
        func read(_ kinds: [ChatEvent.Kind]) -> [CanvasReplyItem] {
            reader.read(
                ChatViewCorrection.applied(
                    to: ChatFixtures.events(
                        [.userMessage(text: "Plan it", attachments: []), Sample.first] + kinds)),
                pending: [], program: .claudeCode, card: card, now: ChatFixtures.time(99))
        }
        let first = try #require(read([]).first)
        #expect(read([Sample.check]).isEmpty)
        let again = read([Sample.check, .agentReply(text: Sample.good)])
        #expect(again.map(\.id) == [first.id])
        #expect(!first.parts.contains { if case .view = $0 { true } else { false } })
        #expect(again[0].parts.contains { if case .view = $0 { true } else { false } })
        #expect(read([Sample.check, .agentReply(text: Sample.good)]).isEmpty)

        let context = CanvasReplyBoard.Context(now: ChatFixtures.time(99))
        var replies = CanvasReplyBoard()
        _ = replies.apply(.replied(first), context)
        let count = replies.itemCount
        _ = replies.apply(.replied(again[0]), context)
        #expect(replies.itemCount == count && count == 1)
        #expect(replies.groups.first?.items.first?.parts == again[0].parts)
    }

    @Test("The switch is on as the standard, and writes the file only after the start")
    func toggle() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-view-switch-\(UUID().uuidString)", directoryHint: .isDirectory)
        let name = "rafu-view-switch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let check = ReplyViewCheck(
            spool: AgentTrackingPaths(identity: .lightning, baseDirectory: root).spool)
        let views = Views()
        let toggle = ChatViewCheckSwitch(check: check, defaults: defaults) { views.areOn }
        #expect(toggle.isOn && !check.isOn)
        toggle.start()
        await toggle.writing?.value
        #expect(check.isOn)
        try await expect(toggle, check, isOn: false) { toggle.isOn = false }
        #expect(!ChatViewCheckSwitch(check: check, defaults: defaults).isOn)
        try await expect(toggle, check, isOn: true) { toggle.isOn = true }
        try await expect(toggle, check, isOn: false) { views.areOn = false }
    }

    @Observable
    @MainActor
    final class Views {
        var areOn = true
    }

    /// The observation tells of a change in a later step.
    private func expect(
        _ toggle: ChatViewCheckSwitch, _ check: ReplyViewCheck, isOn: Bool, _ change: () -> Void
    ) async throws {
        change()
        for _ in 0..<200 where check.isOn != isOn {
            await Task.yield()
            await toggle.writing?.value
        }
        #expect(check.isOn == isOn)
    }
}

/// Set `RAFU_VIEW_CHECK_PICTURES` to a folder.
@Suite(
    "Pictures of a corrected view", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_VIEW_CHECK_PICTURES"] != nil))
@MainActor
struct ChatViewCheckPictures {
    enum Page: String, CaseIterable {
        case before, writing, corrected, second
        case firstText = "first-text"
    }

    @Test("Each state", arguments: ["indigo", "khadi"], Page.allCases)
    func draw(theme name: String, page: Page) async throws {
        let question = ChatEvent.Kind.userMessage(text: "Plan my garden", attachments: [])
        let answer: [ChatEvent.Kind] =
            switch page {
            case .before: []
            case .writing: [Sample.check]
            case .corrected, .firstText: [Sample.check, .agentReply(text: Sample.good)]
            case .second: [Sample.check, .agentReply(text: Sample.wrongToo)]
            }
        let rig = Sample.rig(
            [question, Sample.first] + answer, status: page == .writing ? .working : .done,
            height: page == .firstText ? 520 : 440,
            theme: RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark),
            // Rafu before this change had no button.
            sender: page == .before ? nil : ChatFixtureSender()
        ).rig
        await PreviewRig.settle(rig.hosting, 60)
        if page == .firstText {
            _ = await rig.words()
            #expect(rig.press("Show the text that Claude Code wrote"))
            await PreviewRig.settle(rig.hosting, 40)
        }
        let folder = URL(
            filePath: try #require(
                ProcessInfo.processInfo.environment["RAFU_VIEW_CHECK_PICTURES"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try rig.png().write(to: folder.appending(path: "view-check-\(page.rawValue)-\(name).png"))
    }
}
