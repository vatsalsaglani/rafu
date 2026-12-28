import AppKit
import Observation
import SwiftUI

// MARK: Model

/// Small, observable metadata about one note. The note's text never lives here:
/// `NSTextStorage` in `CanvasNoteBuffer` owns it, and this model only holds the
/// mode, a task count, a derived title, and a short excerpt (review 7.8).
///
/// For the card header (W6a): `isEditing`, `progressText` ("3/5", nil when the
/// note has no tasks), `derivedTitle` (first heading), `beginEditing()`,
/// `endEditing()`, and `toggleEditing()`. Get the model with
/// `WorkspaceSession.canvasNoteModel(boardID:card:)`.
@Observable
final class CanvasNoteModel {
    enum Mode: Equatable { case read, edit }

    /// Where Edit mode was left, so Read mode can scroll the same block into
    /// place: the caret's source line and its vertical position in the visible
    /// area as a fraction (0 top, 1 bottom).
    struct ExitAnchor: Equatable {
        let line: Int
        let fraction: CGFloat
    }

    private(set) var mode: Mode = .read
    private(set) var tasksDone = 0
    private(set) var tasksTotal = 0
    /// Text of the first heading, if the note has one.
    private(set) var derivedTitle: String?
    private(set) var isEmpty = true
    /// The emoji at the start of the title.
    private(set) var titleIcon: String?
    /// First paragraph, plain text, at most 240 characters.
    private(set) var excerpt: String?
    /// Bumped each time Read mode must rebuild its rendering from the buffer.
    private(set) var readRevision: UInt64 = 0
    private(set) var exitAnchor: ExitAnchor?

    @ObservationIgnored weak var buffer: CanvasNoteBuffer?
    /// Current board scale. Set by `CanvasNoteCard`.
    @ObservationIgnored var scale: () -> Double = { 1 }
    /// Zooms the board to this card so Edit mode is allowed. Set by `CanvasNoteCard`.
    @ObservationIgnored var zoomToCard: () -> Void = {}
    /// Focuses this card on the board. Set by `CanvasNoteCard`.
    @ObservationIgnored var focusCard: () -> Void = {}
    @ObservationIgnored private var summaryTask: Task<Void, Never>?

    var isEditing: Bool { mode == .edit }

    /// "3/5" for the header, nil when the note has no task items.
    var progressText: String? { tasksTotal > 0 ? "\(tasksDone)/\(tasksTotal)" : nil }

    /// Enters Edit mode. Below 50% zoom it first asks the board to zoom to the
    /// card; it returns false when editing is still not allowed afterwards.
    /// `line` puts the caret on that source line; `anchorOffset` is the visible
    /// vertical position, in points from the top of the note body, to keep it at.
    @discardableResult
    func beginEditing(atLine line: Int? = nil, anchorOffset: CGFloat? = nil) -> Bool {
        if mode == .edit { return true }
        if !CanvasNoteZoom.canEdit(atScale: scale()) {
            zoomToCard()
            guard CanvasNoteZoom.canEdit(atScale: scale()) else { return false }
        }
        focusCard()
        if let line { buffer?.placeCaret(atLine: line) }
        mode = .edit
        buffer?.setKeyHandling(true)
        Task { [weak self] in
            await Task.yield()
            self?.buffer?.revealCaret(atViewportOffset: anchorOffset)
        }
        return true
    }

    /// Leaves Edit mode and rebuilds the rendered view.
    func endEditing() {
        guard mode == .edit else { return }
        exitAnchor = buffer?.exitAnchor()
        buffer?.setKeyHandling(false)
        buffer?.tools.closeAll()
        mode = .read
        readRevision &+= 1
        refreshSummary()
    }

    func consumeExitAnchor() { exitAnchor = nil }

    func toggleEditing() {
        if isEditing { endEditing() } else { beginEditing() }
    }

    /// Applies a Format command to the selection. Only meaningful in Edit mode.
    func perform(_ command: CanvasNoteFormatCommand) {
        guard isEditing else { return }
        buffer?.perform(command)
    }

    /// Asks Read mode to rebuild after the text changed behind its back.
    func invalidateReadView() {
        readRevision &+= 1
        refreshSummary()
    }

    func refreshSummary() {
        guard let buffer else { return }
        refreshIsEmpty()
        refreshTitleIcon()
        let summary = CanvasNoteMarkdown.summary(of: buffer.textView.string)
        if tasksDone != summary.tasksDone { tasksDone = summary.tasksDone }
        if tasksTotal != summary.tasksTotal { tasksTotal = summary.tasksTotal }
        if derivedTitle != summary.title { derivedTitle = summary.title }
        let short = summary.excerpt.map { String($0.prefix(240)) }
        if excerpt != short { excerpt = short }
    }

