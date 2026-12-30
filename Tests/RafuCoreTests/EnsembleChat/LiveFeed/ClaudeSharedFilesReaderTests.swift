import Foundation
import Testing

@testable import RafuCore

// Every value here is invented. The key names are those of real session files,
// read on 2026-12-30.

@Suite("Ensemble Chat: files that Claude Code shares")
struct ClaudeSharedFilesReaderTests {
    private func call(_ id: String, _ paths: [Any], caption: Any = "Two looks.") -> [String: Any] {
        [
            "type": "assistant", "timestamp": "2026-01-02T10:00:00.000Z",
            "message": [
                "role": "assistant",
                "content": [
                    [
                        "type": "tool_use", "id": id, "name": "SendUserFile",
                        "input": [
                            "files": paths, "caption": caption, "status": "normal",
                            "display": "render",
                        ],
                    ]
                ],
            ],
        ]
    }

    private func attachment(_ path: Any, _ change: [String: Any] = [:]) -> [String: Any] {
        [
            "path": path, "isImage": true, "media_type": "image/png", "size": 1_200,
            "image_width": 1_600, "image_height": 1_000,
            "content_sha256": String(repeating: "aB", count: 32), "file_uuid": "u",
            "pathValidated": true, "thumbnail": ["width": 10, "height": 10],
        ].merging(change) { $1 }
    }

    private func result(_ id: String, _ attachments: [Any]?, isError: Bool = false)
        -> [String: Any]
    {
        var line: [String: Any] = [
            "type": "user", "timestamp": "2026-01-02T10:00:01.000Z",
            "message": [
                "role": "user",
                "content": [
                    [
                        "type": "tool_result", "tool_use_id": id, "content": "text",
                        "is_error": isError,
                    ]
                ],
            ],
        ]
        if let attachments {
            line["toolUseResult"] = [
                "caption": "Two looks.", "display": "render", "attachments": attachments,
            ]
        }
        return line
    }

    private func read(_ lines: [[String: Any]], isSubagent: Bool = false) throws -> [ChatEvent] {
        var reader = ClaudeCodeChatReader(isSubagent: isSubagent)
        var result: [ChatEvent] = []
        for (number, line) in lines.enumerated() {
            let data = try JSONSerialization.data(withJSONObject: line)
            var events = ChatLineEvents(sessionID: "s", line: UInt64(number))
            reader.read(try #require(AgentHistoryJSON.object(data)), into: &events)
            result += events.events
        }
        return result
    }

    private func shared(_ events: [ChatEvent]) -> [ChatSharedFiles] {
        events.compactMap { if case .sharedFiles(let files) = $0.kind { files } else { nil } }
    }

    private func results(_ events: [ChatEvent]) -> [ChatStep] {
        events.compactMap {
            if case .step(let step) = $0.kind, step.result != nil { step } else { nil }
        }
    }

    @Test("A call shows as a step, and its result gives the files with their sizes")
    func recorded() throws {
        let events = try read([
            call("t1", ["/work/a.png", "/work/b.png"]),
            result("t1", [attachment("/work/a.png"), attachment("/work/b.png")]),
        ])
        guard case .step(let step) = events.first?.kind else {
            Issue.record("No step")
            return
        }
        #expect(step.result == nil)
        #expect(results(events).isEmpty)
        let files = try #require(shared(events).first)
        #expect(shared(events).count == 1)
        #expect(files.callID == "t1")
        #expect(files.caption == "Two looks.")
        #expect(files.files.map(\.name) == ["a.png", "b.png"])
        #expect(files.files[0].kind == .image)
        #expect(files.files[0].byteCount == 1_200)
        #expect(files.files[0].aspect == 1.6)
        #expect(files.files[0].checksum == String(repeating: "ab", count: 32))
        #expect(files.droppedCount == 0)
    }

    @Test("With no recorded result, the paths of the call are there with no sizes")
    func pathsOnly() throws {
        let files = try #require(
            shared(try read([call("t1", ["/work/a.png"]), result("t1", nil)])).first)
        #expect(files.files.map(\.path) == ["/work/a.png"])
        #expect(files.files[0].aspect == nil)
        #expect(files.files[0].byteCount == nil)
    }

