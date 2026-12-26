import AppKit
import SwiftUI

/// TextKit 1 editor text view that draws Rafu's per-buffer decorations —
/// current-line highlight, indent guides, and matched-bracket boxes — in
/// `drawBackground(in:)`. Decorations never touch `NSTextStorage` attributes,
/// so the Neon syntax pipeline can re-apply storage attributes freely.
final class RafuTextView: NSTextView {
    enum CaretDirection {
        case above
        case below
    }

    /// Strong reference to the text storage. In a hand-built TextKit 1 stack
    /// NOTHING retains the storage (`NSLayoutManager.textStorage` is an
    /// `assign` reference and the view only retains its container), so the
    /// caller must own it or the stack reads through a dangling pointer and
    /// glyph drawing silently breaks.
    private var ownedTextStorage: NSTextStorage?

    /// Authoritative multi-caret state. AppKit is allowed to retain only the
    /// ranges it can represent; zero-length ranges it drops are rendered by
    /// `MultiCaretOverlayView` instead.
    private var caretRanges = [NSRange(location: 0, length: 0)]
    private var primaryCaretIndex = 0
    private var isSynchronizingNativeSelection = false
    private var multiCaretOverlay: MultiCaretOverlayView?
    private var isUpdatingMultiCaretOverlay = false
    private var isDrawingDecorations = false

    let viewportLayoutMetrics = EditorViewportLayoutMetrics()

    private(set) var isPerformingMultiCaretEdit = false

    var hasMultipleCarets: Bool { caretRanges.count > 1 }

    var currentCaretRanges: [NSRange] {
        hasMultipleCarets ? caretRanges : [super.selectedRange()]
    }

    var primaryCaretRange: NSRange {
        hasMultipleCarets ? caretRanges[primaryCaretIndex] : super.selectedRange()
    }

    var currentCaretModel: MultiCaretModel {
        MultiCaretModel(
            ranges: currentCaretRanges,
            primaryIndex: hasMultipleCarets ? primaryCaretIndex : 0,
            textLength: (string as NSString).length
        )
    }

    /// Builds the TextKit 1 stack explicitly (storage → layout manager →
    /// container) so the view is deterministically TextKit 1;
    /// `NSTextView(frame:)` may create a TextKit 2 view that silently falls
    /// back when `layoutManager` is touched.
    static func makeTextKit1() -> RafuTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(
            containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        let textView = RafuTextView(frame: .zero, textContainer: container)
        textView.ownedTextStorage = storage
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        // Rafu edits code, not prose: Writing Tools has no place on code
        // buffers, and disabling it also removes macOS 26's
        // `updateWritingToolsSelection` hook — which forces a synchronous
        // FULL-document `boundingRectForGlyphRange` layout pass on TextKit 1
        // — from firing on every selection change (a real 75s main-thread
        // hang on large files). `writingToolsBehavior` requires macOS 15.0+,
        // matching this package's deployment target, so no availability
        // guard is needed.
        textView.writingToolsBehavior = .none
        return textView
    }

    // MARK: - Finder file drag routing

    /// This view keeps AppKit's DEFAULT `acceptableDragTypes` (file/URL
    /// types included), so it is the deepest registered `NSView` under the
    /// pointer for a Finder file drag AND for a Files-navigator row drag
    /// (which carries both `.rafuEditorDrag` and a file URL) — the same
    /// "deepest registered destination wins" rule that requires
    /// `EditorDropForwardingScrollView` to register for `.rafuEditorDrag`
    /// separately. Finder usually also advertises a `public.utf8-plain-text`
    /// string representation of the dropped path(s), which would otherwise
    /// win as an ordinary text-view paste of the raw path. These overrides
    /// classify the drag first and forward anything that is NOT plain
    /// in-editor text — `.externalFiles` and `.internalPayload` alike — to
    /// the enclosing `EditorDropForwardingScrollView`, which already handles
    /// both kinds (`EditorDropForwardingScrollView.performDragOperation`).
    /// Only ordinary in-editor text selection drag falls through to `super`
    /// unchanged.
    private func draggingKind(_ sender: NSDraggingInfo) -> EditorDragKind {
        let identifiers = Set((sender.draggingPasteboard.types ?? []).map(\.rawValue))
        return EditorDragKind.classify(typeIdentifiers: identifiers)
    }

    /// Forwarding rule as a pure predicate, so `EditorDragClassificationTests`
    /// can cover it without a live `NSDraggingInfo`.
    nonisolated static func shouldForward(_ kind: EditorDragKind) -> Bool {
        kind != .text
    }

