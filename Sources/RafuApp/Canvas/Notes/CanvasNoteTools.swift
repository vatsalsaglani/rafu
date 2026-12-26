import AppKit
import SwiftUI

/// The slash menu, the block menu, the format bar and the block handle of one
/// note. It owns no text: each command is one `CanvasNoteBuffer.apply`, so it
/// is one undo step and it obeys the size limit.
final class CanvasNoteTools: NSObject {
    private unowned let buffer: CanvasNoteBuffer
    private var textView: CanvasNoteTextView { buffer.textView }

    // Set by the card.
    var theme: RafuTheme?
    var showsFormatBar = true { didSet { if !showsFormatBar { closeBar() } } }
    var targets: () -> [CanvasNoteMentionTarget] = { [] }
    /// Calls back one time when the board moves or zooms.
    var watchBoard: (@escaping @MainActor () -> Void) -> Void = { _ in }

    private(set) var menu: CanvasNoteMenuModel?
    private(set) var bar: CanvasNoteBarModel?
    private var menuPanel: CanvasNotePanel?
    private var barPanel: CanvasNotePanel?
    /// The user typed `/` or `@`, and did not close the menu.
    private var wantsMenu = false
    private var trigger: CanvasNoteTrigger?
    /// Where the menu of a block goes: screen points.
    private var blockAnchor: CGRect = .zero
    private var clickMonitor: Any?

    private let grip = CanvasNoteGrip()
    private let dropLine = CanvasNoteDropLineView()
    private var gripBlock: Int?
    private var outline: (revision: UInt64, value: CanvasNoteOutline)?
    private var dragPlace: Int?

