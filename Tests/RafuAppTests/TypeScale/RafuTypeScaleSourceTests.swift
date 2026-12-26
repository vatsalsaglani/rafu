import Foundation
import Testing

/// Source scans for the interface text size. The compiler accepts each of
/// these mistakes, and at the Standard size a picture shows only the last.
@Suite("Interface type scale in the source")
struct RafuTypeScaleSourceTests {
    /// The notch, the Dynamic Island activity, the floating bar, the menu bar
    /// item and the voice orb do not follow the interface text size.
    private static let outOfScopeFolders = ["Notch/", "LiveActivity/", "Meetings/Companion/"]
    private static let outOfScopeFiles = [
        "AgentTracking/TrackedAgentsNotchView.swift", "Views/CompanionChrome.swift",
        "Views/NotchCompanionView.swift", "Views/NotchHUDView.swift",
        "Views/NotchSectionViews.swift", "Voice/VoiceCompanionView.swift",
        "Voice/VoiceControlPill.swift", "Voice/VoiceNotchOrb.swift", "Voice/VoiceOrbView.swift",
        "Voice/VoicePixelLoader.swift", "Voice/VoiceSpeechCard.swift",
    ]
    /// Their text is on the board, where the scale is always 1.
    private static let fixedScaleFiles = [
        "Canvas/Adapters/CanvasRepositoryCards.swift", "Canvas/Views/CanvasEdgeLayer.swift",
    ]
    /// The token itself.
    private static let token = "Support/RafuTypeScale.swift"