    private var forwardingScrollView: EditorDropForwardingScrollView? {
        enclosingScrollView as? EditorDropForwardingScrollView
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if acceptsMarkdownImageDrop(sender) {
            _ = super.draggingEntered(sender)
            return .copy
        }
        if Self.shouldForward(draggingKind(sender)), let forwardingScrollView {
            return forwardingScrollView.draggingEntered(sender)
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if acceptsMarkdownImageDrop(sender) {
            _ = super.draggingUpdated(sender)
            return .copy
        }
        if Self.shouldForward(draggingKind(sender)), let forwardingScrollView {
            return forwardingScrollView.draggingUpdated(sender)
        }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender, !acceptsMarkdownImageDrop(sender), Self.shouldForward(draggingKind(sender)),
            let forwardingScrollView
        {
            forwardingScrollView.draggingExited(sender)
            return
        }
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if acceptsMarkdownImageDrop(sender) { return true }
        if Self.shouldForward(draggingKind(sender)), let forwardingScrollView {
            return forwardingScrollView.prepareForDragOperation(sender)
        }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if acceptsMarkdownImageDrop(sender), let markdownImageAction {
            let point = convert(sender.draggingLocation, from: nil)
            let index = characterIndexForInsertion(at: point)
            markdownImageAction(
                Self.fileURLs(on: sender.draggingPasteboard).map { .fileURL($0) },
                NSRange(location: index, length: 0))
            return true
        }
        if Self.shouldForward(draggingKind(sender)), let forwardingScrollView {
            return forwardingScrollView.performDragOperation(sender)
        }
        return super.performDragOperation(sender)
    }

    // MARK: - Markdown image paste and drop

    /// Stores pasted or dropped images beside the Markdown document and
    /// inserts their references, replacing `range`. Wired by
    /// `CodeEditorView.Coordinator`; `nil` keeps every paste and drop as
    /// before.
    var markdownImageAction: (@MainActor ([MarkdownImageSource], NSRange) -> Void)?

    /// Whether this editor takes images now: a saved Markdown document in an
    /// editable view. Asked at paste and drop time, because a document can
    /// be saved or renamed after the editor is made.
    var markdownImageEligibility: (@MainActor () -> Bool)?

    var canAcceptMarkdownImages: Bool {
        isEditable && markdownImageAction != nil && (markdownImageEligibility?() ?? false)
    }

    /// Drop rule as a pure predicate for `EditorDragAndDropTests`: an
    /// `.externalFiles` drag goes into the Markdown text only when every
    /// URL is an image file and the editor accepts images. Anything else
    /// keeps the forwarding behavior (open the files as editors).
    nonisolated static func insertsMarkdownImageDrop(
        kind: EditorDragKind, fileURLs: [URL], canAcceptImages: Bool
    ) -> Bool {
        kind == .externalFiles
            && MarkdownImagePastePolicy.acceptsDrop(
                fileURLs: fileURLs, canAcceptImages: canAcceptImages)
    }

    private func acceptsMarkdownImageDrop(_ sender: NSDraggingInfo) -> Bool {
        let kind = draggingKind(sender)
        guard kind == .externalFiles, canAcceptMarkdownImages else { return false }
        return Self.insertsMarkdownImageDrop(
            kind: kind, fileURLs: Self.fileURLs(on: sender.draggingPasteboard),
            canAcceptImages: true)
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    /// The paste decision for the general pasteboard, or `.defaultPaste`
    /// when this editor does not take images. Reads the text only when the
    /// pasteboard also offers image data.
    private func markdownImagePasteDecision(
        _ pasteboard: NSPasteboard
    ) -> MarkdownImagePastePolicy.Decision {
        guard canAcceptMarkdownImages else { return .defaultPaste }
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        let offersImageData = !types.isDisjoint(
            with: MarkdownImagePastePolicy.imageDataTypeIdentifiers)
        let fileURLs =
            types.contains(NSPasteboard.PasteboardType.fileURL.rawValue)
            ? Self.fileURLs(on: pasteboard) : []
        guard offersImageData || !fileURLs.isEmpty else { return .defaultPaste }
        return MarkdownImagePastePolicy.decide(
            typeIdentifiers: types,
            fileURLs: fileURLs,
            plainText: fileURLs.isEmpty ? pasteboard.string(forType: .string) : nil,
            isMarkdown: true,
            hasDirectory: true
        )
    }

    /// Handles an image paste. Returns `false` when the paste is ordinary
    /// text and the caller must run the normal paste.
    private func pasteMarkdownImagesIfNeeded(from pasteboard: NSPasteboard) -> Bool {
        guard let markdownImageAction else { return false }
        switch markdownImagePasteDecision(pasteboard) {
        case .defaultPaste:
            return false
        case .copyFiles(let urls):
            markdownImageAction(urls.map { .fileURL($0) }, primaryCaretRange)
        case .insertImageData(let typeIdentifier):
            guard
                let data = pasteboard.data(
                    forType: NSPasteboard.PasteboardType(typeIdentifier))
            else { return false }
            markdownImageAction([.imageData(data)], primaryCaretRange)
        }
        return true
    }

    /// A plain-text view disables Paste when the pasteboard holds only image
    /// data. Enable it when this Markdown editor would take that image.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), !hasMarkedText(),
            markdownImagePasteDecision(.general) != .defaultPaste
        {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    /// Menu items can validate through `validateMenuItem(_:)` without
    /// reaching `validateUserInterfaceItem(_:)`; apply the same image rule.
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(paste(_:)), !hasMarkedText(),
            markdownImagePasteDecision(.general) != .defaultPaste
        {
            return true
        }
        return super.validateMenuItem(menuItem)
    }

    /// Replaces `range` with one `![Image](path)` line per stored image as a
    /// single undoable edit, then places the caret after it. Undo removes
    /// the text only; the stored image files stay on disk.
    func insertMarkdownImageReferences(_ relativePaths: [String], replacing range: NSRange) {
        guard isEditable, !relativePaths.isEmpty, let textStorage, !hasMarkedText() else {
            return
        }
        let text = string as NSString
        let location = min(max(range.location, 0), text.length)
        let target = NSRange(
            location: location, length: min(max(range.length, 0), text.length - location))
        if hasMultipleCarets { applyCaretRanges([target]) }
        let previous = location > 0 ? text.character(at: location - 1) : nil
        let atLineStart = previous == nil || previous == 0x0A || previous == 0x0D
        let insertion = MarkdownImagePastePolicy.insertionText(
            relativePaths: relativePaths, atLineStart: atLineStart)
        guard shouldChangeText(in: target, replacementString: insertion) else { return }
        textStorage.replaceCharacters(in: target, with: insertion)
        didChangeText()
        undoManager?.setActionName(relativePaths.count == 1 ? "Insert Image" : "Insert Images")
        let caret = NSRange(location: location + (insertion as NSString).length, length: 0)
        setSelectedRange(caret)
        scrollRangeToVisible(caret)
    }

    var currentLineHighlightColor: NSColor? {
        didSet { if oldValue != currentLineHighlightColor { needsDisplay = true } }
    }

    var indentGuideColor: NSColor? {
        didSet { if oldValue != indentGuideColor { needsDisplay = true } }
    }

    var bracketBorderColor: NSColor? {
        didSet { if oldValue != bracketBorderColor { needsDisplay = true } }
    }

    var matchedBracketRanges: [NSRange] = [] {
        didSet { if oldValue != matchedBracketRanges { setNeedsDisplay(visibleRect) } }
    }

    // MARK: - GX1 inline blame

    /// The GX1 ghost-text annotation to draw after the caret line, or `nil`
    /// to draw nothing. Set by `CodeEditorView.Coordinator`'s debounced
    /// scheduler; drawing never touches `NSTextStorage`.
    var inlineBlameAnnotation: InlineBlameAnnotation? {
        didSet {
            if oldValue != inlineBlameAnnotation {
                inlineBlameRect = .zero
                setNeedsDisplay(visibleRect)
            }
        }
    }

    var inlineBlameColor: NSColor? {
        didSet { if oldValue != inlineBlameColor { setNeedsDisplay(visibleRect) } }
    }

    /// Bounding rect of the currently drawn inline-blame ghost text, in this
    /// view's coordinate space — `.zero` when nothing is drawn. Read by
    /// `mouseMoved`'s GX2 blame-hover hit test; written only by
    /// `drawInlineBlameAnnotation(in:)`.
    private(set) var inlineBlameRect: NSRect = .zero

    private static let inlineBlameLeadingPadding: CGFloat = 24

    // MARK: - Issue #15 full-file blame

    /// Every committed AND uncommitted line's "Author, relative-date" ghost
    /// text, keyed by the line's starting UTF-16 character offset (not a
    /// 1-based line number — an offset key lets `drawFileBlameAnnotations`
    /// reuse the exact same bounded per-line walk `drawIndentGuides` already
    /// uses, with no separate global line-number cache). `nil` disables the
    /// decoration. Set by `CodeEditorView.Coordinator`'s debounced
    /// scheduler; `CodeEditorView.Coordinator.textDidChange` clears it the
    /// instant the buffer goes dirty, mirroring `inlineBlameAnnotation`.
    /// Drawing never touches `NSTextStorage`.
    var fileBlameAnnotations: [Int: String]? {
        didSet { if oldValue != fileBlameAnnotations { setNeedsDisplay(visibleRect) } }
    }

    var fileBlameColor: NSColor? {
        didSet { if oldValue != fileBlameColor { setNeedsDisplay(visibleRect) } }
    }

    /// AI tab-completion ghost text drawn at the caret (never stored in
    /// `NSTextStorage`); Tab accepts it, Escape or any edit clears it.
    var inlineCompletionGhost: String? {
        didSet { if oldValue != inlineCompletionGhost { setNeedsDisplay(visibleRect) } }
    }
    var inlineCompletionGhostColor: NSColor? {
        didSet { if oldValue != inlineCompletionGhostColor { setNeedsDisplay(visibleRect) } }
    }

    // MARK: - GX2 hunk peek / blame hover

    /// Peek-popover action for a gutter change-strip click, wired by
    /// `CodeEditorView.Coordinator` (`EditorGutterRulerView.peekAction`
    /// ultimately calls into this same path). Builds the hunk-peek card and
    /// presents it via `presentPeekPopover(_:atLine:)`. `nil` disables
    /// gutter-click peeking.
    var peekAction: (@MainActor (Int) -> Void)?

    /// Blame-hover action for the inline-blame ghost annotation, wired by
    /// `CodeEditorView.Coordinator`: builds the blame-hover card from its
    /// already-fetched blame line and presents it via
    /// `presentPeekPopover(_:atLine:)`. `nil` disables blame hover.
    var blameHoverAction: (@MainActor () -> Void)?

    /// The supported editor-local Control-F route. Command-F remains owned
    /// by the app command system; other control key bindings stay with
    /// `NSTextView` through `super.keyDown(with:)`.
    var findAction: (@MainActor () -> Void)?

    private var peekPopover: NSPopover?
    private var peekClipObserver: NSObjectProtocol?
    private var blameHoverDebounceTask: Task<Void, Never>?

    /// Caret-driven navigation entry point, shared by ⌘-click and the editor
    /// context menu. Called after the caret has been moved to the clicked
    /// character, with the requested `NavigationTargetKind`. `nil` (the
    /// default) leaves ⌘-click as an ordinary click and suppresses the
    /// navigation context-menu items, e.g. for a document type
    /// `CodeEditorView` never wires this for.
    var navigateAction: (@MainActor (NavigationTargetKind) -> Void)?

    /// Resolves an LSP hover for the identifier at a UTF-16 offset, for the
    /// hover tooltip. `nil` (the default) disables hover entirely — no
    /// tracking-area tooltip machinery runs. LSP-only: it returns `nil` when
    /// no live, trusted server answers, so the tooltip silently no-ops.
    var hoverAction: (@MainActor (Int) async -> EditorHoverInfo?)?

    /// The theme the hover tooltip renders with. `CodeEditorView` sets this
    /// from its own `theme` on `makeNSView`/`updateNSView`; `NSHostingController`
    /// does not inherit the SwiftUI environment, so `EditorHoverTooltipView`
    /// cannot read `\.rafuTheme` and needs the value passed explicitly. `nil`
    /// (before the first `updateNSView`, or after teardown) falls back to a
    /// sensible default theme rather than rendering unthemed.
    var hoverTheme: RafuTheme?

    // MARK: - Hover tooltip state

    /// Pointer movement within one identifier does not restart its delay.
    private let hoverRequests = EditorHoverRequestScheduler()
    private var hoverPopover: NSPopover?
    private var hoverTrackingArea: NSTrackingArea?
    /// Observer on the enclosing clip view's bounds, so any scroll (including
    /// inertial/programmatic, which `scrollWheel` alone would miss) dismisses
    /// the tooltip.
    private var hoverClipObserver: NSObjectProtocol?

    private static let blameHoverDelay = Duration.milliseconds(450)

    /// ⌥-click toggles a caret and ⌘-click invokes "go to definition" when an
    /// action is wired. Marked-text composition and every other click (plain,
    /// drag, other modifiers) fall through to `super`, so command-drag
    /// selection and ordinary editing are unaffected. Any click also dismisses
    /// a shown hover tooltip.
    override func mouseDown(with event: NSEvent) {
        dismissHover()
        closePeekPopover()
        guard !hasMarkedText() else {
            super.mouseDown(with: event)
            return
        }
        if event.modifierFlags.contains(.option),
            !event.modifierFlags.contains(.command)
        {
            let point = convert(event.locationInWindow, from: nil)
            let index = characterIndexForInsertion(at: point)
            let model = currentCaretModel.togglingCaret(
                at: index,
                textLength: (string as NSString).length
            )
            applyCaretRanges(model)
            scrollRangeToVisible(NSRange(location: index, length: 0))
            return
        }
        guard event.modifierFlags.contains(.command), let navigateAction else {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        setSelectedRange(NSRange(location: index, length: 0))
        navigateAction(.definition)
    }

    // MARK: - Hover tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
            self.hoverTrackingArea = nil
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard hoverAction != nil || blameHoverAction != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        // LSP hover keeps priority: only when the pointer is NOT over a
        // navigable identifier does a blame-hover target (the ghost
        // annotation) get a chance.
        if hoverAction != nil {
            let index = characterIndexForInsertion(at: point)
            let length = (string as NSString).length
            if index >= 0, index <= length, IdentifierUnderCaret.word(in: string, at: index) != nil
            {
                scheduleHover(at: point)
                return
            }
        }
        if blameHoverAction != nil, inlineBlameRect != .zero, inlineBlameRect.contains(point) {
            scheduleBlameHover()
            return
        }
        hoverRequests.cancel()
        blameHoverDebounceTask?.cancel()
        blameHoverDebounceTask = nil
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        // Only cancel a still-pending resolve. A SHOWN tooltip is left to the
        // popover's `.semitransient` behavior (outside click / scroll), so the
        // pointer can travel into it to reach the "Go to Declaration" button.
        hoverRequests.cancel()
        blameHoverDebounceTask?.cancel()
        blameHoverDebounceTask = nil
    }

    /// Debounced blame-hover resolve: after `blameHoverDelay`, invokes
    /// `blameHoverAction`, which builds and presents the blame-hover card
    /// itself (see the property doc comment). A no-op when a peek popover is
    /// already shown, so an in-flight card is never replaced by a stale
    /// re-trigger from the same hover.
    private func scheduleBlameHover() {
        guard peekPopover == nil, blameHoverDebounceTask == nil, let blameHoverAction else {
            return
        }
        blameHoverDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.blameHoverDelay)
            if Task.isCancelled { return }
            guard self != nil else { return }
            blameHoverAction()
        }
    }

