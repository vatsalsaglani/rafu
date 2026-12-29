import Darwin
import Foundation
import RafuCore
import UniformTypeIdentifiers

/// The rules for a paste or a drop in the message field, and the check of the
/// files. No view and no pasteboard, so that tests use plain values.
nonisolated enum ChatAttachmentIntake {
    enum Content: Equatable, Sendable {
        /// The message names these files where they are. Rafu does not copy them.
        case files([URL])
        /// Picture data with no file: Rafu saves it.
        case picture(typeIdentifier: String)
        /// The text field does what it always does.
        case other
    }

    /// File URLs win, also over the names that Finder adds as text. Picture data
    /// wins next, unless real text comes with it: a program can add a picture of
    /// the copied text (`MarkdownImagePastePolicy`).
    static func content(
        typeIdentifiers: Set<String>, fileURLs: [URL], plainText: String?
    ) -> Content {
        guard fileURLs.isEmpty else { return .files(fileURLs) }
        let decision = MarkdownImagePastePolicy.decide(
            typeIdentifiers: typeIdentifiers, fileURLs: [], plainText: plainText,
            isMarkdown: true, hasDirectory: true)
        guard case .insertImageData(let type) = decision else { return .other }
        return .picture(typeIdentifier: type)
    }

    // MARK: Files

    /// Why a file is not in the message. The text is for the user only: it has
    /// the name of the file, so it must not go to a log.
    enum Problem: Hashable, Sendable {
        case folder
        case missing(name: String)
        case notAFile(name: String)
        case pathCharacter(name: String)
        case pathLength(name: String)
        case tooMany(count: Int)
        case picture(reason: String)

        var text: String {
            switch self {
            case .folder: "Add files, not folders."
            case .missing(let name): "Rafu cannot find or read “\(name)”."
            case .notAFile(let name): "“\(name)” is not a file that an agent can read."
            case .pathCharacter(let name):
                "“\(name)” is not added. Its path has a quotation mark, a backslash or a control character, and an agent could read a wrong path. Rename the file or its folder."
            case .pathLength(let name):
                "“\(name)” is not added. Its path is longer than 1,024 bytes."
            case .tooMany(let count):
                "\(count) \(count == 1 ? "file is" : "files are") not added. One message can have \(ChatAttachmentLimits.countPerMessage) files."
            case .picture(let reason): reason
            }
        }
    }

    struct Checked: Equatable, Sendable {
        var refs: [ChatAttachmentRef] = []
        var problems: [Problem] = []
    }

    /// A file reference URL has no path of its own.
    static func path(of url: URL) -> String {
        ((url as NSURL).filePathURL ?? url).path(percentEncoded: false)
    }

    /// Looks at each file. A link stays as the user gave it when its target is a
    /// file. A file that the message has already is left out.
    @concurrent
    static func check(_ urls: [URL], existing: [ChatAttachmentRef]) async -> Checked {
        var checked = Checked()
        var paths = Set(existing.map(\.path))
        var tooMany = 0
        for url in urls {
            let path = path(of: url)
            guard !paths.contains(path) else { continue }
            guard paths.count < ChatAttachmentLimits.countPerMessage else {
                tooMany += 1
                continue
            }
            switch check(path: path) {
            case .success(let ref):
                paths.insert(path)
                checked.refs.append(ref)
            case .failure(let problem): checked.problems.append(problem.problem)
            }
        }
        if tooMany > 0 { checked.problems.append(.tooMany(count: tooMany)) }
        return checked
    }

    private struct Failure: Error { let problem: Problem }

    private static func check(path: String) -> Result<ChatAttachmentRef, Failure> {
        func failure(_ problem: Problem) -> Result<ChatAttachmentRef, Failure> {
            .failure(Failure(problem: problem))
        }
        let name = shownName(ofPath: path)
        var info = stat()
        guard stat(path, &info) == 0 else { return failure(.missing(name: name)) }
        let type = info.st_mode & S_IFMT
        guard type != S_IFDIR else { return failure(.folder) }
        guard type == S_IFREG else { return failure(.notAFile(name: name)) }
        guard access(path, R_OK) == 0 else { return failure(.missing(name: name)) }
        switch ChatAttachmentRef.problem(inPath: path) {
        case .tooLong: return failure(.pathLength(name: name))
        case .character, .notAbsolute: return failure(.pathCharacter(name: name))
        case nil: break
        }
        guard
            let ref = ChatAttachmentRef(
                path: path, kind: ChatAttachmentRef.kind(ofPath: path), byteCount: info.st_size)
        else { return failure(.pathCharacter(name: name)) }
        return .success(ref)
    }

    /// The name in one line of at most 60 characters.
    static func shownName(ofPath path: String) -> String {
        let name = String(path.split(separator: "/").last ?? "/")
        let clean = String(
            String.UnicodeScalarView(
                name.unicodeScalars.map {
                    CharacterSet.controlCharacters.contains($0)
                        || CharacterSet.newlines.contains($0) ? "\u{FFFD}" : $0
                }))
        return clean.count > 60 ? clean.prefix(40) + "…" + clean.suffix(19) : clean
    }

    /// One text for all the reasons. Equal reasons show one time.
    static func notice(_ problems: [Problem]) -> String? {
        var texts: [String] = []
        for problem in problems where !texts.contains(problem.text) { texts.append(problem.text) }
        guard texts.count > 3 else { return texts.isEmpty ? nil : texts.joined(separator: " ") }
        return texts.prefix(3).joined(separator: " ")
            + " \(texts.count - 3) more files are not added."
    }

    // MARK: Chips

    /// An agent can use many tokens for a file above this size.
    static let largeByteCount: Int64 = 10 * 1_024 * 1_024

    static func isLarge(_ ref: ChatAttachmentRef) -> Bool {
        (ref.byteCount ?? 0) > largeByteCount
    }

    static func size(_ ref: ChatAttachmentRef) -> String? {
        ref.byteCount.map { $0.formatted(.byteCount(style: .file)) }
    }
}
