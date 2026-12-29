import Foundation
import Testing

@testable import RafuCore

@Suite("Voice chat tools")
struct VoiceChatToolSchemaTests {
    private let area = VoiceChatTools.area

    @Test("Three closed tools with their risks")
    func tools() {
        #expect(
            area.tools.map(\.name) == ["chat_draft_write", "chat_draft_clear", "chat_draft_send"])
        #expect(area.risks["chat_draft_write"] == .edit)
        #expect(area.risks["chat_draft_clear"] == .edit)
        #expect(area.risks["chat_draft_send"] == .sensitive)
        #expect(area.tools[0].parameters["required"] == ["text"])
        #expect(
            VoiceAppToolAreas.problems(in: [area], reserved: VoiceAppToolAreas.reservedNames)
                .isEmpty)
        for tool in area.tools {
            #expect(!tool.description.contains("Canvas") && !tool.description.contains("Conductor"))
        }
    }

    @Test("The rules send messages to the field and keep the send for a later turn")
    func rules() throws {
        let rules = VoicePersona.rafu.backendInstructions()
        #expect(rules.contains("mean chat_draft_write, not terminal_send"))
        #expect(rules.contains("Never call chat_draft_send in the same turn as chat_draft_write"))
    }

    private func request(_ arguments: [String: Any]) throws -> VoiceChatDraftRequest {
        try VoiceChatDraftRequest(arguments: arguments)
    }

    private func code(_ arguments: [String: Any]) -> String? {
        do throws(VoiceChatDraftRequest.Refusal) {
            _ = try VoiceChatDraftRequest(arguments: arguments)
            return nil
        } catch { return error.code }
    }

    @Test("Defaults, and one line")
    func defaults() throws {
        let plain = try request(["text": " Fix it.\nThen\ttest. ", "to": " ", "mode": ""])
        #expect(plain.text == "Fix it. Then test.")
        #expect(plain.to == nil)
        #expect(plain.mode == .replace)
        #expect(plain.position == 1)
        let full = try request(["text": "Go", "to": "Codex", "mode": "append", "position": 2])
        #expect(full.to == "Codex")
        #expect(full.mode == .append)
        #expect(full.position == 2)
    }

    @Test("A text with something that the user cannot see is refused")
    func hidden() {
        for text in [
            "a\u{7}b", "a\u{1B}[2J", "a\u{202E}b", "a\u{2066}b", "a\u{E0041}b", "a\u{200B}b",
        ] {
            #expect(code(["text": text]) == "invalid_arguments", Comment(rawValue: text))
        }
        // Emoji and Hindi need the joiner.
        #expect(code(["text": "ठीक है 👩‍💻"]) == nil)
    }

    @Test("Empty, long, shell lines, tags and wrong values are refused")
    func refused() {
        #expect(code(["text": String(repeating: "a", count: 2_001)]) == "too_long")
        #expect(code(["text": String(repeating: "a", count: 2_000)]) == nil)
        for arguments in [
            [:], ["text": "  "], ["text": 3], ["text": "!rm -rf build"],
            ["text": "Look at [Image 1]"], ["text": "a", "mode": "insert"],
            ["text": "a", "position": 0], ["text": "a", "position": 4],
            ["text": "a", "position": 1.5],
        ] as [[String: Any]] {
            #expect(code(arguments) == "invalid_arguments", "\(arguments)")
        }
    }
}
