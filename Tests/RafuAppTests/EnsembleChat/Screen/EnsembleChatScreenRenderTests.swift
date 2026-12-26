import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Chat screen on fixtures")
@MainActor
struct EnsembleChatScreenRenderTests {
    /// A window that never shows on the screen.
    private func host(_ services: EnsembleChatServices) -> (NSWindow, NSView) {
        let screen = EnsembleChatScreen(
            board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
            session: WorkspaceSession(), panel: ChatPanelSelection(), services: services)
        let view = NSHostingView(rootView: screen)
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        return (hiddenWindow(view), view)
    }

    private func hiddenWindow(_ view: NSView) -> NSWindow {
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    @Test("The screen reads the open conversation and keeps its size")
    func opensFirstAgent() async throws {
        let conversations = ChatFixtureConversations()
        conversations.fixture(ChatFixtures.claude.id).unreadCount = 4
        let (_, view) = host(.fixture(conversations: conversations))
        try await until("the open conversation is read") {
            conversations.fixture(ChatFixtures.claude.id).unreadCount == 0
        }
        // Only the open conversation is read.
        #expect(conversations.fixture(ChatFixtures.codex.id).unreadCount == 3)
        #expect(view.frame.size == CGSize(width: 900, height: 700))
    }

    @Test("The native line break command adds a line at the insertion point")
    func lineBreak() throws {
        let model = ChatScreenModel()
        model.draft = "ab"
        let composer = ChatComposer(
            agents: ChatFixtures.agents, model: model,
            board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
            session: WorkspaceSession(), sender: nil)
        let view = NSHostingView(rootView: VStack { composer })
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 200)
        let window = hiddenWindow(view)
        let field = try #require(Self.textField(in: view))
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        #expect(
            editor.tryToPerform(
                #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), with: nil))
        #expect(model.draft == "a\nb")
    }

    @Test("A stopped agent shows, and a failed start takes the place of the empty state")
    func failedStart() throws {
        let agent = ChatFixtures.stopped
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
        let conversation = ChatFixtureConversation()
        func image(_ records: ChatStartRecords) throws -> Data {
            let view = NSHostingView(
                rootView: ChatConversationView(
                    agent: agent, agents: [agent], conversation: conversation,
                    model: ChatScreenModel(), panel: ChatPanelSelection(), board: board,
                    session: WorkspaceSession(), records: records))
            view.frame = CGRect(x: 0, y: 0, width: 700, height: 400)
            let window = hiddenWindow(view)
            defer { window.close() }
            #expect(view.frame.size == CGSize(width: 700, height: 400))
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        let failed = ChatStartRecords()
        failed.begin(agent.id, on: board.id, cli: .codex, instruction: "Review the diff")
        let empty = try image(ChatStartRecords())
        let problem = try image(failed)
        #expect(empty != problem)
        // An item in the conversation proves that the agent did start.
        conversation.events = ChatFixtures.events([.agentReply(text: "Hello")])
        #expect(try image(failed) == image(ChatStartRecords()))
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(textField(in:)).first
    }
}
