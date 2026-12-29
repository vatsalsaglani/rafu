import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// A form in the real chat screen: the draft in the message field, and the form
/// after the send, for the pictures beside the prototype. It runs only with
/// `RAFU_RICH_FORM_PICS`, a folder for the pictures.
@Suite("Pictures of the form in a rich view", .serialized)
@MainActor
struct ChatRichFormPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_RICH_FORM_PICS"]
    private static let label = "Put my answer in the message field"

    @Test(
        "The chat screen", .enabled(if: folder != nil), arguments: ["indigo", "khadi"],
        [CGFloat(800), 420])
    func draw(theme name: String, width: CGFloat) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done)
        let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        // A test has a store in a temporary folder.
        let view = try await ChatRichViews.shared.create(
            at: .init(board: board.id.rawValue, card: agent.id.rawValue), session: "fixture",
            title: try #require(ChatRichSamples.titles["form"]),
            spec: try #require(ChatRichSamples.specs["form"]))
        let reply =
            "The two tests pass now. **Tell me how to continue.**\n\n```rafu\nview: \(view.envelope.title)\n\(view.envelope.name.rawValue)\n```\n\nI do nothing before your answer."
        var kinds: [ChatEvent.Kind] = [
            .userMessage(text: "Correct the two tests.", attachments: [])
        ]
        kinds += (0..<6).map {
            .step(ChatStep(callID: "\($0)", toolName: "Read", summary: "a.swift"))
        }
        kinds.append(.agentReply(text: reply))

        let model = ChatScreenModel()
        try await shot(kinds, model, agent, board, theme, width) { screen in
            for _ in 0..<60 {
                _ = await screen.words()
                if screen.press(Self.label) { break }
            }
            #expect(await waitUntil { !model.draft.isEmpty })
            try await save(screen, folder, "8-form-draft", width, name)
        }
        // What a new start of Rafu reads from the conversation.
        kinds += [
            .userMessage(text: model.draft, attachments: []),
            .agentReply(
                text: "I start the release with your answer. I tell you when it is published."),
        ]
        ChatRichViews.shared.close(for: agent.id, on: board.id)
        try await shot(kinds, ChatScreenModel(), agent, board, theme, width) { screen in
            try await save(screen, folder, "9-form-sent", width, name)
        }
    }

    private func save(
        _ screen: ChatViewRig, _ folder: URL, _ state: String, _ width: CGFloat, _ theme: String
    ) async throws {
        await PreviewRig.settle(screen.hosting, 40)
        let place = width < 500 ? "420" : "wide"
        try screen.png().write(
            to: folder.appending(path: "rich-view-\(state)-\(place)-\(theme).png"))
    }

    private func shot(
        _ kinds: [ChatEvent.Kind], _ model: ChatScreenModel, _ agent: ChatAgentEntry,
        _ board: CanvasBoardState, _ theme: RafuTheme, _ width: CGFloat,
        _ work: (ChatViewRig) async throws -> Void
    ) async throws {
        var options = WorkbenchSidebarAppearance()
        if width < 500 { options.chatAgents = .topRow }
        let screen = ChatViewRig(
            width: width, height: width < 500 ? 1_080 : 920, theme: theme,
            EnsembleChatScreen(
                board: board, session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(
                    directory: ChatFixtureDirectory([agent]),
                    conversations: ChatFixtureConversations([
                        agent.id: ChatFixtureConversation(
                            events: ChatFixtures.events(kinds),
                            capabilities: .verified(for: .claudeCode),
                            settings: ChatAgentSettings(
                                program: .claudeCode, model: "opus", effort: "high"))
                    ])),
                keptModel: model
            )
            .environment(\.rafuSidebar, options)
            .environment(\.rafuMotionAllowed, false))
        screen.hosting.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        await PreviewRig.settle(screen.hosting, 40)
        try await work(screen)
    }
}