    func refreshTitleIcon() {
        let found = buffer.flatMap { CanvasNoteTitleIcon.find(inNote: $0.textView.string) }
        if titleIcon != found { titleIcon = found }
    }

    func refreshIsEmpty() {
        let empty = buffer?.isEmpty ?? true
        if isEmpty != empty { isEmpty = empty }
    }

    /// Typing path: summary work waits for a pause.
    func scheduleSummaryRefresh() {
        summaryTask?.cancel()
        summaryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.refreshSummary()
        }
    }
}

extension WorkspaceSession {
    /// The model for a note card, or nil for any other card.
    func canvasNoteModel(boardID: CanvasID, card: CanvasCard) -> CanvasNoteModel? {
        canvasResources[boardID]?.note(for: card)?.model
    }
}

// MARK: Edit style

/// Colours and sizes for Edit mode. Equatable so a theme or size change is the
/// only thing that restyles the whole note.
struct CanvasNoteEditStyle: Equatable {
    var layout: CanvasNoteLayout
    var text: NSColor
    var secondary: NSColor
    var muted: NSColor
    var info: NSColor
    var chip: NSColor
    var highlight: NSColor
    var callouts: [CanvasNoteCallout: NSColor]
    var accent: NSColor
    var onAccent: NSColor
    var violet: NSColor
    var border: NSColor
    var borderStrong: NSColor
    var elevated: NSColor
    var background: NSColor

    init(palette: RafuThemePalette, layout: CanvasNoteLayout) {
        self.layout = layout
        text = NSColor(palette.textPrimary)
        secondary = NSColor(palette.textSecondary)
        muted = NSColor(palette.textMuted)
        chip = NSColor(palette.chipBackground)
        accent = NSColor(palette.accent)
        onAccent = NSColor(palette.onAccent)
        violet = NSColor(palette.violet)
        border = NSColor(palette.borderSubtle)
        borderStrong = NSColor(palette.borderStrong)
        elevated = NSColor(palette.elevatedBackground)
        background = NSColor(palette.editorBackground)
        let colors = CanvasNoteColors(palette: palette)
        info = NSColor(colors.link)
        highlight = NSColor(colors.highlight)
        callouts = Dictionary(
            uniqueKeysWithValues: CanvasNoteCallout.allCases.map {
                ($0, NSColor(colors.callout($0)))
            })
    }

    init(palette: RafuThemePalette, baseSize: CGFloat) {
        var layout = CanvasNoteLayout(.panel)
        layout.body = baseSize
        self.init(palette: palette, layout: layout)
    }

    var baseSize: CGFloat { layout.body }
    var baseFont: NSFont { layout.font() }

    /// `hanging` is the width of a list marker: wrapped lines start below the
    /// text of the item.
    func paragraph(
        _ font: NSFont, height: CGFloat? = nil, before: CGFloat = 0, hanging: CGFloat = 0
    ) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = CanvasNoteLayout.extraLine(font, height: height ?? layout.lineHeight)
        style.paragraphSpacing = 2
        style.paragraphSpacingBefore = before
        style.headIndent = hanging
        return style
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: baseFont, .foregroundColor: text, .paragraphStyle: paragraph(baseFont),
            .backgroundColor: NSColor.clear,
        ]
    }

    func attributes(for style: CanvasNoteSyntax.Style, isTitle: Bool = false)
        -> [NSAttributedString.Key: Any]
    {
        switch style {
        case .heading(let level):
            let font = layout.headingFont(level, isTitle: isTitle)
            return [
                .font: font,
                .paragraphStyle: paragraph(
                    font, height: layout.headingLineHeight(level, isTitle: isTitle),
                    before: isTitle ? 0 : layout.space(above: level)),
            ]
        case .marker:
            return [.foregroundColor: muted]
        case .listMarker:
            return [.foregroundColor: secondary]
        case .strong:
            return [.font: layout.font(isBold: true)]
        case .emphasis:
            return [.font: layout.font(isItalic: true)]
        case .strikethrough:
            return [.strikethroughStyle: NSUnderlineStyle.single.rawValue]
        case .doneTask:
            return [
                .foregroundColor: muted,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            ]
        case .highlight:
            return [.backgroundColor: highlight]
        case .code:
            return [.font: layout.mono(), .backgroundColor: chip]
        case .fencedCode:
            return [.font: layout.mono(0.88)]
        case .table:
            return [.font: layout.mono(0.84), .foregroundColor: secondary]
        case .link:
            return [.foregroundColor: info]
        case .quote:
            return [
                .foregroundColor: secondary, .font: layout.font(isItalic: true, isSerif: true),
            ]
        case .calloutLabel(let kind):
            return [
                .foregroundColor: callouts[kind] ?? info, .font: layout.mono(0.86),
            ]
        }
    }
}

// MARK: Buffer

