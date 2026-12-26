import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Model picker keys")
@MainActor
struct RafuModelPickerPopoverTests {
    /// Sends keys to the picker in a window that never shows on the screen.
    private func choice(
        _ cli: ConductorCLIID, _ models: [ConductorModelChoice], keys: [(Int, UInt16)],
        speeds: CodexSpeedCatalog = .empty
    ) throws -> ModelPickerChoice? {
        var result: ModelPickerChoice?
        var form = ChatStartForm()
        form.select(cli)
        form.choose(.init(model: .id(models[1].id), effort: "medium"))
        let values = form.pickerValues(models: models, speeds: speeds)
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
            (
                .codex,
                CodexAdapter().curatedModels()
                    + (0..<ModelPickerCatalog.searchThreshold).map {
                        .init(id: "extra-\($0)", displayName: "Extra \($0)", source: .custom)
                    }
            ),
        ] {
            let choice = try choice(cli, models, keys: keys)
            #expect(
                choice == .init(model: .id(models[2].id), effort: "high", isPointer: false))
        }
    }

    @Test("Down reaches the speed below the last model, and Return changes it")
    func speedKeys() throws {
        let models = CodexAdapter().curatedModels()
        let down = Array(repeating: (NSDownArrowFunctionKey, UInt16(125)), count: models.count - 1)
        #expect(
            try choice(.codex, models, keys: down + [(13, 36)])
                == .init(model: .unchanged, speed: .fast, isPointer: false))
        let ultra = CodexSpeedCatalog(tiers: [
            models[1].id: [.init(id: "priority", name: "Fast"), .init(id: "ultrafast", name: "U")]
        ])
        let right = (NSRightArrowFunctionKey, UInt16(124))
        #expect(
            try choice(.codex, models, keys: down + [right, right, (13, 36)], speeds: ultra)
                == .init(model: .unchanged, speed: .ultrafast, isPointer: false))
    }

    @Test("The slider takes the stop nearest to the pointer, also past its ends")
    func sliderStops() {
        for stop in 0..<5 {
            let x = ModelPickerEffortSlider.position(of: stop, count: 5, width: 220)
            #expect(ModelPickerEffortSlider.stop(at: x, count: 5, width: 220) == stop)
            #expect(ModelPickerEffortSlider.stop(at: x + 20, count: 5, width: 220) == stop)
        }
        #expect(ModelPickerEffortSlider.stop(at: -50, count: 5, width: 220) == 0)
        #expect(ModelPickerEffortSlider.stop(at: 900, count: 5, width: 220) == 4)
        #expect(ModelPickerEffortSlider.stop(at: 10, count: 0, width: 220) == nil)
    }
}
