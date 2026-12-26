import Foundation

/// A line of a note that is one picture: `![Caption](path "width=small")`. The
/// path is short and relative to the workspace, so an agent can read the file.
nonisolated struct CanvasNotePicture: Equatable, Sendable {
    enum Width: String, CaseIterable, Sendable {
        case small, medium, full

        /// The part of the text width.
        var share: CGFloat {
            switch self {
            case .small: 0.34
            case .medium: 0.62
            case .full: 1
            }
        }

        var title: String {
            switch self {
            case .small: "Small"
            case .medium: "Medium"
            case .full: "Full width"
            }
        }

        var icon: CanvasNoteIcon {
            switch self {
            case .small: .small
            case .medium: .medium
            case .full: .wide
            }
        }

        /// The size for a picture that the user dragged to `share` of the text.
        static func nearest(to share: CGFloat) -> Width {
            share < 0.48 ? .small : (share < 0.82 ? .medium : .full)
        }
    }

    var caption = ""
    /// As it is written, with percent signs. Empty: the frame with no picture.
    var path = ""
    var width = Width.full
    /// Words of the title that are not the width. They stay.
    private var otherTitle = ""

    init(caption: String = "", path: String = "", width: Width = .full) {
        self.caption = caption
        self.path = path
        self.width = width
    }

    /// Nil when the line has more than one picture or a form that Rafu does
    /// not write: MarkdownUI draws that line.
    init?(line: String) {
        let units = Array(line.trimmingCharacters(in: .whitespaces))
        guard units.count >= 5, units[0] == "!", units[1] == "[" else { return nil }
        var index = 2
        var text = ""
        while index < units.count, units[index] != "]" {
            if units[index] == "\\", index + 1 < units.count, "[]\\".contains(units[index + 1]) {
                index += 1
            } else if units[index] == "[" {
                return nil
            }
            text.append(units[index])
            index += 1
        }
        guard index + 1 < units.count, units[index + 1] == "(", units.last == ")" else {
            return nil
        }
        let inner = String(units[(index + 2)..<(units.count - 1)])
            .trimmingCharacters(in: .whitespaces)
        let target = inner.prefix { !$0.isWhitespace }
        guard !target.contains(where: { "()<>\"".contains($0) }) else { return nil }
        let rest = inner.dropFirst(target.count).trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty {
            guard rest.count >= 2, rest.hasPrefix("\""), rest.hasSuffix("\"") else { return nil }
            var words: [Substring] = []
            for word in rest.dropFirst().dropLast().split(separator: " ") {
                if word.hasPrefix("width="), let size = Width(rawValue: String(word.dropFirst(6))) {
                    width = size
                } else {
                    words.append(word)
                }
            }
            guard !words.contains(where: { $0.contains("\"") }) else { return nil }
            otherTitle = words.joined(separator: " ")
        }
        caption = text
        path = String(target)
    }

    var markdown: String {
        var label = ""
        for character in caption where !character.isNewline {
            if "[]\\".contains(character) { label.append("\\") }
            label.append(character)
        }
        let title = [otherTitle, width == .full ? "" : "width=" + width.rawValue]
            .filter { !$0.isEmpty }.joined(separator: " ")
        return "![\(label)](\(path)" + (title.isEmpty ? "" : " \"\(title)\"") + ")"
    }

    /// The file in the workspace. Nil for a picture from the web or from
    /// outside: nothing is loaded for it.
    func file(baseURL: URL?, root: URL?) -> String? {
        guard !path.isEmpty, let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
            case .workspaceFile(let file) = CanvasNoteLink.classify(url, root: root)
        else { return nil }
        return file
    }

    /// ImageIO does not read this form; the shared Markdown view does.
    var isVector: Bool { path.lowercased().hasSuffix(".svg") }

    /// A path of the workspace as a link target.
    static func target(ofFile path: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        return MarkdownImageAssetWriter.markdownPath(
            folder: folder, fileName: (path as NSString).lastPathComponent)
    }
}

