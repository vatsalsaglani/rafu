import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The text view of a reply in windows that never show.
@Suite("The text view of a reply", .serialized)
@MainActor
struct ChatReplyTextViewTests {
    private typealias Fixture = ChatColumnScrollTests.Fixture

    // MARK: Selection and copy

    @Test("A selection goes from a paragraph into the code, and a copy has the lines and the marks")
    func copy() throws {
        let rig = ChatReplyTextRig.rig(ChatReplyTextSamples.long, isSelectable: true, width: 640)
        let views = ChatReplyTextRig.textViews(in: rig.hosting)
        let view = try #require(views.first)
        #expect(views.count == 1)
        let words = view.string as NSString
        view.setSelectedRange(
            NSUnionRange(words.range(of: "Compare"), words.range(of: "func check")))
        let board = NSPasteboard(name: .init("rafu-reply-text-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        #expect(view.writeSelection(to: board, types: view.writablePasteboardTypes))
        #expect(board.types?.contains(.rtf) == false && board.types?.contains(.html) == false)
        #expect(
            board.string(forType: .string) == """
                Compare the thread count with the reed. The reed has a fixed number of dents, so one wrong thread moves each pattern to the side.
                   • A difference of one is a warning.
                   • A larger difference stops the run.
                      • The operator sees which half of the reed is wrong.
                3. Write the result to the log.
                func check
                """)
        #expect(!view.isEditable && view.textLayoutManager != nil)
        #expect(PreviewRig.draw(rig.hosting) != nil)
        #expect(view.textLayoutManager != nil)
    }

    @Test("A line break in a paragraph and a task are plain text in a copy")
    func plainText() {
        let view = ChatReplyTextView.make()
        view.show(
            ChatReplyTextBuilder(style: .init(size: 15, text: .black, link: .blue, rule: .gray))
                .build("a  \nb\n\n- [x] c\n\n***\n\nd"))
        let all = NSRange(location: 0, length: (view.string as NSString).length)
        #expect(view.plainText(in: all) == "a\nb\n[x] c\n---\nd")
        #expect(view.plainText(in: NSRange(location: 0, length: 9_999)).hasPrefix("a\nb"))
    }

    @Test("The selection stays when the text gets longer, and goes with another text")
    func growth() throws {
        let view = ChatReplyTextView.make()
        let builder = ChatReplyTextBuilder(
            style: .init(size: 15, text: .black, link: .blue, rule: .gray))
        view.show(builder.build("One two\n\nthree"))
        let low = view.height(width: 300)
        let place = NSRange(location: 4, length: 6)
        view.setSelectedRange(place)
        view.show(builder.build("One two\n\nthree four\n\n- five"))
        #expect(view.selectedRange() == place)
        #expect(view.height(width: 300) > low)
        view.show(builder.build("Other"))
        #expect(view.selectedRange().length == 0)
        #expect(view.textLayoutManager != nil)
    }

    @Test("A new theme and a new size keep the selection and TextKit 2")
    func theme() async throws {
        let text = ChatReplyTextSamples.long
        func page(_ theme: RafuTheme, _ reading: AppearanceReadingTextSize) -> some View {
            var sizes = RafuTextSizes()
            sizes.reading = reading
            return ChatReplyText(text: text)
                .environment(\.chatSelectableReplies, true).environment(\.rafuTextSizes, sizes)
                .rafuTheme(theme).frame(width: 600)
        }
        let hosting = NSHostingView(rootView: page(RafuThemeCatalog.indigo, .standard))
        hosting.frame.size = hosting.fittingSize
        hosting.layoutSubtreeIfNeeded()
        let view = try #require(ChatReplyTextRig.textViews(in: hosting).first)
        let place = NSRange(location: 20, length: 200)
        view.setSelectedRange(place)
        let (color, height) = (view.textStorage?.color(at: 0), hosting.fittingSize.height)
        hosting.rootView = page(RafuThemeCatalog.khadi, .large)
        hosting.layoutSubtreeIfNeeded()
        #expect(ChatReplyTextRig.textViews(in: hosting).first === view)
        #expect(view.textStorage?.color(at: 0) != color)
        #expect(hosting.fittingSize.height > height)
        #expect(view.selectedRange() == place)
        #expect(view.textLayoutManager != nil)
    }

    @Test("The width decides the height, also after another width was tried")
    func widths() {
        let view = ChatReplyTextView.make()
        view.show(
            ChatReplyTextBuilder(style: .init(size: 15, text: .black, link: .blue, rule: .gray))
                .build(ChatReplyTextSamples.long))
        let heights = [380.0, 620, 380, 620].map { view.height(width: $0) }
        #expect(heights[0] == heights[2] && heights[1] == heights[3] && heights[0] > heights[1])
        view.frame = CGRect(x: 0, y: 0, width: 380, height: heights[0])
        view.layout()
        #expect(view.textContainer?.size.width == 380)
    }

    @Test("A drag of the pointer selects across paragraphs")
    func drag() throws {
        let rig = ChatReplyTextRig.rig(
            "The first paragraph.\n\n- a list\n\nThe last paragraph.", isSelectable: true,
            width: 400)
        let view = try #require(ChatReplyTextRig.textViews(in: rig.hosting).first)
        let window = ScriptedWindow(rig.hosting)
        defer { window.close() }
        try drag(from: view.point(of: "first"), to: view.point(of: "last"), in: view, window)
        #expect(view.plainText(in: view.selectedRange()) == "first paragraph.\n• a list\nThe ")
        #expect(window.firstResponder === view)
    }

    // MARK: Links

    @Test("A click on a link opens it, also with Command and with Shift", arguments: 0...2)
    func links(key: Int) throws {
        let flags = [NSEvent.ModifierFlags(), .command, .shift][key]
        var opened: [URL] = []
        let rig = ChatViewRig(
            width: 500,
            ChatReplyText(text: "Look at [the notes](https://example.com/a) now.\n\nMore words.")
                .environment(\.chatSelectableReplies, true)
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        opened.append(url)
                        return .handled
                    }))
        let view = try #require(ChatReplyTextRig.textViews(in: rig.hosting).first)
        let window = ScriptedWindow(rig.hosting)
        defer { window.close() }
        let point = try view.point(of: "notes")
        try drag(from: point, to: point, in: view, window, flags)
        #expect(opened == [URL(string: "https://example.com/a")])
        #expect(view.selectedRange().length == 0)
        // Next to the link it does not open.
        let words = try view.point(of: "More")
        try drag(from: words, to: words, in: view, window, flags)
        #expect(opened.count == 1)
    }

    // MARK: The column

    @Test("The scroll wheel over a reply scrolls the chat")
    func wheel() async throws {
        let fixture = Fixture(events: (0..<60).map(Fixture.event), isSelectable: true)
        defer { fixture.close() }
        #expect(try await fixture.wait { fixture.height > 700 && abs(fixture.fromEnd - 600) < 80 })
        let scroll = try #require(fixture.scroll)
        let view = try #require(
            ChatReplyTextRig.textViews(in: fixture.view).first {
                scroll.documentVisibleRect.contains($0.convert($0.bounds, to: scroll.documentView))
            })
        // The view that gets the event is the text.
        let place = view.convert(CGPoint(x: 20, y: view.bounds.midY), to: fixture.view.superview)
        #expect(fixture.view.hitTest(place) === view)
        #expect(view.enclosingScrollView === scroll)

        // A scroll view of the system moves only for events of a real pointer, so another
        // one takes the event here.
        final class Taker: NSScrollView {
            var count = 0
            override func scrollWheel(with event: NSEvent) { count += 1 }
        }
        let taker = Taker(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let rig = ChatReplyTextRig.rig("Some words.", isSelectable: true, width: 380)
        taker.documentView = rig.hosting
        let inner = try #require(ChatReplyTextRig.textViews(in: rig.hosting).first)
        let wheel = try #require(
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 120, wheel2: 0,
                wheel3: 0))
        inner.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        #expect(taker.count == 1)
    }

    @Test("A drag below the edge of the chat scrolls it")
    func autoscroll() async throws {
        let long = (0..<120).map { "Paragraph \($0) of one reply." }.joined(separator: "\n\n")
        let fixture = Fixture(
            events: [
                ChatEvent(
                    id: .init(sessionID: "s", line: 1), order: 1, timestamp: nil,
                    kind: .agentReply(text: long))
            ], isSelectable: true)
        defer { fixture.close() }
        #expect(try await fixture.wait { fixture.height > 2_000 })
        let window = ScriptedWindow(fixture.view)
        defer { window.close() }
        let scroll = try #require(fixture.scroll)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(100))
        let view = try #require(ChatReplyTextRig.textViews(in: fixture.view).first)
        let before = scroll.contentView.bounds.minY
        // 30 points below the lower edge of the chat. The tracking loop of AppKit asks the
        // view for this scroll, but not for the events of a test.
        let below = CGPoint(x: 60, y: view.visibleRect.maxY + 30)
        let start = CGPoint(x: 30, y: view.visibleRect.minY + 100)
        try drag(from: start, to: below, in: view, window)
        let event = try event(.leftMouseDragged, view.convert(below, to: nil), window)
        #expect(view.autoscroll(with: event))
        #expect(scroll.contentView.bounds.minY > before + 10)
        #expect(view.selectedRange().length > 100)
    }

    @Test(
        "The text in view does not move when the last reply gets longer", arguments: [false, true])
    func readingAbove(isSelectable: Bool) async throws {
        let long = ChatReplyTextSamples.long
        func reply(_ line: Int, _ text: String) -> ChatEvent {
            ChatEvent(
                id: .init(sessionID: "s", line: UInt64(line)), order: UInt64(line),
                timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(line) * 60),
                kind: .agentReply(text: text))
        }
        let old = (0..<30).map { $0.isMultiple(of: 2) ? Fixture.event($0) : reply($0, long) }
        let fixture = Fixture(events: old + [reply(30, "The start")], isSelectable: isSelectable)
        defer { fixture.close() }
        #expect(try await fixture.wait { fixture.height > 3_000 && fixture.fromEnd < 700 })
        let scroll = try #require(fixture.scroll)
        // As the user scrolls: SwiftUI forgets then that it was at the end.
        let center = NotificationCenter.default
        center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: fixture.height - 3_000))
        scroll.reflectScrolledClipView(scroll.contentView)
        center.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(20))
            fixture.view.layoutSubtreeIfNeeded()
        }
        let view = ChatReplyTextRig.textViews(in: fixture.view).first { !$0.visibleRect.isEmpty }
        #expect((view != nil) == isSelectable)
        view?.setSelectedRange(NSRange(location: 10, length: 80))
        let place = { view?.convert(CGPoint.zero, to: nil).y ?? -scroll.contentView.bounds.minY }
        let start = place()
        for step in 1...6 {
            let height = fixture.height
            // As a program that writes its file again.
            fixture.model.apply(.reset)
            fixture.model.apply(
                .appended(
                    old + [reply(30, "The start" + String(repeating: "\n\n" + long, count: step))]),
                isOld: false, isAtEnd: true)
            #expect(try await fixture.wait { fixture.height > height + 300 })
            #expect(abs(place() - start) < 0.5, "step \(step)")
        }
        if let view { #expect(view.window != nil && view.selectedRange().length == 80) }
    }

    @Test("The message field takes the keyboard back, and the selection stays")
    func focus() async throws {
        let model = ChatScreenModel()
        let composer = ChatComposer(
            agents: ChatFixtures.agents, model: model,
            board: CanvasBoardState(document: CanvasDocument(title: "B")),
            session: WorkspaceSession(), sender: nil)
        let hosting = NSHostingView(
            rootView: VStack {
                ChatReplyText(text: "One paragraph.\n\nAnother one.")
                composer
            }
            .environment(\.chatSelectableReplies, true).frame(width: 600))
        hosting.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        let window = ScriptedWindow(hosting)
        defer { window.close() }
        let view = try #require(ChatReplyTextRig.textViews(in: hosting).first)
        func find(_ view: NSView) -> ChatMessageTextField? {
            (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
        }
        let field = try #require(find(hosting))
        try drag(from: view.point(of: "paragraph"), to: view.point(of: "one."), in: view, window)
        let selection = view.selectedRange()
        #expect(selection.length > 5 && window.firstResponder === view)
        // Tab does not stop at each reply.
        #expect(!view.canBecomeKeyView)

        let middle = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        window.script = [try event(.leftMouseUp, middle, window)]
        #expect(window.press(try event(.leftMouseDown, middle, window)) === field)
        #expect(field.editor != nil && window.firstResponder === field.editor)
        field.editor?.insertText("Hi", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.draft == "Hi")
        #expect(view.selectedRange() == selection)
        // And from the chat model, as the shortcut does.
        window.makeFirstResponder(view)
        model.focusField()
        for _ in 0..<50 where window.firstResponder !== field.editor || field.editor == nil {
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
        }
        #expect(field.editor != nil && window.firstResponder === field.editor)
        #expect(view.selectedRange() == selection)
    }

    // MARK: Events

    private func event(
        _ type: NSEvent.EventType, _ point: CGPoint, _ window: NSWindow,
        _ flags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// The text view takes the events of the drag from the window.
    private func drag(
        from start: CGPoint, to end: CGPoint, in view: NSView, _ window: ScriptedWindow,
        _ flags: NSEvent.ModifierFlags = [], steps: Int = 2
    ) throws {
        let (start, end) = (view.convert(start, to: nil), view.convert(end, to: nil))
        window.script = []
        if start != end {
            window.script = try (0..<steps).map { _ in
                try event(.leftMouseDragged, end, window, flags)
            }
        }
        window.script.append(try event(.leftMouseUp, end, window, flags))
        #expect(window.press(try event(.leftMouseDown, start, window, flags)) === view)
    }

    /// A window far off the screen that gives the events of a test to a tracking loop.
    /// The real queue of events stops the test runner
    /// (docs/references/appkit-click-tracking-and-synthetic-events.md).
    private final class ScriptedWindow: NSWindow {
        var script: [NSEvent] = []

        convenience init(_ view: NSView) {
            self.init(
                contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            isReleasedWhenClosed = false
            animationBehavior = .none
            contentView = view
            setFrameOrigin(CGPoint(x: -6_000, y: -6_000))
            orderBack(nil)
            view.layoutSubtreeIfNeeded()
        }

        override var canBecomeKey: Bool { true }

        /// Does what `sendEvent` does in the key window of an active app: it finds the
        /// view, gives it the keyboard, and sends it the event.
        ///
        /// AppKit stops the run loop when it puts an event of its own in the queue. The
        /// test runner then ends with no error, so the event has a run loop of its own.
        func press(_ event: NSEvent) -> NSView? {
            guard let view = contentView?.hitTest(event.locationInWindow) else { return nil }
            nonisolated(unsafe) let press = event
            var isDone = false
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
                MainActor.assumeIsolated {
                    if view.acceptsFirstResponder { self.makeFirstResponder(view) }
                    view.mouseDown(with: press)
                    isDone = true
                }
            }
            while !isDone { CFRunLoopRunInMode(.defaultMode, 1, true) }
            CFRunLoopRunInMode(.defaultMode, 0.01, false)
            return view
        }

        private func next(_ mask: NSEvent.EventTypeMask) -> NSEvent? {
            guard let index = script.firstIndex(where: { mask.contains(.init(type: $0.type)) })
            else { return nil }
            return script.remove(at: index)
        }

        override func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? { next(mask) }

        override func nextEvent(
            matching mask: NSEvent.EventTypeMask, until expiration: Date?,
            inMode mode: RunLoop.Mode, dequeue deqFlag: Bool
        ) -> NSEvent? { next(mask) }

        override func trackEvents(
            matching mask: NSEvent.EventTypeMask, timeout: TimeInterval, mode: RunLoop.Mode,
            handler trackingHandler: (NSEvent?, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {
            var stop = ObjCBool(false)
            while !stop.boolValue, let event = next(mask) { trackingHandler(event, &stop) }
        }
    }
}

extension NSTextStorage {
    fileprivate func color(at index: Int) -> NSColor? {
        attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }
}

extension ChatReplyTextView {
    /// The left edge of the first letter of `word`, at the middle of its line.
    fileprivate func point(of word: String) throws -> CGPoint {
        let manager = try #require(textLayoutManager)
        let place = (string as NSString).range(of: word)
        let start = try #require(
            manager.location(manager.documentRange.location, offsetBy: place.location))
        let end = try #require(manager.location(start, offsetBy: 1))
        var frame: CGRect?
        manager.enumerateTextSegments(
            in: try #require(NSTextRange(location: start, end: end)), type: .standard
        ) { _, rect, _, _ in
            frame = rect
            return false
        }
        let found = try #require(frame)
        return CGPoint(x: found.minX + 1, y: found.midY)
    }
}
