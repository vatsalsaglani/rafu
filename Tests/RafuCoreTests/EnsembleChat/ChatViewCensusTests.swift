import Foundation
import Testing

@testable import RafuCore

/// Counts what the reader does with the `rafu` blocks that agents really wrote on
/// this Mac. It runs only by hand, and reads only the session files of Claude Code
/// and Codex:
///
///     RAFU_VIEW_CENSUS=1 ./script/test.sh --filter ChatViewCensusTests
///
/// `RAFU_VIEW_CENSUS_BEFORE=2026-12-31T06:30:00` leaves out later lines, so that two
/// runs count the same blocks. It prints counts and the names of rules, and never a
/// text, a path or a name.
@Suite("What the reader does with real blocks")
struct ChatViewCensusTests {
    private static let settings = ProcessInfo.processInfo.environment

    @Test("Count each rule", .enabled(if: settings["RAFU_VIEW_CENSUS"] == "1"))
    func census() {
        let limit = Self.settings["RAFU_VIEW_CENSUS_BEFORE"] ?? "9"
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        var seen: Set<String> = []
        var counts: [String: Int] = [:]
        // An agent profile can have a folder of its own beside the standard one.
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        for folder in folders where folder.hasPrefix(".claude") || folder.hasPrefix(".codex") {
            let sessions = folder.hasPrefix(".claude") ? "/projects" : "/sessions"
            for file in Self.sessionFiles(in: home.appending(path: folder + sessions)) {
                for reply in Self.replies(in: file, before: limit) {
                    for part in ChatReplySplitter.parts(of: reply) {
                        Self.count(part, in: &counts, seen: &seen)
                    }
                }
            }
        }
        for (name, count) in counts.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) {
            print("census \(count)\t\(name)")
        }
        print("census \(seen.count)\tblocks")
    }

    /// A resumed conversation has the same reply in two files.
    private static func count(
        _ part: ChatReplyPart, in counts: inout [String: Int], seen: inout Set<String>
    ) {
        switch part {
        case .text: break
        case .view(let block, let source):
            guard seen.insert(source).inserted else { return }
            counts["drawn", default: 0] += 1
            counts["drawn \(block.kind.rawValue)", default: 0] += 1
            if !block.repairs.isEmpty { counts["drawn after a repair", default: 0] += 1 }
            for repair in block.repairs {
                counts["repair \(repair.rawValue)", default: 0] += 1
            }
        case .notAView(let source, let reason, _):
            guard seen.insert(source).inserted else { return }
            counts["refused", default: 0] += 1
            counts["refused \(reason.category) in \(kind(of: source))", default: 0] += 1
        }
    }

    /// Only a word that Rafu knows.
    private static func kind(of source: String) -> String {
        let line = source.split(separator: "\n").dropFirst().first ?? ""
        let word = line.lowercased().prefix { $0.isLetter }
        return ChatViewKind(rawValue: String(word))?.rawValue ?? "another word"
    }

    private static func sessionFiles(in folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "jsonl" }
    }

    /// The text of the agent, in the lines that have a block.
    private static func replies(in file: URL, before limit: String) -> [String] {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return [] }
        let mark = Data("```rafu".utf8)
        var replies: [String] = []
        var start = data.startIndex
        while let found = data.range(of: mark, in: start..<data.endIndex) {
            let lineFeed = UInt8(ascii: "\n")
            let first = data[start..<found.lowerBound].lastIndex(of: lineFeed).map { $0 + 1 }
            let end = data[found.upperBound...].firstIndex(of: lineFeed) ?? data.endIndex
            replies += texts(in: data[(first ?? start)..<end], before: limit)
            start = end
        }
        return replies
    }

    private static func texts(in line: Data, before limit: String) -> [String] {
        guard let line = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
            let time = line["timestamp"] as? String, time < limit
        else { return [] }
        let message: [String: Any]? =
            switch line["type"] as? String {
            case "assistant": line["message"] as? [String: Any]
            case "response_item": line["payload"] as? [String: Any]
            default: nil
            }
        guard message?["role"] as? String == "assistant",
            let content = message?["content"] as? [[String: Any]]
        else { return [] }
        return content.compactMap { part in
            ["text", "output_text"].contains(part["type"] as? String)
                ? part["text"] as? String : nil
        }
    }
}
