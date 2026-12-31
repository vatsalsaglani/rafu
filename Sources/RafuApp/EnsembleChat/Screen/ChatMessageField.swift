import AppKit
import RafuCore
import SwiftUI

/// The text field of the composer. SwiftUI's own field does not tell about a
/// paste of a file or a picture: its field editor takes the paste, and
/// `onPasteCommand` is not called. So this field has its own field editor. The
/// hook is in the responder chain, so Command-V and Edit ▸ Paste both use it.
struct ChatMessageField: NSViewRepresentable {
    enum Key {
        case submit, up, down, tab, escape
    }

    @Binding var text: String
    let prompt: String
    let handle: ChatMessageFieldHandle
    /// For VoiceOver.
    var label = "Message"
    /// False: the field does what it does by itself.
    let press: (Key) -> Bool
    /// Takes the files or the picture. False: the field pastes the text.
    let take: (ChatPasteboard.Item) -> Bool
    let focusChanged: (Bool) -> Void
    /// Files are over the field while the user writes in it.
    let dropChanged: (Bool) -> Void
    /// The files that have a tag in the text. A closure, because the text changes
    /// before SwiftUI makes this value again.
    var attachments: () -> [ChatAttachmentRef] = { [] }
    /// The quotes that have a tag in the text.
    var quotes: () -> [ChatQuote] = { [] }
    /// The user changed the text.
    var typed: () -> Void = {}
    /// True: the key did its work, and the field does not get it.
    var keyDown: (NSEvent) -> Bool = { _ in false }
    /// A part of the text with a tint, and its colour.
    var tinted: (range: NSRange, color: NSColor)?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.chatFieldExit) private var exit
    @Environment(\.chatStyle) private var style

    /// The same size as the messages above the field.
    static func font(_ size: AppearanceReadingTextSize) -> NSFont {
        .systemFont(ofSize: size.points)
    }
    static let lineLimit = 8

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ChatMessageTextField {
        let field = ChatMessageTextField()
        field.delegate = context.coordinator
        field.coordinator = context.coordinator
        field.font = Self.font(sizes.reading)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = Self.lineLimit
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.setAccessibilityLabel(label)
        field.stringValue = text
        handle.field = field
        return field
    }

    func updateNSView(_ field: ChatMessageTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.environment = context.environment
        handle.field = field
        let font = Self.font(sizes.reading)
        if field.font != font { field.setFont(font) }
        let color = NSColor(theme.palette.textPrimary)
        if field.textColor != color { field.textColor = color }
        let placeholder = NSAttributedString(
            string: prompt,
            attributes: [.font: font, .foregroundColor: NSColor(theme.palette.textMuted)])
        if field.placeholderAttributedString != placeholder {
            field.placeholderAttributedString = placeholder
        }
        context.coordinator.show(text, in: field)
        context.coordinator.style(field)
        field.closeAttachment(unless: attachments())
    }

    static func dismantleNSView(_ field: ChatMessageTextField, coordinator: Coordinator) {
        field.closeAttachment()
        field.editor?.runWaiting(isEnd: true)
    }

    fileprivate var look: ChatTagLook {
        ChatTagLook(
            font: Self.font(sizes.reading), text: NSColor(theme.palette.textPrimary),
            fill: NSColor(style.tagFill), border: NSColor(style.tagBorder))
    }

    /// The tags of files in `text`, by the files of the message now.
    fileprivate func fileTags(in text: String) -> [ChatAttachmentToken.Place] {
        ChatAttachmentToken.places(in: text, of: attachments().tokens)
    }

    /// The tags of files and of quotes.
    fileprivate func tags(in text: String) -> [NSRange] {
        let quotes = ChatQuote.places(in: text, of: Set(quotes().map(\.number)))
        return (fileTags(in: text).map(\.range) + quotes.map(\.range))
            .sorted { $0.location < $1.location }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView field: ChatMessageTextField, context: Context
    ) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? max($0, 0) : 400 } ?? 400
        return CGSize(
            width: width,
            height: Self.height(
                of: text, width: width, size: sizes.reading, tags: tags(in: text)))
    }

    private static let ruler: NSTextFieldCell = {
        let cell = NSTextFieldCell(textCell: "")
        cell.wraps = true
        cell.lineBreakMode = .byWordWrapping
        return cell
    }()

    static func height(
        of text: String, width: CGFloat, size: AppearanceReadingTextSize = .standard,
        tags: [NSRange] = []
    ) -> CGFloat {
        ruler.font = font(size)
        func height(_ text: String) -> CGFloat {
            ruler.stringValue = text
            // The cell keeps 2 pt at each side of its text, and SwiftUI makes the
            // field wider by that.
            let bounds = CGRect(x: 0, y: 0, width: max(width, 40) + 4, height: 100_000)
            return ruler.cellSize(forBounds: bounds).height.rounded(.up)
        }
        if !tags.isEmpty {
            // A tag has a font of its own and does not break.
            return ChatTagText(
                text, tags: tags, look: ChatTagLook(font: font(size)), width: max(width, 40) + 4,
                lineLimit: lineLimit
            ).height
        }
        // This many characters are always more than eight lines of the column.
        let part = String(text.prefix(4_000))
        // An empty last line has a height too.
        let full = height(part.isEmpty || part.last?.isNewline == true ? part + "x" : part)
        let most = height(Array(repeating: "x", count: lineLimit).joined(separator: "\n"))
        return min(full, most)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ChatMessageField
        var environment = EnvironmentValues()
        private var isShowing = false
        private var hasTags = false
        private var isTinted = false

        init(_ parent: ChatMessageField) { self.parent = parent }

        /// Puts a text of the model in the field, with the insertion point at the
        /// end. The user can undo it.
        func show(_ text: String, in field: ChatMessageTextField) {
            isShowing = true
            defer { isShowing = false }
            if let editor = field.currentEditor() as? NSTextView {
                guard editor.string != text, !editor.hasMarkedText() else { return }
                let all = NSRange(location: 0, length: (editor.string as NSString).length)
                editor.insertText(text, replacementRange: all)
            } else if field.stringValue != text {
                field.stringValue = text
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard !isShowing, let field = notification.object as? NSTextField else { return }
            parent.typed()
            parent.text = (field.currentEditor()?.string ?? field.stringValue)
            if let field = field as? ChatMessageTextField {
                style(field)
                field.closeAttachment()
            }
        }

        /// Gives the tags their look. An input method has its own look for the
        /// text that it composes, so this waits for the end of that.
        func style(_ field: ChatMessageTextField) {
            tint(field)
            guard let editor = field.editor else {
                if hasTags || !parent.attachments().isEmpty || !parent.quotes().isEmpty {
                    field.needsDisplay = true
                }
                return
            }
            guard !editor.hasMarkedText(), let storage = editor.textStorage else { return }
            let tags = parent.tags(in: editor.string)
            guard hasTags || !tags.isEmpty else { return }
            hasTags = !tags.isEmpty
            ChatTagText.style(storage, tags: tags, look: parent.look)
            editor.typePlainText()
        }

        /// Temporary attributes: the text itself does not change.
        private func tint(_ field: ChatMessageTextField) {
            guard let editor = field.editor, let layout = editor.layoutManager else { return }
            let end = (editor.string as NSString).length
            guard isTinted || parent.tinted != nil else { return }
            layout.removeTemporaryAttribute(
                .backgroundColor, forCharacterRange: NSRange(location: 0, length: end))
            isTinted = false
            guard let tinted = parent.tinted, NSMaxRange(tinted.range) <= end else { return }
            layout.addTemporaryAttribute(
                .backgroundColor, value: tinted.color, forCharacterRange: tinted.range)
            isTinted = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            hasTags = false
            let editor = (notification.object as? ChatMessageTextField)?.editor
            editor?.stopEditing()
            parent.focusChanged(false)
            editor?.runWaiting(isEnd: true)
        }

        func control(
            _ control: NSControl, textView: NSTextView, doCommandBy command: Selector
        ) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApplication.shared.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                return parent.press(.submit)
            case #selector(NSResponder.moveUp(_:)):
                if parent.press(.up) { return true }
                return textView.string.isEmpty && parent.exit?.goUp() == true
            case #selector(NSResponder.moveDown(_:)): return parent.press(.down)
            case #selector(NSResponder.insertTab(_:)): return parent.press(.tab)
            case #selector(NSResponder.cancelOperation(_:)): return parent.press(.escape)
            default: return false
            }
        }
    }
}

