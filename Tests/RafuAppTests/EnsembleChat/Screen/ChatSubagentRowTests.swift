import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Chat subagent rows")
@MainActor
struct ChatSubagentRowTests {
    @Test("The words of a row")
    func words() {
        let locale = Locale(identifier: "en_US")
        let working = ChatSubagent(
            callID: "a", name: "Fix the rail", type: "implementor", state: .working)
        #expect(
            ChatSubagentText.spoken(
                working, seconds: 120,
                lastStep: ChatStep(callID: nil, toolName: "Bash", summary: "ls"),
                locale: locale)
                == "Subagent, implementor, Fix the rail, working, 2 minutes, last step Bash")
        #expect(ChatSubagentText.time(124.6, locale: locale) == "2m 4s")
        #expect(ChatSubagentText.missingResult(working) == nil)
        #expect(ChatSubagentText.figures(working) == nil)
        var done = working
        done.state = .done
        done.toolUseCount = 1
        done.tokens = 72_800
        #expect(ChatSubagentText.figures(done, locale: locale) == "1 tool use · 73K tokens")
        #expect(ChatSubagentText.missingResult(done) == "No result recorded")
        #expect(
            ChatSubagentText.missingResult(working.cutOff())
                == "The session ended before a result was recorded.")
        #expect(
            ChatAgentText.summary(
                ChatFixtures.claude, unreadCount: 0, work: .init(subagents: 2, commands: 1)
            ).contains("2 subagents, 1 command running"))
        #expect(ChatRailWork.count(.background(3), .init()) == 3)
        #expect(ChatRailWork.count(.working, .init(subagents: 2)) == 2)
        #expect(ChatRailWork.isInCorner(.background(1)) && !ChatRailWork.isInCorner(.failed))
    }

    @Test("Two groups of subagents draw in each theme, and an open row has its steps")
    func render() async throws {
        let agent = ChatFixtures.claude
        let conversation = ChatFixtureConversation(
            events: ChatFixtures.subagentKinds.enumerated().map { index, kind in
                let line = UInt64(index)
                return ChatEvent(
                    id: .init(sessionID: "fixture", line: line), order: line,
                    timestamp: Date() - 95 + Double(index), kind: kind)
            },
            capabilities: .verified(for: .claudeCode))
        let open = ChatEvent.ID(sessionID: "fixture", line: 1)
        conversation.activities = [
            .init(sessionID: "fixture", callID: "a"): ChatFixtures.subagentActivity,
            .init(sessionID: "fixture", callID: "d"): ChatFixtures.subagentActivity,
        ]
        func image(_ theme: RafuTheme, isOpen: Bool, name: String) async throws -> Data {
            let model = ChatScreenModel()
            if isOpen { model.toggleRow(.event(open)) }
            let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
            let view = NSHostingView(
                rootView: EnsembleChatScreen(
                    board: board, session: WorkspaceSession(), panel: ChatPanelSelection(),
                    services: .fixture(
                        conversations: ChatFixtureConversations([agent.id: conversation])),
                    keptModel: model
                )
                .environment(\.rafuTheme, theme))
            view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            view.frame = CGRect(x: 0, y: 0, width: 820, height: 720)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = view
            defer { window.close() }
            view.layoutSubtreeIfNeeded()
            // The rows come after the first pass.
            try await until("the conversation") { model.conversations[agent.id] != nil }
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
        let closed = try await image(RafuThemeCatalog.indigo, isOpen: false, name: "indigo-closed")
        #expect(
            try await image(RafuThemeCatalog.indigo, isOpen: true, name: "indigo-open") != closed)
        #expect(try await image(RafuThemeCatalog.khadi, isOpen: true, name: "khadi-open") != closed)
    }
}