/// Live note text belongs to TextKit, never to observable SwiftUI state.
final class CanvasNoteBuffer: NSObject, NSTextViewDelegate {
    /// One for each time that the note is in memory.
    let id = UUID()
    /// The note leaves memory with its Undo steps: its id and its last text.
    var closed: ((UUID, String) -> Void)?
    /// The pictures of the text, for both modes.
    let pictures = CanvasNotePictureImages()
    /// What agents changed, and what waits for the user.
    var agentChanges: CanvasNoteAgentChanges {
        if let madeChanges { return madeChanges }
        let made = CanvasNoteAgentChanges(buffer: self)
        madeChanges = made
        return made
    }
    /// `deinit` must not make it.
    private var madeChanges: CanvasNoteAgentChanges?
    /// Where Read mode drew its rows, for a drop.
    let rowFrames = CanvasNoteRowFrames()
    /// The drawing of Edit mode. It never changes the text.
    private(set) var live: CanvasNoteLiveDrawing?
    /// Set before `apply(style:)`.
    var hidesSigns = false
    private var compositionWaits: [CheckedContinuation<Void, Never>] = []
    let scrollView = NSScrollView()
    let textView = CanvasNoteTextView(usingTextLayoutManager: true)
    let model = CanvasNoteModel()
    private(set) lazy var tools = CanvasNoteTools(buffer: self)
    private let undoOwner = UndoManager()
    var edited: (() -> Void)?
    private(set) var revision: UInt64 = 0
    private var revisionBeforeUndo: UInt64?
    private var textBeforeUndo = ""
    private var style: CanvasNoteEditStyle?
    private var pendingEdit: NSRange?
    private var fenceSignature: [Int] = []
    private var keyMonitor: Any?
    /// The text that the user types now; nil for a command, undo or an agent.
    private var typedText: String?
    private var isReplacing = false

    init(snapshot: String) {
        super.init()
        textView.string = snapshot
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.fitContainer()
        textView.font = .systemFont(ofSize: 13)
        textView.delegate = self
        // `NSTextView` registers AppKit's default drag-destination types,
        // including file URLs — the same "deepest registered NSView wins"
        // rule documented on `RafuTextView`. A note card's text view sits
        // deeper in the view hierarchy than `CanvasScrollBridge.Host` (which
        // spans the whole board), so without this it would silently steal a
        // Files-tree/Finder/tab/Agent-History drag dropped over a note's
        // body instead of letting the board handle it. Notes have no
        // drag-to-insert-a-file feature, so unregistering is the simpler fix
        // over forwarding (see the `RafuTextView` pattern); the cost is
        // losing the ability to drag-reposition SELECTED text within the
        // note body, which is a minor convenience, not a feature this app
        // otherwise relies on.
        textView.unregisterDraggedTypes()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        textView.tools = tools
        pictures.changed = { [weak self] in self?.live?.drawPicturesAgain() }
        rememberPictures()
        watchUndo()
        model.buffer = self
        model.refreshSummary()
    }

    func snapshot() throws -> String {
        let value = textView.string
        guard value.utf8.count <= CanvasLimits.noteBytes else { throw CanvasError.invalidDocument }
        return value
    }

    func textView(
        _ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
        replacementString: String?
    ) -> Bool {
        guard let replacementString, let range = Range(affectedCharRange, in: textView.string)
        else { return true }
        let proposed = textView.string.replacingCharacters(in: range, with: replacementString)
        guard proposed.utf8.count <= CanvasLimits.noteBytes else {
            NSSound.beep()
            return false
        }
        let touched = NSRange(
            location: affectedCharRange.location, length: replacementString.utf16.count)
        pendingEdit = pendingEdit.map { NSUnionRange($0, touched) } ?? touched
        if replacementString.contains(CanvasNotePictureFiles.folder) { hasNewPicture = true }
        let isTyping = !isReplacing && !undoOwner.isUndoing && !undoOwner.isRedoing
        typedText = isTyping ? replacementString : nil
        return true
    }

    func textDidChange(_ notification: Notification) {
        textChanged(isUndo: undoOwner.isUndoing)
    }