    @Test("No window text has a fixed system font")
    func noFixedFonts() throws {
        let found = try Self.sources().flatMap { path, source -> [String] in
            guard path != Self.token, !Self.outOfScopeFiles.contains(path),
                !Self.outOfScopeFolders.contains(where: path.hasPrefix)
            else { return [] }
            return try Self.fixedFonts(in: source).map { "\(path):\($0)" }
        }
        #expect(
            found.isEmpty,
            """
            These fonts do not follow the interface text size. Write \
            .font(.rafu(11, weight: .medium)) or .font(.rafu(.caption)). Only the notch, the \
            floating bar, the widgets, the menu bar item and the voice orb keep a fixed font; \
            they are in the list of this test.
            \(found.joined(separator: "\n"))
            """)
    }

    @Test("Each file of the list exists")
    func listIsCurrent() throws {
        let paths = try Set(Self.sources().map(\.path))
        for file in Self.outOfScopeFiles + Self.fixedScaleFiles + [Self.token] {
            #expect(paths.contains(file), "\(file)")
        }
    }

    @Test("No code asks AppKit for the monospaced system font")
    func noNilFont() throws {
        let found = try Self.sources().filter {
            Self.withoutComments($0.source).contains("monospacedSystemFont(")
        }
        #expect(
            found.isEmpty,
            "This AppKit call can return nil. Use NSFont.rafuMonospaced: \(found.map(\.path))")
    }

    @Test("Each font in the label of a borderless menu names its scale")
    func menuLabels() throws {
        var labels = 0
        var found: [String] = []
        for (path, source) in try Self.sources() {
            for label in Self.borderlessMenuLabels(in: source) {
                labels += 1
                if Self.hasUnscaledToken(label) { found.append("\(path): \(label)") }
            }
        }
        // The scan finds nothing when the spelling of a menu changes.
        #expect(labels > 20)
        #expect(
            found.isEmpty,
            """
            A borderless menu drops the font, the weight and the colour of label text that a \
            view modifier changed. Write .font(.rafu(11), scale: typeScale) with \
            @Environment(\\.rafuTypeScale) private var typeScale.
            \(found.joined(separator: "\n"))
            """)
    }

    @Test("No fixed height is lower than its text at the Larger size")
    func noShortFrames() throws {
        var frames = 0
        var found: [String] = []
        for (path, source) in try Self.sources() {
            guard path != Self.token, !Self.outOfScopeFiles.contains(path),
                !Self.fixedScaleFiles.contains(path),
                !Self.outOfScopeFolders.contains(where: path.hasPrefix)
            else { continue }
            let scan = Self.shortFrames(in: source)
            frames += scan.count
            found += scan.short.map { "\(path):\($0)" }
        }
        // The scan finds nothing when the spelling of a frame changes.
        #expect(frames > 100)
        #expect(
            found.isEmpty,
            """
            This text is higher than its fixed frame when the user chooses the Larger interface \
            text. Write .rafuFrame(height: 22), which grows with the text, or take the row \
            height from @RafuRowHeight.
            \(found.joined(separator: "\n"))
            """)
    }

    @Test("The scans find the mistakes")
    func scansWork() throws {
        #expect(
            try Self.fixedFonts(in: "a\n.font(.system(size: 11))\n// .font(.system(size: 9))") == [
                2
            ])
        #expect(try Self.fixedFonts(in: ".font(\n    .system(\n        size: 11))") == [2])
        #expect(
            try Self.fixedFonts(in: ".font(compact ? .rafu(11) : .caption2.weight(.bold))") == [1])
        #expect(try Self.fixedFonts(in: ".font(.rafu(.caption).weight(.semibold))").isEmpty)
        #expect(try Self.fixedFonts(in: ".font(.headline)") == [1])
        #expect(try Self.fixedFonts(in: ".font(theme.type.caption)").isEmpty)
        #expect(try Self.fixedFonts(in: "FontFamily(.system(.serif))").isEmpty)
        let row = """
            HStack {
                Text("a (b").font(.rafu(11))
            }
            .padding(4)
            FRAME
            """
        func isShort(_ frame: String) -> Bool {
            !Self.shortFrames(in: row.replacing("FRAME", with: frame)).short.isEmpty
        }
        #expect(isShort(".frame(width: 40, height: 16)"))
        #expect(isShort(".frame(maxHeight: 16)"))
        #expect(!isShort(".frame(height: 18)"))
        #expect(!isShort(".frame(minHeight: 16)"))
        #expect(!isShort(".frame(width: 16)"))
        #expect(!isShort(".rafuFrame(height: 16)"))
        #expect(!isShort("Image(systemName: name).frame(height: 8)"))
        let menu = """
                var name: some View {
                    Text("a").font(.rafu(11))
                }
                Menu {
                } label: {
                    LABEL
                }
                .menuStyle(.borderlessButton)
            """
        func isBad(_ label: String) -> Bool {
            Self.borderlessMenuLabels(in: menu.replacing("LABEL", with: label))
                .contains(where: Self.hasUnscaledToken)
        }
        #expect(isBad(#"Text("a").font(.rafu(11))"#))
        #expect(isBad("name"))
        #expect(!isBad(#"Text("a").font(.rafu(11, weight: .medium), scale: typeScale)"#))
        #expect(!isBad(#"Image(systemName: "plus")"#))
    }

    // MARK: Scans

    private static let styles =
        "largeTitle|title[23]?|headline|subheadline|body|callout|footnote|caption2?"

    /// The lines of `.system(size:` and `.system(.body`, and of a text style in
    /// a `.font( )` call.
    static func fixedFonts(in source: String) throws -> [Int] {
        let code = withoutComments(source)
        let system = try Regex(#"\.system\(\s*(size:|\.(\#(styles))\b)"#)
        let style = try Regex(#"(^|[\s:?])(Font)?\.(\#(styles))\b"#)
        var starts = code.ranges(of: system).map(\.lowerBound)
        for call in code.ranges(of: ".font(") {
            starts += argument(in: code, from: call.upperBound).ranges(of: style)
                .map(\.lowerBound)
        }
        return Set(starts.map { code[..<$0].count { $0 == "\n" } + 1 }).sorted()
    }

    /// The lines of `.frame(height: 16)` with a number that is lower than the
    /// largest text of the view, at the Larger size. A constant and a height
    /// from another file are not found.
    static func shortFrames(in source: String) -> (count: Int, short: [Int]) {
        let code = Array(withoutStrings(withoutComments(source)))
        let text = String(code)
        var count = 0
        var short: [Int] = []
        for call in text.ranges(of: ".frame(") {
            count += 1
            let argument = String(argument(in: text, from: call.upperBound))
            guard
                let match = argument.firstMatch(
                    of: /\b(?:height|maxHeight): (\d+(?:\.\d+)?)\s*(?:,|$)/),
                let height = Double(match.1)
            else { continue }
            let end = text.distance(from: text.startIndex, to: call.lowerBound)
            let view = String(code[startOfView(in: code, before: end)..<end])
            let sizes = view.matches(of: /\.rafu\(\s*(\d+(?:\.\d+)?)/).compactMap { Double($0.1) }
            guard let size = sizes.max(), height < ceil(size * 1.31 * 1.19) else { continue }
            short.append(code[..<end].count { $0 == "\n" } + 1)
        }
        return (count, short)
    }

    /// Back over the modifiers and the closures to the start of the view that
    /// a modifier at `end` changes.
    private static func startOfView(in code: [Character], before end: Int) -> Int {
        var start = end
        while true {
            var index = start - 1
            while index >= 0, code[index].isWhitespace { index -= 1 }
            guard index >= 0 else { return 0 }
            if ")}]".contains(code[index]) {
                var depth = 0
                while index >= 0 {
                    if ")}]".contains(code[index]) { depth += 1 }
                    if "([{".contains(code[index]) { depth -= 1 }
                    if depth == 0 { break }
                    index -= 1
                }
                start = max(index, 0)
                continue
            }
            var first = index
            while first >= 0,
                code[first].isLetter || code[first].isNumber || "_.".contains(code[first])
            {
                first -= 1
            }
            if first == index { return start }
            start = first + 1
            // ".padding" continues the chain; "HStack" starts the view.
            if code[start] != "." { return start }
        }
    }

    /// The text between quotation marks becomes empty: it can have brackets.
    private static func withoutStrings(_ code: String) -> String {
        code.replacing(/"(?:\\.|[^"\\\n])*"/, with: "\"\"")
    }

    /// The label of each menu before `.menuStyle(.borderlessButton)`, with the
    /// text of a label property of the same file.
    static func borderlessMenuLabels(in source: String) -> [String] {
        let code = withoutComments(source)
        return code.ranges(of: ".menuStyle(.borderlessButton)").compactMap { style in
            guard let start = code[..<style.lowerBound].ranges(of: "label: {").last else {
                return nil
            }
            let label = String(code[start.upperBound..<style.lowerBound])
            let names = label.matches(of: /(?m)^\s*([a-z]\w*)\s*$/).map { String($0.1) }
            return names.reduce(into: label) { text, name in
                guard let body = code.firstRange(of: "var \(name): some View {") else { return }
                let rest = code[body.upperBound...]
                // The property ends at the first line that is only a brace of
                // its own indent.
                let line = code[..<body.lowerBound].lastIndex(of: "\n") ?? code.startIndex
                let indent = code[line...].dropFirst().prefix { $0 == " " }
                text += rest[..<(rest.firstRange(of: "\n\(indent)}")?.lowerBound ?? rest.endIndex)]
            }
        }
    }

    static func hasUnscaledToken(_ label: String) -> Bool {
        label.ranges(of: ".font(").contains { call in
            let argument = argument(in: label, from: call.upperBound)
            return argument.contains(".rafu(") && !argument.contains("scale:")
        }
    }

    /// The text up to the parenthesis that closes the call.
    private static func argument(in code: String, from start: String.Index) -> Substring {
        var depth = 1
        var index = start
        while index < code.endIndex {
            if code[index] == "(" { depth += 1 }
            if code[index] == ")" { depth -= 1 }
            if depth == 0 { break }
            index = code.index(after: index)
        }
        return code[start..<index]
    }

    /// Whole-line comments become empty lines, so line numbers stay.
    private static func withoutComments(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.drop { $0 == " " }.hasPrefix("//") ? "" : $0 }.joined(separator: "\n")
    }

    /// Each Swift file of the app, with its path in `Sources/RafuApp`.
    private static func sources() throws -> [(path: String, source: String)] {
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/RafuApp", directoryHint: .isDirectory)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return try (files?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" }
            .map {
                (
                    String($0.path.dropFirst(root.path.count).drop { $0 == "/" }),
                    try String(contentsOf: $0, encoding: .utf8)
                )
            }
    }
}