/// Where the Up key goes from the empty message field.
struct ChatFieldExit {
    /// False: there is nothing above the field.
    let goUp: @MainActor () -> Bool
}

extension EnvironmentValues {
    @Entry var chatFieldExit: ChatFieldExit?
}

/// Lets the composer give the keyboard to its field.
@MainActor
final class ChatMessageFieldHandle {
    fileprivate(set) weak var field: ChatMessageTextField?
    /// The model with the text of the field.
    weak var owner: ChatScreenModel?

    /// Nil when the field does not have the keyboard.
    var selection: NSRange? {
        guard let editor = field?.editor else { return nil }
        guard editor.hasMarkedText() else { return editor.selectedRange() }
        return NSRange(location: NSMaxRange(editor.markedRange()), length: 0)
    }

    var isComposing: Bool { field?.editor?.hasMarkedText() ?? false }

    /// A person can see the field now.
    var isVisible: Bool {
        guard let field, let window = field.window, !field.isHiddenOrHasHiddenAncestor
        else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    var isUndoing: Bool {
        guard let undo = field?.editor?.undoManager else { return false }
        return undo.isUndoing || undo.isRedoing
    }

    /// Runs `edit` now, or after the input method has composed its text.
    func whenTextIsComplete(_ edit: @escaping @MainActor () -> Void) {
        if let editor = field?.editor { editor.whenTextIsComplete(edit) } else { edit() }
    }

    /// One undo step. The insertion point stays where the user writes.
    ///
    /// - Returns: False when the field does not have the keyboard, or does not
    ///   show `draft` yet. The caller then changes the text itself.
    func replace(_ range: NSRange, with text: String, in draft: String) -> Bool {
        guard let editor = field?.editor, editor.string == draft, !editor.hasMarkedText()
        else { return false }
        editor.replace(range, with: text)
        return true
    }

    /// In a later turn, so that the field has the new text first. A field that
    /// has the keyboard keeps its selection.
    func focus() {
        Task { [weak self] in self?.focusNow() }
    }

    func focusNow() {
        guard let field, field.currentEditor() == nil,
            field.window?.makeFirstResponder(field) == true
        else { return }
        let end = (field.stringValue as NSString).length
        field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
    }
}

final class ChatMessageTextField: NSTextField {
    fileprivate weak var coordinator: ChatMessageField.Coordinator?
    private lazy var largeView = ChatAttachmentPopover()
    private var pointedToken: ChatAttachmentToken?