    @Test("An error, a call of a subagent and a call with no usable file stay steps")
    func staysAStep() throws {
        let failed = try read([
            call("t1", ["/work/a.png"]), result("t1", nil, isError: true),
        ])
        #expect(shared(failed).isEmpty)
        #expect(results(failed).map(\.isError) == [true])
        let subagent = try read(
            [call("t1", ["/work/a.png"]), result("t1", [attachment("/work/a.png")])],
            isSubagent: true)
        #expect(shared(subagent).isEmpty && results(subagent).count == 1)
        let unusable = try read([call("t1", ["a.png", 7]), result("t1", nil)])
        #expect(shared(unusable).isEmpty && results(unusable).count == 1)
    }

    @Test("At most 24 files, and a path with a line break is dropped and counted")
    func limits() throws {
        let many = (0..<30).map { attachment("/work/\($0).png") }
        let files = try #require(
            shared(try read([call("t1", ["/work/a.png"]), result("t1", many)])).first)
        #expect(files.files.count == 24)
        #expect(files.droppedCount == 6)
        let mixed = try #require(
            shared(
                try read([
                    call("t2", ["/work/a.png"]),
                    result(
                        "t2",
                        [attachment("/work/a\nb.png"), attachment("/work/c.png"), attachment(9)]),
                ])
            ).first)
        #expect(mixed.files.map(\.name) == ["c.png"])
        #expect(mixed.droppedCount == 2)
    }

    @Test("A wrong value of one file does not change the others")
    func wrongValues() throws {
        let files = try #require(
            shared(
                try read([
                    call("t1", ["/work/a.png"], caption: 4),
                    result(
                        "t1",
                        [
                            attachment(
                                "/work/a.png",
                                ["size": -1, "image_width": 0, "content_sha256": "zz"]),
                            attachment("/work/b.svg", ["media_type": "image/svg+xml"]),
                            attachment("/work/report.pdf", ["isImage": false]),
                            attachment("/work/c.png", ["image_width": "wide"]),
                            "text",
                        ]),
                ])
            ).first?.files)
        #expect(files.map(\.kind) == [.image, .file, .file, .image])
        #expect(files[0].byteCount == nil && files[0].width == nil && files[0].height == nil)
        #expect(files[0].checksum == nil)
        #expect(files[3].aspect == nil)
    }

    @Test("A second result for one call makes no second share")
    func oneTime() throws {
        let line = result("t1", [attachment("/work/a.png")])
        #expect(shared(try read([call("t1", ["/work/a.png"]), line, line])).count == 1)
    }

    @Test("A caption is one paragraph of at most 500 bytes, and nothing prints it")
    func caption() throws {
        let files = ChatSharedFiles(
            callID: nil, caption: "One\n\n two " + String(repeating: "é", count: 400), files: [])
        let caption = try #require(files.caption)
        #expect(caption.hasPrefix("One two é"))
        #expect(caption.utf8.count <= 503)
        #expect("\(files)" == "sharedFiles, 0 files")
        let file = try #require(ChatSharedFile(path: "/work/secret.png", kind: .image))
        #expect(!"\(file)".contains("secret"))
        #expect(!String(reflecting: ChatEvent.Kind.sharedFiles(files)).contains("One"))
    }

    @Test("Two pictures can be compared only when exactly two have one size")
    func pair() throws {
        func pair(_ sizes: [(Int, Int)?]) -> [Int]? {
            let files = sizes.enumerated().compactMap { index, size in
                ChatSharedFile(
                    path: "/w/\(index).png", kind: .image, width: size?.0, height: size?.1)
            }
            let pair = ChatSharedFiles(callID: nil, caption: nil, files: files).comparablePair
            return pair.map { [$0.first, $0.second] }
        }
        #expect(pair([(10, 5), (10, 5)]) == [0, 1])
        #expect(pair([(8, 8), (10, 5), (10, 5)]) == [1, 2])
        #expect(pair([(10, 5), (10, 5), (10, 5)]) == nil)
        #expect(pair([(10, 5), (10, 5), (3, 3), (3, 3)]) == nil)
        #expect(pair([(10, 5), (5, 10)]) == nil)
        #expect(pair([nil, nil]) == nil)
        #expect(pair([]) == nil)
    }
}
