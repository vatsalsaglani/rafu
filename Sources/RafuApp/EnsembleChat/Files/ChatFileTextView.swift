import AppKit
import SwiftUI

/// The line of a link, or the line where the user was.
struct ChatFileJump: Equatable {
    let id: ChatOpenFile.ID
    /// Starting at 1. Nil for the start of the file.
    let line: Int?
    /// A line of a link gets a mark for a moment. The other one goes to the top.
    let isMarked: Bool

    init(_ file: ChatOpenFile, place: ChatFilePlaces.Place?) {
        id = file.id
        line = place?.line ?? file.line
        isMarked = place?.line == nil && file.line != nil
    }
}

/// Gives the keyboard to the text of the file.
@MainActor
final class ChatFileKeys {
    weak var view: NSView?

    func take() {
        guard let view, let window = view.window else { return }
        window.makeFirstResponder(view)
    }
}

/// The text of a file, read only: the text view, the line numbers, the scrollers and
/// the colours are the ones of the editor.
struct ChatFileTextView: NSViewRepresentable {
    let source: ChatFileWords
    /// Goes up with each new `source`.
    let revision: Int
    let name: String
    let jump: ChatFileJump
    let model: ChatFilePreviewModel
    let places: ChatFilePlaces
    let keys: ChatFileKeys
    let theme: RafuTheme
    /// Escape.
    let leave: () -> Void
    @Environment(\.rafuMotionAllowed) private var isMotionAllowed

    func makeNSView(context: Context) -> ChatFileTextScrollView {
        let view = ChatFileTextScrollView(name: name, theme: theme)
        view.keepLine = { [places] line, id in places.setLine(line, for: id) }
        keys.view = view.textView
        update(view)
        return view
    }

    func updateNSView(_ view: ChatFileTextScrollView, context: Context) { update(view) }

    static func dismantleNSView(_ view: ChatFileTextScrollView, coordinator: ()) {
        view.close()
    }

    private func update(_ view: ChatFileTextScrollView) {
        view.leave = leave
        view.isMotionAllowed = isMotionAllowed
        view.apply(theme)
        view.show(source, revision: revision)
        view.go(to: jump)
        model.visibleLines = { [weak view] in view?.visibleLines }
    }
}

/// Owns the text system of one file.
final class ChatFileTextScrollView: NSScrollView, NSTextStorageDelegate, NSTextViewDelegate {
    let textView = RafuTextView.makeTextKit1()
    var leave: (() -> Void)?
    var keepLine: ((Int?, ChatOpenFile.ID) -> Void)?
    var isMotionAllowed = true

    private var gutter: EditorGutterRulerView!
    private let name: String
    private var pipeline: NeonSyntaxHighlightingPipeline?
    private var theme: RafuTheme
    private var colors: EditorColorSet?
    private var font: NSFont?
    private var revision: Int?
    private var jump: ChatFileJump?
    /// The jump waits until the view has its width: before that, no line has its place.
    private var isJumpWaiting = false
    private(set) var mark: ChatFileLineMark?

    init(name: String, theme: RafuTheme) {
        self.name = name
        self.theme = theme
        super.init(frame: .zero)
        EditorThemedScroller.install(in: self)
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        contentView.postsBoundsChangedNotifications = true

        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.delegate = self
        textView.setAccessibilityLabel("\(name), text")
        documentView = textView
        gutter = EditorGutterRulerView(
            scrollView: self, textView: textView, style: EditorGutterStyle(theme: theme))
        verticalRulerView = gutter
        hasVerticalRuler = true
        rulersVisible = true
        apply(theme)
        let file = URL(filePath: name)
        pipeline = NeonSyntaxHighlightingPipeline(
            textView: textView, theme: theme, fileExtension: file.pathExtension.lowercased(),
            fileName: name)
        textView.textStorage?.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Ends the parser and lets go of the text.
    func close() {
        // Before the jump, the start of the file is no place of the user.
        if let jump, !isJumpWaiting { keepLine?(visibleLines?.top, jump.id) }
        pipeline?.tearDown()
        pipeline = nil
        textView.textStorage?.delegate = nil
        textView.string = ""
    }

    // MARK: Content

    func apply(_ theme: RafuTheme) {
        self.theme = theme
        let colors = EditorColorSet(theme: theme)
        let font = theme.resolvedEditorFont()
        guard colors != self.colors || font != self.font else {
            // A theme with the same base can have other colours for the words.
            updatePipeline()
            return
        }
        let top = self.font == nil ? nil : EditorTopLine(of: textView, in: self)
        self.colors = colors
        self.font = font
        backgroundColor = colors.scrollBackground
        EditorThemedScroller.apply(
            to: self, background: colors.scrollBackground, isDark: colors.isDark)
        textView.backgroundColor = colors.textBackground
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(rafuHex: theme.editor.selectionBackground)
        ]
        textView.indentGuideColor = theme.editorIndentGuideColor
        textView.font = font
        gutter.style = EditorGutterStyle(theme: theme)
        updatePipeline()
        top?.restore(in: textView, self)
    }

    private func updatePipeline() {
        pipeline?.update(
            theme: theme, fileExtension: URL(filePath: name).pathExtension.lowercased(),
            fileName: name)
    }

