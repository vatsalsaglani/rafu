import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("The voice in the field of a mounted board", .serialized)
@MainActor
struct ChatVoiceFieldTests {
    private func board(_ rig: VoiceFieldRig) -> MountedFieldBoard {
        MountedFieldBoard(
            .init(showsMessageField: true),
            [
                .init(
                    name: "Claude Code", cli: .claudeCode, status: .done,
                    rect: .init(x: 20, y: 40, width: 360, height: 180)),
                .init(
                    name: "Codex", cli: .codex, status: .done,
                    rect: .init(x: 420, y: 40, width: 360, height: 180)),
            ], size: CGSize(width: 900, height: 600), voice: rig.voice)
    }

    @Test("VoiceOver presses the orb, and the mark, the slip and the question have names")
    func controls() async throws {
        let rig = VoiceFieldRig()
        let mounted = board(rig)
        defer { mounted.close() }
        mounted.board.setAgentControlMode(.ask)
        await mounted.rest()
        await mounted.listen()
        #expect(mounted.pressControl("Talk to Rafu"))
        try await until("open") { rig.voice.blobState == .listeningLatched }
        #expect(rig.voice.isFor(mounted.board))
        let agents = mounted.directory.entries
        for (text, agent, position) in [("One", agents[0], 1), ("Two", agents[1], 2)] {
            _ = mounted.model.write(
                .init(
                    text: text, mode: .replace, position: position, card: agent.id, turn: 1,
                    isVisible: true))
        }
        let request = VoiceConfirmRequest(appTool: "test", title: "Start Codex?", summary: ["One"])
        async let answer = rig.voice.confirm(request)
        try await until("question") { rig.voice.pendingConfirm != nil }
        await mounted.rest()
        let words = mounted.words()
        for name in [
            "Rafu voice: Confirm", "Undo the text of Rafu", "Remove the message of Rafu",
            "Allow Once", "Question from Rafu",
        ] {
            #expect(words.contains(name), "\(name)")
        }
        #expect(mounted.pressControl("Remove the message of Rafu"))
        #expect(mounted.model.voice.waiting.isEmpty)
        #expect(mounted.pressControl("Allow Once"))
        #expect(await answer == .allowOnce)
        #expect(mounted.pressControl("Undo the text of Rafu"))
        #expect(mounted.model.draft.isEmpty)
        await rig.voice.close()
    }

    @Test("With Agent control Off the orb does nothing")
    func off() async {
        let rig = VoiceFieldRig()
        let mounted = board(rig)
        defer { mounted.close() }
        mounted.board.setAgentControlMode(.off)
        await mounted.rest()
        await mounted.listen()
        _ = mounted.pressControl("Talk to Rafu")
        #expect(rig.voice.blobState == .idle)
    }

    @Test("Escape stops a send with the keyboard outside the field")
    func escape() async throws {
        let rig = VoiceFieldRig()
        let mounted = board(rig)
        defer { mounted.close() }
        await mounted.rest()
        let model = mounted.model
        _ = model.write(
            .init(
                text: "Go", mode: .replace, position: 1, card: mounted.directory.entries[0].id,
                turn: 1, isVisible: true))
        async let end = model.holdVoiceSend { _ in try await Task.sleep(for: .seconds(600)) }
        try await until("hold") { model.voice.hold != nil }
        await mounted.rest()
        mounted.press("\u{1B}", code: 53)
        #expect(model.voice.hold == nil)
        #expect(!mounted.views(ChatMessageTextField.self).isEmpty)
        model.endVoiceHold(.ended)
        #expect(await end == .stopped)
        #expect(model.draft == "Go")
    }

    @Test("A slip moves the first line down, and the composer does not cover it")
    func firstLine() async throws {
        let rig = VoiceFieldRig()
        let mounted = board(rig)
        defer { mounted.close() }
        await mounted.rest()
        func menuTop() throws -> CGFloat {
            let field = try #require(mounted.views(ChatMessageTextField.self).first)
            return field.convert(field.bounds, to: nil).maxY
        }
        let before = try menuTop()
        mounted.model.draft = "My text"
        _ = mounted.model.write(
            .init(
                text: "Go", mode: .replace, position: 1, card: mounted.directory.entries[0].id,
                turn: 1, isVisible: true))
        await mounted.rest()
        #expect(mounted.model.voice.waiting.count == 1)
        // The box grows up from the bottom of the board; the text stays put.
        #expect(abs(try menuTop() - before) < 3)
    }

    @Test("The companion hides while a field is in view")
    func companion() {
        let companion = VoiceCompanionModel()
        let field = UUID()
        companion.setField(field, isShown: true)
        companion.setField(field, isShown: true)
        #expect(companion.fields == [field])
        companion.setField(field, isShown: false)
        #expect(companion.fields.isEmpty)
    }
}
