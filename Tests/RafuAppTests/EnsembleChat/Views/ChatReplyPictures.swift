import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Whole replies with views in the real chat screen, for the pictures beside
/// the prototype. It runs only with `RAFU_REPLY_CHAT_PICS`, a folder that has
/// `scenes.json`: the messages of the prototype page.
@Suite("Pictures of replies with views in the chat", .serialized)
@MainActor
struct ChatReplyPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_REPLY_CHAT_PICS"]

    private struct Scene: Decodable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let views: String
        let isWorking: Bool
        let steps: Int
        /// The first is of the user, the second is the reply, and so on.
        let messages: [String]
    }

    @Test("The chat screen", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func draw(theme name: String) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let scenes = try JSONDecoder().decode(
            [Scene].self, from: Data(contentsOf: folder.appending(path: "scenes.json")))
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        for scene in scenes {
            let view = NSHostingView(
                rootView: try screen(scene)
                    .rafuTheme(theme)
                    .environment(\.rafuMotionAllowed, false)
                    .environment(\.colorScheme, theme.colorScheme))
            view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            view.frame = CGRect(x: 0, y: 0, width: scene.width, height: scene.height)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = view
            defer { window.close() }
            await PreviewRig.settle(view, 40)
            let bitmap = try #require(PreviewRig.draw(view))
            try #require(bitmap.representation(using: .png, properties: [:])).write(
                to: folder.appending(path: "app/\(scene.name)-\(name).png"))
        }
    }

    private func screen(_ scene: Scene) throws -> some View {
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode,
            status: scene.isWorking ? .working : .done)
        var kinds: [ChatEvent.Kind] = []
        for (index, text) in scene.messages.enumerated() {
            kinds.append(
                index % 2 == 0
                    ? .userMessage(text: text, attachments: []) : .agentReply(text: text))
            if index == 0 {
                kinds += (0..<scene.steps).map {
                    .step(ChatStep(callID: "\($0)", toolName: "Read", summary: "a.swift"))
                }
            }
        }
        var options = WorkbenchSidebarAppearance()
        options.replyViews = try #require(AppearanceReplyViews(rawValue: scene.views))
        // The prototype has no rail at 420 points.
        if scene.width < 500 { options.chatAgents = .topRow }
        return EnsembleChatScreen(
            board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
            session: WorkspaceSession(), panel: ChatPanelSelection(),
            services: .fixture(
                directory: ChatFixtureDirectory([agent]),
                conversations: ChatFixtureConversations([
                    agent.id: ChatFixtureConversation(
                        events: ChatFixtures.events(kinds),
                        capabilities: .verified(for: .claudeCode),
                        settings: ChatAgentSettings(
                            program: .claudeCode, model: "opus", effort: "high"))
                ]))
        )
        .environment(\.rafuSidebar, options)
    }
}