    /// `NSTextView` with TextKit 2 does not tell its delegate about Undo and
    /// Redo, so the undo manager does.
    private func watchUndo() {
        let center = NotificationCenter.default
        for name in [Notification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange] {
            center.addObserver(
                self, selector: #selector(undoStarts), name: name, object: undoOwner)
        }
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            center.addObserver(self, selector: #selector(undoEnds), name: name, object: undoOwner)
        }
    }

    @objc private func undoStarts() {
        revisionBeforeUndo = revision
        textBeforeUndo = textView.string
    }

    @objc private func undoEnds(_ notification: Notification) {
        // A step can also hold only the cover or the symbol of the card.
        guard revisionBeforeUndo == revision, textBeforeUndo != textView.string else { return }
        let length = (textView.string as NSString).length
        pendingEdit = NSRange(location: 0, length: length)
        if textView.string.contains(CanvasNotePictureFiles.folder) { hasNewPicture = true }
        textChanged(isUndo: notification.name == .NSUndoManagerDidUndoChange)
        model.refreshTitleIcon()
    }

    /// The card changed, not the text. Undo in the note takes it back too, in
    /// one step with a text change of the same action.
    func rememberCardChange(_ name: String, undo: @escaping @MainActor () -> Void) {
        textView.breakUndoCoalescing()
        undoOwner.registerUndo(withTarget: self) { _ in undo() }
        undoOwner.setActionName(name)
    }

    private func textChanged(isUndo: Bool) {
        revision &+= 1
        restyleAfterEdit()
        live?.textDidChange()
        if hasNewPicture { rememberPictures() }
        madeChanges?.textChanged(isUndo: isUndo)
        model.refreshIsEmpty()
        model.scheduleSummaryRefresh()
        tools.textChanged()
        if let typedText, model.isEditing { tools.typed(typedText) }
        typedText = nil
        edited?()
        endCompositionWaits()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        live?.refresh()
        tools.selectionChanged()
        endCompositionWaits()
    }

    /// Return in an empty frame chooses its picture. The Down key at the end of
    /// the note starts a line below the frame.
    private func runFrameKey(_ selector: Selector) -> Bool {
        let caret = textView.selectedRange()
        guard caret.length == 0, let frame = live?.emptyFrame(at: caret.location) else {
            return false
        }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            tools.fillFrame(at: frame.location)
            return true
        case #selector(NSResponder.moveDown(_:)):
            let end = (textView.string as NSString).length
            guard NSMaxRange(frame) == end, !textView.string.hasSuffix("\n") else { return false }
            return replace(
                NSRange(location: end, length: 0), with: "\n",
                selecting: NSRange(location: end + 1, length: 0), actionName: "Typing")
        default: return false
        }
    }

    // MARK: Links to agents and cards

    /// Backspace takes away a whole link, as one step.
    private func deleteMention(_ selector: Selector) -> Bool {
        let caret = textView.selectedRange()
        let isBack =
            selector == #selector(NSResponder.deleteBackward(_:))
            || selector == #selector(NSResponder.deleteWordBackward(_:))
        let isForward =
            selector == #selector(NSResponder.deleteForward(_:))
            || selector == #selector(NSResponder.deleteWordForward(_:))
        guard isBack || isForward, caret.length == 0,
            let mention = live?.mentions(near: caret.location).first(where: {
                (isBack ? NSMaxRange($0.range) : $0.range.location) == caret.location
            })
        else { return false }
        return replace(
            mention.range, with: "",
            selecting: NSRange(location: mention.range.location, length: 0),
            actionName: "Delete Link")
    }

    /// The caret passes a link as one character.
    func textView(
        _ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
        toCharacterRange new: NSRange
    ) -> NSRange {
        guard let live, !isReplacing, !textView.hasMarkedText() else { return new }
        let isPointer = NSEvent.pressedMouseButtons != 0
        func place(_ offset: Int, from old: Int) -> Int {
            guard
                let range = live.mentions(near: offset).first(where: {
                    $0.range.location < offset && offset < NSMaxRange($0.range)
                })?.range
            else { return offset }
            // The pill is one character at the start; each hidden character
            // is at its right edge.
            return !isPointer && old >= NSMaxRange(range) ? range.location : NSMaxRange(range)
        }
        let start = place(new.location, from: old.location)
        guard new.length > 0 else { return NSRange(location: start, length: 0) }
        let end = place(NSMaxRange(new), from: NSMaxRange(old))
        // A selection with the pointer that starts in a link takes all of it.
        let isInside = start > new.location && isPointer
        let first =
            isInside
            ? live.mentions(near: new.location).last { $0.range.location < start }?.range.location
                ?? start : start
        return NSRange(location: min(first, end), length: abs(end - first))
    }

    /// Waits until the input method gives its text to the note.
    func compositionEnds() async {
        guard textView.hasMarkedText() else { return }
        await withCheckedContinuation { compositionWaits.append($0) }
    }

    private func endCompositionWaits() {
        guard !compositionWaits.isEmpty, !textView.hasMarkedText() else { return }
        let waits = compositionWaits
        compositionWaits = []
        for wait in waits { wait.resume() }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard model.isEditing, !textView.hasMarkedText() else { return false }
        if deleteMention(selector) || runFrameKey(selector) { return true }
        // Return in a list starts the next item. Without a list it is a line.
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        return apply(
            CanvasNoteBlockEdits.newline(
                in: textView.string, selection: textView.selectedRange()), actionName: "Typing",
            beeps: false)
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undoOwner }

    // MARK: Programmatic edits

