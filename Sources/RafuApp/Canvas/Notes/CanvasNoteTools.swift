import AppKit
import SwiftUI

/// Where a board shows a card: a menu above the card is right only for this.
nonisolated struct CanvasNoteBoardPlace: Equatable {
    var viewport: CanvasViewport
    /// Also during a drag. Nil when the card is gone.
    var rect: CanvasRect?
}

/// The slash menu, the block menu, the format bar and the block handle of one
/// note. It owns no text: each command is one `CanvasNoteBuffer.apply`, so it
/// is one undo step and it obeys the size limit.
final class CanvasNoteTools: NSObject {
    private unowned let buffer: CanvasNoteBuffer
    private var textView: CanvasNoteTextView { buffer.textView }

    // Set by the card.
    var theme: RafuTheme?
    var showsFormatBar = true { didSet { if !showsFormatBar { closeBar() } } }
    /// The mouse buttons that are down. A test gives its own, so that the mouse
    /// of the person at the Mac does not change its result.
    var pressedMouseButtons: () -> Int = { NSEvent.pressedMouseButtons }
    var targets: () -> [CanvasNoteMentionTarget] = { [] }
    /// Opens the panel that chooses a picture for the place of the caret.
    var choosePicture: () -> Void = {}
    /// Opens the icon list or the cover gallery. Nil: at the top of the note.
    var openPicker: (Picker, _ anchor: CGRect?) -> Void = { _, _ in }
    /// What the board has for a link.
    var node: (UUID) -> CanvasNoteNode = { _ in .card }
    /// Shows the card that a link names.
    var openNode: (UUID) -> Void = { _ in }
    /// Covers and icons are on, so the slash menu has them.
    var hasHeader = true
    /// Where the board shows the card. Nil: the note is not on a board.
    var boardPlace: @MainActor () -> CanvasNoteBoardPlace? = { nil }

