import AppKit
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Model picker keys")
@MainActor
struct RafuModelPickerPopoverTests {
    /// Sends keys to the picker in a window that never shows on the screen.
    private func choice(
        _ cli: ConductorCLIID, _ models: [ConductorModelChoice], keys: [(Int, UInt16)]
    ) throws -> ModelPickerChoice? {
        var result: ModelPickerChoice?
        var form = ChatStartForm()
        form.select(cli)
        form.choose(.init(model: .id(models[1].id), effort: "medium"))
        let values = form.pickerValues(models: models)
        let view = NSHostingView(
            rootView: RafuModelPickerPopover(
                content: .init(headline: "Test", tint: .red, values: values)
            ) { result = $0 })
        view.frame = CGRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        // SwiftUI sets the focus of a field only in a key window.
        let field = Self.textField(in: view)
        #expect((field != nil) == values.hasSearch)
        if let field { #expect(window.makeFirstResponder(field)) }
        settle(view)
        for (character, code) in keys {
            let text = String(try #require(UnicodeScalar(character)))
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: character > 255 ? [.function, .numericPad] : [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            window.sendEvent(event)
            settle(view)
        }
        return result
    }

    /// Runs the work that SwiftUI put on the main run loop. It does not wait.
    private func settle(_ view: NSView) {
        for _ in 0..<5 {
            RunLoop.main.run(until: Date())
            view.layoutSubtreeIfNeeded()
        }
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(textField(in:)).first
    }

    @Test("Return applies the row and the effort that the arrow keys set")
    func keys() throws {
        let keys: [(Int, UInt16)] = [
            (NSDownArrowFunctionKey, 125), (NSRightArrowFunctionKey, 124), (13, 36),
        ]
        // A short list, and a long one with the search field.
        for (cli, models) in [
            (ConductorCLIID.claudeCode, ClaudeCodeAdapter().curatedModels()),
            (.codex, CodexAdapter().curatedModels()),
        ] {
            let choice = try choice(cli, models, keys: keys)
            #expect(
                choice == .init(model: .id(models[2].id), effort: "high", isPointer: false))
        }
    }
}
