import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Ensemble Chat rows in the column")
struct ChatRowWindowTests {
    private static func rows(_ lines: Range<Int>) -> [ChatRow] {
        lines.map { line in
            ChatRow(
                id: .event(.init(sessionID: "s", line: UInt64(line))), date: nil,
                content: .notice("\(line)"))
        }
    }

    @Test("A long chat shows the newest rows, and a short one all of them")
    func newest() {
        var window = ChatRowWindow()
        #expect(window.start(in: []) == 0)
        #expect(window.start(in: Self.rows(0..<10)) == 0)
        #expect(window.start(in: Self.rows(0..<500)) == 460)
        window.update(rows: Self.rows(0..<500), isAtEnd: true)
        #expect(window.start(in: Self.rows(0..<500)) == 460)
    }

    @Test("A new row takes no row away while the user reads, and many do at the end")
    func grows() {
        var window = ChatRowWindow()
        window.update(rows: Self.rows(0..<100), isAtEnd: true)
        window.update(rows: Self.rows(0..<140), isAtEnd: true)
        #expect(window.start(in: Self.rows(0..<140)) == 60)
        window.update(rows: Self.rows(0..<200), isAtEnd: false)
        #expect(window.start(in: Self.rows(0..<200)) == 60)
        window.update(rows: Self.rows(0..<200), isAtEnd: true)
        #expect(window.start(in: Self.rows(0..<200)) == 160)
    }

    @Test("Earlier rows come in one page at a time, up to the first row")
    func earlier() {
        let rows = Self.rows(0..<100)
        var window = ChatRowWindow()
        window.update(rows: rows, isAtEnd: true)
        window.showEarlier(in: rows)
        #expect(window.start(in: rows) == 20)
        window.showEarlier(in: rows)
        #expect(window.start(in: rows) == 0)
    }

    @Test("When the first row goes into a group, about as many rows stay")
    func firstRowGone() {
        var window = ChatRowWindow()
        window.update(rows: Self.rows(0..<100), isAtEnd: true)
        let folded = Self.rows(0..<50) + Self.rows(70..<101)
        #expect(window.start(in: folded) == folded.count - 40)
        // A list that starts again, as after `/clear`.
        #expect(window.start(in: Self.rows(200..<203)) == 0)
    }

    @Test("A row to show comes in with rows above it")
    func reveal() {
        let rows = Self.rows(0..<200)
        var window = ChatRowWindow()
        window.update(rows: rows, isAtEnd: true)
        window.show(rows[180].id, in: rows)
        #expect(window.start(in: rows) == 160)
        window.show(rows[50].id, in: rows)
        #expect(window.start(in: rows) == 40)
        window.show(rows[3].id, in: rows)
        #expect(window.start(in: rows) == 0)
    }

    /// After the end of a turn in Grok Build, a `LazyVStack` drew nothing until
    /// the user went to another agent.
    @Test("The column of the chat is not lazy")
    func notLazy() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(
                path: "../../../../Sources/RafuApp/EnsembleChat/Screen/ChatConversationView.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(!source.contains("LazyVStack("))
    }
}

/// The real view in a window that never shows.
@Suite("Ensemble Chat column", .serialized) @MainActor
struct ChatColumnScrollTests {
    @MainActor final class Fixture {
        let model = ChatConversationModel()
        let panel = ChatPanelSelection()
        let screen = ChatScreenModel()
        let window: NSWindow
        let view: NSView

        convenience init(count: Int) { self.init(events: (0..<count).map(Self.event)) }

        /// - Parameters:
        ///   - conversation: Takes the place of a conversation with `events`.
        ///   - isSelectable: The replies are in the text view of `ChatReplySelectableText`.
        init(
            events: [ChatEvent], conversation: (any ChatConversationViewing)? = nil,
            isSelectable: Bool = ChatSelectableReplies.isOn
        ) {
            let session = ChatSessionRef(
                program: .claudeCode, sessionID: "s", fileURL: URL(filePath: "/none"))
            model.setLive(true)
            model.apply(.sessionChanged(session, .started))
            model.apply(.appended(events), isOld: false, isAtEnd: true)
            let agent = ChatFixtures.agent(
                "Claude", cli: .claudeCode, program: .claudeCode, status: .done)
            view = NSHostingView(
                rootView: ChatConversationView(
                    agent: agent, agents: [agent], conversation: conversation ?? model,
                    model: screen, panel: panel,
                    board: CanvasBoardState(document: CanvasDocument(title: "T")),
                    session: WorkspaceSession()
                )
                .environment(\.chatSelectableReplies, isSelectable)
                .chatStyled().rafuTheme(RafuThemeCatalog.indigo))
            view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
            window = NSWindow(
                contentRect: view.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setFrameOrigin(CGPoint(x: -6_000, y: -6_000))
            window.orderFrontRegardless()
        }

        static func event(_ line: Int) -> ChatEvent {
            let text = "Reply \(line).\n\n- A first point with some words.\n- A second point."
            return ChatEvent(
                id: .init(sessionID: "s", line: UInt64(line)), order: UInt64(line),
                timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(line) * 60),
                kind: line.isMultiple(of: 2)
                    ? .userMessage(text: "Question \(line)", attachments: [])
                    : .agentReply(text: text))
        }

        func close() {
            model.stop()
            window.close()
        }

        var scroll: NSScrollView? {
            func find(_ view: NSView) -> NSScrollView? {
                (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first
            }
            return find(view)
        }

        /// The distance from the top of the visible part to the end.
        var fromEnd: CGFloat {
            guard let scroll, let document = scroll.documentView else { return 0 }
            return document.frame.height - scroll.contentView.bounds.minY
        }

        var height: CGFloat { scroll?.documentView?.frame.height ?? 0 }

        /// Runs the layout until `isDone`, at most 4 s.
        func wait(until isDone: () -> Bool) async throws -> Bool {
            for _ in 0..<200 {
                view.layoutSubtreeIfNeeded()
                if isDone() { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return isDone()
        }
    }

    @Test("A long chat opens at its end with a part of the rows, and the text stays when more come")
    func earlierRowsKeepThePlace() async throws {
        let fixture = Fixture(count: 400)
        defer { fixture.close() }
        #expect(
            try await fixture.wait { fixture.height > 700 && abs(fixture.fromEnd - 600) < 80 })
        let height = fixture.height
        let scroll = try #require(fixture.scroll)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 200))
        scroll.reflectScrolledClipView(scroll.contentView)
        let place = height - 200
        #expect(
            try await fixture.wait {
                fixture.height > height * 1.5 && abs(fixture.fromEnd - place) < 25
            })
        // One page, not all of them.
        #expect(fixture.height < height * 2.5)
    }
}