    override func keyDown(with event: NSEvent) {
        // Any keystroke (including Escape) dismisses a shown tooltip/peek
        // before the edit/command is processed.
        dismissHover()
        closePeekPopover()
        if Self.isExactControlFind(event), let findAction {
            findAction()
            return
        }
        // AI completion ghost: Tab accepts the full suggestion through the
        // normal insertText path (undo, delegates, syntax all see it);
        // Escape dismisses the ghost without touching multi-caret state.
        if let ghost = inlineCompletionGhost, !hasMarkedText(), !hasMultipleCarets {
            if event.keyCode == 48,
                event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            {
                inlineCompletionGhost = nil
                insertText(ghost, replacementRange: selectedRange())
                return
            }
            if event.keyCode == 53 {
                inlineCompletionGhost = nil
                return
            }
        }
        if event.keyCode == 53, hasMultipleCarets, !hasMarkedText() {
            collapseToPrimaryCaret()
            return
        }
        // Option+Up/Down moves the current line block; Shift+Option+Up/Down
        // duplicates it. Handled here — NOT as a SwiftUI `.keyboardShortcut`
        // — because plain Option+arrow is standard paragraph-navigation in
        // every other `NSTextView`/`NSTextField` (command palette, find bar,
        // settings fields) and is consumed by the embedded SwiftTerm
        // terminal; a global key-equivalent would hijack it everywhere. This
        // scopes the override to the code editor's first responder only,
        // mirroring the terminal-command precedent in `RafuAppCommands`.
        // `.command`/`.control` are excluded so ⌘⌥↑/↓ (Add Caret Above/Below)
        // and any control-modified navigation fall through untouched.
        if event.keyCode == 126 || event.keyCode == 125,
            event.modifierFlags.contains(.option),
            !event.modifierFlags.contains(.command),
            !event.modifierFlags.contains(.control),
            !hasMarkedText(), !hasMultipleCarets
        {
            let direction: CaretDirection = event.keyCode == 126 ? .above : .below
            if event.modifierFlags.contains(.shift) {
                duplicateSelectedLines(direction)
            } else {
                moveSelectedLines(direction)
            }
            return
        }
        super.keyDown(with: event)
    }

