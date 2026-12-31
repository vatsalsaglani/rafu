import CoreGraphics
import Foundation
import PDFKit
import RafuCore

/// How the side panel shows a file. The name decides it, before a read.
nonisolated enum ChatFileFormat: Equatable, Sendable {
    case markdown
    case picture
    case table(isTabs: Bool)
    case pdf
    /// The text of the page: Rafu does not run the page of an agent.
    case html
    /// `ChatMediaFace` plays it. Rafu never reads its bytes into memory.
    case sound
    case video
    /// Also each unknown kind: its bytes then tell if it is text.
    case text

    init(name: String) {
        if ChatAttachmentRef.kind(ofPath: name) == .image {
            self = .picture
            return
        }
        if let kind = ChatMediaKind(path: name) {
            self = kind == .sound ? .sound : .video
            return
        }
        switch URL(filePath: name).pathExtension.lowercased() {
        case "csv": self = .table(isTabs: false)
        case "tsv", "tab": self = .table(isTabs: true)
        case "pdf": self = .pdf
        case "html", "htm", "xhtml": self = .html
        default: self = CanvasMarkdownCard.isMarkdown(path: name) ? .markdown : .text
        }
    }

    /// The user can change between the drawn file and its text.
    var hasSource: Bool {
        switch self {
        case .markdown, .table: true
        case .picture, .pdf, .html, .sound, .video, .text: false
        }
    }
}

nonisolated enum ChatFileLimits {
    /// The text of a file, as the limit for the colours of the editor.
    static let textBytes = 2_000_000
    static let markdownBytes = 256_000
}

/// The text of a file, with its lines.
nonisolated struct ChatFileWords: Sendable {
    let text: String
    let lineCount: Int
    /// Too long lines for the colours.
    let isPlain: Bool
    let isCut: Bool
}

/// What the panel draws of one file. The model keeps it out of the observation.
nonisolated struct ChatFileContent: Sendable {
    enum Drawing: Sendable {
        /// `lines` has the first line of each item, starting at 1.
        case markdown([CanvasMarkdownCard.Item], lines: [Int], isCut: Bool)
        case picture(CGImage, pixels: CGSize)
        case table(ChatFileTable)
        case pdf(Data, pages: Int)
        /// The text is the file.
        case source
        /// Rafu has no picture of this kind of file.
        case none
    }

    let drawing: Drawing
    /// Nil when the file is no text.
    var source: ChatFileWords?
    let byteCount: Int64
    let checksum: String

    /// "340 lines"
    var detail: String? {
        func words(_ count: Int, _ one: String) -> String {
            "\(count.formatted()) \(one)\(count == 1 ? "" : "s")"
        }
        if case .pdf(_, let pages) = drawing { return words(pages, "page") }
        guard let source, !source.isCut else { return nil }
        if case .table(let table) = drawing { return table.detail }
        return words(source.lineCount, "line")
    }

    var pixels: CGSize? {
        if case .picture(_, let pixels) = drawing { return pixels }
        return nil
    }

    /// Says when the panel does not show all of the file.
    func cutText(isSource: Bool) -> String? {
        let limit: Int
        switch drawing {
        case .table(let table) where !isSource:
            return table.cutText(
                fileSize: source?.isCut == true ? ChatSharedRefusal.size(byteCount) : nil)
        case .markdown(_, _, true) where !isSource: limit = ChatFileLimits.markdownBytes
        default:
            guard source?.isCut == true else { return nil }
            limit = ChatFileLimits.textBytes
        }
        return
            "This preview shows the first \(ChatSharedRefusal.size(Int64(limit))) of \(ChatSharedRefusal.size(byteCount))."
    }
}