    /// Nil when the field does not have the keyboard.
    var editor: ChatMessageEditor? { currentEditor() as? ChatMessageEditor }

    override class var cellClass: AnyClass? {
        get { ChatMessageFieldCell.self }
        set {}
    }

    /// Keeps the selection and the undo steps of a text that the user writes.
    fileprivate func setFont(_ font: NSFont) {
        let editor = currentEditor() as? NSTextView
        let selection = editor?.selectedRanges
        self.font = font
        guard let editor else { return }
        if editor.font != font { editor.font = font }
        if let selection, editor.selectedRanges != selection { editor.selectedRanges = selection }
    }

    override func becomeFirstResponder() -> Bool {
        let isDone = super.becomeFirstResponder()
        if isDone {
            editor?.startEditing()
            coordinator?.style(self)
            coordinator?.parent.focusChanged(true)
        }
        return isDone
    }

    fileprivate func take(_ pasteboard: NSPasteboard) -> Bool {
        guard let item = ChatPasteboard.item(in: pasteboard) else { return false }
        return coordinator?.parent.take(item) ?? false
    }

    // MARK: Tags

    /// The tags of the text that shows now.
    fileprivate var tags: [NSRange] {
        coordinator?.parent.tags(in: editor?.string ?? stringValue) ?? []
    }

