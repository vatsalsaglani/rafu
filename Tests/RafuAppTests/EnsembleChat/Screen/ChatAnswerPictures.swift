import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The answers of a question in the real chat screen, for the pictures beside
/// the prototype. It runs only with `RAFU_ANSWER_PICS`, a folder that has
/// `scenes.json`: the messages of the prototype page.
@Suite("Pictures of an answer in the message field", .serialized)
@MainActor
struct ChatAnswerPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_ANSWER_PICS"]

    private struct Scene: Decodable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let messages: [String]
        /// The text of the user before the press.
        let own: String
        /// The id of the answer that the user presses. Empty: none.
        let press: String
        /// The board has its own first line.
        let isBoard: Bool
    }

    @Test("The chat screen", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func draw(theme name: String) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let scenes = try JSONDecoder().decode(
            [Scene].self, from: Data(contentsOf: folder.appending(path: "scenes.json")))
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        for scene in scenes {
            let output = folder.appending(path: "app/\(scene.name)-\(name).png")
            if scene.isBoard {
                try await drawBoard(scene, theme: name, to: output)
                continue
            }
            let model = ChatScreenModel()
            let agent = ChatFixtures.agent(
                "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done)
            let view = NSHostingView(
                rootView: screen(scene, agent: agent, model: model)
                    .rafuTheme(theme)
                    .rafuTypeScope()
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
            model.draft = scene.own
            await PreviewRig.settle(view, 5)
            if !scene.press.isEmpty { try await press(scene.press, in: view) }
            await PreviewRig.settle(view, 40)
            let bitmap = try #require(PreviewRig.draw(view))
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: output)
        }
    }

    /// The press of VoiceOver, so the real path of a click runs.
    private func press(_ id: String, in view: NSView) async throws {
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true),
            with: "AXEnhancedUserInterface")
        func find(_ object: AnyObject, _ depth: Int) -> AnyObject? {
            func ask(_ name: String) -> Any? {
                let selector = NSSelectorFromString(name)
                guard object.responds(to: selector) else { return nil }
                return object.perform(selector)?.takeUnretainedValue()
            }
            guard depth < 40 else { return nil }
            if ask("accessibilityRole") as? String == "AXButton",
                (ask("accessibilityLabel") as? String)?.hasPrefix("\(id), ") == true
            {
                return object
            }
            return (ask("accessibilityChildren") as? [Any] ?? []).lazy
                .compactMap { find($0 as AnyObject, depth + 1) }.first
        }
        for _ in 0..<60 {
            await PreviewRig.settle(view, 2)
            guard let button = find(view, 0) else { continue }
            _ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
            return
        }
        Issue.record("no button")
    }

    private func screen(_ scene: Scene, agent: ChatAgentEntry, model: ChatScreenModel)
        -> some View
    {
        var kinds: [ChatEvent.Kind] = []
        for (index, text) in scene.messages.enumerated() {
            kinds.append(
                index % 2 == 0
                    ? .userMessage(text: text, attachments: []) : .agentReply(text: text))
            if index == 0 {
                kinds += (0..<4).map {
                    .step(ChatStep(callID: "\($0)", toolName: "Read", summary: "a.swift"))
                }
            }
        }
        var options = WorkbenchSidebarAppearance()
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
                ])),
            keptModel: model
        )
        .environment(\.rafuSidebar, options)
    }

    /// The same draft in the message field of the board.
    private func drawBoard(_ scene: Scene, theme: String, to output: URL) async throws {
        let mounted = MountedFieldBoard(
            .init(showsMessageField: true),
            [
                .init(
                    name: "Claude Code", cli: .claudeCode, status: .done,
                    rect: .init(x: 20, y: 20, width: min(366, scene.width - 40), height: 150))
            ], theme: theme, size: CGSize(width: scene.width, height: scene.height))
        defer { mounted.close() }
        await mounted.rest()
        let block = try ChatViewSamples.sample(.choice).block
        guard case .choice(let answers) = block.content else { return }
        try mounted.model.putAnswer(
            answers[1], to: block, in: .pending(UUID()), of: mounted.directory.entries[0].id)
        await mounted.rest()
        await mounted.rest()
        try #require(mounted.bitmap().representation(using: .png, properties: [:]))
            .write(to: output)
    }
}