/// Reads a file for the side panel. The bytes come only from
/// `ChatSharedFileAccess`, which examines the place and the file before each read.
nonisolated enum ChatFileReader {
    enum Answer: Sendable {
        case content(ChatFileContent)
        /// The bytes are the ones that show now.
        case unchanged
        case refused(ChatSharedRefusal)
        case cancelled
    }

    /// - Parameter buffer: The text of an open editor with changes that are not
    ///   saved. It wins over the disk.
    /// - Parameter known: The checksum of the content that shows now.
    @concurrent static func read(
        _ request: ChatSharedFileRequest, buffer: String? = nil, known: String? = nil
    ) async -> Answer {
        do {
            if let refusal = request.refusal { throw refusal }
            let format = ChatFileFormat(name: request.file.name)
            guard format != .sound, format != .video else { throw ChatSharedRefusal.notAPicture }
            let data: Data
            let byteCount: Int64
            if let buffer {
                data = Data(buffer.utf8.prefix(ChatFileLimits.textBytes))
                byteCount = Int64(buffer.utf8.count)
            } else {
                let file = try ChatSharedFileAccess.open(request)
                byteCount = file.byteCount
                switch format {
                case .picture, .pdf: data = try file.data()
                case .markdown, .table, .html, .text, .sound, .video:
                    data = file.start(ChatFileLimits.textBytes)
                }
            }
            try Task.checkCancellation()
            let checksum = "\(byteCount) \(ChatSharedDecoder.checksum(data))"
            if checksum == known { return .unchanged }
            let content = try content(data, format, byteCount: byteCount, checksum: checksum)
            try Task.checkCancellation()
            return .content(content)
        } catch let refusal as ChatSharedRefusal {
            return .refused(refusal)
        } catch {
            return .cancelled
        }
    }

    private static func content(
        _ data: Data, _ format: ChatFileFormat, byteCount: Int64, checksum: String
    ) throws -> ChatFileContent {
        func content(_ drawing: ChatFileContent.Drawing, _ source: ChatFileWords? = nil)
            -> ChatFileContent
        {
            ChatFileContent(
                drawing: drawing, source: source, byteCount: byteCount, checksum: checksum)
        }
        switch format {
        case .picture:
            let picture = try ChatSharedDecoder.picture(data, side: nil)
            return content(.picture(picture.image, pixels: picture.pixelSize))
        case .pdf:
            guard let document = PDFDocument(data: data) else {
                throw ChatSharedRefusal.notAPicture
            }
            return content(.pdf(data, pages: document.pageCount))
        case .sound, .video: throw ChatSharedRefusal.notAPicture
        case .markdown, .table, .html, .text: break
        }
        // As the file card of the board: a file with a zero byte is no text.
        guard !data.contains(0) else { return content(.none) }
        let source = source(data, byteCount: byteCount)
        switch format {
        case .markdown:
            let cut = CanvasMarkdownCard.truncatedAtLastLine(
                source.text, limitBytes: ChatFileLimits.markdownBytes)
            try Task.checkCancellation()
            let items = CanvasMarkdownCard.items(from: cut.text)
            return content(
                .markdown(
                    items, lines: lines(of: items, in: cut.text),
                    isCut: cut.isTruncated || source.isCut), source)
        case .table(let isTabs):
            let table = ChatFileTable(source.text, isTabs: isTabs)
            return content(table.map { .table($0) } ?? .source, source)
        case .html, .text, .picture, .pdf, .sound, .video: return content(.source, source)
        }
    }

    private static func source(_ data: Data, byteCount: Int64) -> ChatFileWords {
        let isCut = byteCount > Int64(data.count)
        // The last line can have only its first part.
        let whole = isCut ? data.prefix(upTo: data.lastIndex(of: 10) ?? data.endIndex) : data
        let text = String(decoding: whole, as: UTF8.self)
        let isPlain =
            DocumentGuardPolicy.maxLineLength(in: text)
            > DocumentGuardPolicy.maximumUnguardedLineLength
        let breaks = text.utf8.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
        return ChatFileWords(
            text: text, lineCount: breaks + (text.isEmpty || text.hasSuffix("\n") ? 0 : 1),
            isPlain: isPlain, isCut: isCut)
    }

    /// The first line of each item. The parser gives a block no place in the file, but
    /// the blocks are whole parts of the text and in its order.
    static func lines(of items: [CanvasMarkdownCard.Item], in text: String) -> [Int] {
        let whole = Data(text.utf8)
        var place = whole.startIndex
        var line = 1
        return items.map { item in
            let words: String
            switch item.kind {
            case .block(let block): words = block.text
            case .mermaid(let result): words = result.raw
            case .frontmatter: return 1
            }
            guard !words.isEmpty,
                let range = whole.range(of: Data(words.utf8), in: place..<whole.endIndex)
            else { return line }
            line += whole[place..<range.lowerBound].count { $0 == 10 }
            let start = line
            line += whole[range].count { $0 == 10 }
            place = range.upperBound
            return start
        }
    }
}