    fileprivate var fileTags: [ChatAttachmentToken.Place] {
        coordinator?.parent.fileTags(in: editor?.string ?? stringValue) ?? []
    }

    /// The text with its tags, for a field without the keyboard. Nil when it has
    /// no tags: the cell then draws it as each text field.
    fileprivate func tagText(width: CGFloat) -> ChatTagText? {
        let tags = tags
        guard !tags.isEmpty, let look = coordinator?.parent.look else { return nil }
        return ChatTagText(
            stringValue, tags: tags, look: look, width: width,
            lineLimit: ChatMessageField.lineLimit)
    }

    /// The boxes of a tag in the field.
    func boxes(of tag: NSRange) -> [CGRect] {
        if let editor, let layout = editor.layoutManager as? ChatTagLayoutManager {
            return layout.boxes(of: tag).map { editor.convert($0, to: self) }
        }
        guard let text = tagText(width: bounds.width) else { return [] }
        // The layout does not keep its text.
        return withExtendedLifetime(text) { text.layout.boxes(of: tag) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !trackingAreas.contains(where: { $0.owner === self }) else { return }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let tag = fileTags.first { tag in
            boxes(of: tag.range).contains { $0.contains(point) }
        }
        guard tag?.token != pointedToken else { return }
        pointedToken = tag?.token
        if let tag { showAttachment(tag, isPointed: true) } else { closeAttachment() }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard pointedToken != nil else { return }
        pointedToken = nil
        closeAttachment()
    }

    /// The large view of a file, at its tag.
    fileprivate func showAttachment(_ tag: ChatAttachmentToken.Place, isPointed: Bool = false) {
        guard let coordinator, let box = boxes(of: tag.range).first,
            let ref = coordinator.parent.attachments().first(where: { $0.token == tag.token })
        else { return }
        largeView.show(
            ref, at: box, of: self, environment: coordinator.environment, isPointed: isPointed)
    }

    fileprivate func closeAttachment(unless attachments: [ChatAttachmentRef] = []) {
        if let shown = largeView.shown, attachments.contains(shown) { return }
        largeView.close()
    }

    fileprivate func setDropTarget(_ isTarget: Bool) {
        coordinator?.parent.dropChanged(isTarget)
    }
}

private final class ChatMessageFieldCell: NSTextFieldCell {
    private var editor: ChatMessageEditor?

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        let editor = editor ?? ChatMessageEditor(text: ChatTagText())
        self.editor = editor
        editor.field = controlView as? ChatMessageTextField
        return editor
    }

    override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        guard let field = view as? ChatMessageTextField, !stringValue.isEmpty,
            let text = field.tagText(width: frame.width)
        else { return super.drawInterior(withFrame: frame, in: view) }
        // The field editor draws the text while it is there.
        if field.editor == nil { text.draw(at: frame.origin) }
    }
}

/// The field editor. It has the settings of SwiftUI's own one, and it takes
/// files and pictures. All other pastes and drops go on as text.
final class ChatMessageEditor: NSTextView {
    fileprivate weak var field: ChatMessageTextField?
    /// A test sets its own, so that it does not touch the user's clipboard.
    var pastePasteboard = NSPasteboard.general

    /// It keeps the text storage: a text view does not.
    private let tagText: ChatTagText
    private var waiting: [@MainActor () -> Void] = []