    /// Replaces text through the text view so the edit is one undo step, runs
    /// the size limit, and reaches the save path like typing does.
    @discardableResult
    func replace(
        _ range: NSRange, with string: String, selecting selection: NSRange? = nil,
        actionName: String? = nil
    ) -> Bool {
        // A card that is not focused keeps its text view non-editable for the
        // user, but Read mode still toggles tasks through it.
        let wasEditable = textView.isEditable
        textView.isEditable = true
        defer { textView.isEditable = wasEditable }
        isReplacing = true
        defer { isReplacing = false }
        textView.breakUndoCoalescing()
        guard NSMaxRange(range) <= (textView.string as NSString).length,
            textView.shouldChangeText(in: range, replacementString: string)
        else { return false }
        textView.textStorage?.replaceCharacters(in: range, with: string)
        if let selection { textView.setSelectedRange(selection) }
        textView.didChangeText()
        if let actionName { undoOwner.setActionName(actionName) }
        return true
    }

    /// Applies the result of a text command as one undo step. A command that
    /// does not fit here (nil) gives a sound.
    @discardableResult
    func apply(_ result: CanvasNoteFormatResult?, actionName: String, beeps: Bool = true) -> Bool {
        guard let result, !textView.hasMarkedText() else {
            if beeps { NSSound.beep() }
            return false
        }
        guard result.range.length > 0 || !result.replacement.isEmpty else {
            textView.setSelectedRange(result.selection)
            return true
        }
        return replace(
            result.range, with: result.replacement, selecting: result.selection,
            actionName: actionName)
    }

    /// Waits until the Undo step of the last key ends. AppKit ends it with the
    /// turn of the run loop, and aborts when another caller ends it.
    func undoStepEnds() async {
        for _ in 0..<100 where undoOwner.groupingLevel > 0 {
            await withCheckedContinuation { turn in
                RunLoop.main.perform(inModes: [.common]) { turn.resume() }
            }
        }
    }

    /// Runs `body` as an Undo step of its own. After a key in the same turn of
    /// the run loop (see `undoStepEnds`) it joins the step of that key.
    func asOneStep(_ body: () -> Bool) -> Bool {
        textView.breakUndoCoalescing()
        guard undoOwner.groupingLevel == 0 else { return body() }
        undoOwner.groupsByEvent = false
        undoOwner.beginUndoGrouping()
        defer {
            textView.breakUndoCoalescing()
            undoOwner.endUndoGrouping()
            undoOwner.groupsByEvent = true
        }
        return body()
    }

    // MARK: Pictures

    private var hasNewPicture = false

    private func rememberPictures() {
        hasNewPicture = false
        CanvasNotePictureFiles.shared.noteHas(
            CanvasNotePictureEdits.paths(
                in: textView.string, folder: CanvasNotePictureFiles.folder), note: id)
    }

    /// One Undo step for all of them. False: the note would be too large.
    func insert(_ pictures: [CanvasNotePicture], at place: CanvasNotePictureEdits.Place) -> Bool {
        let made = apply(
            CanvasNotePictureEdits.insert(pictures, at: place, in: textView.string),
            actionName: pictures.count == 1 ? "Insert Image" : "Insert Images", beeps: false)
        if made {
            self.pictures.fresh = Set(pictures.map(\.path))
            if !model.isEditing { model.invalidateReadView() }
        }
        return made
    }

    /// The offset between two blocks that is nearest to a point on the screen.
    /// Nil when the note is not on the screen.
    func dropOffset(at screenPoint: NSPoint) -> Int? { dropPlace(at: screenPoint)?.offset }

    /// Shows where the picture lands. Nil hides the line.
    func showDropLine(at screenPoint: NSPoint?) {
        let y = screenPoint.flatMap { dropPlace(at: $0)?.y }
        tools.showDropLine(model.isEditing ? y : nil)
        let line = model.isEditing ? nil : y
        if rowFrames.dropLine != line { rowFrames.dropLine = line }
    }

    private func dropPlace(at screenPoint: NSPoint) -> (offset: Int, y: CGFloat)? {
        let outline = CanvasNoteOutline(textView.string)
        let family = outline.blocks.indices.filter { outline.blocks[$0].parent == nil }
        let frames: [CGRect?]
        let y: CGFloat
        if model.isEditing, let window = textView.window {
            y = textView.convert(window.convertPoint(fromScreen: screenPoint), from: nil).y
            frames = family.map { textView.frame(of: outline.blocks[$0].range) }
        } else if let anchor = rowFrames.anchor, let window = anchor.window {
            y = anchor.convert(window.convertPoint(fromScreen: screenPoint), from: nil).y
            frames = family.map { rowFrames.rows[$0] }
        } else {
            return nil
        }
        // Rows out of view have no frame.
        let shown = family.indices.filter { frames[$0] != nil }
        guard let first = shown.first, let last = shown.last else { return nil }
        let gap =
            first
            + CanvasNoteDrop.gap(
                at: y,
                frames: shown.map {
                    let frame = frames[$0] ?? .zero
                    return frame.minY...max(frame.minY, frame.maxY)
                })
        if gap <= last {
            return (outline.blocks[family[gap]].range.location, frames[gap]?.minY ?? 0)
        }
        return (NSMaxRange(outline.blocks[family[last]].range), frames[last]?.maxY ?? 0)
    }