    /// Changes only the part of the text that is different, so that the selection, the
    /// colours and the place of the user stay.
    func show(_ source: ChatFileWords, revision: Int) {
        guard revision != self.revision, let storage = textView.textStorage else { return }
        let isFirst = self.revision == nil
        self.revision = revision
        pipeline?.isSuppressed = source.isPlain
        if isFirst {
            textView.string = source.text
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            pipeline?.applyBaseStyleAndInvalidate()
        } else if let edit = ChatFileEdit(from: storage.string, to: source.text) {
            var top = EditorTopLine(of: textView, in: self)
            top?.follow(replaced: edit.range, with: (edit.text as NSString).length)
            storage.replaceCharacters(in: edit.range, with: edit.text)
            pipeline?.applyBaseStyleAndInvalidate()
            mark?.removeFromSuperview()
            top?.restore(in: textView, self)
        }
        gutter.invalidateLineIndex()
    }

    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        MainActor.assumeIsolated {
            pipeline?.didProcessEditing(
                editedMask: editedMask, editedRange: editedRange, changeInLength: delta)
        }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        leave?()
        return true
    }

    // MARK: Lines

    func go(to jump: ChatFileJump) {
        guard jump.id != self.jump?.id else { return }
        self.jump = jump
        isJumpWaiting = jump.line != nil
        needsLayout = true
    }

    override func setFrameSize(_ size: NSSize) {
        // Other line breaks: the words at the top stay there.
        let top =
            size.width == frame.width || isJumpWaiting ? nil : EditorTopLine(of: textView, in: self)
        super.setFrameSize(size)
        top?.restore(in: textView, self)
        mark?.place(in: textView)
    }

    override func layout() {
        super.layout()
        guard isJumpWaiting, contentView.bounds.width > 40, contentView.bounds.height > 40,
            let jump, let line = jump.line, let range = characters(ofLine: line)
        else { return }
        isJumpWaiting = false
        guard let rect = textView.chatFileRect(of: range) else { return }
        // The whole page around the line has its height then.
        textView.sizeToFit()
        let room = jump.isMarked ? contentView.bounds.height * 0.3 : 0
        let last = max(0, textView.frame.height - contentView.bounds.height)
        contentView.scroll(
            to: CGPoint(x: contentView.bounds.minX, y: min(max(0, rect.minY - room), last)))
        reflectScrolledClipView(contentView)
        gutter.needsDisplay = true
        guard jump.isMarked else { return }
        // The number of the line is clear then, also after the mark goes.
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        mark?.removeFromSuperview()
        let mark = ChatFileLineMark(range: range, color: NSColor(rafuHex: theme.ui.accent))
        textView.addSubview(mark)
        mark.place(in: textView)
        mark.fade(isAnimated: isMotionAllowed)
        self.mark = mark
    }

    /// Nil when the file has no such line, or when the preview ends before it.
    private func characters(ofLine line: Int) -> NSRange? {
        let text = textView.string as NSString
        guard let start = gutter.offset(ofLine: line), start <= text.length else { return nil }
        return text.lineRange(for: NSRange(location: start, length: 0))
    }

    var visibleLines: ChatFilePreviewModel.VisibleLines? {
        guard revision != nil else { return nil }
        let top =
            EditorTopLine(of: textView, in: self).map { gutter.lineNumber(forOffset: $0.character) }
            ?? 1
        if let line = jump?.line, jump?.isMarked == true, let range = characters(ofLine: line),
            let rect = textView.chatFileRect(of: range),
            contentView.bounds.intersects(rect)
        {
            return .init(top: top, best: line)
        }
        return .init(top: top, best: top)
    }
}

extension NSTextView {
    /// The full width of these lines, in the coordinates of the view.
    func chatFileRect(of range: NSRange) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        layoutManager.ensureLayout(
            forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        if range.length == 0 { rect = layoutManager.extraLineFragmentRect }
        rect.origin.y += textContainerOrigin.y
        rect.origin.x = 0
        rect.size.width = bounds.width
        return rect
    }
}

/// The light behind the line of a link. It goes after a moment and takes no click.
final class ChatFileLineMark: NSView {
    private static let time = Duration.milliseconds(1_800)
    private let range: NSRange
    private let color: NSColor
    private var task: Task<Void, Never>?

    init(range: NSRange, color: NSColor) {
        self.range = range
        self.color = color
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        color.withAlphaComponent(0.2).setFill()
        bounds.fill(using: .sourceOver)
        color.setFill()
        NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in textView: NSTextView) {
        guard superview === textView, let rect = textView.chatFileRect(of: range) else { return }
        frame = rect
    }

    func fade(isAnimated: Bool) {
        task = Task { [weak self] in
            try? await Task.sleep(for: Self.time)
            guard !Task.isCancelled else { return }
            if isAnimated {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.35
                    self?.animator().alphaValue = 0
                }
            }
            self?.removeFromSuperview()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { task?.cancel() }
    }
}

/// The one part that is different between two texts.
struct ChatFileEdit: Equatable {
    let range: NSRange
    let text: String

    /// Nil when the texts are the same.
    init?(from old: String, to new: String) {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        let most = min(a.count, b.count)
        var start = 0
        while start < most, a[start] == b[start] { start += 1 }
        guard start < max(a.count, b.count) else { return nil }
        // Never inside one character of two units.
        if start > 0, UTF16.isLeadSurrogate(a[start - 1]) { start -= 1 }
        var end = 0
        while end < most - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        if end > 0, UTF16.isTrailSurrogate(a[a.count - end]) { end -= 1 }
        range = NSRange(location: start, length: a.count - end - start)
        text = String(decoding: b[start..<(b.count - end)], as: UTF16.self)
    }
}