    init(text: ChatTagText) {
        tagText = text
        super.init(frame: .zero, textContainer: text.container)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func setUp() {
        isFieldEditor = true
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        // A quote or a dash of a command must stay as the user typed it.
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = true
        isAutomaticSpellingCorrectionEnabled = true
    }

    // MARK: Undo

    /// The window that had the undo steps: the editor can be out of it at the end.
    private weak var windowUndo: UndoManager?

    fileprivate func startEditing() { windowUndo = undoManager }

    /// AppKit empties this editor when the field loses the keyboard, but it leaves the
    /// undo steps in the window. An Undo in a reply, or after a comment, would then
    /// change an empty text, and AppKit stops the app.
    fileprivate func stopEditing() {
        breakUndoCoalescing()
        if let textStorage { windowUndo?.removeAllActions(withTarget: textStorage) }
    }

    // MARK: Text of the model

    fileprivate func replace(_ range: NSRange, with text: String) {
        let selection = selectedRange()
        breakUndoCoalescing()
        insertText(text, replacementRange: range)
        breakUndoCoalescing()
        guard selection != range else { return }
        let edit = ChatTextEdit(range: range, length: (text as NSString).length)
        setSelectedRange(edit.moved(selection, movesAtEdge: true))
    }

    fileprivate func whenTextIsComplete(_ edit: @escaping @MainActor () -> Void) {
        if hasMarkedText() { waiting.append(edit) } else { edit() }
    }

    /// Runs the changes that waited for the input method.
    fileprivate func runWaiting(isEnd: Bool = false) {
        guard !waiting.isEmpty, isEnd || !hasMarkedText() else { return }
        let edits = waiting
        waiting = []
        // In a later turn: the text view is in the middle of its own change.
        Task { for edit in edits { edit() } }
    }

    override func didChangeText() {
        super.didChangeText()
        runWaiting()
    }

    override func unmarkText() {
        super.unmarkText()
        runWaiting()
    }

    // MARK: Tags

    private var tags: [NSRange] { field?.tags ?? [] }

    /// The text after a tag does not get the look of the tag.
    fileprivate func typePlainText() {
        guard let font = field?.font else { return }
        var attributes = typingAttributes
        attributes[.font] = font
        attributes[.kern] = nil
        if let textStorage, textStorage.length > 0 {
            attributes[.paragraphStyle] = textStorage.attribute(
                .paragraphStyle, at: 0, effectiveRange: nil)
        }
        typingAttributes = attributes
    }

    /// The insertion point goes over a tag as over one character, and a selection
    /// has all of a tag or nothing of it.
    override func setSelectedRanges(
        _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool
    ) {
        let tags = hasMarkedText() ? [] : tags
        guard !tags.isEmpty else {
            return super.setSelectedRanges(
                ranges, affinity: affinity, stillSelecting: stillSelecting)
        }
        let old = selectedRange()
        let isPointer =
            NSApplication.shared.currentEvent.map {
                [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains($0.type)
            } ?? false
        super.setSelectedRanges(
            ranges.map {
                NSValue(
                    range: Self.selection(
                        $0.rangeValue, from: old, tags: tags, jumps: !isPointer))
            }, affinity: affinity, stillSelecting: stillSelecting)
        typePlainText()
    }

    /// - Parameter jumps: An end that was at one side of a tag goes to the other
    ///   side. False: it goes to the nearest side.
    static func selection(
        _ new: NSRange, from old: NSRange, tags: [NSRange], jumps: Bool
    ) -> NSRange {
        func outside(_ index: Int) -> Int {
            guard let tag = tags.first(where: { $0.location < index && index < NSMaxRange($0) })
            else { return index }
            let (start, end) = (tag.location, NSMaxRange(tag))
            if jumps {
                if [old.location, NSMaxRange(old)].contains(end) { return start }
                if [old.location, NSMaxRange(old)].contains(start) { return end }
            }
            return index - start < end - index ? start : end
        }
        let start = outside(new.location)
        return NSRange(
            location: start,
            length: new.length == 0 ? 0 : max(0, outside(NSMaxRange(new)) - start))
    }

    /// Removes the tag at the insertion point as one character.
    ///
    /// - Returns: False when there is none, or when text is selected.
    private func deleteTag(isBefore: Bool) -> Bool {
        let selection = selectedRange()
        guard selection.length == 0, !hasMarkedText(),
            let tag = tags.first(where: {
                (isBefore ? NSMaxRange($0) : $0.location) == selection.location
            })
        else { return false }
        replace(tag, with: "")
        setSelectedRange(NSRange(location: tag.location, length: 0))
        return true
    }

    override func deleteBackward(_ sender: Any?) {
        if !deleteTag(isBefore: true) { super.deleteBackward(sender) }
    }

    override func deleteWordBackward(_ sender: Any?) {
        if !deleteTag(isBefore: true) { super.deleteWordBackward(sender) }
    }

    override func deleteForward(_ sender: Any?) {
        if !deleteTag(isBefore: false) { super.deleteForward(sender) }
    }

    override func deleteWordForward(_ sender: Any?) {
        if !deleteTag(isBefore: false) { super.deleteWordForward(sender) }
    }

    // MARK: The large view of a file

    /// The tag of a file beside the insertion point, or in the selection.
    private var tagAtSelection: ChatAttachmentToken.Place? {
        let selection = selectedRange()
        return field?.fileTags.first {
            $0.range.location <= NSMaxRange(selection) && selection.location <= NSMaxRange($0.range)
        }
    }

    override func keyDown(with event: NSEvent) {
        if field?.coordinator?.parent.keyDown(event) == true { return }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Option-Space, and only beside a tag: else it is a character.
        if event.keyCode == 49, flags == .option, !hasMarkedText(), let tag = tagAtSelection {
            field?.showAttachment(tag)
        } else {
            super.keyDown(with: event)
        }
    }

    @objc private func showAttachment(_ sender: Any?) {
        if let tag = tagAtSelection { field?.showAttachment(tag) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // This also moves the insertion point to the click.
        let menu = super.menu(for: event)
        guard let menu, tagAtSelection != nil else { return menu }
        let item = NSMenuItem(
            title: "Show Attachment", action: #selector(showAttachment(_:)), keyEquivalent: " ")
        item.keyEquivalentModifierMask = .option
        item.target = self
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    private func hasFiles(_ pasteboard: NSPasteboard) -> Bool {
        ChatPasteboard.content(of: pasteboard) != .other
    }

    // MARK: Paste

    override func paste(_ sender: Any?) {
        if !hasMarkedText(), field?.take(pastePasteboard) == true { return }
        super.paste(sender)
    }

    /// A field for plain text turns Paste off for a picture.
    private func isPasteOfFiles(_ action: Selector?) -> Bool {
        action == #selector(paste(_:)) && !hasMarkedText() && hasFiles(pastePasteboard)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        isPasteOfFiles(item.action) || super.validateUserInterfaceItem(item)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        isPasteOfFiles(menuItem.action) || super.validateMenuItem(menuItem)
    }

    // MARK: Drop

    // The editor is the deepest view that takes a file, so the drop target of
    // the composer does not get a file that is over it.

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard hasFiles(sender.draggingPasteboard) else { return super.draggingEntered(sender) }
        field?.setDropTarget(true)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        hasFiles(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        field?.setDropTarget(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        hasFiles(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        field?.setDropTarget(false)
        guard hasFiles(sender.draggingPasteboard) else {
            return super.performDragOperation(sender)
        }
        return field?.take(sender.draggingPasteboard) ?? false
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if let sender, hasFiles(sender.draggingPasteboard) { return }
        super.concludeDragOperation(sender)
    }
}