    /// Starts an empty note with a block.
    func start(_ kind: CanvasNoteBlockKind) {
        guard isEmpty else { return }
        let made = CanvasNoteBlockEdits.new(kind)
        let all = NSRange(location: 0, length: (textView.string as NSString).length)
        replace(
            all, with: made.text,
            selecting: NSRange(location: made.caret, length: made.selected),
            actionName: "Insert Block")
    }

    /// Changes the task whose box holds the character at `offset`. A box that
    /// is not there any more changes nothing.
    @discardableResult
    func toggleCheck(at offset: Int) -> Bool {
        let block = CanvasNoteOutline(textView.string).blocks.first { $0.checkOffset == offset }
        guard case .task(let isDone)? = block?.kind else { return false }
        return replace(
            NSRange(location: offset, length: 1), with: isDone ? " " : "x",
            actionName: "Toggle Task")
    }

    /// Flips the `index`th task marker in the source (Read mode checkbox).
    @discardableResult
    func toggleTask(at index: Int) -> Bool {
        guard let edit = CanvasNoteMarkdown.toggledTask(in: textView.string, at: index)
        else { return false }
        return replace(edit.range, with: edit.replacement, actionName: "Toggle Task")
    }

    func perform(_ command: CanvasNoteFormatCommand) {
        apply(
            CanvasNoteFormatting.apply(
                command, to: textView.string, selection: textView.selectedRange()),
            actionName: command.title)
    }

    /// Typing on an empty selected note starts the note with that text.
    func insertInitialText(_ text: String) {
        replace(
            NSRange(location: 0, length: 0), with: text,
            selecting: NSRange(location: text.utf16.count, length: 0))
        tools.typed(text)
    }

    var isEmpty: Bool { textView.string.allSatisfy(\.isWhitespace) }

    var markdown: String { textView.string }

    var canUndo: Bool { undoOwner.canUndo }
    var canRedo: Bool { undoOwner.canRedo }

    func undo() { if undoOwner.canUndo { undoOwner.undo() } }
    func redo() { if undoOwner.canRedo { undoOwner.redo() } }

    // MARK: Caret and scroll

    func placeCaret(atLine line: Int) {
        let offset = CanvasNoteMarkdown.offset(ofLine: line, in: textView.string)
        textView.setSelectedRange(NSRange(location: offset, length: 0))
    }

    /// Source line of the caret and where it sits in the visible area.
    func exitAnchor() -> CanvasNoteModel.ExitAnchor {
        let caret = textView.selectedRange().location
        let line = CanvasNoteMarkdown.line(containing: caret, in: textView.string)
        var fraction: CGFloat = 0
        if let local = caretRectInTextView() {
            let clip = scrollView.contentView.bounds
            if clip.height > 0 {
                fraction = min(1, max(0, (local.minY - clip.origin.y) / clip.height))
            }
        }
        return CanvasNoteModel.ExitAnchor(line: line, fraction: fraction)
    }

    private func caretRectInTextView() -> CGRect? {
        guard let window = textView.window else { return nil }
        var actual = NSRange()
        let caret = NSRange(location: textView.selectedRange().location, length: 0)
        let screenRect = textView.firstRect(forCharacterRange: caret, actualRange: &actual)
        return textView.convert(window.convertFromScreen(screenRect), from: nil)
    }

    /// Scrolls so the caret line sits `offset` points below the top of the
    /// visible area, or just keeps the caret visible when `offset` is nil.
    func revealCaret(atViewportOffset offset: CGFloat?) {
        let selection = textView.selectedRange()
        guard let offset, let local = caretRectInTextView() else {
            textView.scrollRangeToVisible(selection)
            return
        }
        let clip = scrollView.contentView
        let maximum = max(0, textView.frame.height - clip.bounds.height)
        let target = min(maximum, max(0, local.minY - offset))
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    private typealias TopParagraph = (start: any NSTextLocation, hiddenPart: CGFloat)

    private func topParagraph() -> TopParagraph? {
        let top = scrollView.contentView.bounds.minY - textView.textContainerOrigin.y
        guard top > 0,
            let fragment = textView.textLayoutManager?.textLayoutFragment(
                for: CGPoint(x: 0, y: top))
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        let hidden = frame.height > 0 ? min(max((top - frame.minY) / frame.height, 0), 1) : 0
        return (fragment.rangeInElement.location, hidden)
    }

    /// Lays out the whole note one time: it has 64 KiB at most.
    private func scroll(to top: TopParagraph) {
        guard let layout = textView.textLayoutManager else { return }
        layout.ensureLayout(for: layout.documentRange)
        guard let frame = layout.textLayoutFragment(for: top.start)?.layoutFragmentFrame
        else { return }
        // `sizeToFit` takes an estimated height, which can be too small for
        // the place. The viewport layout takes the height of the lines.
        textView.sizeToFit()
        layout.textViewportLayoutController.layoutViewport()
        let clip = scrollView.contentView
        let y = frame.minY + top.hiddenPart * frame.height + textView.textContainerOrigin.y
        let last = max(0, textView.frame.height - clip.bounds.height)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: min(y, last)))
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Styling

