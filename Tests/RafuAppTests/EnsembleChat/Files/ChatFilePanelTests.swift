import AppKit
import RafuCore
import Testing

@testable import RafuApp

@Suite("The tab for an opened file, in the real panel", .serialized)
@MainActor
struct ChatFilePanelTests {
    private func find<V: NSView>(_ type: V.Type, in view: NSView) -> V? {
        (view as? V) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    private func stage(_ files: [String: String]) async throws -> (
        stage: WhatsNewChatStills.Stage, root: URL
    ) {
        var root = URL(filePath: "/")
        let stage = try await WhatsNewChatStills.Stage(
            RafuThemeCatalog.resolved(identifier: "indigo", systemScheme: .dark),
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                )
            ],
            events: { folder in
                root = folder
                for (name, text) in files {
                    try Data(text.utf8).write(to: folder.appending(path: name))
                }
                return [.agentReply(text: "Done.")]
            })
        try stage.mount(CGSize(width: 1_000, height: 600))
        return (stage, root)
    }

    private func text(_ range: ClosedRange<Int>) -> String {
        range.map { "let value\($0) = \($0)\n" }.joined()
    }

    @Test(
        "A click opens the file at its line, a change of the agent keeps the place, and Back returns"
    )
    func opens() async throws {
        let (stage, root) = try await stage([
            "a.swift": text(1...400), "b.txt": "second",
        ])
        defer { stage.close() }
        let actions = ChatReplyActions()
        func click(_ text: String) async throws {
            let link = try #require(URL(string: text).flatMap { ChatFileLink($0) })
            await actions.previewFile(
                link, in: stage.fixture.session, panel: stage.panel, sessionID: "s",
                showsInFinder: false
            ).value
        }
        func shown(_ words: String) async throws -> ChatFileTextScrollView {
            var found: ChatFileTextScrollView?
            try await until(words) {
                stage.view.layoutSubtreeIfNeeded()
                found = self.find(ChatFileTextScrollView.self, in: stage.view)
                return found?.textView.string.contains(words) == true
            }
            return try #require(found)
        }
        try await click("a.swift:200")
        #expect(stage.panel.item == .file && stage.panel.files.current?.sessionID == "s")
        let view = try await shown("value400")
        try await until("the line") {
            stage.view.layoutSubtreeIfNeeded()
            return view.visibleLines?.best == 200
        }
        let top = try #require(view.visibleLines?.top)

        // The agent writes the file again, with two lines more at its start.
        try Data(("// one\n// two\n" + text(1...400)).utf8).write(
            to: root.appending(path: "a.swift"), options: .atomic)
        let same = try await shown("// two")
        #expect(same === view && same.visibleLines?.top == top + 2)

        try await click("b.txt")
        _ = try await shown("second")
        #expect(actions.notice == nil && stage.panel.files.files.count == 2)
        stage.panel.stepFile(-1)
        let back = try await shown("value400")
        try await until("the last place") {
            stage.view.layoutSubtreeIfNeeded()
            return back.visibleLines?.top == top + 2
        }
        #expect(back.mark == nil)
    }

    @Test("The text that is not saved in the editor shows, and the disk does not")
    func buffer() async throws {
        let (stage, root) = try await stage(["a.txt": "on the disk"])
        defer { stage.close() }
        let session = stage.fixture.session
        session.openFile(atRelativePath: "a.txt")
        let document = try #require(session.openDocuments.first)
        document.pendingDirtyText = "not saved"
        document.isDirty = true
        stage.panel.openFile(
            try #require(
                ChatOpenFile(path: root.appending(path: "a.txt").path(percentEncoded: false))))
        func shows(_ text: String) async throws {
            try await until(text) {
                stage.view.layoutSubtreeIfNeeded()
                return self.find(ChatFileTextScrollView.self, in: stage.view)?.textView.string
                    == text
            }
        }
        try await shows("not saved")
        document.pendingDirtyText = "not saved, and more"
        document.recordEditDelta(
            editedRange: NSRange(location: 9, length: 10), changeInLength: 10)
        try await shows("not saved, and more")
    }

    @Test("To close the tab lets go of the text")
    func closes() async throws {
        let (stage, root) = try await stage(["a.txt": "some words"])
        defer { stage.close() }
        stage.panel.openFile(
            try #require(
                ChatOpenFile(path: root.appending(path: "a.txt").path(percentEncoded: false))))
        weak var text: NSTextStorage?
        try await until("the text") {
            stage.view.layoutSubtreeIfNeeded()
            text = self.find(ChatFileTextScrollView.self, in: stage.view)?.textView.textStorage
            return text?.string == "some words"
        }
        stage.panel.closeTabs([.file], in: [.links, .file])
        try await until("no text") {
            stage.view.layoutSubtreeIfNeeded()
            return text == nil || text?.length == 0
        }
        #expect(find(ChatFileTextScrollView.self, in: stage.view) == nil)
        #expect(stage.panel.files.files.isEmpty)
    }
}
