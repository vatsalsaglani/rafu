import AppKit
import RafuCore
import SwiftUI

/// The icon and the cover of a note.
extension WorkspaceSession {
    /// `anchor` is in screen points. Nil: the top of the note.
    func showNotePicker(
        _ picker: CanvasNoteTools.Picker, for id: CanvasCardID, on board: CanvasBoardState,
        anchor: CGRect?
    ) {
        guard let card = board.cards.first(where: { $0.id == id }),
            let buffer = canvasResources[board.id]?.note(for: card)
        else { return }
        let rows = buffer.rowFrames.anchor
        let window = buffer.model.isEditing ? buffer.textView.window : rows?.window
        let anchor =
            anchor ?? (buffer.model.isEditing ? buffer.scrollView : rows).flatMap(Self.top)
            ?? CGRect(origin: NSEvent.mouseLocation, size: .zero)
        switch picker {
        case .icons:
            buffer.tools.showIcons(
                anchor: anchor, over: window,
                icon: CanvasNoteHeaderIcon(emoji: buffer.model.titleIcon, symbol: card.noteIcon)
            ) { [weak self, weak board] icon in
                guard let self, let board else { return }
                setNoteIcon(icon, of: id, on: board)
            }
        case .covers:
            buffer.tools.showCovers(
                anchor: anchor, over: window, cover: CanvasNoteCoverChoice(card: card)
            ) { [weak self, weak board] item in
                guard let self, let board else { return }
                switch item {
                case .cover(let cover): setNoteCover(.drawn(cover), of: id, on: board)
                case .upload: chooseNoteCover(for: id, on: board.id)
                case .remove: setNoteCover(nil, of: id, on: board)
                }
            }
        }
    }

    private static func top(of view: NSView) -> CGRect? {
        guard let window = view.window else { return nil }
        let shown = window.convertToScreen(view.convert(view.visibleRect, to: nil))
        return CGRect(x: shown.minX + 32, y: shown.maxY - 24, width: 0, height: 0)
    }

    /// Each choice is one Undo step of the note. An emoji goes into the title
    /// and wins, so a symbol below it stays until the user removes the icon.
    func setNoteIcon(
        _ icon: CanvasNoteHeaderIcon?, of id: CanvasCardID, on board: CanvasBoardState
    ) {
        guard let card = board.cards.first(where: { $0.id == id }),
            let buffer = canvasResources[board.id]?.note(for: card)
        else { return }
        let hasEmoji = CanvasNoteTitleIcon.find(inNote: buffer.markdown) != nil
        switch icon {
        case .emoji(let emoji):
            if !buffer.tools.setIcon(emoji, title: card.title) {
                board.showNotice("Rafu could not put the icon in the title of this note.")
            }
        case .symbol(let name): setSymbol(name)
        case nil: setSymbol(nil)
        }

        func setSymbol(_ symbol: String?) {
            guard hasEmoji || card.noteIcon != symbol else { return }
            _ = buffer.asOneStep {
                // An input method can refuse the change of the text.
                guard !hasEmoji || buffer.tools.setIcon(nil, title: card.title) else {
                    return false
                }
                return setNoteValue(
                    \.noteIcon, to: symbol, name: symbol == nil ? "Remove Icon" : "Change Icon",
                    of: id, on: board)
            }
        }
    }

    @discardableResult
    func setNoteCover(
        _ cover: CanvasNoteCoverChoice?, of id: CanvasCardID, on board: CanvasBoardState
    ) -> Bool {
        setNoteValue(
            \.noteCover, to: cover?.value, name: cover == nil ? "Remove Cover" : "Change Cover",
            of: id, on: board)
    }

    /// The value is not in the Markdown. The board has the step, and the note
    /// has it too, because Undo goes to the note while the note has the keys.
    @discardableResult
    private func setNoteValue(
        _ path: WritableKeyPath<CanvasCard, String?>, to value: String?, name: String,
        of id: CanvasCardID, on board: CanvasBoardState
    ) -> Bool {
        guard let card = board.cards.first(where: { $0.id == id }) else { return false }
        let old = card[keyPath: path]
        guard old != value else { return true }
        do {
            try board.edit { document in
                guard let index = document.cards.firstIndex(where: { $0.id == id }) else { return }
                document.cards[index][keyPath: path] = value
            }
        } catch {
            board.showNotice(error.localizedDescription)
            return false
        }
        canvasResources[board.id]?.note(for: card)?.rememberCardChange(name) {
            [weak self, weak board] in
            guard let self, let board else { return }
            setNoteValue(path, to: old, name: name, of: id, on: board)
        }
        return true
    }
}

extension CanvasCard {
    /// The text of a note and its cover: what can name a picture file.
    nonisolated var noteTexts: [String] {
        guard case .note(let text) = content else { return [] }
        return [text] + (noteCover.map { [$0] } ?? [])
    }
}

extension CanvasNoteBuffer {
    /// Paste in Read mode. The picture goes to the last place of the caret, or
    /// to the end of a note that had none. False: no picture to paste.
    @discardableResult
    func pastePicture(from pasteboard: NSPasteboard) -> Bool {
        guard !model.isEditing, let pictures = CanvasNotePasteboard.pictures(pasteboard),
            let add = textView.addPictures
        else { return false }
        if textView.selectedRange().location == 0 {
            textView.setSelectedRange(
                NSRange(location: (textView.string as NSString).length, length: 0))
        }
        guard model.beginEditing() else { return false }
        add(pictures)
        return true
    }
}

/// The picker of the agent profiles, at the size of a panel of a note.
struct CanvasNoteIconList: View {
    let icon: CanvasNoteHeaderIcon?
    let recents: AgentProfileIconRecents
    /// `isLast` is false for a random icon: the user can ask for another one.
    let pick: (_ icon: CanvasNoteHeaderIcon?, _ isLast: Bool) -> Void
    let close: () -> Void

    var body: some View {
        AgentProfileIconPicker(
            icon: icon?.profileIcon, canRemove: icon != nil, recents: recents
        ) { icon, isRandom in
            pick(icon.map(CanvasNoteHeaderIcon.init), !isRandom)
        } close: {
            close()
        }
        .rafuFrame(height: 400)
        .canvasNotePickerSurface()
    }
}