    func apply(style newStyle: CanvasNoteEditStyle) {
        // A new text size, and signs that hide or show, keep the paragraph at
        // the top. The selection and the undo steps stay, because only
        // attributes change.
        let isSameHeight =
            style.map(\.baseSize) == newStyle.baseSize
            && (live?.hidesSigns ?? hidesSigns) == hidesSigns
        let top = isSameHeight ? nil : topParagraph()
        restyle(newStyle)
        draw(newStyle)
        if let top { scroll(to: top) }
    }

    private func restyle(_ newStyle: CanvasNoteEditStyle) {
        guard newStyle != style else { return }
        style = newStyle
        textView.noteLayout = newStyle.layout
        textView.font = newStyle.baseFont
        textView.textColor = newStyle.text
        textView.typingAttributes = newStyle.baseAttributes
        fenceSignature = CanvasNoteSyntax.fenceSignature(of: textView.string)
        restyle(range: nil)
    }

    /// Makes or changes the drawing. The styles of the text come first.
    private func draw(_ style: CanvasNoteEditStyle) {
        if let live {
            live.update(style: style, hidesSigns: hidesSigns)
        } else {
            let made = CanvasNoteLiveDrawing(
                textView: textView, style: style, hidesSigns: hidesSigns)
            made.node = { [weak self] in self?.tools.node($0) ?? .card }
            made.picture = { [weak self] in self?.pictures.image(for: $0, isNeeded: true) }
            live = made
            textView.live = made
        }
    }

    private func restyleAfterEdit() {
        defer { pendingEdit = nil }
        guard style != nil, !textView.hasMarkedText() else { return }
        let signature = CanvasNoteSyntax.fenceSignature(of: textView.string)
        if signature != fenceSignature {
            fenceSignature = signature
            restyle(range: nil)
        } else {
            restyle(range: pendingEdit ?? textView.selectedRange())
        }
    }

    private func restyle(range: NSRange?) {
        guard let style, let storage = textView.textStorage else { return }
        let length = storage.length
        var clipped = range
        if let range {
            let location = min(range.location, length)
            clipped = NSRange(location: location, length: min(range.length, length - location))
        }
        let result = CanvasNoteSyntax.runs(in: storage.string, restrictedTo: clipped)
        guard NSMaxRange(result.covered) <= length else { return }
        storage.beginEditing()
        storage.setAttributes(style.baseAttributes, range: result.covered)
        for run in result.runs where NSMaxRange(run.range) <= length {
            add(run, style, to: storage)
        }
        storage.endEditing()
        textView.typingAttributes = style.baseAttributes
    }

    private func add(
        _ run: CanvasNoteSyntax.Run, _ style: CanvasNoteEditStyle, to storage: NSTextStorage
    ) {
        let text = storage.string as NSString
        let isTitle =
            run.style == .heading(1)
            && text.substring(to: run.range.location).allSatisfy(\.isWhitespace)
        var attributes = style.attributes(for: run.style, isTitle: isTitle)
        if case .heading(let level) = run.style, level > 1 || !isTitle,
            isBelowBlankLine(run.range.location, text)
        {
            // The blank line is space enough.
            let font = style.layout.headingFont(level, isTitle: false)
            attributes[.paragraphStyle] = style.paragraph(
                font, height: style.layout.headingLineHeight(level, isTitle: false))
        }
        if run.style == .marker, text.character(at: run.range.location) == 35 {
            attributes[.font] = style.layout.mono(0.86)
        }
        storage.addAttributes(attributes, range: run.range)
        if run.style == .listMarker {
            let width = storage.attributedSubstring(from: run.range).size().width
            storage.addAttribute(
                .paragraphStyle, value: style.paragraph(style.baseFont, hanging: width),
                range: run.range)
        }
    }

    private func isBelowBlankLine(_ start: Int, _ text: NSString) -> Bool {
        guard start > 1 else { return true }
        let above = text.lineRange(for: NSRange(location: start - 1, length: 0))
        return text.substring(with: above).allSatisfy(\.isWhitespace)
    }

