import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Views in the conversation", .serialized)
@MainActor
struct ChatReplyPartsViewTests {
    /// The real conversation with one agent.
    private func rig(
        _ kinds: [ChatEvent.Kind], views: AppearanceReplyViews = .agent,
        status: AgentCardStatus = .done, openURL: @escaping (URL) -> Void = { _ in }
    ) -> ChatViewRig {
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode, status: status)
        var options = WorkbenchSidebarAppearance()
        options.replyViews = views
        return ChatViewRig(
            width: 760, height: 900,
            ChatConversationView(
                agent: agent, agents: [agent],
                conversation: ChatFixtureConversation(events: ChatFixtures.events(kinds)),
                model: ChatScreenModel(), panel: ChatPanelSelection(),
                board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                session: WorkspaceSession()
            )
            .environment(\.rafuSidebar, options)
            .environment(
                \.openURL,
                OpenURLAction {
                    openURL($0)
                    return .handled
                }))
    }

    /// The words when `wanted` is there: the blocks are read in a later step.
    private func words(_ rig: ChatViewRig, with wanted: String) async -> [String] {
        var words: [String] = []
        for _ in 0..<60 {
            words = await rig.words()
            if words.contains(where: { $0.contains(wanted) }) { break }
        }
        #expect(words.contains { $0.contains(wanted) }, "\(words)")
        return words
    }

    private func reply(_ kind: ChatViewKind) throws -> ChatEvent.Kind {
        .agentReply(text: "Some words.\n\n" + (try ChatViewSamples.sample(kind)).source)
    }

    @Test("Above the message field of the board, a rich view is one line with nothing to press")
    func boardLine() async throws {
        let reply = "Two tests fail.\n\n```rafu\nview: Release state\nk7m2q-9xdp4\n```\n"
        let parts = ChatReadReply(source: reply, program: .claudeCode).drawnParts
        let rig = ChatViewRig(
            width: 420,
            VStack(alignment: .leading) {
                Text("Above")
                ChatBoardReplyParts(parts: parts)
            })
        let words = await words(rig, with: "View: Release state, in Chat")
        #expect(words.contains("Two tests fail."))
        #expect(!words.contains { $0.contains("k7m2q") })
        #expect(!rig.press("View: Release state, in Chat"))
    }

    @Test("A block draws as a view, and Off shows the text of the agent")
    func off() async throws {
        let facts = try reply(.facts)
        let on = await words(rig([facts]), with: "Signed: Developer ID, good")
        #expect(on.contains("Some words."))
        let off = await words(rig([facts], views: .off), with: "+ Signed | Developer ID")
        #expect(!off.contains { $0.contains("Facts from Claude Code") })
    }

    @Test("A rich view comes from the store, and a name with no view gives the reason")
    func richView() async throws {
        // The time of the fixtures is fixed, so the copy can be older than 90 days.
        let words = await words(rig([try reply(.view)]), with: "Rafu ")
        #expect(words.contains("Some words."))
        #expect(
            words.contains {
                $0.contains("Rafu has no view with this name for this conversation.")
                    || $0.contains("Rafu no longer has this view.")
            }, "\(words)")
        let block = try ChatViewSamples.sample(.view)
        #expect(ChatViewRig(width: 400, view(block)).size.height > 10)
    }

    private func view(_ sample: (block: ChatViewBlock, source: String)) -> ChatViewBlockView {
        ChatViewBlockView(
            sample.block, source: sample.source, look: .tint, agentName: "Codex", program: .codex)
    }

    @Test("A link card goes through the link path of the chat")
    func link() async throws {
        var opened: [URL] = []
        let rig = rig([try reply(.link)]) { opened.append($0) }
        let words = await words(rig, with: "Rafu 0.1.40-beta, ")
        let card = try #require(words.first { $0.hasPrefix("Rafu 0.1.40-beta, ") })
        #expect(rig.press(card))
        #expect(
            opened.map(\.absoluteString) == [
                "https://github.com/example/rafu/releases/tag/v0.1.40-beta"
            ])
    }

    @Test("A file row with no project gives a short notice")
    func file() async throws {
        let rig = rig([try reply(.files)])
        let words = await words(rig, with: "ChatOldDraft.swift, removed")
        #expect(rig.press(try #require(words.first { $0.contains("ChatOldDraft.swift, removed") })))
        _ = await self.words(rig, with: "Open a project folder first.")
    }

    @Test("An old question says so")
    func choice() async throws {
        let old = rig([
            try reply(.choice), .userMessage(text: "First the tests", attachments: []),
        ])
        _ = await words(old, with: "An earlier question.")
    }

    @Test("A wrong block has its reason, and an unfinished one has it only after the turn")
    func wrong() async {
        let wrong = "```rafu\ngantt: Work\nParser | Mon\n```"
        let reason = "Rafu does not know the kind \"gantt\"."
        _ = await words(rig([.agentReply(text: wrong)], status: .working), with: reason)
        let part = "The time:\n\n```rafu\ntimeline: Release\n+ 20:14 | Build passed"
        let ended = await words(rig([.agentReply(text: part)]), with: "The block has no end line.")
        #expect(ended.contains { $0.contains("+ 20:14 | Build passed") })
        let writing = await words(
            rig([.agentReply(text: part)], status: .working), with: "+ 20:14 | Build passed")
        #expect(!writing.contains { $0.contains("Not a view") })
    }

    @Test("Numbers for a full buffer on the screen, with and without views")
    func numbers() async throws {
        let clock = ContinuousClock()
        for hasViews in [false, true] {
            let agent = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
            let events = ChatReadReplyTests.fullBuffer(hasViews: hasViews)
            let conversation = ChatFixtureConversation(events: Array(events.dropLast()))
            let rig = ChatViewRig(
                width: 760, height: 900,
                ChatConversationView(
                    agent: agent, agents: [agent], conversation: conversation,
                    model: ChatScreenModel(), panel: ChatPanelSelection(),
                    board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                    session: WorkspaceSession()))
            await PreviewRig.settle(rig.hosting, 30)
            func scrollView(_ view: NSView) -> NSScrollView? {
                view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
            }
            let scroll = try #require(scrollView(rig.hosting))
            let start = scroll.contentView.bounds.minY
            var steps: [Duration] = []
            for _ in 0..<40 {
                steps.append(
                    clock.measure {
                        scroll.contentView.scroll(
                            to: CGPoint(x: 0, y: scroll.contentView.bounds.minY - 300))
                        scroll.reflectScrolledClipView(scroll.contentView)
                        rig.hosting.layoutSubtreeIfNeeded()
                    })
                await Task.yield()
            }
            // The steps have to move over rows, or the numbers say nothing.
            let end = scroll.contentView.bounds.minY
            #expect(start > 12_000 && end > 0 && end < start - 6_000, "\(start) \(end)")
            let update = clock.measure {
                conversation.events = events
                rig.hosting.layoutSubtreeIfNeeded()
            }
            steps.sort()
            print(
                "RAFU-NUMBERS screen, views \(hasViews), from \(start) to \(end): scroll step of 300 points, median "
                    + "\(steps[20]), worst \(steps[39]), one more event \(update)")
        }
    }
}
