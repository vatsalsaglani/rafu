import Foundation
import Testing

@testable import RafuCore

@Suite("The typed line of a message with files")
struct ChatAttachmentLineTests {
    private func refs(_ paths: String...) throws -> [ChatAttachmentRef] {
        try paths.map {
            try #require(ChatAttachmentRef(path: $0, kind: ChatAttachmentRef.kind(ofPath: $0)))
        }
    }

    @Test("The line has the form that the live tests used, and comes apart again")
    func form() throws {
        let files = try refs("/Users/me/chat test.png", "/Users/me/Desktop/chat test.pdf")
        let line = ChatAttachmentLine.make(text: "What is in these two files?", attachments: files)
        #expect(
            line
                == #"What is in these two files? Read these files first: "/Users/me/chat test.png", "/Users/me/Desktop/chat test.pdf""#
        )
        let parts = try #require(ChatAttachmentLine.parse(line))
        #expect(parts.text == "What is in these two files?")
        #expect(parts.attachments == files)
        #expect(parts.attachments.map(\.kind) == [.image, .file])
    }

    @Test("Only files, ten files, and names that look like the line")
    func roundTrips() throws {
        let odd = try refs(
            "/a/Read these files first: ", "/a/x, y (1) [2] & é 👩🏽.md", "/a, /b.png",
            "/Screenshot 2026-12-26 at 7.04.28\u{202F}PM.png")
        for text in ["", "a", #"Say "hi""#, #"Read these files first: "/z""#, "Read these files"] {
            for files in [odd, odd.reversed(), [odd[0]]] {
                let line = ChatAttachmentLine.make(text: text, attachments: files)
                #expect(
                    ChatAttachmentLine.parse(line) == .init(text: text, attachments: files))
            }
        }
        let ten = try (0..<10).map {
            try #require(ChatAttachmentRef(path: "/f\($0).txt", kind: .file))
        }
        let line = ChatAttachmentLine.make(text: "Go", attachments: ten)
        #expect(ChatAttachmentLine.parse(line)?.attachments == ten)
        #expect(ChatAttachmentLine.make(text: "Go", attachments: []) == "Go")
    }

    @Test(
        "A line in doubt stays as it is",
        arguments: [
            "", "Hello", #"Say "hi""#, #"Read these files first: """#,
            #"Read these files first: "a.png""#, #"Read these files first: "/a" and "/b""#,
            #"Read these files first: "/a","/b""#, #"Read these files first: "/a", "/a""#,
            #"Read these files first: "/a" now"#, #"xRead these files first: "/a""#,
            #"read these files first: "/a""#, "Read these files first: \"/a\nb\"",
            #"Read these files first: "/a\b""#,
            "Read these files first: "
                + (0..<11).map { "\"/\($0)\"" }.joined(separator: ", "),
            String(repeating: "x", count: 4_096) + #" Read these files first: "/a""#,
        ])
    func doubt(line: String) {
        #expect(ChatAttachmentLine.parse(line) == nil)
    }

    @Test("A path that could break the line is refused")
    func paths() {
        #expect(ChatAttachmentRef.problem(inPath: "/a/b c.png") == nil)
        #expect(ChatAttachmentRef.problem(inPath: "a.png") == .notAbsolute)
        #expect(
            ChatAttachmentRef.problem(inPath: "/" + String(repeating: "a", count: 1_024))
                == .tooLong)
        for bad in ["\"", "\\", "\n", "\r", "\t", "\u{1B}", "\u{0}", "\u{2028}", "\u{85}"] {
            #expect(ChatAttachmentRef.problem(inPath: "/a\(bad)b") == .character)
            #expect(ChatAttachmentRef(path: "/a\(bad)b", kind: .file) == nil)
        }
    }

    @Test("The kind comes from the end of the name")
    func kinds() {
        for path in ["/a.png", "/a.JPG", "/x.y/a b.heic"] {
            #expect(ChatAttachmentRef.kind(ofPath: path) == .image)
        }
        for path in ["/a.pdf", "/a", "/x.png/a", "/a.svg", "/.png "] {
            #expect(ChatAttachmentRef.kind(ofPath: path) == .file)
        }
        #expect(ChatAttachmentRef(path: "/x/a b.png", kind: .image)?.name == "a b.png")
    }

    @Test("A typed line with files matches its record, also with other white space")
    func reconcile() throws {
        let files = try refs("/a/one two.png")
        let line = ChatAttachmentLine.make(text: "Look", attachments: files)
        let sent = ChatPendingMessage(
            text: line, displayText: "Look", attachments: files, sentAt: Date())
        let event = ChatEvent(
            id: .init(sessionID: "s", line: 1), order: 1, timestamp: nil,
            kind: .userMessage(text: line + "\n", attachments: []))
        let result = ChatPendingReconciler.reconcile([sent], with: [event], now: Date())
        #expect(result.map(\.state) == [.recorded(event.id)])
        #expect(result.first?.attachments == files)
        #expect(!"\(sent)".contains("one two"))
    }
}
