import Foundation

/// The local pictures that an agent writes in its reply, as Markdown pictures or
/// in `show` blocks. A picture with a web address stays in the text. No file
/// access: `ChatSharedFilePlaces` decides later what Rafu may read.
public enum ChatReplyPictures {
    /// The text of a reply with an address of Rafu in the place of each picture.
    /// `![…](rafu-shared:0-2)` is a paragraph with the first three files, and
    /// `[name](rafu-shared:1)` opens the second one.
    struct Text: Equatable {
        var text: String
        var files: [ChatSharedFile]
    }

    private static let scheme = "rafu-shared"

    /// The files that an address of `Text` names.
    public static func range(of url: URL) -> Range<Int>? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let numbers = url.absoluteString.dropFirst(scheme.count + 1).split(
            separator: "-", omittingEmptySubsequences: false
        ).map { Int($0) }
        guard (1...2).contains(numbers.count), let first = numbers[0],
            let last = numbers[numbers.count - 1], first >= 0, last >= first,
            last < ChatSharedFileLimits.files
        else { return nil }
        return first..<last + 1
    }

    // MARK: Addresses

    /// The path of a picture on this Mac that a Markdown address names: `file:`, an
    /// absolute path, `~/`, or a path below `root`. Nil for each other address.
    public static func path(ofPicture address: String, root: String?, home: String) -> String? {
        let whole = path(of: address, root: root, home: home, isMarkdown: true)
        if let whole, isPicture(whole) { return whole }
        // "chart.png?raw=true" and "chart.png#top".
        guard let end = address.firstIndex(where: { $0 == "?" || $0 == "#" }) else { return nil }
        let short = path(of: String(address[..<end]), root: root, home: home, isMarkdown: true)
        return short.flatMap { isPicture($0) ? $0 : nil }
    }

    private static func isPicture(_ path: String) -> Bool {
        ChatAttachmentRef.kind(ofPath: path) == .image
            && ChatAttachmentRef.problem(inPath: path) == nil
    }

    /// False for a web address and for each other scheme but `file:`.
    static func isLocal(_ address: String) -> Bool {
        path(of: address, root: "/", home: "/", isMarkdown: false) != nil
    }

    /// - Parameter isMarkdown: A path there can have percent escapes too.
    private static func path(of address: String, root: String?, home: String, isMarkdown: Bool)
        -> String?
    {
        func decoded(_ text: Substring) -> String { text.removingPercentEncoding ?? String(text) }
        if address.lowercased().hasPrefix("file:") {
            var rest = address.dropFirst("file:".count)
            if rest.hasPrefix("//") {
                rest = rest.dropFirst(2)
                if rest.lowercased().hasPrefix("localhost/") { rest = rest.dropFirst(9) }
            }
            // "file://server/a.png" is on another computer.
            return rest.hasPrefix("/") && !rest.hasPrefix("//") ? decoded(rest) : nil
        }
        guard !address.hasPrefix("//"),
            address.prefixMatch(of: /[A-Za-z][A-Za-z0-9+.\-]*:/) == nil
        else { return nil }
        let path = isMarkdown ? decoded(address[...]) : address
        if path.hasPrefix("/") { return path }
        if path.hasPrefix("~/") { return home + path.dropFirst() }
        guard var root, !path.isEmpty else { return nil }
        while root.hasSuffix("/") { root.removeLast() }
        return root + "/" + String(path.hasPrefix("./") ? path.dropFirst(2) : path[...])
    }

    // MARK: The show block

    /// The files of a block, and the pair to compare as places in them.
    static func files(of rows: [ChatViewBlock.Shown], root: String?, home: String) -> (
        files: [ChatSharedFile], pair: ChatSharedFiles.Pair?
    ) {
        var files: [ChatSharedFile] = []
        var pair: [Int] = []
        for row in rows {
            guard
                let path = path(of: row.path, root: root, home: home, isMarkdown: false),
                let file = ChatSharedFile(
                    path: path, kind: ChatAttachmentRef.kind(ofPath: path),
                    caption: row.caption.flatMap { ownWords($0, for: path) })
            else { continue }
            if row.isInPair { pair.append(files.count) }
            files.append(file)
        }
        return (files, pair.count == 2 ? .init(first: pair[0], second: pair[1]) : nil)
    }

    /// Nil when the text says no more than the name of the file.
    private static func ownWords(_ text: String, for path: String) -> String? {
        func plain(_ text: Substring) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let name = path.split(separator: "/").last ?? ""
        let stem = name.lastIndex(of: ".").map { name[..<$0] } ?? name
        let words = plain(text[...])
        return words.isEmpty || words == plain(name) || words == plain(stem) ? nil : text
    }

    // MARK: Markdown

    /// One picture in the text of the agent.
    private struct Picture {
        let range: Range<Int>
        let path: String
        let alt: String
    }

    /// Where a picture is in the text.
    private enum Place {
        case paragraph, list, heading, tableOrQuote
    }

    // Two private characters around the number of a picture. The parser of Markdown
    // then says where the picture is, and if it is code.
    private static let open: Unicode.Scalar = "\u{E000}"
    private static let close: Unicode.Scalar = "\u{E001}"

    /// One search is all that a reply with no picture costs.
    public static func canHavePicture(_ text: String) -> Bool { text.contains("![") }

    /// - Parameters:
    ///   - firstIndex: the place of the first picture in the files of the reply.
    /// - Returns: Nil when the text has no local picture.
    static func read(_ text: String, root: String?, home: String, firstIndex: Int = 0) -> Text? {
        guard canHavePicture(text) else { return nil }
        let source = Array(text.unicodeScalars)
        guard !source.contains(open), !source.contains(close) else { return nil }
        let pictures = scan(source, root: root, home: home)
        guard !pictures.isEmpty else { return nil }

        let marked = replace(pictures, in: source) { String(open) + "\($0)" + String(close) }
        guard let places = places(in: marked) else { return nil }
        var result = Text(text: "", files: [])
        var numbers: [Int: Int] = [:]
        for index in pictures.indices where places[index] != nil {
            let picture = pictures[index]
            guard firstIndex + result.files.count < ChatSharedFileLimits.files,
                let file = ChatSharedFile(
                    path: picture.path, kind: .image,
                    caption: ownWords(picture.alt, for: picture.path))
            else { continue }
            numbers[index] = firstIndex + result.files.count
            result.files.append(file)
        }
        guard !numbers.isEmpty else { return nil }
        // Code and the pictures over the limit keep the text of the agent.
        let kept = replace(pictures, in: source) { index in
            numbers[index] == nil ? nil : String(open) + "\(index)" + String(close)
        }
        var writer = Writer(pictures: pictures, places: places, numbers: numbers)
        result.text = writer.write(kept)
        for index in writer.repeated {
            let file = result.files[index - firstIndex]
            result.files[index - firstIndex] =
                ChatSharedFile(path: file.path, kind: .image) ?? file
        }
        return result
    }

    private static func replace(
        _ pictures: [Picture], in source: [Unicode.Scalar], with text: (Int) -> String?
    ) -> String {
        var result = String.UnicodeScalarView()
        var end = 0
        for (index, picture) in pictures.enumerated() {
            guard let text = text(index) else { continue }
            result.append(contentsOf: source[end..<picture.range.lowerBound])
            result.append(contentsOf: text.unicodeScalars)
            end = picture.range.upperBound
        }
        result.append(contentsOf: source[end...])
        return String(result)
    }

    /// The parser of Foundation is the one of MarkdownUI (cmark-gfm). A picture that
    /// is not in the answer is in code or in HTML.
    private static func places(in marked: String) -> [Int: Place]? {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: marked, options: options) else {
            return nil
        }
        var places: [Int: Place] = [:]
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            guard text.unicodeScalars.contains(open) else { continue }
            let inline = run.inlinePresentationIntent ?? []
            guard inline.isDisjoint(with: [.code, .inlineHTML, .blockHTML]), run.link == nil
            else { continue }
            var place = Place.paragraph
            var isCode = false
            for component in run.presentationIntent?.components ?? [] {
                switch component.kind {
                case .codeBlock: isCode = true
                case .table, .tableRow, .tableHeaderRow, .tableCell, .blockQuote:
                    place = .tableOrQuote
                case .header where place != .tableOrQuote: place = .heading
                case .listItem where place == .paragraph: place = .list
                default: break
                }
            }
            guard !isCode else { continue }
            for part in text.unicodeScalars.split(separator: open).dropFirst(
                text.unicodeScalars.first == open ? 0 : 1)
            {
                guard let end = part.firstIndex(of: close),
                    let index = Int(String(Substring(part[..<end])))
                else { continue }
                places[index] = place
            }
        }
        return places
    }

    // MARK: The search for pictures

    // A longer one is no text about a picture and no path. The search stays short.
    private static let altLimit = 1_000
    private static let addressLimit = 4_000

    private static func scan(_ source: [Unicode.Scalar], root: String?, home: String) -> [Picture] {
        let references = references(in: source)
        var pictures: [Picture] = []
        var index = 0

        /// The end of `[…]` that starts at `start`, on one line.
        func bracketEnd(_ start: Int) -> Int? {
            var depth = 0
            var index = start
            while index < min(source.count, start + altLimit), source[index] != "\n" {
                switch source[index] {
                case "\\": index += 1
                case "[": depth += 1
                case "]":
                    depth -= 1
                    if depth == 0 { return index }
                default: break
                }
                index += 1
            }
            return nil
        }
        func text(_ range: Range<Int>) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: source[range])
            return String(view)
        }
        /// The address in `(…)` that starts at `start`, and the end after it.
        func destination(_ start: Int) -> (address: String, end: Int)? {
            var depth = 0
            var index = start
            var isPointed = false
            while index < min(source.count, start + addressLimit), source[index] != "\n" {
                switch source[index] {
                case "\\": index += 1
                case "<"
                where !isPointed && source[start + 1..<index].allSatisfy(\.properties.isWhitespace):
                    isPointed = true
                case ">": isPointed = false
                case "(" where !isPointed: depth += 1
                case ")" where !isPointed:
                    depth -= 1
                    if depth == 0 {
                        return address(in: text(start + 1..<index)).map { ($0, index + 1) }
                    }
                default: break
                }
                index += 1
            }
            return nil
        }
        /// The picture with its `!` at `start`.
        func picture(_ start: Int) -> (address: String, alt: String, end: Int)? {
            guard start + 1 < source.count, source[start] == "!", source[start + 1] == "[",
                let altEnd = bracketEnd(start + 1)
            else { return nil }
            let alt = text(start + 2..<altEnd)
            // An odd backtick starts code that ends after the picture.
            guard alt.count(where: { $0 == "`" }).isMultiple(of: 2) else { return nil }
            let next = altEnd + 1
            if next < source.count, source[next] == "(", let found = destination(next) {
                return (found.address, alt, found.end)
            }
            var label = alt
            var end = next
            if next < source.count, source[next] == "[", let labelEnd = bracketEnd(next) {
                if labelEnd > next + 1 { label = text(next + 1..<labelEnd) }
                end = labelEnd + 1
            }
            return references[labelKey(label)].map { ($0, alt, end) }
        }

        while index < source.count {
            if source[index] == "\\" {
                index += 2
                continue
            }
            var start = index
            // A picture that is a link: the picture itself opens now.
            let isLinked =
                source[index] == "[" && index + 1 < source.count && source[index + 1] == "!"
            if isLinked { start += 1 }
            guard let found = picture(start),
                let path = path(ofPicture: found.address, root: root, home: home)
            else {
                index += 1
                continue
            }
            var range = start..<found.end
            if isLinked, found.end + 1 < source.count, source[found.end] == "]",
                source[found.end + 1] == "(",
                let close = source[found.end...].prefix(while: { $0 != "\n" })
                    .firstIndex(of: ")")
            {
                range = index..<close + 1
            }
            pictures.append(Picture(range: range, path: path, alt: plain(found.alt)))
            index = range.upperBound
        }
        return pictures
    }

    /// The address without its title. A local path can have spaces, which Markdown
    /// permits only between `<` and `>`: agents forget them.
    private static func address(in text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("<") {
            guard let end = text.firstIndex(of: ">") else { return nil }
            text = String(text[text.index(after: text.startIndex)..<end])
        } else if let title = text.firstMatch(of: /\s+("[^"]*"|'[^']*'|\([^)]*\))$/) {
            text = String(text[..<title.range.lowerBound])
        }
        return text.isEmpty ? nil : unescaped(text)
    }

    private static func unescaped(_ text: String) -> String {
        text.replacing(/\\([!-\/:-@\[-`{-~])/) { String($0.1) }.replacing("&amp;", with: "&")
    }

    /// The words of a text with marks such as `**`.
    private static func plain(_ alt: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: alt, options: options) else {
            return alt
        }
        return String(parsed.characters)
    }

    /// `[label]: address "title"`
    private static func references(in source: [Unicode.Scalar]) -> [String: String] {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: source)
        var references: [String: String] = [:]
        for line in String(view).split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: /\s{0,3}\[([^\[\]]+)\]:\s*(\S.*)/),
                let address = address(in: String(match.2))
            else { continue }
            let key = labelKey(String(match.1))
            // The first one counts.
            if references[key] == nil { references[key] = address }
        }
        return references
    }

    private static func labelKey(_ label: String) -> String {
        label.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    // MARK: The new text

    /// Puts each picture in a paragraph of its own, in the place where the agent
    /// wrote it.
    ///
    /// - A line with only pictures becomes one group, together with the lines like it
    ///   that follow after nothing but empty lines.
    /// - In a line with words, the name of the file takes the place of the picture,
    ///   and the picture comes below the paragraph.
    /// - In a list, the picture stays in its item.
    /// - In a table and in a quote, only the name stays: a picture would break the
    ///   columns. A click on the name opens the picture.
    private struct Writer {
        let pictures: [Picture]
        let places: [Int: Place]
        /// The place in the files of the reply, for each picture that Chat shows.
        let numbers: [Int: Int]
        /// The files whose words repeat the line above.
        private(set) var repeated: [Int] = []

        private struct Group {
            let line: Int
            let start: String
            /// The column of its text in the list.
            let column: Int
            let first: Int
            var last: Int

            var text: String {
                let count = last - first + 1
                return start + "![\(count == 1 ? "Picture" : "\(count) pictures")]"
                    + "(\(ChatReplyPictures.scheme):\(first)-\(last))"
            }
        }

        private var lines: [String] = []
        /// The last thing in `lines`, but for empty lines.
        private var group: Group?
        /// Pictures from the paragraph that goes on, for the end of it.
        private var waiting: (indent: Int, first: Int, last: Int)?
        private var needsEmptyLine = false
        /// The column where the text of the last list item starts.
        private var itemColumn = 0
        private var lastWords = ""

        init(pictures: [Picture], places: [Int: Place], numbers: [Int: Int]) {
            self.pictures = pictures
            self.places = places
            self.numbers = numbers
        }

        mutating func write(_ text: String) -> String {
            // `\r\n` is one Character.
            for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                add(String(line))
            }
            endParagraph()
            return lines.joined(separator: "\n")
        }

        private mutating func add(_ line: String) {
            let marks = marks(in: line)
            let marker = Self.markerColumn(line)
            let isEmpty = line.allSatisfy(\.isWhitespace)
            if let marker { itemColumn = marker }
            guard let first = marks.first, let last = marks.last,
                let place = places[first.picture], place != .tableOrQuote
            else {
                if isEmpty || Self.startsBlock(line) { endParagraph() }
                if !isEmpty {
                    addEmptyLine(before: marker)
                    group = nil
                    lastWords = Self.words(line)
                }
                lines.append(marks.isEmpty ? line : naming(marks, in: line))
                return
            }
            var indent = 0
            if place == .list {
                indent = min(marker ?? line.prefix { $0 == " " }.count, itemColumn)
            }
            // "- [ ] " is the start of a task.
            let start = marker.map { column in
                let rest = line.dropFirst(column)
                let box = rest.prefixMatch(of: /\[[ xX]\]\s+/)?.0.count ?? 0
                return String(line.prefix(column + box))
            }
            let isOnlyPictures = Self.withoutMarks(line.dropFirst(start?.count ?? 0))
                .allSatisfy { $0.isWhitespace || $0 == "*" || $0 == "_" }
            // A line of `---` below a picture is not the mark of a heading here.
            if isOnlyPictures, place != .heading || !line.drop(while: \.isWhitespace).hasPrefix("#")
            {
                endParagraph()
                if marks.count == 1, Self.words(pictures[first.picture].alt) == lastWords,
                    !lastWords.isEmpty
                {
                    repeated.append(first.number)
                }
                addGroup(first.number, last.number, indent: indent, start: start)
                return
            }
            if Self.startsBlock(line) { endParagraph() }
            addEmptyLine(before: marker)
            group = nil
            lines.append(naming(marks, in: line))
            lastWords = ""
            waiting = (waiting?.indent ?? indent, waiting?.first ?? first.number, last.number)
            if place == .heading { endParagraph() }
        }

        /// - Parameter start: The mark of the list item, when the picture is the first
        ///   thing in it.
        private mutating func addGroup(_ first: Int, _ last: Int, indent: Int, start: String?) {
            let space = String(repeating: " ", count: indent)
            if start == nil, var group, group.last + 1 == first, group.column == indent {
                group.last = last
                lines[group.line] = group.text
                self.group = group
                return
            }
            needsEmptyLine = needsEmptyLine || lines.last?.allSatisfy(\.isWhitespace) == false
            addEmptyLine(before: start?.count)
            let group = Group(
                line: lines.count, start: start ?? space, column: indent, first: first,
                last: last)
            lines.append(group.text)
            self.group = group
            needsEmptyLine = true
        }

        private mutating func endParagraph() {
            guard let waiting else { return }
            self.waiting = nil
            addGroup(waiting.first, waiting.last, indent: waiting.indent, start: nil)
        }

        private mutating func addEmptyLine(before marker: Int?) {
            guard needsEmptyLine else { return }
            needsEmptyLine = false
            // The next item of a list needs none.
            if marker == nil, lines.last?.allSatisfy(\.isWhitespace) == false { lines.append("") }
        }

        // MARK: Lines

        private struct Mark {
            let picture: Int
            /// The place in the files of the reply.
            let number: Int
        }

        private func marks(in line: String) -> [Mark] {
            line.unicodeScalars.split(separator: open, omittingEmptySubsequences: false)
                .dropFirst().compactMap { part in
                    guard let end = part.firstIndex(of: close),
                        let picture = Int(String(Substring(part[..<end]))),
                        let number = numbers[picture]
                    else { return nil }
                    return Mark(picture: picture, number: number)
                }
        }

        private static func withoutMarks(_ line: Substring) -> String {
            String(line.replacing(/\u{E000}[0-9]+\u{E001}/, with: ""))
        }

        /// The line with the name of each picture, which opens it.
        private func naming(_ marks: [Mark], in line: String) -> String {
            var line = line
            for mark in marks {
                let name = pictures[mark.picture].path.split(separator: "/").last ?? "Picture"
                let escaped = String(name).replacing(/[!-\/:-@\[-`{-~]/) { "\\" + $0.0 }
                line = line.replacing(
                    String(open) + "\(mark.picture)" + String(close),
                    with: "[\(escaped)](\(ChatReplyPictures.scheme):\(mark.number))")
            }
            return line
        }

        /// The words of a heading or of a line in bold.
        private static func words(_ line: String) -> String {
            line.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        /// The column of the text in "  1. text" or "- [ ] text".
        private static func markerColumn(_ line: String) -> Int? {
            line.prefixMatch(of: /\s*(?:(?:[\-*+]|[0-9]{1,9}[.)])\s+)+/)?.0.count
        }

        private static func startsBlock(_ line: String) -> Bool {
            markerColumn(line) != nil
                || line.prefixMatch(of: /\s{0,3}(?:#|>|\||```|~~~)/) != nil
        }
    }
}

/// The files that one reply shows, in the order of its text.
public struct ChatReplyFiles: Equatable, Sendable {
    /// A `show` block.
    public struct Block: Equatable, Sendable {
        /// Its files in `shared`.
        public let range: Range<Int>
        /// The files that Rafu does not name.
        public let droppedCount: Int
    }

    public private(set) var shared: ChatSharedFiles
    /// By the place of the block in the parts of the reply.
    public let blocks: [Int: Block]

    /// - Returns: The parts with the pictures of `ChatReplyPictures`, and the files.
    ///   Nil when the reply shows no file.
    public static func read(_ parts: [ChatReplyPart], root: String?, home: String) -> (
        parts: [ChatReplyPart], files: ChatReplyFiles
    )? {
        var parts = parts
        var files: [ChatSharedFile] = []
        var pairs: [ChatSharedFiles.Pair] = []
        var blocks: [Int: Block] = [:]
        for index in parts.indices {
            switch parts[index] {
            case .text(let text):
                guard
                    let read = ChatReplyPictures.read(
                        text, root: root, home: home, firstIndex: files.count)
                else { continue }
                files += read.files
                parts[index] = .text(read.text)
            case .view(let block, _):
                guard case .show(let rows) = block.content else { continue }
                let (all, pair) = ChatReplyPictures.files(of: rows, root: root, home: home)
                let start = files.count
                files += all.prefix(ChatSharedFileLimits.files - start)
                if let pair, start + pair.second < files.count {
                    pairs.append(.init(first: start + pair.first, second: start + pair.second))
                }
                blocks[index] = Block(
                    range: start..<files.count, droppedCount: rows.count - (files.count - start))
            case .notAView: continue
            }
        }
        guard !files.isEmpty || !blocks.isEmpty else { return nil }
        let shared = ChatSharedFiles(callID: nil, caption: nil, files: files, pairs: pairs)
        return (parts, ChatReplyFiles(shared: shared, blocks: blocks))
    }

    /// The blocks with no file but those in `paths`.
    public func blocks(shownIn paths: Set<String>) -> Set<Int> {
        guard !paths.isEmpty else { return [] }
        return Set(
            blocks.filter { _, block in
                !block.range.isEmpty && block.droppedCount == 0
                    && shared.files[block.range].allSatisfy { paths.contains($0.path) }
            }.keys)
    }

    /// The same files with the sizes in pixels that `size` gives.
    public func sized(_ size: (ChatSharedFile) -> (width: Int, height: Int)?) -> ChatReplyFiles {
        var copy = self
        copy.shared = ChatSharedFiles(
            callID: nil, caption: nil,
            files: shared.files.map { file in
                size(file).map { file.sized(width: $0.width, height: $0.height) } ?? file
            }, pairs: shared.pairs)
        return copy
    }
}

extension ChatReplyFiles: ChatRedactedDescription {
    public var redactedSummary: String { "ChatReplyFiles(\(shared.files.count) files)" }
}
