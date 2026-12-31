import AppKit
import SwiftUI

/// What a key does on the frame surface.
enum ChatFrameKey: Equatable {
    case tool(CanvasWhiteboardToolKind)
    case icons
    case escape
    case delete
    case move(dx: Double, dy: Double)
    case selectAll
    case undo
    case redo
    case fit
    case zoomIn
    case zoomOut
    /// N, T, F, W and G work on the board only. Here they do nothing.
    case boardOnly

    /// Command letters go by the character, so they work with Shift and Caps
    /// Lock ("Z") and on each keyboard layout. A layout with no Latin letters
    /// goes by the key code.
    static func match(keyCode: UInt16, characters: String?, flags: NSEvent.ModifierFlags)
        -> ChatFrameKey?
    {
        let flags = flags.intersection([.command, .option, .control, .shift])
        let character = characters?.count == 1 ? characters?.lowercased().first : nil
        if flags.contains(.command) {
            guard !flags.contains(.option), !flags.contains(.control) else { return nil }
            let letter = character?.isASCII == true ? character : letters[keyCode]
            switch (letter, flags.contains(.shift)) {
            case ("z", false): return .undo
            case ("z", true): return .redo
            case ("a", false): return .selectAll
            case ("0", false): return .fit
            // "+" needs Shift on many layouts.
            case ("+", _), ("=", _): return .zoomIn
            case ("-", _), ("_", _): return .zoomOut
            default: return nil
            }
        }
        guard !flags.contains(.option), !flags.contains(.control) else { return nil }
        let step = flags.contains(.shift) ? 40.0 : 8.0
        switch keyCode {
        case 123: return .move(dx: -step, dy: 0)
        case 124: return .move(dx: step, dy: 0)
        case 125: return .move(dx: 0, dy: step)
        case 126: return .move(dx: 0, dy: -step)
        case 53: return .escape
        case 51, 117: return .delete
        default: break
        }
        guard flags.isEmpty, let character else { return nil }
        if let tool = CanvasWhiteboardToolKind.matching(key: character) { return .tool(tool) }
        if character == CanvasBoardKeyMap.serviceIconKey { return .icons }
        if CanvasBoardKeyMap.addKeys.values.contains(character)
            || CanvasBoardKeyMap.paletteItemKeys.values.contains(character)
        {
            return .boardOnly
        }
        return nil
    }

    private static let letters: [UInt16: Character] = [6: "z", 0: "a", 29: "0"]

    /// A key that must not repeat while it is down.
    var isOnce: Bool {
        switch self {
        case .move, .undo, .redo, .zoomIn, .zoomOut: false
        default: true
        }
    }
}

/// Gives the keyboard to the surface.
@MainActor
final class ChatFrameKeyFocus {
    fileprivate weak var view: ChatFrameKeys.Host?
    private var isWaiting = false

    /// Takes the keyboard now, or when the surface comes in its window: a panel
    /// that opens has no view yet.
    func takeWhenReady() {
        isWaiting = view?.window == nil
        take()
    }

    fileprivate func isReady() {
        guard isWaiting else { return }
        isWaiting = false
        // Not in the middle of the update that adds the view.
        Task { take() }
    }

    func take() {
        guard let view, let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }

    /// After a tool or a text item is ready. A click in the name field ends
    /// the text item too, and that field then keeps the keyboard.
    func takeBack() {
        if let text = view?.window?.firstResponder as? NSText, text.isFieldEditor { return }
        take()
    }
}

/// The view that has the keyboard while the user works in the frame. It uses
/// no event monitor, so a key goes only to the surface that has the focus, and
/// never to the board or to a text field.
struct ChatFrameKeys: NSViewRepresentable {
    let focus: ChatFrameKeyFocus
    let label: String
    let canUndo: Bool
    let canRedo: Bool
    let hasKeys: (Bool) -> Void
    let perform: (ChatFrameKey) -> Void
    /// Space and Return, for a sound or a video. Nil does nothing.
    var play: (() -> Void)?
    /// Command-C and the Edit menu. Nil makes the item gray.
    var copy: (() -> Void)?

    func makeNSView(context: Context) -> Host {
        let view = Host()
        configure(view)
        return view
    }

    func updateNSView(_ view: Host, context: Context) { configure(view) }

    private func configure(_ view: Host) {
        focus.view = view
        view.ready = { [weak focus] in focus?.isReady() }
        if view.window != nil { focus.isReady() }
        view.canUndo = canUndo
        view.canRedo = canRedo
        view.hasKeys = hasKeys
        view.perform = perform
        view.play = play
        view.copyAction = copy
        view.setAccessibilityLabel(label)
    }

    final class Host: NSView, NSUserInterfaceValidations {
        var canUndo = false
        var canRedo = false
        var hasKeys: ((Bool) -> Void)?
        var perform: ((ChatFrameKey) -> Void)?
        var play: (() -> Void)?
        var copyAction: (() -> Void)?
        fileprivate var ready: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { ready?() }
        }

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }
        /// The mouse goes to the gestures of the surface.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            hasKeys?(true)
            return true
        }

        override func resignFirstResponder() -> Bool {
            hasKeys?(false)
            return true
        }

        override func keyDown(with event: NSEvent) {
            if let play, [36, 49].contains(event.keyCode),
                event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
            {
                if !event.isARepeat { play() }
            } else if !use(event) {
                super.keyDown(with: event)
            }
        }

        /// Command keys come here before the menu bar. Each view of the window
        /// gets them, thus the check of the first responder.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown,
                event.modifierFlags.contains(.command)
            else { return super.performKeyEquivalent(with: event) }
            return use(event) || super.performKeyEquivalent(with: event)
        }

        private func use(_ event: NSEvent) -> Bool {
            guard
                let key = ChatFrameKey.match(
                    keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                    flags: event.modifierFlags)
            else { return false }
            if !(event.isARepeat && key.isOnce) { perform?(key) }
            return true
        }

        // MARK: The Edit menu

        @objc func undo(_ sender: Any?) { perform?(.undo) }
        @objc func redo(_ sender: Any?) { perform?(.redo) }
        @objc func delete(_ sender: Any?) { perform?(.delete) }
        @objc func copy(_ sender: Any?) { copyAction?() }
        override func selectAll(_ sender: Any?) { perform?(.selectAll) }

        func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            switch item.action {
            case #selector(undo(_:)): canUndo
            case #selector(redo(_:)): canRedo
            case #selector(copy(_:)): copyAction != nil
            default: true
            }
        }
    }
}
