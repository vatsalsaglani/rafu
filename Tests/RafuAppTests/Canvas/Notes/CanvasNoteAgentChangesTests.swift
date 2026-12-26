import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Agent changes in notes")
@MainActor
struct CanvasNoteAgentChangesTests {
    // MARK: Diff

    @Test("The diff counts changed, new and removed lines")
    func diff() {
        let old = "1. a\n2. holds\n\n- [ ] Show\n"
        let new = "1. a\n2. holds (30 s)\n\n- [x] Show\n- [ ] Say\n"
        let diff = CanvasNoteDiff(from: old, to: new)
        #expect(diff.sentence == "2 lines change, 1 line is new.")
        #expect(diff.deed == "changed 3 lines")
        #expect(
            diff.lines.map { ($0.isAdded ? "+" : "-") + $0.text } == [
                "-2. holds", "+2. holds (30 s)", "-- [ ] Show", "+- [x] Show", "+- [ ] Say",
            ])
        #expect(diff.freshLines == IndexSet([1, 3, 4]))
        #expect(CanvasNoteDiff(from: old, to: old).isEmpty)
        #expect(CanvasNoteDiff(from: "a\n", to: "a\nb\n").deed == "added 1 line")
        #expect(CanvasNoteDiff(from: "a", to: "a\nb\n").deed == "added 1 line")
        #expect(CanvasNoteDiff(from: "a", to: "a\nb\n").freshLines == IndexSet(integer: 1))
        #expect(CanvasNoteDiff(from: "a\nb\n", to: "a\n").deed == "removed 1 line")
    }

    @Test("The replacement of a diff always makes the new text")
    func diffIsExact() {
        var seed: UInt64 = 11
        func random(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(limit))
        }
        let pieces = ["a", "b\n", "\r\n", "\n", "é\n", "🧵 x\n", "- [ ] t\n", ""]
        func text() -> String { (0..<random(12)).map { _ in pieces[random(8)] }.joined() }
        for _ in 0..<500 {
            let (old, new) = (text(), text())
            let diff = CanvasNoteDiff(from: old, to: new)
            let made = (old as NSString).replacingCharacters(
                in: diff.range, with: diff.replacement)
            #expect(Array(made.utf16) == Array(new.utf16))
        }
    }

    // MARK: Writing

    private let claude = CanvasNoteAgent(name: "Claude", cli: .claudeCode)

    private func editing(_ source: String) -> (CanvasNoteBuffer, NSWindow) {
        let buffer = CanvasNoteBuffer(snapshot: source)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = buffer.scrollView
        window.makeFirstResponder(buffer.textView)
        buffer.model.beginEditing()
        buffer.setKeyHandling(false)
        return (buffer, window)
    }

    @Test("An addition is one Undo step, also between two letters of the user")
    func oneStep() async {
        let (buffer, window) = editing("one\n")
        let view = buffer.textView
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText("A", replacementRange: NSRange(location: NSNotFound, length: 0))
        await buffer.undoStepEnds()
        #expect(buffer.agentChanges.write("oneA\ntwo\n", by: claude))
        #expect(view.selectedRange() == NSRange(location: 4, length: 0))
        #expect(buffer.agentChanges.mark?.diff.deed == "added 1 line")
        #expect(buffer.agentChanges.freshLines == IndexSet(integer: 1))
        buffer.undo()
        #expect(buffer.markdown == "oneA\n")
        #expect(buffer.agentChanges.mark == nil)
        buffer.undo()
        #expect(buffer.markdown == "one\n")
        withExtendedLifetime(window) {}
    }

    @Test("A change in the same turn of the run loop as a key does not stop the app")
    func sameTurn() {
        let (buffer, window) = editing("one\n")
        let view = buffer.textView
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText("A", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(buffer.agentChanges.write("oneA\ntwo\n", by: claude))
        // AppKit ends its own undo group here.
        RunLoop.main.run(until: Date())
        buffer.undo()
        #expect(buffer.markdown == "one\n")
        buffer.redo()
        #expect(buffer.markdown == "oneA\ntwo\n")
        withExtendedLifetime(window) {}
    }

    @Test("Undo and Redo reach the save path and the styles")
    func undoIsSaved() {
        let (buffer, window) = editing("# one\n")
        var saves = 0
        buffer.edited = { saves += 1 }
        buffer.replace(NSRange(location: 0, length: 2), with: "")
        #expect(saves == 1)
        buffer.undo()
        #expect(saves == 2)
        #expect(buffer.markdown == "# one\n")
        buffer.redo()
        #expect(saves == 3)
        withExtendedLifetime(window) {}
    }

    @Test("Text that the user types after the agent has a step of its own, and stays")
    func typingAfter() {
        let (buffer, window) = editing("one\n")
        let view = buffer.textView
        view.setSelectedRange(NSRange(location: 3, length: 0))
        #expect(buffer.agentChanges.write("one\ntwo\n", by: claude))
        view.insertText("B", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(buffer.markdown == "oneB\ntwo\n")
        // The button would take back the letter of the user.
        #expect(buffer.agentChanges.mark?.canUndo == false)
        buffer.agentChanges.undoMark()
        #expect(buffer.markdown == "oneB\ntwo\n")
        buffer.undo()
        #expect(buffer.markdown == "one\ntwo\n")
        withExtendedLifetime(window) {}
    }

    @Test("The caret stays at its words when lines come above it")
    func caret() {
        let (buffer, window) = editing("a\nword\n")
        buffer.textView.setSelectedRange(NSRange(location: 4, length: 2))
        #expect(buffer.agentChanges.write("new\na\nword\n", by: claude))
        let text = buffer.markdown as NSString
        #expect(text.substring(with: buffer.textView.selectedRange()) == "rd")
        // At the end the user goes on in the same place.
        buffer.textView.setSelectedRange(NSRange(location: text.length, length: 0))
        #expect(buffer.agentChanges.write(buffer.markdown + "end\n", by: claude))
        #expect(buffer.textView.selectedRange().location == text.length)
        withExtendedLifetime(window) {}
    }

    @Test("Apply uses the text of the agent, Keep mine keeps the text of the user")
    func proposal() async {
        let (buffer, window) = editing("one\ntwo\n")
        var answers: [CanvasNoteAgentChanges.Answer] = []
        let changes = buffer.agentChanges
        func ask(_ text: String, _ name: String = "Claude") -> Bool {
            changes.hold(
                .init(agent: CanvasNoteAgent(name: name), text: text) { answers.append($0) })
        }
        #expect(ask("one\n2\n"))
        #expect(changes.diff?.sentence == "1 line changes.")
        #expect(buffer.markdown == "one\ntwo\n")
        // The diff is about the text of now.
        buffer.replace(NSRange(location: 0, length: 3), with: "ONE")
        #expect(changes.diff?.sentence == "2 lines change.")
        changes.keepMine()
        #expect(answers == [.kept])
        #expect(buffer.markdown == "ONE\ntwo\n")
        #expect(changes.waiting.isEmpty && changes.diff == nil)

        #expect(ask("new\n"))
        // The click comes in a later turn of the run loop than the last edit.
        await buffer.undoStepEnds()
        changes.apply()
        #expect(answers == [.kept, .applied])
        #expect(buffer.markdown == "new\n")
        buffer.undo()
        #expect(buffer.markdown == "ONE\ntwo\n")

        // A newer text of one agent takes the place of its older one.
        #expect(ask("w\n", "0"))
        for index in 0..<CanvasNoteAgentChanges.maximumWaiting {
            #expect(ask("x\n", "\(index)"))
        }
        #expect(answers == [.kept, .applied, .dropped])
        #expect(!ask("x\n", "one more"))
        changes.closeAll()
        #expect(answers.count == 3 + CanvasNoteAgentChanges.maximumWaiting)
        withExtendedLifetime(window) {}
    }

    // MARK: note_write

    private func note(_ fixture: CanvasAgentFixture) throws -> CanvasNoteBuffer {
        try #require(
            fixture.session.canvasResources[fixture.board.id]?.note(for: fixture.cards[1]))
    }

    @Test("note_write replaces at once while the user does not edit, and shows it")
    func replaceAtOnce() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let id = fixture.cards[1].id.rawValue.uuidString
        let answer = try await fixture.call(
            "note_write", ["node_id": id, "mode": "replace", "text": "# New\n"])
        #expect(answer.error == nil)
        #expect(answer.toolResult?.status == .ok)
        let buffer = try note(fixture)
        #expect(buffer.markdown == "# New\n")
        #expect(buffer.agentChanges.mark?.agent.name == "Claude")
        #expect(buffer.agentChanges.mark?.canUndo == true)
        buffer.agentChanges.undoMark()
        #expect(buffer.markdown == "# Plan\n## Tasks\n")
    }

    @Test(
        "While the user edits, a replacement waits in the note and the agent gets a clear answer",
        arguments: [true, false])
    func replaceWaits(isApplied: Bool) async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let id = fixture.cards[1].id.rawValue.uuidString
        let buffer = try note(fixture)
        buffer.model.beginEditing()
        buffer.setKeyHandling(false)
        async let call = fixture.call(
            "note_write", ["node_id": id, "mode": "replace", "text": "# New\n"])
        #expect(await waitUntil { !buffer.agentChanges.waiting.isEmpty })
        #expect(buffer.markdown == "# Plan\n## Tasks\n")
        if isApplied { buffer.agentChanges.apply() } else { buffer.agentChanges.keepMine() }
        let answer = try await call
        if isApplied {
            #expect(answer.toolResult?.status == .ok)
            #expect(buffer.markdown == "# New\n")
        } else {
            #expect(answer.error == CanvasAgentActions.noteKeptMessage)
            #expect(buffer.markdown == "# Plan\n## Tasks\n")
        }
        let read = try await fixture.call("note_read", ["node_id": id])
        #expect(read.toolResult?.text == buffer.markdown)
    }

    @Test("A late answer comes through action_status")
    func lateAnswer() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let id = fixture.cards[1].id.rawValue.uuidString
        let buffer = try note(fixture)
        buffer.model.beginEditing()
        buffer.setKeyHandling(false)
        let answer = try await fixture.call(
            "note_write", ["node_id": id, "mode": "replace", "text": "# New\n"])
        #expect(answer.toolResult?.status == .pendingApproval)
        let request = try #require(answer.toolResult?.requestID)
        let early = try await fixture.call("action_status", ["request_id": request])
        #expect(early.toolResult?.status == .pendingApproval)
        #expect(early.toolResult?.requestID == request)
        buffer.agentChanges.apply()
        let late = try await fixture.call("action_status", ["request_id": request])
        #expect(late.toolResult?.status == .ok)
        #expect(buffer.markdown == "# New\n")
    }

    @Test("While an input method composes, note_write changes nothing and says so")
    func markedText() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let id = fixture.cards[1].id.rawValue.uuidString
        let buffer = try note(fixture)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = buffer.scrollView
        window.makeFirstResponder(buffer.textView)
        buffer.textView.setMarkedText(
            "ni", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: 0, length: 0))
        let text = buffer.markdown
        let answer = try await fixture.call(
            "note_write", ["node_id": id, "mode": "append", "text": "x"])
        #expect(answer.error == CanvasAgentActions.noteBusyMessage)
        #expect(buffer.markdown == text)
        #expect(buffer.textView.hasMarkedText())
        withExtendedLifetime(window) {}
    }
}
