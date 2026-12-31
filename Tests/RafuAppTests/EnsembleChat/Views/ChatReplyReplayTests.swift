import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The end of a turn of Grok Build, which showed an empty page: the program writes its
/// file again and again, many steps become one row, and a tall reply comes. Rows made
/// up for a test do not show the fault, so this needs a session file. Set
/// `RAFU_CHAT_REPLAY` to a copy of one, best with other letters in its texts. It prints
/// only numbers.
@Suite(
    "Replay of the end of a turn", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_CHAT_REPLAY"] != nil))
@MainActor
struct ChatReplyReplayTests {
    private static let writes = 9

    private struct Page: View {
        let agent: ChatAgentEntry
        let conversation: ChatConversationModel
        let isSelectable: Bool
        @State private var model = ChatScreenModel()
        @State private var panel = ChatPanelSelection()
        @State private var board = CanvasBoardState(document: CanvasDocument(title: "T"))
        @State private var session = WorkspaceSession()

        var body: some View {
            ChatConversationView(
                agent: agent, agents: [agent], conversation: conversation, model: model,
                panel: panel, board: board, session: session
            )
            .environment(\.chatSelectableReplies, isSelectable)
            .chatStyled().rafuTheme(RafuThemeCatalog.indigo)
        }
    }

    @Test("Each run shows its rows", arguments: [false, true])
    func replay(isSelectable: Bool) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["RAFU_CHAT_REPLAY"])
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "rafu-replay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var bad: [String] = []
        var heights: Set<CGFloat> = []
        let runs =
            ProcessInfo.processInfo.environment["RAFU_CHAT_REPLAY_RUNS"].flatMap { Int($0) } ?? 20
        for run in 0..<runs {
            let file = folder.appending(path: "s\(run).jsonl")
            func write(_ count: Int) throws {
                // A new file in the place of the old one, as the program does.
                try Data((lines.prefix(count).joined(separator: "\n") + "\n").utf8)
                    .write(to: file, options: .atomic)
            }
            try write(lines.count - Self.writes)
            let session = ChatSessionRef(
                program: .grokBuild, sessionID: "s\(run)", fileURL: file)
            let model = ChatConversationModel()
            model.setLive(true)
            model.apply(.sessionChanged(session, .started))
            let source = ChatFileSourceFactory().source(for: session, startOffset: 0)
            model.capabilities = source.capabilities
            let feed = Task {
                for await update in source.updates() {
                    guard !Task.isCancelled else { return }
                    let position = source as? any ChatSourcePosition
                    model.apply(update, isOld: false, isAtEnd: position?.isAtEnd ?? true)
                }
            }
            defer { feed.cancel() }
            var agent = ChatFixtures.agent(
                "Grok", cli: .grokBuild, program: .grokBuild, status: .working)
            let view = NSHostingView(
                rootView: Page(agent: agent, conversation: model, isSelectable: isSelectable))
            let window = Self.window(view)
            defer { window.close() }
            await PreviewRig.settle(view, 40)
            for count in (lines.count - Self.writes + 1)...lines.count {
                try write(count)
                try await Task.sleep(for: .milliseconds(run.isMultiple(of: 2) ? 45 : 90))
                // Every other run looks at the page on the way too. A picture takes time,
                // so the others keep the speed of the program.
                if !run.isMultiple(of: 2), try Self.ink(view) == 0 {
                    bad.append("run \(run): empty after write \(count)")
                }
            }
            agent = ChatFixtures.agent("Grok", cli: .grokBuild, program: .grokBuild, status: .done)
            view.rootView = Page(agent: agent, conversation: model, isSelectable: isSelectable)
            await PreviewRig.settle(view, 60)

            // A new view with the same rows is right. It can have more of the earlier rows,
            // so the heights are not the same, but the end of the page is.
            let fresh = NSHostingView(
                rootView: Page(agent: agent, conversation: model, isSelectable: isSelectable))
            let other = Self.window(fresh)
            defer { other.close() }
            await PreviewRig.settle(fresh, 40)
            let (height, right) = (Self.height(view), Self.height(fresh))
            let (ink, rightInk) = (try Self.ink(view), try Self.ink(fresh))
            heights.insert(height)
            if height > right + 1 || height < 700 || abs(ink - rightInk) * 50 > rightInk {
                bad.append("run \(run): height \(height) and \(right); ink \(ink), not \(rightInk)")
            }
            model.stop()
        }
        print(
            "MEASURE replay selectable=\(isSelectable): \(bad.count) wrong in \(runs) runs, heights \(heights.sorted())"
        )
        #expect(bad.isEmpty, "\(bad.joined(separator: "\n"))")
    }

    private static func window(_ view: NSView) -> NSWindow {
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setFrameOrigin(CGPoint(x: -6_000, y: -6_000))
        window.orderFrontRegardless()
        return window
    }

    private static func height(_ view: NSView) -> CGFloat {
        func find(_ view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first
        }
        return find(view)?.documentView?.frame.height ?? 0
    }

    /// The pixels of the lower part of the page that are not the background.
    private static func ink(_ view: NSView) throws -> Int {
        let bitmap = try #require(PreviewRig.draw(view, pixels: 1))
        let bytes = try #require(bitmap.bitmapData)
        let row = bitmap.bytesPerRow
        // Below the header.
        let start = 120
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            (0..<3).map { bytes[y * row + x * 4 + $0] }
        }
        let empty = pixel(5, bitmap.pixelsHigh - 5)
        var count = 0
        for y in start..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where pixel(x, y) != empty { count += 1 }
        }
        return count
    }
}
