import Foundation
import Testing

@testable import RafuCore

@Suite("The Stop hook asks for a corrected view")
struct ReplyViewCheckTests {
    /// The folders of one app, with the switch on.
    private struct Rig: ~Copyable {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-view-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        let check: ReplyViewCheck

        init(isOn: Bool = true) {
            check = ReplyViewCheck(
                spool: AgentTrackingPaths(identity: .release, baseDirectory: root).spool)
            if isOn { check.setOn(true) }
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        var environment: [String: String] {
            [
                "RAFU_CANVAS_TOKEN": "token",
                "RAFU_CANVAS_SOCKET": LauncherIPCSocketPath.resolve(
                    baseDirectory: root, identity: .release
                ).path(percentEncoded: false),
            ]
        }
    }

    private static let wrong = "Part two.\n\n```rafu\ngarden: Plan\n- Dig the ground | 2 h\n```"
    private static let good = "Part two.\n\n```rafu\nsteps: Plan\n- Dig the ground | 2 h\n```"

    /// The keys of the captured payloads.
    private func stop(_ changes: [String: Any?] = [:]) -> Data {
        var object: [String: Any] = [
            "hook_event_name": "Stop", "stop_hook_active": false, "session_id": "s",
            "cwd": "/p", "permission_mode": "default", "transcript_path": "/p/s.jsonl",
            "last_assistant_message": Self.wrong,
        ]
        for (key, value) in changes { object[key] = value }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("Claude Code gets context, and Codex and Grok Build a block")
    func forms() throws {
        let rig = Rig()
        let note = try #require(ChatViewCheckNote.text(for: Self.wrong))
        let claude = try object(
            rig.check.stopOutput(provider: .claude, payload: stop(), environment: rig.environment))
        #expect(
            claude as NSDictionary == [
                "hookSpecificOutput": ["hookEventName": "Stop", "additionalContext": note]
            ])
        for (provider, extra) in [
            (AgentHookProvider.codex, [:]), (.grok, ["reason": "end_turn"]),
        ] {
            let output = rig.check.stopOutput(
                provider: provider, payload: stop(extra), environment: rig.environment)
            #expect(try object(output) as NSDictionary == ["decision": "block", "reason": note])
            #expect(output.last == UInt8(ascii: "\n"))
        }
    }

    @Test("Each doubt gives no output")
    func silence() {
        let rig = Rig()
        func output(
            _ payload: Data?, _ environment: [String: String]? = nil,
            by provider: AgentHookProvider = .claude
        ) -> Data {
            rig.check.stopOutput(
                provider: provider, payload: payload, environment: environment ?? rig.environment)
        }
        #expect(!output(stop()).isEmpty)
        // One correction for each turn, and a program that does not say it.
        #expect(output(stop(["stop_hook_active": true])).isEmpty)
        #expect(output(stop(["stop_hook_active": nil as Any?])).isEmpty)
        #expect(output(stop(["last_assistant_message": Self.good])).isEmpty)
        #expect(output(stop(["last_assistant_message": nil as Any?])).isEmpty)
        #expect(output(stop(["hook_event_name": "SubagentStop"])).isEmpty)
        #expect(output(stop(["agent_id": "a1"])).isEmpty)
        #expect(output(nil).isEmpty)
        #expect(output(Data("no JSON".utf8)).isEmpty)
        #expect(output(stop(), by: .agy).isEmpty)
        #expect(output(stop(), by: .grok).isEmpty)
        #expect(output(stop(["reason": "shutdown"]), by: .grok).isEmpty)
        #expect(output(stop(["reason": "end_turn", "subagentType": "x"]), by: .grok).isEmpty)
        // Not a terminal of Rafu, a terminal of the other app, a hidden run.
        #expect(output(stop(), [:]).isEmpty)
        #expect(output(stop(), ["RAFU_CANVAS_TOKEN": "token"]).isEmpty)
        for (key, value) in [
            ("RAFU_CANVAS_TOKEN", ""),
            (
                "RAFU_CANVAS_SOCKET",
                LauncherIPCSocketPath.resolve(baseDirectory: rig.root, identity: .lightning)
                    .path(percentEncoded: false)
            ),
            ("RAFU_AGENT_EVENTS_IGNORE", "1"),
        ] {
            #expect(
                output(stop(), rig.environment.merging([key: value]) { _, new in new }).isEmpty)
        }
    }

    @Test("The file of the app turns it on and off")
    func marker() throws {
        let rig = Rig(isOn: false)
        func isSilent() -> Bool {
            rig.check.stopOutput(
                provider: .claude, payload: stop(), environment: rig.environment
            ).isEmpty
        }
        #expect(!rig.check.isOn && isSilent())
        #expect(rig.check.setOn(false))
        #expect(rig.check.setOn(true) && rig.check.setOn(true))
        #expect(rig.check.isOn && !isSilent())
        let mode =
            try FileManager.default.attributesOfItem(
                atPath: rig.check.marker.path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(rig.check.setOn(false))
        #expect(!rig.check.isOn && isSilent())
    }

    @Test("A Stop that goes on keeps the agent at work, and the reply stays the first one")
    func ledger() throws {
        func event(
            _ name: String, _ seconds: Double, _ message: String? = nil, goesOn: Bool? = nil
        ) -> AgentHookEvent {
            AgentHookEvent(
                provider: .claude, sessionID: "s", hookEventName: name,
                lastAssistantMessage: message, time: Date(timeIntervalSince1970: seconds),
                continuesTurn: goesOn)
        }
        var ledger = AgentSessionLedger()
        ledger.apply(event("UserPromptSubmit", 1))
        ledger.apply(event("Stop", 2, "The reply.", goesOn: true))
        #expect(ledger.sessions.first?.state == .working)
        #expect(ledger.sessions.first?.replyEventID == nil)
        let end = event("Stop", 4, "```rafu")
        ledger.apply(end)
        #expect(ledger.sessions.first?.state == .finished)
        #expect(ledger.sessions.first?.replyEventID == end.id)
        #expect(ledger.sessions.first?.lastMessagePreview == "The reply.")
        ledger.apply(event("UserPromptSubmit", 5))
        ledger.apply(event("Stop", 6, "Another."))
        #expect(ledger.sessions.first?.lastMessagePreview == "Another.")
    }

    @Test("An event of an older helper has no word about the turn")
    func oldEvent() throws {
        let event = AgentHookEvent(provider: .codex, sessionID: "s", hookEventName: "Stop")
        let data = try JSONEncoder().encode(event)
        #expect(!String(decoding: data, as: UTF8.self).contains("continuesTurn"))
        #expect(try JSONDecoder().decode(AgentHookEvent.self, from: data).continuesTurn == nil)
    }
}