    static func isExactControlFind(_ event: NSEvent) -> Bool {
        let semanticModifiers = event.modifierFlags.intersection([
            .command, .option, .control, .shift,
        ])
        return semanticModifiers == .control
            && event.charactersIgnoringModifiers?.lowercased() == "f"
    }

    // MARK: - Multi-caret ownership

    func applyCaretRanges(_ ranges: [NSRange], primaryIndex: Int = 0) {
        let model = MultiCaretModel(
            ranges: ranges,
            primaryIndex: primaryIndex,
            textLength: (string as NSString).length
        )
        applyCaretRanges(model)
    }

    func applyCaretRanges(_ model: MultiCaretModel) {
        let normalized = model.normalized(textLength: (string as NSString).length)
        caretRanges = normalized.ranges
        primaryCaretIndex = normalized.primaryIndex
        synchronizeNativeSelection()
        setNeedsDisplay(visibleRect)
    }

    /// Called from the text-view delegate after an ordinary AppKit selection
    /// change. Internal `setSelectedRanges` notifications are ignored; a real
    /// click or drag collapses the authoritative set to the new native range.
    func collapseCaretSetToNativeSelectionIfNeeded() {
        guard hasMultipleCarets,
            !isSynchronizingNativeSelection,
            !isPerformingMultiCaretEdit
        else { return }
        caretRanges = [super.selectedRange()]
        primaryCaretIndex = 0
        updateMultiCaretOverlay()
        setNeedsDisplay(visibleRect)
    }

    func refreshMultiCaretOverlay() {
        guard hasMultipleCarets else { return }
        updateMultiCaretOverlay()
    }

    func selectNextOccurrence() {
        guard !hasMarkedText() else { return }
        let previousRanges = currentCaretModel.ranges
        let result = currentCaretModel.selectingNextOccurrence(in: string)
        applyCaretRanges(result)
        let newest = result.ranges.first { !previousRanges.contains($0) } ?? result.primaryRange
        scrollRangeToVisible(newest)
    }

    func selectAllOccurrences() {
        guard !hasMarkedText() else { return }
        let result = currentCaretModel.selectingAllOccurrences(in: string)
        applyCaretRanges(result)
        scrollRangeToVisible(result.primaryRange)
    }

    func addCaret(direction: CaretDirection) {
        guard !hasMarkedText() else { return }
        let content = string as NSString
        let model = currentCaretModel
        let primaryLine = content.lineRange(
            for: NSRange(location: model.primaryRange.location, length: 0)
        )
        let goalColumn = min(
            model.primaryRange.location - primaryLine.location,
            lineContentLength(primaryLine, in: content)
        )
        let anchor = direction == .above ? model.ranges[0] : model.ranges[model.ranges.count - 1]
        let anchorLine = content.lineRange(
            for: NSRange(location: anchor.location, length: 0)
        )

        let targetLine: NSRange
        switch direction {
        case .above:
            guard anchorLine.location > 0 else { return }
            targetLine = content.lineRange(
                for: NSRange(location: anchorLine.location - 1, length: 0)
            )
        case .below:
            let nextLineStart = NSMaxRange(anchorLine)
            if nextLineStart < content.length {
                targetLine = content.lineRange(
                    for: NSRange(location: nextLineStart, length: 0)
                )
            } else if nextLineStart == content.length,
                anchorLine.location < content.length,
                lineContentLength(anchorLine, in: content) < anchorLine.length
            {
                targetLine = NSRange(location: content.length, length: 0)
            } else {
                return
            }
        }

        let location = MultiCaretModel.caretLocation(
            lineStartOffset: targetLine.location,
            lineLength: lineContentLength(targetLine, in: content),
            goalColumn: goalColumn
        )
        applyCaretRanges(model.addingCaret(at: location, textLength: content.length))
        scrollRangeToVisible(NSRange(location: location, length: 0))
    }

    func collapseToPrimaryCaret() {
        guard hasMultipleCarets, !hasMarkedText() else { return }
        let collapsed = currentCaretModel.collapsedToPrimary(
            textLength: (string as NSString).length
        )
        applyCaretRanges(collapsed)
        scrollRangeToVisible(collapsed.primaryRange)
    }

    // MARK: - Line manipulation (move / duplicate / delete)

