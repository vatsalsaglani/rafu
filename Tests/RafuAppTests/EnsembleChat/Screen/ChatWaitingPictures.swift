import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of a message that waits, one row for each state. Set
/// `RAFU_CHAT_PICTURES` to a folder.
@Suite(
    "Pictures of a message that waits", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] != nil))
@MainActor
struct ChatWaitingPictures {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] ?? "/nonexistent")
    private static let states: [(String, TimeInterval, ChatPendingMessage.State)] = [
        ("Run the tests of the parser", 2, .held(.starting)),
        ("A start that takes long", 12, .held(.starting)),
        ("The agent did not run", 3, .held(.stopped)),
        ("A question at the start", 14, .held(.question)),
        ("An approval is open", 30, .held(.approval)),
        ("Rafu changes the model first", 4, .held(.otherLine)),
        ("The resume did not work", 40, .held(.notResumed)),
        ("Typed a moment ago", 1, .waiting),
        ("Never recorded", 200, .unconfirmed),
        ("Given up", 900, .notSent(ChatSendQueue.expiredReason)),
    ]

    @Test(arguments: [("", 852.0, 1.0), ("-narrow", 420, 1), ("-large", 420, 1.35)])
    func states(name: String, width: Double, scale: Double) async throws {
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let agent = ChatFixtures.agent(
                "Reviewer", cli: .claudeCode, program: .claudeCode, status: .done)
            let now = Date()
            let conversation = ChatFixtureConversation(
                events: [],
                pending: Self.states.map { text, seconds, state in
                    ChatPendingMessage(
                        text: text, sentAt: now.addingTimeInterval(-seconds), state: state)
                }, capabilities: .verified(for: .claudeCode))
            let view = NSHostingView(
                rootView: EnsembleChatScreen(
                    board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                    session: WorkspaceSession(), panel: ChatPanelSelection(),
                    services: .fixture(
                        directory: ChatFixtureDirectory([agent]),
                        conversations: ChatFixtureConversations([agent.id: conversation])),
                    keptModel: ChatScreenModel()
                )
                .rafuTypeScope(scale)
                .environment(\.rafuMotionAllowed, false)
                .environment(\.rafuTheme, theme)
                .environment(\.colorScheme, theme.colorScheme))
            let height = name.isEmpty ? 1_080.0 : scale > 1 ? 1_700 : 1_300
            try await save(
                view, size: CGSize(width: width, height: height), theme: theme,
                name: "chat-waiting\(name)-after")
        }
    }

    private func save(_ view: NSView, size: CGSize, theme: RafuTheme, name: String) async throws {
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        defer { window.close() }
        for _ in 0..<30 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: "\(name)-\(theme.isDark ? "indigo" : "khadi").png"))
    }
}
