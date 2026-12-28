import Foundation
import Testing

@testable import RafuApp

@Suite("Covers and icons of notes")
@MainActor
struct CanvasNoteHeaderTests {
    @Test(
        "The icon is the emoji at the start of the title",
        arguments: [
            ("# 🧵 Board flow", "🧵"), ("\n\n# 🗺️ Map", "🗺️"), ("# ⚙️", "⚙️"),
            ("# 👨‍👩‍👧 Family", "👨‍👩‍👧"), ("# Board 🧵", nil), ("# 1 Board", nil), ("# © Board", nil),
            ("## 🧵 Two", nil), ("🧵 Text", nil), ("#🧵 no", nil), ("", nil),
        ] as [(String, String?)])
    func find(source: String, icon: String?) {
        #expect(CanvasNoteTitleIcon.find(inNote: source) == icon)
    }

    private func set(_ icon: String?, _ source: String, caret: Int = 0) -> (String, Int)? {
        CanvasNoteTitleIcon.set(
            icon, in: source, title: "Note 2", selection: NSRange(location: caret, length: 0)
        ).map {
            (
                (source as NSString).replacingCharacters(in: $0.range, with: $0.replacement),
                $0.selection.location
            )
        }
    }

    @Test("An icon is added, changed and removed, and the caret stays at its words")
    func setIcon() throws {
        let added = try #require(set("📌", "# Flow\nText", caret: 9))
        #expect(added == ("# 📌 Flow\nText", 12))
        #expect(try #require(set("🐛", "# 📌 Flow")).0 == "# 🐛 Flow")
        #expect(try #require(set(nil, "# 📌 Flow")).0 == "# Flow")
        #expect(try #require(set("📌", "Text")).0 == "# 📌 Note 2\n\nText")
        #expect(set(nil, "Text") == nil)
    }

    @Test("The title shows without the icon only where the header shows it")
    func rows() {
        let layout = CanvasNoteLayout(.panel)
        let source = "# 🧵 Board flow\n\nText"
        let with = CanvasNoteRow.rows(in: source, layout: layout, baseURL: nil, showsIcon: true)
        #expect(with.first?.markdown == "Board flow")
        let without = CanvasNoteRow.rows(in: source, layout: layout, baseURL: nil)
        #expect(without.first?.markdown == "🧵 Board flow")
    }

    @Test("A note with no cover and no icon keeps its place")
    func space() {
        #expect(CanvasNoteHeaderLook().space == 0)
        #expect(CanvasNoteHeaderLook(cover: .drawn(.thread), isCard: true).space == 5)
        #expect(CanvasNoteHeaderLook(cover: .picture("a.png"), isCard: true).space == 28)
        #expect(CanvasNoteHeaderLook(cover: .drawn(.thread)).space == 84)
        #expect(CanvasNoteHeaderLook(cover: .drawn(.thread), icon: .emoji("🧵")).space == 109)
        #expect(CanvasNoteHeaderLook(icon: .emoji("🧵")).space == 58)
    }

    @Test("The cover is saved with the card; older and newer files open")
    func saved() throws {
        var card = CanvasCard(title: "Note", content: .note(snapshot: "x"))
        #expect(CanvasNoteCoverChoice(card: card) == nil)
        #expect(!String(decoding: try JSONEncoder().encode(card), as: UTF8.self).contains("Cover"))
        card.noteCover = CanvasNoteCover.dusk.rawValue
        let copy = try JSONDecoder().decode(CanvasCard.self, from: JSONEncoder().encode(card))
        #expect(CanvasNoteCoverChoice(card: copy) == .drawn(.dusk))
        card.noteCover = "a cover from later"
        #expect(CanvasNoteCoverChoice(card: card) == nil)
    }
}
