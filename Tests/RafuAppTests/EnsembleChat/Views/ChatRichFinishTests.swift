import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The lines, edges and fills that the parts of a rich view share.
@Suite("Rich views: finish")
@MainActor
struct ChatRichFinishTests {
    /// The drawn view. A point is one or two pixels.
    @MainActor
    private struct Picture {
        let bitmap: NSBitmapImageRep
        let scale: Int
        let ink: ChatViewInk

        init(_ spec: String, width: CGFloat = 420, look: ChatViewLook = .card) async throws {
            let window = try await ChatRichQualityRig.window(spec: spec, width: width, look: look)
            bitmap = try #require(NSBitmapImageRep(data: window.png()))
            scale = max(1, bitmap.pixelsWide / Int(width))
            ink = ChatViewInk(
                .init(
                    theme: RafuThemeCatalog.indigo, look: look, program: .grokBuild, isFlat: false))
        }

        /// Without a colour profile, as the tones are.
        func pixel(_ x: Int, _ y: Int) -> [Double] {
            var parts = [Int](repeating: 0, count: 4)
            bitmap.getPixel(&parts, atX: x, y: y)
            return parts.prefix(3).map { Double($0) / 255 }
        }

        func isTone(_ tone: ChatTone, _ x: Int, _ y: Int) -> Bool {
            zip(pixel(x, y), [tone.red, tone.green, tone.blue]).allSatisfy {
                abs($0 - Double($1)) < 0.02
            }
        }

        /// The runs of the places from `range` that `isIn` takes.
        func runs(_ range: Range<Int>, _ isIn: (Int) -> Bool) -> [Range<Int>] {
            var found: [Range<Int>] = []
            for place in range where isIn(place) {
                if let last = found.last, last.upperBound == place {
                    found[found.count - 1] = last.lowerBound..<place + 1
                } else {
                    found.append(place..<place + 1)
                }
            }
            return found
        }

        /// The lines of bright text between two edges, below the header.
        func words(_ columns: Range<Int>) -> [Range<Int>] {
            runs(34 * scale..<bitmap.pixelsHigh) { y in
                columns.contains { x in
                    pixel(x, y)[1] > 0.4
                }
            }
        }
    }

    private static func spec(_ parts: [[String: Any]], root: [String: Any]) throws -> String {
        var elements: [String: Any] = [:]
        for (index, part) in parts.enumerated() {
            elements["p\(index)"] = part.merging(["children": [String]()]) { old, _ in old }
        }
        elements["root"] = [
            "type": "Stack", "props": root, "children": parts.indices.map { "p\($0)" },
        ]
        let data = try JSONSerialization.data(
            withJSONObject: ["root": "root", "state": [String: Any](), "elements": elements])
        return String(decoding: data, as: UTF8.self)
    }

    @Test(
        "A unit or a change below it does not move the label and the number",
        arguments: [
            ["unit": "s"], ["delta": "+12"],
        ])
    func stats(more: [String: String]) async throws {
        let plain = ["label": "Time", "value": "302"]
        let picture = try await Picture(
            Self.spec(
                [
                    ["type": "Stat", "props": plain],
                    ["type": "Stat", "props": plain.merging(more) { old, _ in old }],
                ], root: ["direction": "horizontal", "align": "center"]))
        let width = picture.bitmap.pixelsWide
        let inset = 8 * picture.scale
        let first = picture.words(inset..<width / 2 - inset)
        let second = picture.words(width / 2..<width - inset)
        #expect(first.count == 2)
        #expect(Array(second.prefix(2)) == first, "\(first), \(second)")
    }

    @Test("Radio options are all on one line, or one on each line")
    func radio() async throws {
        func lines(_ options: [String]) async throws -> Int {
            let picture = try await Picture(
                Self.spec(
                    [
                        [
                            "type": "Radio",
                            "props": ["label": "Step", "name": "s", "options": options],
                        ]
                    ],
                    root: [:]))
            // The label is one line more.
            return picture.words(28 * picture.scale..<picture.bitmap.pixelsWide - 8).count - 1
        }
        #expect(try await lines(["mean", "sum", "max"]) == 1)
        let many = (1...4).map { "more words on one row \($0)" }
        #expect(try await lines(many) == 4)
    }