    private(set) var menu: CanvasNoteMenuModel?
    private(set) var bar: CanvasNoteBarModel?
    private var menuPanel: CanvasNotePanel?
    private var barPanel: CanvasNotePanel?
    private var menuWatch: BoardWatch?
    private var barWatch: BoardWatch?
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
    private var pictureTools: CanvasNotePictureToolsHost?
    private var fresh: CanvasNoteFreshView?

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
        if let pickerMonitor { NSEvent.removeMonitor(pickerMonitor) }
        menuPanel?.dismiss()
        barPanel?.dismiss()
        pickerPanel?.dismiss()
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
        hidePictureTools()
    }

    func selectionChanged() {
        guard buffer.model.isEditing else { return }
        if menu?.kind != .block { refreshMenu() }
        if pressedMouseButtons() == 0 { refreshBar() } else { closeBar() }
    }

    @objc private func scrolled() {
        hideGrip()
        hidePictureTools()
        placeMenu()
        placeBar()
    }

    func closeAll() {
        closeMenu()
        closeBar()
        hideGrip()
        hidePictureTools()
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
            ? CanvasNoteMenuItem.filtered(found.query, hasHeader: hasHeader)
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
        // The menu has the place of the words; without them it is not known.
        let anchor = visibleRect(of: range)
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
        case .choose(let picker):
            insert("", in: range, name: "Typing")
            openPicker(picker, anchor)
        case .moveUp, .moveDown, .duplicate, .delete: break
        }
    }

    private func insert(_ text: String, in range: NSRange, name: String) {
        buffer.replace(
            range, with: text,
            selecting: NSRange(location: range.location + text.utf16.count, length: 0),
            actionName: name)
    }

    // MARK: The icon and the cover

    nonisolated enum Picker: Equatable, Sendable { case icons, covers }

    /// Which of the two panels is open.
    private(set) var picker: Picker?
    private(set) var pickerPanel: CanvasNotePanel?
    private var pickerMonitor: Any?
    private var pickerWatch: BoardWatch?

    /// The icons of the agent profiles, below `anchor` in screen points. `pick`
    /// gets nil for no icon.
    func showIcons(
        anchor: CGRect, over window: NSWindow?, icon: CanvasNoteHeaderIcon?,
        recents: AgentProfileIconRecents = .standard,
        pick: @escaping (CanvasNoteHeaderIcon?) -> Void
    ) {
        show(
            .icons, title: "Icons", anchor: anchor, over: window,
            CanvasNoteIconList(icon: icon, recents: recents) { [weak self] icon, isLast in
                if isLast { self?.closePicker() }
                pick(icon)
            } close: { [weak self] in
                self?.closePicker()
            })
    }

    func showCovers(
        anchor: CGRect, over window: NSWindow?, cover: CanvasNoteCoverChoice?,
        choose: @escaping (CanvasNoteCoverGalleryModel.Item) -> Void
    ) {
        let model = CanvasNoteCoverGalleryModel(selected: cover) { [weak self] item in
            self?.closePicker()
            choose(item)
        }
        show(
            .covers, title: "Covers", anchor: anchor, over: window,
            CanvasNoteCoverGallery(
                model: model,
                picture: cover?.picture.flatMap { buffer.pictures.image(for: $0) }
            ) { [weak self] in self?.closePicker() })
    }

    private func show(
        _ kind: Picker, title: String, anchor: CGRect, over window: NSWindow?, _ content: some View
    ) {
        closePicker()
        closeMenu()
        closeBar()
        guard let theme, let parent = window ?? NSApp.keyWindow else { return }
        let panel = CanvasNotePanel(content, theme: theme, title: title)
        panel.takesKeys = true
        picker = kind
        pickerPanel = panel
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        panel.show(over: parent) {
            CanvasNotePanelPlace.menu($0, anchor: anchor, screen: screen)
        }
        panel.makeKey()
        pickerWatch = watchBoard { [weak self] in self?.closePicker() }
        pickerMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self, let pickerPanel, event.window !== pickerPanel else { return event }
            closePicker()
            // Escape closes the panel and nothing else.
            return event.type == .keyDown && event.keyCode == 53 ? nil : event
        }
    }

    func closePicker() {
        guard let panel = pickerPanel else { return }
        picker = nil
        pickerPanel = nil
        pickerWatch = nil
        if let pickerMonitor { NSEvent.removeMonitor(pickerMonitor) }
        pickerMonitor = nil
        // The text view kept its place in the window: the user types on.
        if panel.isKeyWindow { panel.parent?.makeKey() }
        panel.dismiss()
    }

    /// Puts the emoji in the title, or takes it away.
    @discardableResult
    func setIcon(_ emoji: String?, title: String) -> Bool {
        guard
            let change = CanvasNoteTitleIcon.set(
                emoji, in: textView.string, title: title, selection: textView.selectedRange())
        else { return false }
        let made = buffer.apply(change, actionName: emoji == nil ? "Remove Icon" : "Change Icon")
        if made {
            buffer.model.refreshTitleIcon()
            if !buffer.model.isEditing { buffer.model.invalidateReadView() }
        }
        return made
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
        case .mention, .link, .choose: return false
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

    // MARK: The board moves

    private typealias BoardWatch = LiveActivityObservation<CanvasNoteBoardPlace?>

    /// Calls `close` when the card is at another place than now. It compares
    /// the place, because observation also tells about each edit and save.
    /// Without its owner the watch does nothing.
    private func watchBoard(_ close: @escaping @MainActor () -> Void) -> BoardWatch {
        let start = boardPlace()
        let watch = BoardWatch(read: boardPlace) { if $0 != start { close() } }
        watch.start()
        return watch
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
        menuWatch = watchBoard { [weak self] in self?.closeMenu() }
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
        menuWatch = nil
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
                .allSatisfy(\.isWhitespace), !isCode(selection.location),
            !isEmptyFrame(selection)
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
            barWatch = watchBoard { [weak self] in self?.closeBar() }
        }
        placeBar()
    }

    private func isEmptyFrame(_ selection: NSRange) -> Bool {
        (textView.string as NSString).substring(with: selection) == CanvasNotePicture().markdown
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
        barWatch = nil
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
        showPictureTools(at: point)
        showWhatIsBelow(point)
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

    /// A button has the pointing hand, and a link tells where it goes.
    private func showWhatIsBelow(_ point: CGPoint) {
        let widget = buffer.model.isEditing ? textView.live?.widget(at: point) : nil
        var help: String?
        switch widget?.kind {
        case .emptyFrame, .checkbox, .callout: NSCursor.pointingHand.set()
        case .mention(let mention, let node):
            help = node.help(mention.name)
            if NSEvent.modifierFlags.contains(.command) { NSCursor.pointingHand.set() }
        default: break
        }
        if textView.toolTip != help { textView.toolTip = help }
    }

    /// The pointer can leave the text for the handle, which is in the view.
    func pointerLeft() {
        guard dragPlace == nil else { return }
        let point = textView.window.map {
            textView.convert($0.mouseLocationOutsideOfEventStream, from: nil)
        }
        if point.map({ !textView.visibleRect.contains($0) }) ?? true {
            hideGrip()
            hidePictureTools()
        }
    }

    // MARK: Things drawn in the text

    /// A check box, the icon of a callout, or the frame that asks for a
    /// picture. False: the click sets the caret.
    /// `follows`: Command is down, or VoiceOver presses the link.
    func click(at point: CGPoint, follows: Bool = false) -> Bool {
        guard buffer.model.isEditing, textView.isEditable, !textView.hasMarkedText(),
            let widget = textView.live?.widget(at: point)
        else { return false }
        switch widget.kind {
        case .mention(let mention, let node):
            guard follows else { return false }
            if case .missing = node { NSSound.beep() } else { openNode(mention.node) }
            return true
        case .checkbox: return buffer.toggleCheck(at: widget.offset + 1)
        case .callout:
            let outline = currentOutline
            guard let block = outline.index(at: widget.offset) else { return false }
            // The caret of the user stays: a kind has its own length.
            let caret = textView.selectedRange()
            guard
                let change = CanvasNoteBlockEdits.nextCallout(
                    outline.blocks[block], in: textView.string)
            else { return false }
            let growth =
                caret.location >= NSMaxRange(change.range)
                ? change.replacement.utf16.count - change.range.length : 0
            return buffer.replace(
                change.range, with: change.replacement,
                selecting: NSRange(location: caret.location + growth, length: caret.length),
                actionName: "Change Callout")
        case .emptyFrame:
            fillFrame(at: widget.offset)
            return true
        case .picture: return false
        }
    }

    /// The panel that chooses the picture for the frame at `offset`.
    func fillFrame(at offset: Int) {
        textView.setSelectedRange(NSRange(location: offset, length: 0))
        choosePicture()
    }

    private func showPictureTools(at point: CGPoint) {
        if pictureTools?.isDragging == true { return }
        guard buffer.model.isEditing, textView.isEditable, let theme,
            !textView.noteLayout.isCard,
            let widget = textView.live?.visibleWidgets().first(where: {
                if case .picture = $0.kind {
                    $0.frame.insetBy(dx: -6, dy: 0).contains(point)
                } else {
                    false
                }
            }), case .picture(let picture) = widget.kind
        else {
            hidePictureTools()
            return
        }
        let host = pictureTools ?? CanvasNotePictureToolsHost()
        if pictureTools == nil {
            textView.addSubview(host)
            pictureTools = host
        }
        host.show(
            picture, frame: widget.frame, offset: widget.offset,
            width: textView.textContainer?.size.width ?? widget.frame.width, theme: theme
        ) { [weak self] in self?.change($0, at: widget.offset) }
    }

    /// Changes the picture of the line at `offset`.
    func change(_ change: CanvasNotePictureEdits.Change, at offset: Int) {
        hidePictureTools()
        let outline = currentOutline
        guard let block = outline.index(at: offset) else { return }
        let isRemoval = change == .remove
        buffer.apply(
            CanvasNotePictureEdits.change(
                change, of: block, in: textView.string, outline: outline),
            actionName: isRemoval ? "Remove Image" : "Change Image")
    }

    private func hidePictureTools() {
        guard pictureTools?.isDragging != true else { return }
        pictureTools?.removeFromSuperview()
        pictureTools = nil
    }

    // MARK: The change of an agent

    /// Marks the new lines in Edit mode. Read mode marks its rows itself.
    func showFresh() {
        hideFresh()
        guard buffer.model.isEditing else { return }
        let view = CanvasNoteFreshView()
        textView.addSubview(view, positioned: .below, relativeTo: grip)
        fresh = view
        placeWidgets()
        view.appear(buffer.agentChanges.motion)
    }

    func fadeFresh() { fresh?.fade() }

    func hideFresh() {
        fresh?.removeFromSuperview()
        fresh = nil
    }

    func placeWidgets() {
        guard let fresh, let theme else { return }
        let source = textView.string
        let left = textView.textContainerOrigin.x - textView.noteLayout.gutter
        let width = textView.noteLayout.gutter + (textView.textContainer?.size.width ?? 0)
        fresh.frame = textView.bounds
        fresh.show(
            buffer.agentChanges.freshLines.rangeView.compactMap { lines in
                let start = CanvasNoteMarkdown.offset(ofLine: lines.lowerBound, in: source)
                let end = CanvasNoteMarkdown.offset(ofLine: lines.upperBound, in: source)
                guard
                    let frame = textView.frame(
                        of: NSRange(location: start, length: max(0, end - start)))
                else { return nil }
                return CGRect(x: left, y: frame.minY, width: width, height: frame.height)
            }, color: NSColor(theme.palette.violet))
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
        showDropLine(gap < frames.count ? frames[gap].minY : last.maxY)
    }

    /// Nil hides it.
    func showDropLine(_ y: CGFloat?) {
        guard let y else {
            dropLine.isHidden = true
            return
        }
        dropLine.show(
            at: NSRect(
                x: textView.textContainerOrigin.x, y: y - 1,
                width: textView.textContainer?.size.width ?? 100, height: 2),
            colors: theme.map { [NSColor($0.palette.accent), NSColor($0.palette.violet)] }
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
