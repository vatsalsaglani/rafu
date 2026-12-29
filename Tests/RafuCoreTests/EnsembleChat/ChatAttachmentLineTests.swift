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

    private func numbered(_ files: (String, Int)...) throws -> [ChatAttachmentRef] {
        try files.map { path, number in
            try #require(
                ChatAttachmentRef(
                    path: path, kind: ChatAttachmentRef.kind(ofPath: path), number: number))
        }
    }

    @Test("Files with numbers: each path has its tag, and the line comes apart again")
    func tagged() throws {
        let files = try numbered(("/a b/one.png", 1), ("/two.png", 4), ("/r.pdf", 1))
        let text = "Make [Image 4] like [Image 1], see [File 1]."
        let line = ChatAttachmentLine.make(text: text, attachments: files)
        #expect(
            line == text
                + #" Read these files first: [Image 1] "/a b/one.png", [Image 4] "/two.png", [File 1] "/r.pdf""#
        )
        #expect(ChatAttachmentLine.parse(line) == .init(text: text, attachments: files))
        #expect(ChatAttachmentLine.parse(line)?.attachments.map(\.number) == [1, 4, 1])
        // One file without a number: no line has two forms.
        let mixed = try numbered(("/a.png", 1)) + refs("/b.png")
        #expect(
            ChatAttachmentLine.make(text: "Go", attachments: mixed)
                == #"Go Read these files first: "/a.png", "/b.png""#)
    }

    @Test("The plain form has words in place of the tags")
    func plainForm() throws {
        let files = try numbered(("/one.png", 1), ("/two.png", 3), ("/r.pdf", 1))
        func line(_ text: String) -> String {
            ChatAttachmentLine.make(text: text, attachments: files, form: .plain)
        }
        let end = #"Read these files first: "/one.png", "/two.png", "/r.pdf""#
        #expect(
            line("Make [Image 3] like [Image 1], not [Image 2]. See [File 1].")
                == "Make the second file like the first file, not [Image 2]. See the third file. "
                + end)
        #expect(line("[Image 1] [Image 3] [File 1] ") == end)
        #expect(ChatAttachmentLine.parse(line("Go"))?.attachments.count == 3)
    }

    @Test("Names that look like the line or a tag, ten files, and one file two times")
    func taggedRoundTrips() throws {
        let odd = try numbered(
            ("/a/Read these files first: [Image 1] ", 1), ("/[Image 1].md", 2),
            ("/x, [File 9].png", 9),
            ("/, [Image 2] ", 3))
        for text in ["", "[Image 9]", #"Read these files first: [File 1] "/z""#, "[Image 7]"] {
            let line = ChatAttachmentLine.make(text: text, attachments: odd)
            #expect(ChatAttachmentLine.parse(line) == .init(text: text, attachments: odd))
        }
        let ten = try (1...10).map {
            try #require(ChatAttachmentRef(path: "/f.txt", kind: .file, number: $0))
        }
        let line = ChatAttachmentLine.make(text: "Go", attachments: ten)
        #expect(ChatAttachmentLine.parse(line)?.attachments == ten)
    }

    @Test(
        "A tagged line in doubt stays as it is",
        arguments: [
            #"[Image 1] "/a.txt""#, #"[File 1] "/a.png""#, #"[Image 0] "/a.png""#,
            #"[Image 01] "/a.png""#, #"[Image #1] "/a.png""#, #"[image 1] "/a.png""#,
            #"[Image 1] "a.png""#, #"[Image 1]"/a.png""#, #"[Image 1] "/a.png", "/b.png""#,
            #""/b.png", [Image 1] "/a.png""#, #"[Image 1] "/a.png", [Image 1] "/b.png""#,
            #"[Image 1] "/a.png", "#, #"[Image 1] "/a.png" and [Image 2] "/b.png""#,
            #"[Image 1] "/a\b.png""#, #"[Image 10000] "/a.png""#,
            (1...11).map { "[File \($0)] \"/\($0)\"" }.joined(separator: ", "),
        ])
    func taggedDoubt(files: String) {
        #expect(ChatAttachmentLine.parse("Go Read these files first: " + files) == nil)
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