    @Test("Each field has one fill, one height and the same edges")
    func fields() async throws {
        let picture = try await Picture(
            Self.spec(
                [
                    ["type": "Input", "props": ["label": "A", "name": "a"]],
                    [
                        "type": "Select",
                        "props": ["label": "B", "name": "b", "options": ["x"], "value": "x"],
                    ],
                    ["type": "Textarea", "props": ["label": "C", "name": "c", "rows": 2]],
                ], root: [:]))
        // No text stands in the middle.
        let middle = picture.bitmap.pixelsWide / 2
        let boxes = picture.runs(0..<picture.bitmap.pixelsHigh) {
            picture.isTone(picture.ink.control, middle, $0)
        }.filter { $0.count > 10 * picture.scale }
        try #require(boxes.count == 3)
        #expect(boxes[0].count == boxes[1].count)
        #expect(boxes[2].count > boxes[1].count)
        var starts: Set<Int> = []
        var ends: Set<Int> = []
        for box in boxes {
            let y = box.lowerBound + box.count * 3 / 4
            let row = picture.runs(0..<picture.bitmap.pixelsWide) {
                picture.isTone(picture.ink.control, $0, y)
            }
            starts.insert(row.first?.lowerBound ?? -1)
            ends.insert(row.last?.upperBound ?? -1)
        }
        #expect(starts.count == 1, "\(starts)")
        #expect(ends.count == 1, "\(ends)")
    }

    @Test("A field takes the typed words and shows a failed check when the user leaves it")
    func input() async throws {
        let rig = try await ChatRichQualityRig.window(
            spec: Self.spec(
                [
                    [
                        "type": "Input",
                        "props": [
                            "label": "Name", "name": "n", "value": "start",
                            "checks": [["type": "required", "message": "Give a name"]],
                        ],
                    ]
                ], root: [:]), width: 420)
        func field(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { field($0) }.first
        }
        let text = try #require(field(rig.hosting))
        let window = try #require(rig.hosting.window)
        #expect(text.stringValue == "start")
        #expect(window.makeFirstResponder(text))
        await PreviewRig.settle(rig.hosting, 4)
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("Ada", replacementRange: editor.selectedRange())
        await PreviewRig.settle(rig.hosting, 4)
        #expect(text.stringValue == "Ada")
        #expect(await !rig.words().contains { $0.contains("Give a name") })
        editor.selectAll(nil)
        editor.insertText("", replacementRange: editor.selectedRange())
        await PreviewRig.settle(rig.hosting, 4)
        window.makeFirstResponder(nil)
        var words: [String] = []
        for _ in 0..<20 where !words.contains(where: { $0.contains("Give a name") }) {
            await PreviewRig.settle(rig.hosting, 2)
            words = await rig.words()
        }
        #expect(words.contains { $0.contains("Give a name") }, "\(words)")
    }

    @Test(
        "The box of the tabs ends at both edges and shows which tab is on",
        arguments: [
            ChatViewLook.tint, .card, .flat,
        ])
    func tabs(look: ChatViewLook) async throws {
        let picture = try await Picture(
            #"{"root":"t","state":{},"elements":{"t":{"type":"Tabs","props":{"variant":"segmented","tabs":[{"label":"One","value":"1"},{"label":"Two","value":"2"}],"value":"1"},"children":["a","b"]},"a":{"type":"Text","props":{"text":"first"},"children":[]},"b":{"type":"Text","props":{"text":"second"},"children":[]}}}"#,
            look: look)
        let width = picture.bitmap.pixelsWide
        func share(_ tone: ChatTone) -> Double {
            let most = (30 * picture.scale..<70 * picture.scale).map { y in
                (0..<width).count { picture.isTone(tone, $0, y) }
            }
            return Double(most.max() ?? 0) / Double(width)
        }
        // Each of the two tabs has a half of the box.
        #expect(share(picture.ink.controlOn) > 0.4)
        #expect(share(picture.ink.controlOn) < 0.5)
        #expect(share(picture.ink.control) > 0.4)
    }

    @Test("The selected part is readable and different in each theme", arguments: [false, true])
    func tones(isFlat: Bool) {
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            for look in ChatViewLook.allCases {
                let ink = ChatViewInk(
                    .init(theme: theme, look: look, program: .grokBuild, isFlat: isFlat))
                #expect(ink.text.contrast(with: ink.controlOn) >= 4.5, "\(theme.name), \(look)")
                #expect(ink.controlOn.contrast(with: ink.control) >= 1.15, "\(theme.name), \(look)")
                // A quiet part and not a hole.
                #expect(ink.control.contrast(with: ink.surface) <= 1.2, "\(theme.name), \(look)")
            }
        }
    }

    @Test("A wide view fills the column of the reply")
    func width() async throws {
        let picture = try await Picture(
            try #require(ChatRichQualitySamples.specs["quality"]), width: 740)
        let y = picture.bitmap.pixelsHigh / 2
        #expect(
            picture.isTone(picture.ink.surface, picture.bitmap.pixelsWide - 5 * picture.scale, y))
    }
}
