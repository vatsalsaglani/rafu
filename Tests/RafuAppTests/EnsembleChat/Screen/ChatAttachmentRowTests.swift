import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Chat messages with files: rows, composer and field")
@MainActor
struct ChatAttachmentRowTests {
    private let agents = ChatFixtures.agents
    private let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
    private let session = WorkspaceSession()

    // MARK: Rows

    @Test("After a restart, the record alone gives the words and the files")
    func recordOnly() throws {
        let files = try [("/a b/one.png", ChatAttachmentRef.Kind.image), ("/two.pdf", .file)].map {
            try #require(ChatAttachmentRef(path: $0.0, kind: $0.1))
        }
        func row(_ line: String) -> ChatRow.Content? {
            ChatRowMapper(events: ChatFixtures.events([.userMessage(text: line, attachments: [])]))
                .content().rows.first?.content
        }
        let line = ChatAttachmentLine.make(text: "Look at both", attachments: files)
        #expect(row(line) == .user(text: "Look at both", attachments: files))
        #expect(
            row(ChatAttachmentLine.make(text: "", attachments: files))
                == .user(text: "", attachments: files))
        #expect(row(line + " now") == .user(text: line + " now", attachments: []))
    }

    // MARK: Composer model

    private func send(_ model: ChatScreenModel, _ sender: ChatFixtureSender) {
        model.send(agents: agents, board: board, session: session, sender: sender)
    }

    @Test("Files go with the message, and a refusal keeps the text and the files")
    func model() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let conversations = ChatFixtureConversations([:])
        let sender = ChatFixtureSender()
        let model = ChatScreenModel(files: folder.files)
        model.updateConversations(agents: agents, board: board.id, provider: conversations)
        let text = try folder.file("notes.md")
        let adding = model.addFiles([text, folder.url])
        // Rafu still looks at the file, so nothing goes without it.
        #expect(!model.canSend(in: agents))
        send(model, sender)
        #expect(sender.sent.isEmpty)
        await adding.value
        await model.addPicture(ChatAttachmentTestFolder.picture()).value
        #expect(model.attachments.map(\.kind) == [.file, .image])
        #expect(folder.files.pathsInUse == Set(model.attachments.map(\.path)))

        sender.refusal = "No."
        send(model, sender)
        #expect(model.attachments.count == 2 && model.refusal == "No.")
        sender.refusal = nil
        // A message can have only files.
        #expect(model.canSend(in: agents))
        let files = model.attachments
        send(model, sender)
        #expect(sender.sent.map(\.text) == ["[File 1] [Image 1]"])
        #expect(model.attachments.isEmpty && model.attachmentNotice == nil)
        let pending = conversations.fixture(ChatFixtures.claude.id).pending
        #expect(pending.map(\.attachments) == [files])
        #expect(folder.files.pathsInUse.isEmpty)
    }

    @Test("A notice tells about a folder, and goes with the next change")
    func notice() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let model = ChatScreenModel(files: folder.files)
        let file = try folder.file("a.txt")
        await model.addFiles([folder.url, file]).value
        #expect(model.attachmentNotice == "Add files, not folders.")
        model.removeAttachment(try #require(model.attachments.first))
        #expect(model.attachments.isEmpty && model.attachmentNotice == nil)
        #expect(!model.canSend(in: agents))
        await model.addPicture(Data("no picture".utf8)).value
        #expect(model.attachmentNotice == "Rafu could not read the pasted image.")
    }

    @Test("Two pastes at one time do not go over the limit or add a file two times")
    func parallel() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let model = ChatScreenModel(files: folder.files)
        let urls = try (0..<8).map { try folder.file("\($0).txt") }
        let more = try (8..<13).map { try folder.file("\($0).txt") }
        let tasks = [model.addFiles(urls), model.addFiles(urls), model.addFiles(more)]
        for task in tasks { await task.value }
        #expect(model.attachments.count == 10 && model.addingCount == 0)
        #expect(Set(model.attachments.map(\.path)).count == 10)
        #expect(model.attachmentNotice?.contains("not added") == true)
        await model.addPicture(ChatAttachmentTestFolder.picture()).value
        #expect(model.attachments.count == 10)
        #expect(
            model.attachmentNotice == "1 file is not added. One message can have 10 files.")
    }

    @Test("A line that is too long turns Send off and tells why")
    func sizeProblem() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let model = ChatScreenModel(files: folder.files)
        model.draft = String(repeating: "x", count: 4_096)
        #expect(model.sizeProblem(in: agents) == nil)
        await model.addFiles([try folder.file("a.txt")]).value
        let problem = try #require(model.sizeProblem(in: agents))
        #expect(problem.hasPrefix("The message and its file path are 4,"))
        #expect(problem.hasSuffix(" of 4,096 bytes. Remove a file or make the text shorter."))
        #expect(!model.canSend(in: agents))
        model.draft = "x [File 1]"
        #expect(model.canSend(in: agents) && model.attachments.count == 1)
        model.draft += String(repeating: "x", count: 100_000)
        #expect(!model.canSend(in: agents))
    }

    @Test("A message that was not sent comes back below the new text")
    func putBack() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let model = ChatScreenModel(files: folder.files)
        let file = try folder.file("a.txt")
        let gone = try #require(ChatAttachmentRef(path: "/no such folder/b.txt", kind: .file))
        let ref = try #require(ChatAttachmentRef(path: file.path, kind: .file, byteCount: 1))
        await model.putBack("First\nline", attachments: [ref, gone]).value
        #expect(model.draft == "First\nline [File 1] ")
        #expect(model.attachments == [ref.numbered(1)])
        #expect(model.attachmentNotice == "Rafu cannot find or read “b.txt”.")
        await model.putBack("Second", attachments: []).value
        #expect(model.draft == "First\nline [File 1] \nSecond")
    }

    @Test("Put back moves the message out of the conversation, unless its files do not fit")
    func takeBack() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let agent = try #require(agents.first)
        func message(_ text: String, files: [URL], state: ChatPendingMessage.State) throws
            -> ChatPendingMessage
        {
            let refs = try files.enumerated().map {
                try #require(
                    ChatAttachmentRef(
                        path: $0.element.path, kind: .file, byteCount: 1, number: $0.offset + 1))
            }
            return ChatPendingMessage(
                text: ChatAttachmentLine.make(text: text, attachments: refs), displayText: text,
                attachments: refs, author: .user, sentAt: ChatFixtures.time(1), state: state)
        }
        let lost = try message("Lost [File 1]", files: [folder.file("a.txt")], state: .unconfirmed)
        let refused = try message("Refused", files: [], state: .notSent("No."))
        let waiting = try message("Waits", files: [], state: .waiting)
        let conversation = ChatFixtureConversation(pending: [lost, refused, waiting])
        let model = ChatScreenModel(files: folder.files)
        model.updateConversations(
            agents: agents, board: board.id,
            provider: ChatFixtureConversations([agent.cardID: conversation]))
        func row(_ message: ChatPendingMessage) throws -> ChatRow {
            try #require(
                ChatRowMapper(events: [], pending: conversation.pending).content().rows
                    .first { $0.id == .pending(message.id) })
        }

        await model.takeBack(try row(lost), of: agent.id).value
        #expect(conversation.pending == [refused, waiting])
        #expect(model.draft == "Lost [File 1]" && model.attachments == lost.attachments)
        await model.takeBack(try row(refused), of: agent.id).value
        #expect(conversation.pending == [waiting] && model.draft == "Lost [File 1]\nRefused")
        // The agent can still take this one.
        await model.takeBack(try row(waiting), of: agent.id).value
        #expect(conversation.pending == [waiting] && model.draft == "Lost [File 1]\nRefused")

        let many = try message(
            "Many", files: (0..<10).map { try folder.file("\($0).txt") }, state: .unconfirmed)
        conversation.addPending(many)
        await model.takeBack(try row(many), of: agent.id).value
        #expect(conversation.pending == [waiting, many])
        #expect(model.attachmentNotice?.contains("not added") == true)
    }

    // MARK: Field

    private func hosted(_ model: ChatScreenModel) throws -> (NSWindow, ChatMessageTextField) {
        let composer = ChatComposer(
            agents: agents, model: model, board: board, session: session, sender: nil)
        let view = NSHostingView(rootView: VStack { composer })
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 300)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> ChatMessageTextField? {
            (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
        }
        return (window, try #require(find(view)))
    }

    @Test("Paste in the field adds files and pictures, and leaves text to the field")
    func paste() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let model = ChatScreenModel(files: folder.files)
        model.draft = "ab"
        let (window, field) = try hosted(model)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? ChatMessageEditor)
        let item = NSMenuItem(
            title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")

        editor.pastePasteboard = ChatAttachmentTestFolder.pasteboard {
            $0.setData(ChatAttachmentTestFolder.picture(), forType: .png)
        }
        // The menu item and Command-V both need this.
        #expect(editor.validateUserInterfaceItem(item))
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.paste(nil)
        #expect(await waitUntil { model.attachments.count == 1 })
        editor.pastePasteboard.releaseGlobally()

        let file = try folder.file("notes.md")
        editor.pastePasteboard = ChatAttachmentTestFolder.pasteboard {
            $0.writeObjects([file as NSURL])
        }
        #expect(editor.tryToPerform(#selector(NSText.paste(_:)), with: nil))
        #expect(await waitUntil { model.attachments.count == 2 })
        #expect(model.draft == "a [Image 1] [File 1] b" && editor.string == model.draft)
        editor.pastePasteboard.releaseGlobally()
    }

    @Test("The field types, sends its text to the model, and shows a text of the model")
    func typing() async throws {
        let model = ChatScreenModel()
        model.draft = "ab"
        let (window, field) = try hosted(model)
        #expect(field.stringValue == "ab")
        #expect(field.accessibilityLabel() == "Message")
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? ChatMessageEditor)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.draft == "aXb")
        #expect(!editor.isAutomaticQuoteSubstitutionEnabled)
        #expect(!editor.isAutomaticDashSubstitutionEnabled)
        // A name of the list goes in the text, as the click on a row does it.
        model.draft = "@co"
        model.accept(ChatFixtures.codex)
        #expect(await waitUntil { editor.string == "@codex " })
        #expect(editor.selectedRange() == NSRange(location: 7, length: 0))
        editor.insertText("go", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.draft == "@codex go")
        model.draft = ""
        #expect(await waitUntil { editor.string.isEmpty })
    }

    @Test("The keys of the name list, and Return")
    func keys() async throws {
        let model = ChatScreenModel()
        let (window, field) = try hosted(model)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? ChatMessageEditor)
        let none = NSRange(location: NSNotFound, length: 0)
        editor.insertText("@c", replacementRange: none)
        #expect(model.suggestions(in: agents) == [ChatFixtures.claude, ChatFixtures.codex])
        // The field knows the list after the view has it.
        #expect(
            await waitUntil {
                editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
                return !model.draft.hasSuffix("@c")
            })
        #expect(model.draft == "\(ChatFixtures.claude.mention) ")
        // With no list, Return sends. There is no sender, so the text stays.
        model.draft = "Go"
        #expect(await waitUntil { editor.string == "Go" })
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(await waitUntil { model.refusal != nil })
        #expect(editor.string == "Go")
    }

    @Test("The field tells when it gets and loses the keyboard, also with no new text")
    func focus() throws {
        var changes: [Bool] = []
        let handle = ChatMessageFieldHandle()
        let view = NSHostingView(
            rootView: ChatMessageField(
                text: .constant("ab"), prompt: "", handle: handle, press: { _ in false },
                take: { _ in false }, focusChanged: { changes.append($0) }, dropChanged: { _ in }))
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 40)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let field = try #require(handle.field)
        #expect(window.makeFirstResponder(field))
        #expect(changes == [true])
        #expect(window.makeFirstResponder(nil))
        #expect(changes == [true, false])
    }

    @Test("The field grows to eight lines")
    func height() {
        func height(_ text: String) -> CGFloat { ChatMessageField.height(of: text, width: 300) }
        #expect(height("") == height("a"))
        #expect(height("a\n") == height("a\nb"))
        #expect(height("a\nb") > height("a"))
        #expect(height(String(repeating: "word ", count: 40)) > height("a\nb"))
        let most = height(Array(repeating: "a", count: 8).joined(separator: "\n"))
        #expect(height(String(repeating: "word ", count: 9_000)) == most)
        #expect(height(String(repeating: "\n", count: 20)) == most)
    }
}