// MARK: - Edits

nonisolated enum CanvasNotePictureEdits {
    /// Where new pictures go.
    enum Place: Equatable, Sendable {
        /// At the caret: into the empty line or the empty frame there, else
        /// below the block.
        case caret(Int)
        /// Between two blocks, at the start of the lower one.
        case before(Int)
    }

    enum Change: Equatable, Sendable {
        case width(CanvasNotePicture.Width)
        case caption(String)
        case remove
    }

    /// Puts each picture in a block of its own.
    static func insert(_ pictures: [CanvasNotePicture], at place: Place, in source: String)
        -> CanvasNoteFormatResult?
    {
        guard !pictures.isEmpty else { return nil }
        let text = source as NSString
        var range: NSRange
        switch place {
        case .before(let offset):
            // The text can change before the picture is there: never cut a block.
            let outline = CanvasNoteOutline(source)
            let start = outline.index(at: offset).map {
                outline.blocks[outline.topLevel(of: $0)].range
            }
            let place = start.map { $0.location == offset ? offset : NSMaxRange($0) } ?? offset
            range = NSRange(location: min(max(0, place), text.length), length: 0)
        case .caret(let offset):
            let offset = min(max(0, offset), text.length)
            let outline = CanvasNoteOutline(source)
            if let index = outline.index(at: offset) {
                let block = outline.blocks[outline.topLevel(of: index)].range
                let isFrame =
                    CanvasNotePicture(line: text.substring(with: block))?.path.isEmpty == true
                range =
                    isFrame ? block : NSRange(location: NSMaxRange(block), length: 0)
            } else {
                range = NSRange(location: offset, length: 0)
            }
        }
        let above = text.substring(to: range.location)
        let below = text.substring(from: NSMaxRange(range))
        let isFirst = above.allSatisfy(\.isWhitespace)
        let isLast = below.allSatisfy(\.isWhitespace)
        let lead = isFirst ? 0 : max(0, 2 - breaks(above.reversed()))
        // A line below the last picture is for the caret.
        let trail = isLast ? 2 : max(0, 2 - breaks(Array(below)))
        if isLast { range.length = text.length - range.location }
        let made =
            String(repeating: "\n", count: lead)
            + pictures.map(\.markdown).joined(separator: "\n\n")
            + String(repeating: "\n", count: trail)
        let caret = range.location + made.utf16.count
        return CanvasNoteFormatResult(
            range: range, replacement: made, selection: NSRange(location: caret, length: 0))
    }

    private static func breaks(_ text: some Sequence<Character>) -> Int {
        text.prefix { $0.isWhitespace }.count { $0.isNewline }
    }

    /// Changes the picture that is the whole of `block`.
    static func change(
        _ change: Change, of block: Int, in source: String, outline: CanvasNoteOutline
    ) -> CanvasNoteFormatResult? {
        guard outline.blocks.indices.contains(block) else { return nil }
        let range = outline.blocks[block].range
        guard
            var picture = CanvasNotePicture(line: (source as NSString).substring(with: range))
        else { return nil }
        switch change {
        case .width(let width): picture.width = width
        case .caption(let caption):
            picture.caption = String(
                caption.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        case .remove:
            return CanvasNoteBlockEdits.delete(block, in: source, outline: outline)
        }
        let text = picture.markdown
        return CanvasNoteFormatResult(
            range: range, replacement: text,
            selection: NSRange(location: range.location + text.utf16.count, length: 0))
    }

    /// The paths of the pictures in the note that are files in `folder`.
    static func paths(in source: String, folder: String) -> Set<String> {
        guard source.contains(folder + "/") else { return [] }
        var found = Set<String>()
        var rest = source[...]
        while let start = rest.range(of: folder + "/") {
            let name = rest[start.upperBound...].prefix {
                $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0))
            }
            if !name.isEmpty { found.insert(folder + "/" + name) }
            rest = rest[start.upperBound...]
        }
        return found
    }
}
