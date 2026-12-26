import Foundation
import Testing

@testable import RafuApp

/// "Hold ⇧ and drag to select": when it shows, and when it stops for good.
@Suite("Canvas select hint")
@MainActor
struct CanvasSelectHintTests {
    private let pan = CanvasSelectHint.Pan(
        isPlainPointerDrag: true, isDirectTouch: false, boardHasCards: true, distance: 60)

    @Test("Only a real mouse pan with the pointer tool, over a board with cards, shows the hint")
    func whenItShows() {
        let fresh = CanvasSelectHint.History()
        #expect(CanvasSelectHint.shows(for: pan, history: fresh))
        var other = pan
        other.isPlainPointerDrag = false
        #expect(!CanvasSelectHint.shows(for: other, history: fresh))
        other = pan
        other.isDirectTouch = true
        #expect(!CanvasSelectHint.shows(for: other, history: fresh))
        other = pan
        other.boardHasCards = false
        #expect(!CanvasSelectHint.shows(for: other, history: fresh))
        other = pan
        other.distance = CanvasSelectHint.minimumDistance - 1
        #expect(!CanvasSelectHint.shows(for: other, history: fresh))
    }

    @Test("It stops after three shows, and after one selection")
    func whenItStops() {
        #expect(CanvasSelectHint.shows(for: pan, history: .init(shown: 2)))
        #expect(!CanvasSelectHint.shows(for: pan, history: .init(shown: 3)))
        #expect(!CanvasSelectHint.shows(for: pan, history: .init(shown: 0, learned: true)))
        #expect(!CanvasSelectHint.isLearned(selectedCards: 0, selectedLinks: 0))
        #expect(CanvasSelectHint.isLearned(selectedCards: 1, selectedLinks: 0))
        #expect(CanvasSelectHint.isLearned(selectedCards: 0, selectedLinks: 1))
    }

    @Test("Each pan counts once, and the count and the lesson persist")
    func persistence() throws {
        let name = TestDefaultsSuite.name("dev.rafu.canvas-select-hint")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        for expected in 1...CanvasSelectHint.maximumShows {
            let interaction = CanvasInteractionState()
            var small = pan
            small.distance = 4
            interaction.notePan(small, defaults: defaults)
            #expect(!interaction.showsSelectHint)
            interaction.notePan(pan, defaults: defaults)
            interaction.notePan(pan, defaults: defaults)
            #expect(interaction.showsSelectHint)
            #expect(CanvasSelectHint.history(in: defaults).shown == expected)
            // A second pan while it still shows is the same showing.
            interaction.panEnded()
            interaction.notePan(pan, defaults: defaults)
            #expect(CanvasSelectHint.history(in: defaults).shown == expected)
            interaction.hideSelectHint()
            #expect(!interaction.showsSelectHint)
        }
        let later = CanvasInteractionState()
        later.notePan(pan, defaults: defaults)
        #expect(!later.showsSelectHint)

        defaults.removeObject(forKey: CanvasSelectHint.shownKey)
        CanvasSelectHint.recordLearned(in: defaults)
        #expect(CanvasSelectHint.history(in: defaults) == .init(shown: 0, learned: true))
        let learned = CanvasInteractionState()
        learned.notePan(pan, defaults: defaults)
        #expect(!learned.showsSelectHint)
    }
}
