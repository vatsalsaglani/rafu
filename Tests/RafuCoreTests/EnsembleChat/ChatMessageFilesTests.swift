import Foundation
import Testing

@testable import RafuCore

@Suite("The tags of files in a message")
struct ChatMessageFilesTests {
    private func ref(_ path: String, _ number: Int? = nil) throws -> ChatAttachmentRef {
        try #require(
            ChatAttachmentRef(
                path: path, kind: ChatAttachmentRef.kind(ofPath: path), number: number))
    }

    /// A text field: each new text goes through `textChanged`.
    private struct Draft {
        var files = ChatMessageFiles()
        var text = "" {
            didSet { files.textChanged(from: oldValue, to: text) }
        }
        var names: [String] { files.attachments.compactMap { $0.token?.name } }

        mutating func add(_ ref: ChatAttachmentRef) {
            guard let new = files.add(ref, in: text) else { return }
            text += (new.token?.text ?? "") + " "
        }

        mutating func type(_ words: String) { for character in words { text.append(character) } }
    }

    @Test("Pictures and files have their own numbers, and a number is not used again")
    func numbers() throws {
        var draft = Draft()
        for path in ["/a.png", "/b.pdf", "/c.png", "/d.png"] { draft.add(try ref(path)) }
        #expect(draft.text == "[Image 1] [File 1] [Image 2] [Image 3] ")
        draft.text = "[Image 1] [File 1] [Image 3] "
        #expect(draft.names == ["Image 1", "File 1", "Image 3"])
        draft.add(try ref("/e.png"))
        #expect(draft.names == ["Image 1", "File 1", "Image 3", "Image 4"])
    }

    @Test("A file stays until its last tag goes, and Undo or a paste brings it back")
    func removal() throws {
        var draft = Draft()
        draft.add(try ref("/a.png"))
        draft.text = "[Image 1] and [Image 1]"
        draft.text = "[Image 1] and "
        #expect(draft.names == ["Image 1"])
        draft.text = " and "
        #expect(draft.names.isEmpty && draft.files.given.count == 1)
        draft.text = "[Image 1] and "
        #expect(draft.names == ["Image 1"])
        // Typed by hand, it is plain text. There is no number 1 at that time.
        draft.text = ""
        draft.type("[Image 1] [Image 2]")
        #expect(draft.names.isEmpty)
    }

    @Test("Only a complete tag of a file of the message is a tag")
    func places() throws {
        let tokens = [try ref("/a.png", 1), try ref("/b", 12)].tokens
        let text =
            "é👩🏽 [Image 1][File 12] [Image 2] [Image  1] [image 1] Image 1 [File 1] [Image #1]"
        let found = ChatAttachmentToken.places(in: text, of: tokens)
        #expect(
            found.map { (text as NSString).substring(with: $0.range) } == [
                "[Image 1]", "[File 12]",
            ]
        )
        #expect(ChatAttachmentToken.places(in: text, of: []).isEmpty)
        #expect(ChatAttachmentToken(kind: .image, number: 0) == nil)
    }

    @Test("A message that comes back keeps its numbers, or gets free ones")
    func takeBack() throws {
        let files = [try ref("/a.png", 1), try ref("/b.png", 3)]
        let text = "[Image 3] as [Image 1], not [Image 2]"
        var empty = ChatMessageFiles()
        let kept = empty.takeBack(text, files: files)
        #expect(kept.text == text && kept.files == files)

        var draft = Draft()
        draft.add(try ref("/x.png"))
        draft.add(try ref("/b.png"))
        let new = draft.files.takeBack(text, files: files)
        // `/b.png` is there already, as number 2.
        #expect(new.text == "[Image 2] as [Image 3], not [Image 2]")
        #expect(new.files.map(\.number) == [3])
        draft.text += new.text
        for ref in new.files { _ = draft.files.add(ref, in: draft.text) }
        #expect(draft.names == ["Image 1", "Image 2", "Image 3"])
        draft.add(try ref("/y.png"))
        #expect(draft.names.last == "Image 4")
    }

    @Test("Removing a file leaves one space")
    func removing() throws {
        let files = ChatMessageFiles()
        let ref = try ref("/a.png", 1)
        #expect(files.removing(ref, from: "[Image 1] a [Image 1] b [Image 1].") == "a b .")
        #expect(files.removing(ref, from: "a [Image 2]") == "a [Image 2]")
    }

    @Test("A place never is inside a tag")
    func widened() throws {
        var draft = Draft()
        draft.add(try ref("/a.png"))
        draft.text = "a [Image 1] b"
        func widened(_ start: Int, _ length: Int) -> NSRange {
            draft.files.widened(NSRange(location: start, length: length), in: draft.text)
        }
        #expect(widened(2, 0) == NSRange(location: 2, length: 0))
        #expect(widened(5, 0) == NSRange(location: 11, length: 0))
        #expect(widened(11, 0) == NSRange(location: 11, length: 0))
        #expect(widened(0, 4) == NSRange(location: 0, length: 11))
        #expect(widened(0, 2) == NSRange(location: 0, length: 2))
    }

    @Test("A change moves the places after it, and a text gets the spaces it needs")
    func edits() {
        let edit = ChatTextEdit(from: "one two", to: "one and two")
        #expect(edit == ChatTextEdit(range: NSRange(location: 4, length: 0), length: 4))
        #expect(edit.moved(2, movesAtEdge: false) == 2 && edit.moved(5, movesAtEdge: false) == 9)
        #expect(edit.moved(4, movesAtEdge: false) == 4 && edit.moved(4, movesAtEdge: true) == 8)
        let gone = ChatTextEdit(from: "one two three", to: "one three")
        #expect(
            gone.moved(NSRange(location: 5, length: 1), movesAtEdge: false).length == 0)
        func spaced(_ draft: String, _ place: Int, _ endsWithSpace: Bool = true) -> String {
            ChatTextEdit.spaced(
                "[X]", replacing: NSRange(location: place, length: 0), in: draft,
                endsWithSpace: endsWithSpace)
        }
        #expect(spaced("", 0) == "[X] " && spaced("", 0, false) == "[X]")
        #expect(spaced("ab", 1) == " [X] " && spaced("a b", 2) == "[X] ")
        #expect(spaced("a b", 1) == " [X]" && spaced("a .", 2) == "[X]" && spaced("()", 1) == "[X]")
    }
}
