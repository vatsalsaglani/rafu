import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The whole chat of one agent in a window that never shows, for quotes and comments.
@MainActor
final class ChatQuoteRig {
    /// Invented. The names and the code have the look of a reply of an agent.
    static let reply = """
        ## What I changed

        The loom now reads the **warp plan** before it starts, so a wrong thread count stops the run early. The rule is in [the weave notes](https://example.com/weave).

        - A difference of *one* is a warning.
        - A larger difference stops the run, and the operator sees `reed.half`.

        ```swift
        func check(plan: Plan, reed: Reed) throws {
            // Each dent holds the same number of threads.
            let count = reed.dents * reed.perDent
            guard plan.threads == count else { throw LoomError.count }
        }
        ```

        The old plans have no reed entry, so the loom takes the number of dents from the last run.
        """

    let folder: ChatAttachmentTestFolder
    let model: ChatScreenModel
    let conversation: ChatFixtureConversation
    let sender = ChatFixtureSender()
    let agent = ChatFixtures.agent(
        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done)
    let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
    let session = WorkspaceSession()
    let window: ScriptedWindow
    let view: NSView

    init(
        _ events: [ChatEvent.Kind] = [
            .userMessage(text: "Make the loom check the plan.", attachments: []),
            .agentReply(text: ChatQuoteRig.reply),
        ],
        size: CGSize = CGSize(width: 860, height: 760), theme: RafuTheme = RafuThemeCatalog.indigo,
        reading: AppearanceReadingTextSize = .standard
    ) throws {
        folder = try ChatAttachmentTestFolder()
        model = ChatScreenModel(files: folder.files)
        conversation = ChatFixtureConversation(
            events: ChatFixtures.events(events), capabilities: .verified(for: .claudeCode))
        let view = NSHostingView(
            rootView: EnsembleChatScreen(
                board: board, session: session, panel: ChatPanelSelection(),
                services: .fixture(
                    directory: ChatFixtureDirectory([agent]),
                    conversations: ChatFixtureConversations([agent.id: conversation]),
                    sender: sender),
                keptModel: model
            )
            .environment(\.rafuTextSizes, RafuTextSizes(reading: reading))
            .environment(\.rafuMotionAllowed, false)
            .environment(\.rafuTheme, theme)
            .environment(\.colorScheme, theme.colorScheme))
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(origin: .zero, size: size)
        self.view = view
        window = ScriptedWindow(view)
    }

    func close() {
        window.close()
        folder.remove()
    }

    func settle(_ turns: Int = 12) async throws {
        for _ in 0..<turns {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func wait(_ isDone: () -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            view.layoutSubtreeIfNeeded()
            if isDone() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return isDone()
    }

    // MARK: The reply

    var texts: [ChatReplyTextView] { ChatReplyTextRig.textViews(in: view) }

    func text() async throws -> ChatReplyTextView {
        #expect(try await wait { !texts.isEmpty })
        return try #require(texts.last)
    }

    /// As a drag of the pointer from the start of `start` to the end of `end`.
    @discardableResult
    func select(_ start: String, to end: String? = nil) async throws -> ChatReplyTextView {
        let text = try await text()
        window.makeFirstResponder(text)
        let words = text.string as NSString
        let first = words.range(of: start)
        let last = end.map { words.range(of: $0) } ?? first
        try #require(first.length > 0 && last.length > 0)
        text.setSelectedRange(NSUnionRange(first, last))
        try await settle(4)
        return text
    }

    /// Selects and presses Return in the card of the comment.
    func comment(_ words: String, on start: String, to end: String? = nil) async throws {
        try await select(start, to: end)
        model.perform(.comment)
        model.putComment(words)
        try await settle(4)
    }

    // MARK: The pointer

    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// A click on the text, at a point of the text view.
    func clickText(_ point: CGPoint, in text: ChatReplyTextView) throws {
        let place = text.convert(point, to: nil)
        window.script = [try event(.leftMouseUp, place)]
        #expect(window.press(try event(.leftMouseDown, place)) === text)
    }

    /// A click on a part over the text. It must not go to the text.
    func clickOver(_ point: CGPoint, in text: ChatReplyTextView) async throws {
        let place = text.convert(point, to: nil)
        #expect(view.superview?.hitTest(place) !== text)
        window.sendEvent(try event(.leftMouseDown, place))
        window.sendEvent(try event(.leftMouseUp, place))
        try await settle()
    }

    // MARK: The fields

    private var fields: [ChatMessageTextField] {
        func find(_ view: NSView) -> [ChatMessageTextField] {
            (view as? ChatMessageTextField).map { [$0] } ?? view.subviews.flatMap(find)
        }
        return find(view)
    }

    var field: ChatMessageTextField? {
        fields.first { $0.accessibilityLabel() == "Message" }
    }

    var card: ChatMessageTextField? {
        fields.first { $0.accessibilityLabel() == "Comment" }
    }

    var height: CGFloat {
        func find(_ view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first
        }
        return find(view)?.documentView?.frame.height ?? 0
    }

    func send() {
        model.send(agents: [agent], board: board, session: session, sender: sender)
    }

    func key(_ characters: String, code: UInt16, shift: Bool = false) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func picture(_ scale: CGFloat = 2) throws -> NSBitmapImageRep {
        let size = view.bounds.size
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }
}