    init(buffer: CanvasNoteBuffer) {
        self.buffer = buffer
        super.init()
        grip.tools = self
        grip.isHidden = true
        dropLine.isHidden = true
        buffer.textView.addSubview(grip)
        buffer.textView.addSubview(dropLine)
        buffer.scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: buffer.scrollView.contentView)
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        menuPanel?.dismiss()
        barPanel?.dismiss()
    }

    private var currentOutline: CanvasNoteOutline {
        if let outline, outline.revision == buffer.revision { return outline.value }
        let value = CanvasNoteOutline(textView.string)
        outline = (buffer.revision, value)
        return value
    }

    // MARK: Events of the text

    /// The user typed. Undo, a command and an agent do not open a menu.
    func typed(_ text: String) {
        if text == "/" || text == "@" { wantsMenu = true }
        refreshMenu()
    }

    /// The text changed in any way.
    func textChanged() {
        if menu?.kind == .block { closeMenu() }
        hideGrip()
    }

    func selectionChanged() {
        guard buffer.model.isEditing else { return }
        if menu?.kind != .block { refreshMenu() }
        if NSEvent.pressedMouseButtons == 0 { refreshBar() } else { closeBar() }
    }

    @objc private func scrolled() {
        hideGrip()
        placeMenu()
        placeBar()
    }

    func closeAll() {
        closeMenu()
        closeBar()
        hideGrip()
    }

    /// Keys for an open menu. True when the menu took the key.
    func handleKey(_ keyCode: UInt16, hasModifiers: Bool) -> Bool {
        guard let menu, !hasModifiers, !textView.hasMarkedText() else { return false }
        switch keyCode {
        case 125: menu.step(1)
        case 126: menu.step(-1)
        case 36, 76, 48:
            guard let item = menu.selected else {
                closeMenu()
                return false
            }
            menu.pick(item)
        case 53: closeMenu()
        default: return false
        }
        return true
    }

    // MARK: Slash menu

    private func refreshMenu() {
        guard menu?.kind != .block else { return }
        // The filter waits while an input method composes a word.
        guard wantsMenu, !textView.hasMarkedText() else { return }
        let selection = textView.selectedRange()
        guard buffer.model.isEditing, textView.isEditable || textView.window == nil,
            selection.length == 0,
            let found = CanvasNoteTrigger.find(in: textView.string, caret: selection.location),
            trigger == nil || trigger?.range.location == found.range.location
        else {
            closeMenu()
            return
        }
        trigger = found
        let items =
            found.kind == .slash
            ? CanvasNoteMenuItem.filtered(found.query)
            : CanvasNoteMenuItem.mentions(targets(), found.query)
        let kind: CanvasNoteMenuModel.Kind = found.kind == .slash ? .slash : .mention
        if let menu, menu.kind == kind {
            menu.show(items)
        } else {
            open(CanvasNoteMenuModel(kind: kind, items: items) { [weak self] in self?.pick($0) })
        }
        placeMenu()
    }

    private func pick(_ item: CanvasNoteMenuItem) {
        guard let trigger, !textView.hasMarkedText() else { return }
        let caret = textView.selectedRange().location
        let range = NSRange(
            location: trigger.range.location, length: max(0, caret - trigger.range.location))
        closeMenu()
        switch item.action {
        case .block(let kind):
            buffer.apply(
                CanvasNoteBlockEdits.insert(kind, in: textView.string, trigger: range),
                actionName: "Insert \(item.title)")
        case .mention:
            insert("@", in: range, name: "Insert Link")
            typed("@")
        case .link(let target):
            insert(target.markdown + " ", in: range, name: "Insert Link")
        case .moveUp, .moveDown, .duplicate, .delete: break
        }
    }

    private func insert(_ text: String, in range: NSRange, name: String) {
        buffer.replace(
            range, with: text,
            selecting: NSRange(location: range.location + text.utf16.count, length: 0),
            actionName: name)
    }

    // MARK: Block menu

    func showGripMenu() {
        guard let gripBlock, let window = textView.window else { return }
        let frame = window.convertToScreen(grip.convert(grip.bounds, to: nil))
        showBlockMenu(gripBlock, anchor: frame)
    }

    /// `anchor` is in screen points. `turnOnly` is for the button in the bar.
    func showBlockMenu(_ block: Int, anchor: CGRect, turnOnly: Bool = false) {
        closeMenu()
        guard currentOutline.blocks.indices.contains(block) else { return }
        var items = CanvasNoteMenuItem.block(currentOutline.blocks[block].kind)
        if turnOnly {
            items.removeAll { if case .block = $0.action { false } else { true } }
            guard !items.isEmpty else {
                NSSound.beep()
                return
            }
        }
        blockAnchor = anchor
        open(
            CanvasNoteMenuModel(kind: .block, items: items) { [weak self] item in
                self?.closeMenu()
                self?.perform(item.action, on: block)
            })
        clickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self, let menuPanel else { return event }
            if event.type == .keyDown {
                let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if handleKey(event.keyCode, hasModifiers: !keys.isEmpty) { return nil }
                closeMenu()
                return event
            }
            if event.window !== menuPanel { closeMenu() }
            return event
        }
        placeMenu()
    }

    @discardableResult
    func perform(_ action: CanvasNoteMenuItem.Action, on block: Int) -> Bool {
        let source = textView.string
        let outline = currentOutline
        guard outline.blocks.indices.contains(block), !textView.hasMarkedText() else {
            return false
        }
        let place = outline.siblings(of: block).firstIndex(of: block) ?? 0
        switch action {
        case .block(let kind):
            return buffer.apply(
                CanvasNoteBlockEdits.turn(block, into: kind, in: source, outline: outline),
                actionName: "Turn Block")
        case .moveUp: return move(block, to: place - 1)
        case .moveDown: return move(block, to: place + 1)
        case .duplicate:
            return buffer.apply(
                CanvasNoteBlockEdits.duplicate(block, in: source, outline: outline),
                actionName: "Duplicate Block")
        case .delete:
            return buffer.apply(
                CanvasNoteBlockEdits.delete(block, in: source, outline: outline),
                actionName: "Delete Block")
        case .mention, .link: return false
        }
    }

    @discardableResult
    func move(_ block: Int, to place: Int) -> Bool {
        let outline = currentOutline
        guard outline.blocks.indices.contains(block), !textView.hasMarkedText() else {
            return false
        }
        let range = outline.blocks[block].range
        let caret = textView.selectedRange()
        let isInside =
            NSLocationInRange(caret.location, range) || caret.location == NSMaxRange(range)
        return buffer.apply(
            CanvasNoteBlockEdits.move(
                block, to: place, in: textView.string, outline: outline,
                selection: isInside ? caret : nil), actionName: "Move Block")
    }

    /// Option-Up and Option-Down.
    func moveSelection(_ step: Int) {
        guard !textView.hasMarkedText() else { return }
        let moved = buffer.apply(
            CanvasNoteBlockEdits.move(
                step, in: textView.string, selection: textView.selectedRange()),
            actionName: "Move Block")
        if moved { textView.scrollRangeToVisible(textView.selectedRange()) }
    }

    // MARK: Menu panel

    private func open(_ model: CanvasNoteMenuModel) {
        menuPanel?.dismiss()
        menu = model
        closeBar()
        if let theme {
            menuPanel = CanvasNotePanel(
                CanvasNoteMenuView(model: model), theme: theme, title: "Blocks")
        }
        watchBoard { [weak self] in self?.closeAll() }
    }

    private func placeMenu() {
        guard let menu, let menuPanel, let parent = textView.window ?? NSApp.keyWindow else {
            return
        }
        var anchor = blockAnchor
        if menu.kind != .block {
            guard let trigger, let rect = visibleRect(of: trigger.range) else {
                if textView.window != nil { closeMenu() }
                return
            }
            anchor = rect
        }
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        menuPanel.show(over: parent) {
            CanvasNotePanelPlace.menu($0, anchor: anchor, screen: screen)
        }
    }

    func closeMenu() {
        wantsMenu = false
        trigger = nil
        menu = nil
        menuPanel?.dismiss()
        menuPanel = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    /// The first line of a range in screen points, or nil when it is not in view.
    private func visibleRect(of range: NSRange) -> CGRect? {
        guard let window = textView.window else { return nil }
        let rect = textView.firstRect(forCharacterRange: range, actualRange: nil)
        let clip = buffer.scrollView.contentView
        let shown = window.convertToScreen(clip.convert(clip.bounds, to: nil))
        return rect.intersects(shown.insetBy(dx: -2, dy: -2)) ? rect : nil
    }

    // MARK: Format bar

    func refreshBar() {
        guard bar?.isLink != true else { return }
        let selection = textView.selectedRange()
        guard showsFormatBar, menu == nil, buffer.model.isEditing, !textView.hasMarkedText(),
            selection.length > 0,
            textView.window.map({ $0.firstResponder === textView }) ?? true,
            !(textView.string as NSString).substring(with: selection)
                .allSatisfy(\.isWhitespace), !isCode(selection.location)
        else {
            closeBar()
            return
        }
        if bar == nil {
            let model = CanvasNoteBarModel(
                perform: { [weak self] in self?.buffer.perform($0) },
                showTurnMenu: { [weak self] in self?.showTurnMenu() },
                beginLink: { [weak self] in self?.beginLink() },
                endLink: { [weak self] in self?.endLink($0) })
            bar = model
            if let theme {
                barPanel = CanvasNotePanel(
                    CanvasNoteSelectionBar(model: model), theme: theme, title: "Format")
            }
            watchBoard { [weak self] in self?.closeAll() }
        }
        placeBar()
    }

    private func isCode(_ offset: Int) -> Bool {
        let outline = currentOutline
        guard let index = outline.index(at: offset),
            case .code = outline.blocks[index].kind
        else { return false }
        return true
    }

    private func placeBar() {
        guard bar != nil, let barPanel, let parent = textView.window else { return }
        guard let anchor = visibleRect(of: textView.selectedRange()) else {
            closeBar()
            return
        }
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        barPanel.show(over: parent) {
            CanvasNotePanelPlace.bar($0, anchor: anchor, screen: screen)
        }
    }

    func closeBar() {
        guard bar != nil else { return }
        bar = nil
        if barPanel?.isKeyWindow == true { textView.window?.makeKey() }
        barPanel?.dismiss()
        barPanel = nil
    }

    private func showTurnMenu() {
        let selection = textView.selectedRange()
        guard let block = currentOutline.index(at: selection.location) else { return }
        showBlockMenu(block, anchor: visibleRect(of: selection) ?? .zero, turnOnly: true)
    }

    private func beginLink() {
        bar?.isLink = true
        barPanel?.takesKeys = true
        placeBar()
        barPanel?.makeKey()
    }

    private func endLink(_ address: String?) {
        let selection = textView.selectedRange()
        closeBar()
        guard let address,
            let result = CanvasNoteLinkEdit.apply(
                address, to: textView.string, selection: selection)
        else { return }
        buffer.apply(result, actionName: "Link")
    }

    // MARK: Block handle in Edit mode

    func pointerMoved(to point: CGPoint) {
        guard dragPlace == nil, buffer.model.isEditing, textView.isEditable,
            let offset = textView.offset(atHeight: point.y),
            let block = currentOutline.index(at: offset)
        else {
            if dragPlace == nil { hideGrip() }
            return
        }
        guard block != gripBlock || grip.isHidden else { return }
        gripBlock = block
        guard
            let line = textView.firstLine(at: currentOutline.blocks[block].range.location)
        else { return }
        let right = textView.textContainerOrigin.x - (textView.noteLayout.gutter > 20 ? 6 : 1)
        grip.setFrameOrigin(NSPoint(x: right - grip.frame.width, y: line.midY - 10))
        if let palette = theme?.palette {
            grip.color = NSColor(palette.textMuted)
            grip.hoverColor = NSColor(palette.textPrimary)
            grip.fill = NSColor(palette.hover)
        }
        grip.isHidden = false
        grip.needsDisplay = true
    }

    /// The pointer can leave the text for the handle, which is in the view.
    func pointerLeft() {
        guard dragPlace == nil else { return }
        let point = textView.window.map {
            textView.convert($0.mouseLocationOutsideOfEventStream, from: nil)
        }
        if point.map({ !textView.visibleRect.contains($0) }) ?? true { hideGrip() }
    }

    private func hideGrip() {
        guard dragPlace == nil else { return }
        grip.isHidden = true
        gripBlock = nil
    }

    func beginDrag() {
        guard let gripBlock else { return }
        closeMenu()
        closeBar()
        dragPlace =
            currentOutline.siblings(of: gripBlock).firstIndex(of: gripBlock) ?? 0
        setDim(true)
    }

    func drag(to y: CGFloat) {
        guard let gripBlock, dragPlace != nil else { return }
        let outline = currentOutline
        let family = outline.siblings(of: gripBlock)
        let frames = family.compactMap { textView.frame(of: outline.blocks[$0].range) }
        guard frames.count == family.count, let from = family.firstIndex(of: gripBlock),
            let last = frames.last
        else { return }
        let gap = CanvasNoteDrop.gap(at: y, frames: frames.map { $0.minY...max($0.minY, $0.maxY) })
        dragPlace = CanvasNoteDrop.place(gap: gap, from: from)
        let palette = theme?.palette
        let origin = textView.textContainerOrigin
        dropLine.show(
            at: NSRect(
                x: origin.x, y: (gap < frames.count ? frames[gap].minY : last.maxY) - 1,
                width: textView.textContainer?.size.width ?? 100, height: 2),
            colors: palette.map { [NSColor($0.accent), NSColor($0.violet)] }
                ?? [.labelColor, .labelColor])
    }

    func endDrag() {
        guard let gripBlock, let place = dragPlace else { return }
        setDim(false)
        dragPlace = nil
        dropLine.isHidden = true
        move(gripBlock, to: place)
        hideGrip()
    }

    /// A drawing attribute only: the text does not change.
    private func setDim(_ isDim: Bool) {
        guard let gripBlock, let layout = textView.textLayoutManager,
            let content = layout.textContentManager
        else { return }
        let range = currentOutline.blocks[gripBlock].range
        guard
            let start = content.location(content.documentRange.location, offsetBy: range.location),
            let end = content.location(start, offsetBy: range.length),
            let span = NSTextRange(location: start, end: end)
        else { return }
        if isDim {
            let color = (textView.textColor ?? .labelColor).withAlphaComponent(0.35)
            layout.addRenderingAttribute(.foregroundColor, value: color, for: span)
        } else {
            layout.removeRenderingAttribute(.foregroundColor, for: span)
        }
    }
}

/// A link over the selected words, from the field in the format bar.
nonisolated enum CanvasNoteLinkEdit {
    static func apply(_ address: String, to source: String, selection: NSRange)
        -> CanvasNoteFormatResult?
    {
        var address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = source as NSString
        guard !address.isEmpty, selection.length > 0, NSMaxRange(selection) <= text.length,
            address.rangeOfCharacter(from: .newlines) == nil
        else { return nil }
        let words = text.substring(with: selection)
        guard words.rangeOfCharacter(from: .newlines) == nil else { return nil }
        let isPath = address.hasPrefix("/") || address.hasPrefix("./") || address.hasPrefix("#")
        if !isPath,
            address.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) == nil
        {
            address = "https://" + address
        }
        for (sign, code) in [(" ", "%20"), ("(", "%28"), (")", "%29"), ("<", "%3C")] {
            address = address.replacingOccurrences(of: sign, with: code)
        }
        return CanvasNoteFormatResult(
            range: selection, replacement: "[\(words)](\(address))",
            selection: NSRange(location: selection.location + 1, length: selection.length))
    }
}