    // MARK: Keyboard

    /// While a note is in Edit mode its formatting shortcuts run before the main
    /// menu sees the key, because ⌘B (Toggle Sidebar) and ⇧⌘L (Select All
    /// Occurrences) already belong to the workbench menus.
    func setKeyHandling(_ enabled: Bool) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        guard enabled else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, model.isEditing, let window = textView.window,
                event.window === window, window.firstResponder === textView,
                !textView.hasMarkedText()
            else { return event }
            return handle(event) ? nil : event
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let option = flags.contains(.option)
        let control = flags.contains(.control)
        if tools.handleKey(
            event.keyCode, hasModifiers: command || shift || option || control)
        {
            return true
        }
        if let step = CanvasNoteShortcuts.move(
            keyCode: event.keyCode, command: command, shift: shift, option: option,
            control: control)
        {
            tools.moveSelection(step)
            return true
        }
        if CanvasNoteShortcuts.exitsEditing(
            keyCode: event.keyCode, command: command, shift: shift, option: option,
            control: control)
        {
            model.endEditing()
            return true
        }
        if let action = CanvasNoteShortcuts.command(
            keyCode: event.keyCode, command: command, shift: shift, option: option,
            control: control)
        {
            perform(action)
            return true
        }
        return false
    }

    isolated deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        NotificationCenter.default.removeObserver(self)
        textView.delegate = nil
        undoOwner.removeAllActions()
        for wait in compositionWaits { wait.resume() }
        madeChanges?.closeAll()
        closed?(id, textView.string)
    }
}

// MARK: Edit view

struct CanvasNoteEditor: NSViewRepresentable {
    @Environment(\.rafuTheme) private var theme
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let presentationID: UUID?
    let isCurrentPresentation: Bool
    let layout: CanvasNoteLayout
    let header: CanvasNoteHeaderLook
    let headerActions: CanvasNoteHeaderActions

    func makeNSView(context: Context) -> NativeContentMount { NativeContentMount() }
    func updateNSView(_ view: NativeContentMount, context: Context) {
        guard isCurrentPresentation, let resources = session.canvasResources[board.id],
            resources.board === board, resources.canPresent(owner: presentationID),
            let buffer = resources.note(for: card)
        else {
            view.detach()
            return
        }
        view.mount(buffer.scrollView)
        buffer.tools.theme = theme
        buffer.hidesSigns = context.environment.canvasNoteLiveMarkdown
        buffer.textView.headerHeight = header.space
        buffer.apply(style: CanvasNoteEditStyle(palette: theme.palette, layout: layout))
        buffer.live?.hidesTitleIcon = header.hidesTitleEmoji
        buffer.textView.showHeader(
            header.space > 0
                ? AnyView(
                    CanvasNoteHeader(
                        look: header, layout: layout, actions: headerActions,
                        images: buffer.pictures
                    )
                    .rafuTheme(theme).rafuMotionScope())
                : nil)
        buffer.tools.showsFormatBar = context.environment.canvasNoteFormatBar
        // A note being edited is editor-like content: opaque, or clear over
        // the card's own fill when "Frost the editor and terminals" is on.
        let base = NSColor(
            context.environment.rafuWindowSurface.fill(
                theme.palette.editorBackground, .cardContent))
        // A clip view that draws a clear or translucent colour paints it
        // over an opaque grey base, so a non-opaque base draws nothing and
        // the card's own fill shows instead.
        let opaque = (base.usingColorSpace(.sRGB)?.alphaComponent ?? base.alphaComponent) >= 1
        if buffer.scrollView.drawsBackground != opaque {
            buffer.scrollView.drawsBackground = opaque
        }
        if buffer.textView.drawsBackground != opaque { buffer.textView.drawsBackground = opaque }
        if opaque {
            if buffer.textView.backgroundColor != base { buffer.textView.backgroundColor = base }
            if buffer.scrollView.backgroundColor != base {
                buffer.scrollView.backgroundColor = base
            }
        }
        buffer.textView.insertionPointColor = NSColor(theme.palette.accent)
        let active = board.contentIsActive && board.focusedCardID == card.id
        buffer.textView.isEditable = active
        buffer.textView.isSelectable = active
        let owner = presentationID
        let cardID = card.id
        view.onWindowAttached = { [weak board, weak resources, weak buffer, weak view] in
            guard let board, let buffer, let view, board.contentIsActive,
                board.focusedCardID == cardID,
                resources?.canPresent(owner: owner) == true,
                buffer.scrollView.superview === view
            else { return }
            view.window?.makeFirstResponder(buffer.textView)
        }
        if active, view.window?.firstResponder !== buffer.textView {
            view.onWindowAttached?()
        }
    }
    static func dismantleNSView(_ view: NativeContentMount, coordinator: ()) { view.detach() }
}
