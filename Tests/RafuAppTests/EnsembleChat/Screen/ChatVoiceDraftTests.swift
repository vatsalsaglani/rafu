import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Voice in the message field")
@MainActor
struct ChatVoiceDraftTests {
    private typealias Facts = ChatVoiceDraft.Facts
    private let model = ChatScreenModel()
    private let agents = ChatFixtures.agents
    private let claude = ChatFixtures.claude.id
    private let codex = ChatFixtures.codex.id

    private func write(
        _ text: String, to card: CanvasCardID? = nil, choices: [CanvasCardID] = [],
        mode: VoiceChatDraftRequest.Mode = .replace, position: Int = 1, turn: Int = 1,
        now: Date = Date()
    ) -> ChatVoiceDraft.Place {
        model.write(
            .init(
                text: text, mode: mode, position: position,
                card: choices.isEmpty ? card ?? claude : nil, choices: choices, turn: turn,
                isVisible: true, now: now))
    }

    private func sendGuard(_ turn: Int, isVisible: Bool = true) -> ChatScreenModel.VoiceSendGuard {
        model.voiceSendGuard(turn: turn, isVisible: isVisible, agents: agents)
    }

    @Test("The place of a message")
    func places() {
        func place(
            _ facts: Facts, _ mode: VoiceChatDraftRequest.Mode = .replace, _ position: Int = 1
        ) -> ChatVoiceDraft.Place {
            ChatVoiceDraft.place(facts, mode: mode, position: position)
        }
        #expect(place(.init()) == .field)
        #expect(place(.init(isEmpty: false)) == .held)
        #expect(place(.init(sinceTyped: 2)) == .held)
        #expect(place(.init(sinceTyped: 6)) == .field)
        #expect(place(.init(isComposing: true)) == .held)
        #expect(place(.init(isEmpty: false, isWritten: true)) == .field)
        #expect(place(.init(isEmpty: false, isEdited: true)) == .edited)
        #expect(place(.init(isEmpty: false, isEdited: true), .append) == .held)
        #expect(place(.init(isEmpty: false, isWritten: true), .replace, 2) == .next)
        #expect(
            place(.init(isEmpty: false, isWritten: true, isForOtherAgentInTurn: true)) == .next)
        #expect(place(.init(isEmpty: false, waitingCount: 3)) == .full)
        #expect(
            place(.init(isEmpty: false, isWritten: true, waitingCount: 3), .replace, 2) == .full)
        #expect(
            place(
                .init(isEmpty: false, isWritten: true, waitingCount: 3, replacesWaiting: true),
                .replace, 2) == .next)
    }

    @Test("A write names its agent, and Undo puts the old text and agent back")
    func writeAndUndo() {
        #expect(write("Fix the parser test.", to: codex) == .field)
        #expect(model.draft == "Fix the parser test.")
        #expect(model.route(in: agents) == .direct(ChatFixtures.codex))
        #expect(model.openAgent(in: agents)?.id == claude)
        #expect(model.isVoiceDraft)
        #expect(write("Fix it.", to: claude, turn: 2) == .field)
        #expect(model.route(in: agents).target?.id == claude)
        model.undoVoice()
        #expect(model.draft == "Fix the parser test.")
        #expect(model.route(in: agents).target?.id == codex)
        #expect(model.isVoiceDraft)
    }

    @Test("Text of the user never changes: the message waits, and goes below on request")
    func userText() throws {
        model.draft = "also check the lint job"
        #expect(write("Update the changelog.", to: codex) == .held)
        #expect(model.draft == "also check the lint job")
        #expect(model.clearVoice() == 1)
        #expect(model.clearVoice() == nil)
        #expect(write("Update the changelog.", to: codex) == .held)
        model.take(try #require(model.voice.waiting.first))
        #expect(model.draft == "also check the lint job\nUpdate the changelog.")
        #expect(model.voice.waiting.isEmpty)
        #expect(
            model.voice.taken.map { (model.draft as NSString).substring(with: $0) }
                == "Update the changelog.")
        // It has text of the user, so only the user sends it.
        #expect(sendGuard(9) == .changed)
        model.undoVoice()
        #expect(model.draft == "also check the lint job")
    }

    @Test("A fast typist keeps the empty field for 5 seconds")
    func typing() {
        let now = Date()
        model.noteTyped(now: now)
        #expect(write("Go", now: now.addingTimeInterval(2)) == .held)
        #expect(write("Go", now: now.addingTimeInterval(6)) == .field)
    }

    @Test("A changed message is not replaced, and a fourth message does not wait")
    func edited() {
        #expect(write("Fix it.") == .field)
        model.draft += " Now"
        #expect(!model.isVoiceDraft)
        #expect(write("Fix all.") == .edited)
        #expect(write("Fix all.", mode: .append) == .held)
        #expect(write("Two", mode: .append) == .held)
        #expect(write("Three", mode: .append) == .held)
        #expect(write("Four", mode: .append) == .full)
        #expect(model.draft == "Fix it. Now")
    }

    @Test("Append adds to Rafu's message")
    func append() {
        #expect(write("Fix it.") == .field)
        #expect(write("Then test.", mode: .append) == .field)
        #expect(model.draft == "Fix it. Then test.")
    }

    @Test("Two names that fit: Send is off until the user chooses")
    func choice() {
        #expect(write("Rebase.", choices: [claude, codex]) == .field)
        #expect(model.route(in: agents) == .ambiguous([ChatFixtures.claude, ChatFixtures.codex]))
        #expect(!model.canSend(in: agents))
        #expect(sendGuard(2) == .changed)
        model.choose(codex)
        #expect(model.route(in: agents).target?.id == codex)
        #expect(sendGuard(2) == .ready)
    }

    @Test("A spoken send needs a later turn, the same text, the same agent and a field that shows")
    func guards() {
        #expect(sendGuard(1) == .nothing)
        #expect(write("Fix it.", to: codex, turn: 4) == .field)
        #expect(sendGuard(4) == .notHeard)
        #expect(sendGuard(5) == .ready)
        #expect(sendGuard(5, isVisible: false) == .notShown)
        model.address(claude)
        #expect(sendGuard(5) == .ready)
        // The agent is gone.
        #expect(
            model.voiceSendGuard(turn: 5, isVisible: true, agents: [ChatFixtures.codex])
                == .changed)
        model.draft += "!"
        #expect(sendGuard(5) == .changed)
        model.draft = "My text"
        #expect(sendGuard(5) == .changed)
        model.draft = ""
        #expect(sendGuard(5) == .nothing)
    }

    @Test("A message that no window showed needs one more turn")
    func hidden() {
        _ = model.write(
            .init(
                text: "Go", mode: .replace, position: 1, card: claude, turn: 1, isVisible: false))
        #expect(sendGuard(2) == .notHeard)
        #expect(sendGuard(2) == .notHeard)
        #expect(sendGuard(3) == .ready)
    }

    @Test("An @name in Rafu's text does not change the agent")
    func names() {
        #expect(
            ChatVoiceDraft.plain("Ask @codex, not me@codex or @nobody", agents: agents)
                == "Ask codex, not me@codex or @nobody")
    }

    // MARK: The field

    @Test("In a field with the keyboard a write is one undo step; a key ends the mark")
    func field() async throws {
        let composer = ChatComposer(
            agents: agents, model: model,
            board: CanvasBoardState(document: CanvasDocument(title: "Voice")),
            session: WorkspaceSession(), sender: nil)
        let view = NSHostingView(rootView: VStack { composer })
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 300)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> ChatMessageTextField? {
            (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
        }
        let field = try #require(find(view))
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.editor)
        let undo = try #require(editor.undoManager)
        #expect(write("First.") == .field)
        // An undo group is open until the end of the event.
        #expect(await waitUntil { undo.groupingLevel == 0 })
        #expect(write("Second.", turn: 2) == .field)
        #expect(await waitUntil { undo.groupingLevel == 0 })
        #expect(editor.string == "Second.")
        undo.undo()
        #expect(editor.string == "First.")
        #expect(model.draft == "First.")
        undo.undo()
        #expect(editor.string.isEmpty)

        // The user's keys.
        editor.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.userTypedAt != nil)
        #expect(write("Third.", turn: 3) == .held)

        // An input method composes: the text stays, and the message waits.
        editor.setMarkedText(
            "に", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.isComposing)
        #expect(write("Fourth.", mode: .append, turn: 3) == .held)
        #expect(editor.string == "xに")
    }

    // MARK: The time to stop

    private func held(_ end: () -> Void) async -> ChatVoiceDraft.HoldEnd {
        async let result = model.holdVoiceSend { _ in try await Task.sleep(for: .seconds(600)) }
        while model.voice.hold == nil { await Task.yield() }
        #expect(model.voice.note == ChatVoiceDraft.sendNote)
        end()
        return await result
    }

    @Test("Escape, a key, an edit, Return and the end of the session stop a send that waits")
    func hold() async {
        _ = write("Fix it.")
        var isUsed = false
        let escape = await held { isUsed = model.stopVoiceSend(isEscape: true, isReturn: false) }
        #expect(escape == .stopped)
        #expect(isUsed)
        #expect(model.voice.note == "Not sent. The message waits.")
        // Another key does its own work too.
        let key = await held { isUsed = model.stopVoiceSend(isEscape: false, isReturn: false) }
        #expect(key == .stopped)
        #expect(!isUsed)
        let edit = await held { model.draft += "." }
        #expect(edit == .changed)
        #expect(model.voice.note == "Not sent. You changed the text.")
        let ended = await held { model.endVoiceHold(.ended) }
        #expect(ended == .ended)
        #expect(!model.stopVoiceSend(isEscape: true, isReturn: false))
        let done = await model.holdVoiceSend { _ in }
        #expect(done == .done)
        #expect(model.voice.hold == nil)
        #expect(model.voice.note == nil)
    }

    @Test("Return during the wait sends at once, and the next message comes into the field")
    func returnKey() async {
        let sender = ChatFixtureSender()
        let board = CanvasBoardState(document: CanvasDocument(title: "Voice"))
        model.voiceTurn = { 7 }
        _ = write("One.", to: claude)
        #expect(write("Two.", to: codex, position: 2) == .next)
        let end = await held {
            model.send(agents: agents, board: board, session: WorkspaceSession(), sender: sender)
        }
        #expect(end == .sentByHand)
        #expect(sender.sent.map(\.text) == ["One."])
        #expect(model.draft == "Two.")
        #expect(model.route(in: agents).target?.id == codex)
        #expect(model.isVoiceDraft)
        #expect(model.voice.waiting.isEmpty)
    }

    @Test("The words of the voice reach 4.5:1 on the box and on its rows, in each theme")
    func contrast() {
        for choice in RafuThemeChoice.allCases where choice != .system {
            let ui = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark).ui
            let box = ChatTone(hex: ui.elevatedBackground)
            let rows =
                [box, box.mixed(with: ChatTone(hex: ui.warning ?? ui.accent), 0.09)]
                + ChatFixtures.agents.map {
                    let hex = ChatAgentTint.hex(for: $0.cli, ui: ui, isDark: true)
                    return box.mixed(with: ChatTone(hex: hex), 0.07)
                }
            for row in rows {
                let ratio = ChatTone(hex: ui.textPrimary).contrast(with: row)
                #expect(ratio >= 4.5, "\(choice): \(ratio):1")
            }
            for text in [ui.textSecondary, ui.textMuted ?? ui.textSecondary] {
                let ratio = ChatTone(hex: text).contrast(with: box)
                #expect(ratio >= 4.5, "\(choice), in the box: \(ratio):1")
            }
        }
    }
}