    /// Option+Up (`.up`) / Option+Down (`.down`): swaps the current line
    /// block with its neighbor. Dispatched from `keyDown(with:)`, not a
    /// SwiftUI key-equivalent (see `RafuAppCommands`'s Move Up/Down menu
    /// items) — plain Option+arrow is standard paragraph-navigation
    /// everywhere else, including the embedded terminal, so this only fires
    /// while this text view is the first responder.
    func moveSelectedLines(_ direction: CaretDirection) {
        guard isEditable, let textStorage, !hasMarkedText(), !hasMultipleCarets else { return }
        let selection = selectedRange()
        let edit =
            direction == .above
            ? LineManipulation.moveUp(text: string, selection: selection)
            : LineManipulation.moveDown(text: string, selection: selection)
        guard let edit,
            shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText)
        else { return }
        textStorage.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
        didChangeText()
        undoManager?.setActionName(direction == .above ? "Move Line Up" : "Move Line Down")
        setSelectedRange(edit.newSelection)
        scrollRangeToVisible(edit.newSelection)
    }

    /// Shift+Option+Up (`.above`) / Shift+Option+Down (`.below`): duplicates
    /// the current line block above or below itself. Dispatched from
    /// `keyDown(with:)` alongside `moveSelectedLines(_:)`.
    func duplicateSelectedLines(_ direction: CaretDirection) {
        guard isEditable, let textStorage, !hasMarkedText(), !hasMultipleCarets else { return }
        let selection = selectedRange()
        let edit =
            direction == .above
            ? LineManipulation.duplicateAbove(text: string, selection: selection)
            : LineManipulation.duplicateBelow(text: string, selection: selection)
        guard let edit,
            shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText)
        else { return }
        textStorage.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
        didChangeText()
        undoManager?.setActionName(
            direction == .above ? "Duplicate Line Up" : "Duplicate Line Down")
        setSelectedRange(edit.newSelection)
        scrollRangeToVisible(edit.newSelection)
    }

    /// ⌘⇧K: deletes the current line block.
    func deleteSelectedLines() {
        guard isEditable, let textStorage, !hasMarkedText(), !hasMultipleCarets else { return }
        let selection = selectedRange()
        guard let edit = LineManipulation.deleteLines(text: string, selection: selection),
            shouldChangeText(in: edit.replacementRange, replacementString: edit.replacementText)
        else { return }
        textStorage.replaceCharacters(in: edit.replacementRange, with: edit.replacementText)
        didChangeText()
        undoManager?.setActionName("Delete Line")
        setSelectedRange(edit.newSelection)
        scrollRangeToVisible(edit.newSelection)
    }

    /// Issue #5a: a single-character opening bracket/quote typed over a
    /// non-empty selection wraps the selection instead of replacing it
    /// (checked first, before the multi-caret/marked-text dispatch below, so
    /// it applies in both the single- and multi-caret cases). Every other
    /// insertion — including a bare caret typing the same character, IME
    /// composition, snippet/ghost-completion inserts, and paste-as-typing —
    /// falls through to the existing behavior untouched.
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        guard !hasMarkedText() else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }

        if let opening = Self.wrappingCharacter(from: insertString) {
            if hasMultipleCarets {
                let model = currentCaretModel
                if let closing = BracketWrap.pairs[opening],
                    model.ranges.contains(where: { $0.length > 0 })
                {
                    performMultiCaretEdit(
                        model.applyingWrap(opening: opening, closing: closing, in: string))
                    return
                }
            } else if applyBracketWrap(opening: opening, in: super.selectedRange()) {
                return
            }
        }

        guard hasMultipleCarets else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        let replacement: String
        if let string = insertString as? String {
            replacement = string
        } else if let attributedString = insertString as? NSAttributedString {
            replacement = attributedString.string
        } else {
            NSSound.beep()
            return
        }
        performMultiCaretEdit(
            currentCaretModel.applyingReplacement(
                replacement,
                at: (string as NSString).length
            )
        )
    }

    /// The single wrapping character `insertString` represents, or `nil` for
    /// anything else (a multi-character string, an IME commit represented
    /// some other way, or an unsupported payload type) — those always fall
    /// through to normal insertion.
    private static func wrappingCharacter(from insertString: Any) -> Character? {
        let text: String
        if let string = insertString as? String {
            text = string
        } else if let attributedString = insertString as? NSAttributedString {
            text = attributedString.string
        } else {
            return nil
        }
        guard text.count == 1, let character = text.first, BracketWrap.pairs[character] != nil
        else { return nil }
        return character
    }

    /// Wraps `selection` (single-caret path) with `opening`'s matching
    /// closer, leaving the original text selected. Returns `false` — nothing
    /// applied — for an empty selection, a delegate rejection, or an
    /// unconfigured `opening`, so the caller falls through to normal
    /// insertion.
    @discardableResult
    private func applyBracketWrap(opening: Character, in selection: NSRange) -> Bool {
        guard selection.length > 0, let textStorage,
            let wrap = BracketWrap.wrapping(
                selection: (string as NSString).substring(with: selection), opening: opening)
        else { return false }
        guard shouldChangeText(in: selection, replacementString: wrap.text) else { return false }
        textStorage.replaceCharacters(in: selection, with: wrap.text)
        didChangeText()
        setSelectedRange(
            NSRange(
                location: selection.location + wrap.innerRange.location,
                length: wrap.innerRange.length
            )
        )
        return true
    }

    override func deleteBackward(_ sender: Any?) {
        guard hasMultipleCarets, !hasMarkedText() else {
            super.deleteBackward(sender)
            return
        }
        performMultiCaretEdit(currentCaretModel.applyingDeletion(.backward, in: string))
    }

    override func deleteForward(_ sender: Any?) {
        guard hasMultipleCarets, !hasMarkedText() else {
            super.deleteForward(sender)
            return
        }
        performMultiCaretEdit(currentCaretModel.applyingDeletion(.forward, in: string))
    }

    override func paste(_ sender: Any?) {
        if !hasMarkedText(), pasteMarkdownImagesIfNeeded(from: .general) { return }
        guard hasMultipleCarets, !hasMarkedText() else {
            super.paste(sender)
            return
        }
        guard let replacement = NSPasteboard.general.string(forType: .string) else {
            NSSound.beep()
            return
        }
        performMultiCaretEdit(
            currentCaretModel.applyingReplacement(
                replacement,
                at: (string as NSString).length
            )
        )
    }

    override func setFrameSize(_ newSize: NSSize) {
        let previousSize = frame.size
        super.setFrameSize(newSize)
        // Viewport layout can resize the document view repeatedly. The active
        // draw pass will update carets from its shared snapshot after layout;
        // do not recursively start new layout from these frame callbacks.
        guard frame.size != previousSize, !isDrawingDecorations,
            hasMultipleCarets, !hasMarkedText()
        else { return }
        multiCaretOverlay?.frame = bounds
        updateMultiCaretOverlay()
    }

    private func synchronizeNativeSelection() {
        isSynchronizingNativeSelection = true
        defer { isSynchronizingNativeSelection = false }

        let primary = caretRanges[primaryCaretIndex]
        let requestedRanges: [NSRange]
        if caretRanges.allSatisfy({ $0.length == 0 }) {
            // Spike A: AppKit sorts and coalesces multiple empty ranges down
            // to the earliest one. Supplying only the logical primary keeps
            // the native blinking caret at the correct location.
            requestedRanges = [primary]
        } else {
            // AppKit retains multiple non-empty selections. In a mixed set it
            // drops empty ranges; the overlay discovers and draws those below.
            requestedRanges = caretRanges
        }
        super.setSelectedRanges(
            requestedRanges.map(NSValue.init(range:)),
            affinity: .downstream,
            stillSelecting: false
        )
        updateMultiCaretOverlay()
    }

    private func performMultiCaretEdit(_ result: MultiCaretEditResult) {
        guard isEditable, let textStorage else { return }
        let edits = result.edits.filter { $0.range.length > 0 || !$0.replacement.isEmpty }
        guard !edits.isEmpty else {
            applyCaretRanges(result.model)
            return
        }

        let undoManager = undoManager
        isPerformingMultiCaretEdit = true
        undoManager?.beginUndoGrouping()

        var appliedCount = 0
        for edit in edits {
            guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else {
                break
            }
            textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
            didChangeText()
            appliedCount += 1
        }

        if appliedCount > 0 {
            // AppKit raises an invalid-group exception when a closed explicit
            // undo group is named, so this must precede `endUndoGrouping()`.
            undoManager?.setActionName("Multi-Cursor Edit")
        }
        undoManager?.endUndoGrouping()
        isPerformingMultiCaretEdit = false

        if appliedCount == edits.count {
            applyCaretRanges(result.model)
        } else {
            // Rafu's delegate accepts every multi-caret sub-edit. If a future
            // delegate rejects one after earlier reverse-order edits applied,
            // do not install caret coordinates computed for the full batch.
            collapseCaretSetToNativeSelectionIfNeeded()
        }
    }

    private func updateMultiCaretOverlay(viewport: EditorViewportLayout? = nil) {
        guard !isUpdatingMultiCaretOverlay else { return }
        isUpdatingMultiCaretOverlay = true
        defer { isUpdatingMultiCaretOverlay = false }
        guard hasMultipleCarets else {
            multiCaretOverlay?.removeFromSuperview()
            multiCaretOverlay = nil
            return
        }

        let retainedEmptyRanges = Set(
            super.selectedRanges.map(\.rangeValue).filter { $0.length == 0 }
        )
        let overlayRanges = caretRanges.filter {
            $0.length == 0 && !retainedEmptyRanges.contains($0)
        }
        guard !overlayRanges.isEmpty else {
            multiCaretOverlay?.removeFromSuperview()
            multiCaretOverlay = nil
            return
        }
        let viewport =
            viewport
            ?? EditorViewportLayout(
                textView: self, rect: visibleRect, metrics: viewportLayoutMetrics)
        let rects = overlayRanges.compactMap { range in
            viewport?.caretRect(at: range.location)
        }
        guard !rects.isEmpty else {
            multiCaretOverlay?.removeFromSuperview()
            multiCaretOverlay = nil
            return
        }

        let overlay: MultiCaretOverlayView
        if let multiCaretOverlay {
            overlay = multiCaretOverlay
        } else {
            overlay = MultiCaretOverlayView(frame: bounds)
            overlay.autoresizingMask = [.width, .height]
            addSubview(overlay, positioned: .above, relativeTo: nil)
            multiCaretOverlay = overlay
        }
        overlay.frame = bounds
        overlay.update(
            caretRects: rects,
            color: insertionPointColor,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
    }

    private func lineContentLength(_ lineRange: NSRange, in content: NSString) -> Int {
        var end = NSMaxRange(lineRange)
        while end > lineRange.location {
            let character = content.character(at: end - 1)
            guard
                character == unichar(UInt8(ascii: "\n"))
                    || character == unichar(UInt8(ascii: "\r"))
            else { break }
            end -= 1
        }
        return end - lineRange.location
    }

    /// Start one short delay per identifier. Small pointer movements within
    /// that identifier keep the pending request and any displayed tooltip.
    private func scheduleHover(at point: NSPoint) {
        scheduleHover(atUTF16Offset: characterIndexForInsertion(at: point))
    }

    @discardableResult
    func scheduleHover(atUTF16Offset index: Int) -> Task<Void, Never>? {
        guard let hoverAction else { return nil }
        let length = (string as NSString).length
        guard index >= 0, index <= length,
            let word = IdentifierUnderCaret.word(in: string, at: index)
        else {
            hoverRequests.cancel()
            return nil
        }
        let range = NSRange(location: word.position, length: (word.word as NSString).length)
        observeClipViewForHoverDismissal()
        return hoverRequests.schedule(target: range) {
            await hoverAction(index)
        } present: { [weak self] info in
            self?.showHoverTooltip(info, at: index)
        }
    }

    var isHoverTooltipPresented: Bool { hoverPopover?.isShown == true }

    private func showHoverTooltip(_ info: EditorHoverInfo, at offset: Int) {
        guard let layoutManager, let textContainer,
            let word = IdentifierUnderCaret.word(in: string, at: offset)
        else { return }
        let range = NSRange(location: word.position, length: (word.word as NSString).length)
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: range, actualCharacterRange: nil)
        var anchorRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        let origin = textContainerOrigin
        anchorRect.origin.x += origin.x
        anchorRect.origin.y += origin.y

        closeHoverPopover()

        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let tooltip = EditorHoverTooltipView(
            info: info, theme: hoverTheme ?? RafuThemeCatalog.indigo
        ) { [weak self] in
            self?.goToDeclarationFromHover(at: offset)
        }
        let hostingController = NSHostingController(rootView: tooltip.rafuTypeScope())
        // Track the SwiftUI view's ideal size so the popover sizes itself to
        // content (small for a short signature, capped by the tooltip's own
        // scroll-when-long layout for a long one) instead of inflating to
        // whatever a greedy child view would otherwise claim.
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        popover.show(relativeTo: anchorRect, of: self, preferredEdge: .maxY)
        hoverPopover = popover
        observeClipViewForHoverDismissal()
    }

    private func goToDeclarationFromHover(at offset: Int) {
        dismissHover()
        setSelectedRange(NSRange(location: offset, length: 0))
        navigateAction?(.declaration)
    }

    /// Dismisses the tooltip and cancels any pending resolve. Called on edit
    /// (from the storage delegate), keystroke, scroll, click, and teardown.
    func dismissHover() {
        hoverRequests.cancel()
        closeHoverPopover()
    }

    private func closeHoverPopover() {
        // Synchronous `close()` rather than the animated `performClose(_:)`:
        // this also runs from `dismantleNSView`, and an in-flight close
        // animation could outlive the positioning view (this text view) as
        // SwiftUI drops the scroll view during teardown.
        hoverPopover?.close()
        hoverPopover = nil
        if let hoverClipObserver {
            NotificationCenter.default.removeObserver(hoverClipObserver)
            self.hoverClipObserver = nil
        }
    }

    private func observeClipViewForHoverDismissal() {
        guard hoverClipObserver == nil, let clipView = enclosingScrollView?.contentView else {
            return
        }
        clipView.postsBoundsChangedNotifications = true
        hoverClipObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissHover() }
        }
    }

    // MARK: - GX2 peek popover (hunk peek / blame hover)

    /// Presents a peek-style popover (GX2 hunk peek or blame hover) anchored
    /// to `line`'s fragment rect, reusing `showHoverTooltip`'s anchor-rect
    /// math. Closes any previously shown peek popover first (only one peek
    /// popover is ever shown at a time). A no-op when `line` has no fragment
    /// rect (out of range).
    func presentPeekPopover<Content: View>(
        _ hostingController: NSHostingController<Content>, atLine line: Int
    ) {
        guard let anchorRect = fragmentRect(forLine: line) else { return }
        closePeekPopover()

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        popover.show(relativeTo: anchorRect, of: self, preferredEdge: .maxY)
        peekPopover = popover
        observeClipViewForPeekDismissal()
    }

    /// Closes the peek popover (if shown) and cancels any pending blame-hover
    /// resolve. Called on edit, keystroke, scroll, click, and teardown —
    /// the same discipline `dismissHover()` follows for the identifier
    /// tooltip.
    func closePeekPopover() {
        blameHoverDebounceTask?.cancel()
        blameHoverDebounceTask = nil
        peekPopover?.close()
        peekPopover = nil
        if let peekClipObserver {
            NotificationCenter.default.removeObserver(peekClipObserver)
            self.peekClipObserver = nil
        }
    }

    private func observeClipViewForPeekDismissal() {
        guard let clipView = enclosingScrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        peekClipObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePeekPopover() }
        }
    }

    /// Character range of 1-based `line` in the current buffer, or `nil` if
    /// the buffer has fewer lines. A bounded forward scan — acceptable only
    /// because this runs exclusively on an explicit peek/hover interaction,
    /// never per keystroke or per frame.
    private func lineRange(forLine line: Int, in content: NSString) -> NSRange? {
        guard line >= 1 else { return nil }
        var currentLine = 1
        var location = 0
        while true {
            var lineEnd = 0
            var contentsEnd = 0
            content.getLineStart(
                nil, end: &lineEnd, contentsEnd: &contentsEnd,
                for: NSRange(location: location, length: 0)
            )
            if currentLine == line {
                return NSRange(location: location, length: lineEnd - location)
            }
            if lineEnd >= content.length {
                // A trailing newline yields one final empty line.
                if contentsEnd < lineEnd, currentLine + 1 == line {
                    return NSRange(location: lineEnd, length: 0)
                }
                return nil
            }
            location = lineEnd
            currentLine += 1
        }
    }

    /// Fragment rect (view coordinates) of 1-based `line`, or `nil` when the
    /// line cannot be located or the layout manager/container are missing.
    private func fragmentRect(forLine line: Int) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        let content = string as NSString
        guard let range = lineRange(forLine: line, in: content) else { return nil }
        let origin = textContainerOrigin
        var rect: NSRect
        if range.length == 0, range.location >= content.length {
            rect = layoutManager.extraLineFragmentRect
        } else {
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: range, actualCharacterRange: nil)
            rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        }
        rect.origin.x += origin.x
        rect.origin.y += origin.y
        return rect
    }

    // MARK: - Context menu

    /// Augments the default editor context menu (copy/paste/lookup, from
    /// `super`) with Go to Definition / Declaration / Find References at the
    /// top, followed by a separator. The clicked character is selected first so
    /// the caret-driven `navigateAction` targets the symbol under the pointer,
    /// exactly like ⌘-click. The items are only inserted when a `navigateAction`
    /// is wired AND the click landed on an identifier, so a right-click on
    /// whitespace or in a non-navigable editor shows only the default menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event)
        guard navigateAction != nil else { return baseMenu }
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        guard IdentifierUnderCaret.word(in: string, at: index) != nil else { return baseMenu }
        setSelectedRange(NSRange(location: index, length: 0))

        let menu = baseMenu ?? NSMenu()
        let items = [
            navigationMenuItem(title: "Go to Definition", kind: .definition, keyEquivalent: "j"),
            navigationMenuItem(title: "Go to Declaration", kind: .declaration, keyEquivalent: ""),
            navigationMenuItem(title: "Find References", kind: .references, keyEquivalent: "r"),
        ]
        var insertionIndex = 0
        for item in items {
            menu.insertItem(item, at: insertionIndex)
            insertionIndex += 1
        }
        menu.insertItem(.separator(), at: insertionIndex)
        return menu
    }

    private func navigationMenuItem(
        title: String, kind: NavigationTargetKind, keyEquivalent: String
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: title, action: #selector(navigateMenuItem(_:)), keyEquivalent: keyEquivalent)
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = [.control, .command]
        }
        item.target = self
        item.representedObject = kind
        return item
    }

    @objc private func navigateMenuItem(_ sender: NSMenuItem) {
        guard let kind = sender.representedObject as? NavigationTargetKind else { return }
        navigateAction?(kind)
    }

    private static let indentColumns = 4
    private static let tabColumns = 4

    override func drawBackground(in rect: NSRect) {
        guard !isDrawingDecorations else { return }
        isDrawingDecorations = true
        defer { isDrawingDecorations = false }
        super.drawBackground(in: rect)
        // Share one current viewport across all decorations and extra carets.
        // Do not cache geometry across edits, font changes, or scrolling.
        inlineBlameRect = .zero
        guard rect.intersects(visibleRect) else { return }
        guard
            let viewport = EditorViewportLayout(
                textView: self, rect: visibleRect, metrics: viewportLayoutMetrics)
        else { return }
        drawCurrentLineHighlight(in: viewport)
        drawIndentGuides(in: viewport)
        drawBracketBorders(in: viewport)
        if hasMultipleCarets {
            updateMultiCaretOverlay(viewport: viewport)
        }
        // A completion takes precedence over blame on the caret line.
        if inlineCompletionGhost != nil {
            drawInlineCompletionGhost(in: viewport)
        } else if fileBlameAnnotations != nil {
            drawFileBlameAnnotations(in: viewport)
        } else {
            drawInlineBlameAnnotation(in: viewport)
        }
    }

    /// Draws the first line of the AI completion suggestion at the caret in
    /// the ghost color at the editor font size — additive drawing only, no
    /// `NSTextStorage` attributes. A multi-line suggestion shows its first
    /// line with a trailing ⋯; Tab still inserts the whole suggestion.
    private func drawInlineCompletionGhost(in viewport: EditorViewportLayout) {
        guard let ghost = inlineCompletionGhost, !ghost.isEmpty,
            let color = inlineCompletionGhostColor,
            !hasMultipleCarets, !hasMarkedText(),
            selectedRange().length == 0
        else { return }

        let content = string as NSString
        let caret = min(selectedRange().location, content.length)
        guard let caretRect = viewport.caretRect(at: caret) else { return }

        let firstLine =
            ghost.split(separator: "\n", omittingEmptySubsequences: false)
            .first.map(String.init) ?? ghost
        let hasMore = ghost.contains("\n")
        let label = (firstLine + (hasMore ? " ⋯" : "")) as NSString
        let ghostFont =
            font ?? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: ghostFont, .foregroundColor: color,
        ]
        let size = label.size(withAttributes: attributes)
        let drawOrigin = NSPoint(
            x: caretRect.minX,
            y: caretRect.minY + (caretRect.height - size.height) / 2
        )
        let drawRect = NSRect(origin: drawOrigin, size: size)
        guard drawRect.intersects(viewport.viewRect) else { return }
        label.draw(at: drawOrigin, withAttributes: attributes)
    }

    /// Draws the GX1 ghost-text annotation after the caret line's content,
    /// in `inlineBlameColor` at ~85% of the editor font size. Purely
    /// additive drawing — never touches `NSTextStorage` attributes, so the
    /// syntax pipeline can re-apply storage attributes freely regardless of
    /// blame state. `CodeEditorView.Coordinator` clears
    /// `inlineBlameAnnotation` synchronously the moment the caret moves to a
    /// different line, so this always trusts the caret's CURRENT line.
    private func drawInlineBlameAnnotation(in viewport: EditorViewportLayout) {
        guard let annotation = inlineBlameAnnotation,
            let inlineBlameColor,
            !hasMultipleCarets,
            selectedRange().length == 0
        else {
            if inlineBlameRect != .zero { inlineBlameRect = .zero }
            return
        }
        let content = string as NSString
        let caret = min(selectedRange().location, content.length)
        guard viewport.containsInsertion(at: caret),
            let lineRange = Self.boundedLineRange(around: caret, in: content),
            let fragmentRect = viewport.lineEndRect(for: lineRange)
        else { return }

        let baseFont =
            font ?? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let annotationFont =
            NSFont(descriptor: baseFont.fontDescriptor, size: baseFont.pointSize * 0.85)
            ?? .monospacedSystemFont(ofSize: baseFont.pointSize * 0.85, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: annotationFont, .foregroundColor: inlineBlameColor,
        ]
        let label = annotation.text as NSString
        let size = label.size(withAttributes: attributes)
        let x = fragmentRect.maxX + Self.inlineBlameLeadingPadding
        let y = fragmentRect.minY + (fragmentRect.height - size.height) / 2
        let drawRect = NSRect(x: x, y: y, width: size.width, height: size.height)
        guard drawRect.intersects(viewport.viewRect) else { return }
        inlineBlameRect = drawRect.intersection(viewport.viewRect)
        label.draw(at: drawRect.origin, withAttributes: attributes)
    }

    /// Draws issue #15's full-file blame ghost text after EVERY visible
    /// line's content, not just the caret's — the whole reason for this
    /// decoration existing alongside GX1's single-line one. Walks the
    /// visible lines with the same bounded, pathological-file-safe scan
    /// `drawIndentGuides` uses (`boundedLineRange`), and looks each line up
    /// in `fileBlameAnnotations` by its starting character offset — no
    /// separate global line-number cache needed. Purely additive drawing,
    /// never touches `NSTextStorage`.
    private func drawFileBlameAnnotations(in viewport: EditorViewportLayout) {
        guard let fileBlameAnnotations, !fileBlameAnnotations.isEmpty,
            let fileBlameColor
        else { return }
        let content = string as NSString

        let charRange = viewport.characterRange

        let baseFont =
            font ?? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let annotationFont =
            NSFont(descriptor: baseFont.fontDescriptor, size: baseFont.pointSize * 0.85)
            ?? .monospacedSystemFont(ofSize: baseFont.pointSize * 0.85, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: annotationFont, .foregroundColor: fileBlameColor,
        ]

        Self.forEachBoundedLine(intersecting: charRange, in: content) { lineRange in
            guard let text = fileBlameAnnotations[lineRange.location], !text.isEmpty,
                let fragmentRect = viewport.lineEndRect(for: lineRange)
            else { return }
            drawFileBlameLabel(text, at: fragmentRect, attributes: attributes, viewport: viewport)
        }
        // An empty document or trailing newline has no glyph in charRange.
        // The extra line fragment is the only valid geometry for that line.
        if let text = fileBlameAnnotations[content.length], !text.isEmpty,
            let fragmentRect = viewport.lineEndRect(
                for: NSRange(location: content.length, length: 0))
        {
            drawFileBlameLabel(text, at: fragmentRect, attributes: attributes, viewport: viewport)
        }
    }

    private func drawFileBlameLabel(
        _ text: String, at fragmentRect: NSRect,
        attributes: [NSAttributedString.Key: Any], viewport: EditorViewportLayout
    ) {
        let label = text as NSString
        let size = label.size(withAttributes: attributes)
        let drawRect = NSRect(
            x: fragmentRect.maxX + Self.inlineBlameLeadingPadding,
            y: fragmentRect.minY + (fragmentRect.height - size.height) / 2,
            width: size.width, height: size.height)
        guard drawRect.intersects(viewport.viewRect) else { return }
        label.draw(at: drawRect.origin, withAttributes: attributes)
    }

    private func drawCurrentLineHighlight(in viewport: EditorViewportLayout) {
        guard let currentLineHighlightColor,
            !hasMultipleCarets, selectedRange().length == 0
        else { return }
        let content = string as NSString
        let caret = min(selectedRange().location, content.length)
        guard viewport.containsInsertion(at: caret),
            let lineRange = Self.boundedLineRange(around: caret, in: content)
        else { return }
        let lineRect =
            lineRange.length == 0
            ? viewport.caretRect(at: caret) : viewport.boundingRect(for: lineRange)
        guard let lineRect, lineRect.height > 0 else { return }
        let highlightRect = NSRect(
            x: viewport.viewRect.minX, y: lineRect.minY,
            width: viewport.viewRect.width, height: lineRect.height)
        guard highlightRect.intersects(viewport.viewRect) else { return }
        currentLineHighlightColor.setFill()
        highlightRect.intersection(viewport.viewRect).fill()
    }

    // Indent guides use the plain `indentGuide` token for every stop. The
    // `indentGuideActive` variant (brightening the guides that enclose the
    // caret's block) needs a block-scope walk on every selection change and
    // is intentionally not implemented yet.
    private func drawIndentGuides(in viewport: EditorViewportLayout) {
        guard let indentGuideColor, let textContainer, let font else { return }
        let content = string as NSString
        guard content.length > 0 else { return }

        let origin = viewport.origin
        let charRange = viewport.characterRange
        let columnWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        guard columnWidth > 0 else { return }
        let leftInset = origin.x + textContainer.lineFragmentPadding

        indentGuideColor.setFill()
        Self.forEachBoundedLine(intersecting: charRange, in: content) { lineRange in
            guard let columns = leadingWhitespaceColumns(of: lineRange, in: content),
                columns > 0,
                let lineRect = viewport.boundingRect(for: lineRange)
            else { return }
            var column = 0
            while column < columns {
                let x = leftInset + CGFloat(column) * columnWidth
                NSRect(x: x, y: lineRect.minY, width: 1, height: lineRect.height)
                    .intersection(viewport.viewRect).fill()
                column += Self.indentColumns
            }
        }
    }

    /// Farthest distance, in UTF-16 units, that a bounded per-line scan will
    /// look from the visible range to find a line boundary. Lines longer
    /// than this are pathological (minified single-line files); indentation
    /// and full-file blame text are not meaningful on screen at that width,
    /// and unbounded scans would hang the main thread.
    private static let maxIndentGuideLineScan = 4_096

    /// Calls `body` with each line that intersects `range`, in order. Shared
    /// by indent-guide and full-file blame drawing.
    ///
    /// `NSString.lineRange(for:)` walks to the line's true start and end,
    /// which is O(document) per call on single-giant-line content (e.g.
    /// minified JSON) and produced a 30-second main-thread hang during
    /// drawing. Line discovery is therefore bounded: a line whose boundary
    /// sits farther than the scan cap from the visible range stops the walk.
    ///
    /// The walk also always advances and never passes the text's end. The
    /// layout manager's visible character range can be longer than the text
    /// while an edit is in flight; at `content.length` the line range is
    /// empty, and the old `while` loop spun forever inside `drawRect:` after
    /// a selection near the end of a file was replaced (2026-10-20).
    static func forEachBoundedLine(
        intersecting range: NSRange, in content: NSString, _ body: (NSRange) -> Void
    ) {
        let end = min(NSMaxRange(range), content.length)
        var location = max(0, range.location)
        while location < end {
            guard let lineRange = boundedLineRange(around: location, in: content),
                NSMaxRange(lineRange) > location
            else { return }
            body(lineRange)
            location = NSMaxRange(lineRange)
        }
    }

    /// Bounded replacement for `NSString.lineRange(for:)` used by both
    /// indent-guide drawing and `drawFileBlameAnnotations`. Returns the line
    /// range containing `location` (trailing newline included, matching
    /// `lineRange(for:)`), or `nil` when either boundary lies beyond
    /// `maxIndentGuideLineScan`.
    static func boundedLineRange(around location: Int, in content: NSString) -> NSRange? {
        guard location >= 0, location <= content.length else { return nil }
        // A position between CR and LF still belongs to the preceding line.
        let location =
            location > 0 && location < content.length
                && content.character(at: location) == 10
                && content.character(at: location - 1) == 13
            ? location - 1 : location
        let cap = Self.maxIndentGuideLineScan
        let newlines = CharacterSet.newlines

        let backStart = max(0, location - cap)
        let backWindow = NSRange(location: backStart, length: location - backStart)
        let backHit = content.rangeOfCharacter(
            from: newlines, options: .backwards, range: backWindow)
        let lineStart: Int
        if backHit.location != NSNotFound {
            lineStart = NSMaxRange(backHit)
        } else if backStart == 0 {
            lineStart = 0
        } else {
            return nil
        }

        let forwardLimit = min(content.length, location + cap)
        let forwardWindow = NSRange(location: location, length: forwardLimit - location)
        let forwardHit = content.rangeOfCharacter(from: newlines, range: forwardWindow)
        let lineEnd: Int
        if forwardHit.location != NSNotFound {
            let end = NSMaxRange(forwardHit)
            // Keep CRLF together so the per-line walk does not draw LF as a
            // second empty line or use the wrong full-file blame key.
            lineEnd =
                content.character(at: forwardHit.location) == 13
                    && end < content.length && content.character(at: end) == 10
                ? end + 1 : end
        } else if forwardLimit == content.length {
            lineEnd = content.length
        } else {
            return nil
        }
        return NSRange(location: lineStart, length: lineEnd - lineStart)
    }

    /// Leading-whitespace column count of a line, or `nil` for blank lines
    /// (whitespace-only lines draw no guides so runs look stitched, matching
    /// the skipped-blank-line behavior of most editors' simple mode).
    private func leadingWhitespaceColumns(of lineRange: NSRange, in content: NSString) -> Int? {
        var columns = 0
        var index = lineRange.location
        let end = NSMaxRange(lineRange)
        while index < end {
            switch content.character(at: index) {
            case unichar(UInt8(ascii: " ")):
                columns += 1
            case unichar(UInt8(ascii: "\t")):
                columns += Self.tabColumns - columns % Self.tabColumns
            case unichar(UInt8(ascii: "\n")), unichar(UInt8(ascii: "\r")):
                return nil
            default:
                return columns
            }
            index += 1
        }
        return nil
    }

    private func drawBracketBorders(in viewport: EditorViewportLayout) {
        guard let bracketBorderColor, !hasMultipleCarets,
            !matchedBracketRanges.isEmpty
        else { return }
        bracketBorderColor.setStroke()
        for range in matchedBracketRanges {
            guard let glyphRect = viewport.boundingRect(for: range),
                glyphRect.intersects(viewport.viewRect)
            else { continue }
            let path = NSBezierPath(rect: glyphRect.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1
            path.stroke()
        }
    }
}
