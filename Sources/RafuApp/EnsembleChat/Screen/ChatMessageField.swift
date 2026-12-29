import AppKit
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
    /// False: the field does what it does by itself.
    let press: (Key) -> Bool
    /// Takes the files or the picture. False: the field pastes the text.
    let take: (ChatPasteboard.Item) -> Bool
    let focusChanged: (Bool) -> Void
    /// Files are over the field while the user writes in it.
    let dropChanged: (Bool) -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.chatFieldExit) private var exit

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
        field.setAccessibilityLabel("Message")
        field.stringValue = text
        handle.field = field
        return field
    }

    func updateNSView(_ field: ChatMessageTextField, context: Context) {
        context.coordinator.parent = self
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
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView field: ChatMessageTextField, context: Context
    ) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? max($0, 0) : 400 } ?? 400
        return CGSize(
            width: width, height: Self.height(of: text, width: width, size: sizes.reading))
    }

    private static let ruler: NSTextFieldCell = {
        let cell = NSTextFieldCell(textCell: "")
        cell.wraps = true
        cell.lineBreakMode = .byWordWrapping
        return cell
    }()

    static func height(
        of text: String, width: CGFloat, size: AppearanceReadingTextSize = .standard
    ) -> CGFloat {
        ruler.font = font(size)
        func height(_ text: String) -> CGFloat {
            ruler.stringValue = text
            // The cell keeps 2 pt at each side of its text, and SwiftUI makes the
            // field wider by that.
            let bounds = CGRect(x: 0, y: 0, width: max(width, 40) + 4, height: 100_000)
            return ruler.cellSize(forBounds: bounds).height.rounded(.up)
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
        private var isShowing = false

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
            parent.text = (field.currentEditor()?.string ?? field.stringValue)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.focusChanged(false)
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

    /// In a later turn, so that the field has the new text first. A field that
    /// has the keyboard keeps its selection.
    func focus() {
        Task { [weak self] in
            guard let field = self?.field, field.currentEditor() == nil,
                field.window?.makeFirstResponder(field) == true
            else { return }
            let end = (field.stringValue as NSString).length
            field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
        }
    }
}

final class ChatMessageTextField: NSTextField {
    fileprivate weak var coordinator: ChatMessageField.Coordinator?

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
        if isDone { coordinator?.parent.focusChanged(true) }
        return isDone
    }

    fileprivate func take(_ pasteboard: NSPasteboard) -> Bool {
        guard let item = ChatPasteboard.item(in: pasteboard) else { return false }
        return coordinator?.parent.take(item) ?? false
    }

    fileprivate func setDropTarget(_ isTarget: Bool) {
        coordinator?.parent.dropChanged(isTarget)
    }
}

private final class ChatMessageFieldCell: NSTextFieldCell {
    private var editor: ChatMessageEditor?

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        let editor = editor ?? ChatMessageEditor(frame: .zero)
        self.editor = editor
        editor.field = controlView as? ChatMessageTextField
        return editor
    }
}

/// The field editor. It has the settings of SwiftUI's own one, and it takes
/// files and pictures. All other pastes and drops go on as text.
final class ChatMessageEditor: NSTextView {
    fileprivate weak var field: ChatMessageTextField?
    /// A test sets its own, so that it does not touch the user's clipboard.
    var pastePasteboard = NSPasteboard.general

    override init(frame: NSRect) {
        super.init(frame: frame)
        setUp()
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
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
