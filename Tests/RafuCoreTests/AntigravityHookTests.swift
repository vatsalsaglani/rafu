import Foundation
import Testing

@testable import RafuCore

private let cliTranscript = "/Users/me/.gemini/antigravity-cli/conversations/c1.jsonl"

private func payload(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

private func agyEvent(
    _ name: String, extra: [String: Any] = [:], transcript: String? = cliTranscript
) throws -> AgentHookEvent {
    var object: [String: Any] = [
        "hookEventName": name, "conversationId": "conv-1", "cwd": "/repo/app",
        "lastUserInput": "SECRET-PROMPT", "modelName": "gemini-x",
    ]
    if let transcript { object["transcriptPath"] = transcript }
    for (key, value) in extra { object[key] = value }
    return try AgentHookEvent(provider: .agy, payload: payload(object))
}

@Suite("Antigravity hooks")
struct AntigravityHookTests {
    @Test("Provider identity, display name, and events")
    func provider() {
        #expect(AgentHookProvider(rawValue: "agy") == .agy)
        #expect(AgentHookProvider.agy.displayName == "Antigravity")
        #expect(
            AgentHookProvider.agy.hookEventNames
                == ["SessionStart", "PreInvocation", "PostInvocation", "Stop"])
        #expect(
            AgentHookConfiguration.eventNames(provider: .agy, scope: .answers) == ["PreToolUse"])
    }

    @Test("Each event maps to the common shape")
    func eventMapping() throws {
        #expect(try agyEvent("SessionStart").hookEventName == "SessionStart")
        #expect(try agyEvent("PreInvocation").hookEventName == "UserPromptSubmit")
        #expect(try agyEvent("PostInvocation").hookEventName == "PostToolUse")
        let tool = try agyEvent(
            "PreToolUse",
            extra: [
                "toolCall": ["id": "t-9", "name": "run_command", "args": ["CommandLine": "ls"]],
                "stepIdx": 3,
            ])
        #expect(tool.hookEventName == "PreToolUse")
        #expect(tool.toolName == "run_command")
        #expect(tool.toolUseID == "t-9")
        let event = try agyEvent("SessionStart")
        #expect(event.sessionID == "conv-1")
        #expect(event.sessionKey == "agy:conv-1")
        #expect(event.cwd == "/repo/app")
        #expect(event.turnID == nil)
        #expect(event.lastAssistantMessage == nil)
    }

    @Test(
        "Stop reasons map to a turn end, an interrupt, or a failed turn",
        arguments: [
            ("NO_TOOL_CALL", "Stop"), ("TERMINAL_STEP_TYPE", "Stop"),
            ("INJECTED_RESPONSE", "Stop"), ("TERMINAL_CUSTOM_HOOK", "Stop"),
            ("USER_CANCELED", "Interrupt"), ("ERROR", "StopFailure"),
            ("MAX_INVOCATIONS", "StopFailure"), ("MAX_FORCED_INVOCATIONS", "StopFailure"),
            ("MAX_TOKEN_BUDGET_EXCEEDED", "StopFailure"), ("SOMETHING_NEW", "StopFailure"),
        ])
    func stopReasons(reason: String, expected: String) throws {
        let event = try agyEvent(
            "Stop", extra: ["terminationReason": reason, "fullyIdle": true, "error": "boom"])
        #expect(event.hookEventName == expected)
    }

    @Test("The folder falls back to the first workspace path")
    func workspaceFallback() throws {
        let object: [String: Any] = [
            "hookEventName": "SessionStart", "conversationId": "c",
            "workspacePaths": ["/w/one", "/w/two"], "transcriptPath": cliTranscript,
        ]
        #expect(try AgentHookEvent(provider: .agy, payload: payload(object)).cwd == "/w/one")
    }

    @Test("Prompt text, tool arguments, and the transcript path never reach the event")
    func dropsPrivateFields() throws {
        let event = try agyEvent(
            "PreToolUse",
            extra: [
                "toolCall": [
                    "id": "t", "name": "run_command", "args": ["CommandLine": "SECRET-ARG"],
                ]
            ])
        let encoded = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        #expect(!encoded.contains("SECRET-PROMPT"))
        #expect(!encoded.contains("SECRET-ARG"))
        #expect(!encoded.contains("antigravity-cli"))
        #expect(!encoded.contains("gemini-x"))
    }

    @Test("Events from the desktop app and the editor are refused")
    func otherSurfacesRefused() {
        for path in [
            "/Users/me/.gemini/antigravity/conversations/c.jsonl",
            "/Users/me/.gemini/antigravity-ide/conversations/c.jsonl",
        ] {
            #expect(throws: AgentHookEventError.unknownEvent) {
                try agyEvent("SessionStart", transcript: path)
            }
        }
        // No transcript path at all: accepted (nothing says it is another
        // surface).
        #expect((try? agyEvent("SessionStart", transcript: nil)) != nil)
    }

    @Test("A payload with no conversation id or an unknown event is refused")
    func refusals() throws {
        let noSession: [String: Any] = [
            "hookEventName": "SessionStart", "transcriptPath": cliTranscript,
        ]
        #expect(throws: AgentHookEventError.missingSession) {
            try AgentHookEvent(provider: .agy, payload: payload(noSession))
        }
        #expect(throws: AgentHookEventError.unknownEvent) {
            try agyEvent("Notification")
        }
        // A Claude-shaped payload is not an Antigravity event.
        let claude: [String: Any] = ["hook_event_name": "Stop", "session_id": "s"]
        #expect(throws: AgentHookEventError.unknownEvent) {
            try AgentHookEvent(provider: .agy, payload: payload(claude))
        }
    }

    @Test("An old event with no agent process id decodes; a new one round-trips it")
    func agentProcessIDSchema() throws {
        let old = AgentHookEvent(provider: .claude, sessionID: "s", hookEventName: "Stop")
        var object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object.removeValue(forKey: "agentProcessID")
        let decoded = try JSONDecoder().decode(
            AgentHookEvent.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.agentProcessID == nil)
        #expect(decoded.schemaVersion == AgentHookEvent.currentSchemaVersion)
        let new = AgentHookEvent(
            provider: .agy, sessionID: "s", hookEventName: "Stop", agentProcessID: 4242)
        let back = try JSONDecoder().decode(
            AgentHookEvent.self, from: JSONEncoder().encode(new))
        #expect(back.agentProcessID == 4242)
    }

    @Test("Helper policy: the ignore key and the printed JSON")
    func helperPolicy() throws {
        #expect(AgentHookHelperPolicy.ignoresEvents(environment: ["RAFU_AGENT_EVENTS_IGNORE": "1"]))
        #expect(
            !AgentHookHelperPolicy.ignoresEvents(environment: ["RAFU_AGENT_EVENTS_IGNORE": "0"]))
        #expect(!AgentHookHelperPolicy.ignoresEvents(environment: [:]))
        let output = try #require(
            AgentHookHelperPolicy.immediateOutput(provider: .agy, answering: false))
        let object = try JSONSerialization.jsonObject(with: output) as? [String: Any]
        #expect(object?.isEmpty == true)
        // The answer mode (`PreToolUse`) prints the pass-through, never `{}`:
        // an empty object blocks the tool in every `agy` mode.
        let answer = try #require(
            AgentHookHelperPolicy.immediateOutput(provider: .agy, answering: true))
        let decision = try JSONSerialization.jsonObject(with: answer) as? [String: Any]
        #expect(decision?.count == 1)
        #expect(decision?["decision"] as? String == "allow")
        #expect(answer.last == UInt8(ascii: "\n"))
        // Every other provider is silent in both modes.
        for provider in [AgentHookProvider.claude, .codex, .grok] {
            #expect(
                AgentHookHelperPolicy.immediateOutput(provider: provider, answering: false) == nil)
            #expect(
                AgentHookHelperPolicy.immediateOutput(provider: provider, answering: true) == nil)
        }
    }

    @Test("The answer mode keeps the run_command line; other tools only their name")
    func answerSummary() throws {
        let command = try AgentHookEvent(
            provider: .agy,
            payload: payload([
                "hookEventName": "PreToolUse", "conversationId": "c", "cwd": "/r",
                "transcriptPath": cliTranscript, "lastUserInput": "secret prompt",
                "toolCall": [
                    "id": "t1", "name": "run_command",
                    "args": [
                        "CommandLine": "mkdir capture-dir", "WaitMsBeforeAsync": 0,
                        "toolSummary": "make a folder",
                    ],
                ],
            ]),
            includesRequestSummary: true)
        #expect(command.requestSummary?.classification == .command)
        #expect(command.requestSummary?.command == "mkdir capture-dir")
        #expect(command.requestSummary?.isComplete == true)
        #expect(command.requestSummary?.description == nil)
        let encoded = String(decoding: try JSONEncoder().encode(command), as: UTF8.self)
        #expect(!encoded.contains("secret prompt"))
        #expect(!encoded.contains("make a folder"))

        let write = try AgentHookEvent(
            provider: .agy,
            payload: payload([
                "hookEventName": "PreToolUse", "conversationId": "c",
                "transcriptPath": cliTranscript,
                "toolCall": [
                    "id": "t2", "name": "write_file",
                    "args": ["Path": "/r/a.txt", "Content": "body", "Overwrite": false],
                ],
            ]),
            includesRequestSummary: true)
        #expect(write.requestSummary?.classification == .unclassified)
        #expect(write.requestSummary?.unclassifiedToolName == "write_file")
        #expect(!String(decoding: try JSONEncoder().encode(write), as: UTF8.self).contains("body"))

        // JSON text arguments read the same; the normal mode reads nothing.
        let text = AgentPermissionRequestSummary.classifyAntigravity(
            toolName: "run_command", arguments: #"{"CommandLine":"ls -la"}"#)
        #expect(text.command == "ls -la")
        let normal = try AgentHookEvent(
            provider: .agy,
            payload: payload([
                "hookEventName": "PreToolUse", "conversationId": "c",
                "transcriptPath": cliTranscript,
                "toolCall": ["id": "t3", "name": "run_command", "args": ["CommandLine": "ls"]],
            ]))
        #expect(normal.requestSummary == nil)
    }

    @Test("The Antigravity watch-lock folder is a sibling of the spool, not the Claude one")
    func watchFolder() {
        let paths = AgentTrackingPaths(root: URL(fileURLWithPath: "/tmp/x/AgentTracking"))
        #expect(paths.antigravityAnswers.lastPathComponent == "answers-antigravity")
        #expect(paths.antigravityAnswers != paths.answers)
        #expect(
            AgentTrackingPaths.antigravityAnswersDirectory(forSpool: paths.spool)
                == paths.antigravityAnswers)
    }
}

@Suite("Antigravity session ledger")
struct AntigravityLedgerTests {
    private func event(
        _ name: String, at seconds: TimeInterval, reason: String? = nil, agent: Int32? = nil
    ) throws -> AgentHookEvent {
        var object: [String: Any] = [
            "hookEventName": name, "conversationId": "c", "cwd": "/r",
            "transcriptPath": cliTranscript,
        ]
        if let reason { object["terminationReason"] = reason }
        let parsed = try AgentHookEvent(
            provider: .agy, payload: payload(object),
            time: Date(timeIntervalSince1970: seconds))
        var copy = parsed
        copy.agentProcessID = agent
        return copy
    }

    @Test("A turn: working, then finished with a reply")
    func turn() throws {
        var ledger = AgentSessionLedger()
        ledger.apply(try event("SessionStart", at: 1, agent: 77))
        #expect(ledger.sessions.first?.state == .finished)
        #expect(ledger.sessions.first?.agentProcessID == 77)
        ledger.apply(try event("PreInvocation", at: 2))
        #expect(ledger.sessions.first?.state == .working)
        ledger.apply(try event("PostInvocation", at: 3))
        #expect(ledger.sessions.first?.state == .working)
        ledger.apply(try event("Stop", at: 4, reason: "NO_TOOL_CALL"))
        let row = try #require(ledger.sessions.first)
        #expect(row.state == .finished)
        #expect(row.replyEventID != nil)
        // The agent PID survives events that carry none.
        #expect(row.agentProcessID == 77)
    }

    @Test("An error needs the person; a cancel finishes with no reply")
    func failures() throws {
        var ledger = AgentSessionLedger()
        ledger.apply(try event("PreInvocation", at: 1))
        ledger.apply(try event("Stop", at: 2, reason: "ERROR"))
        #expect(ledger.sessions.first?.state == .needsInput)
        ledger.apply(try event("PreInvocation", at: 3))
        ledger.apply(try event("Stop", at: 4, reason: "USER_CANCELED"))
        #expect(ledger.sessions.first?.state == .finished)
        #expect(ledger.sessions.first?.replyEventID == nil)
    }

    @Test("end(sessionKey:at:) ends a session once and clears the reply")
    func end() throws {
        var ledger = AgentSessionLedger()
        ledger.apply(try event("PreInvocation", at: 1))
        ledger.apply(try event("Stop", at: 2, reason: "NO_TOOL_CALL"))
        let first = ledger.end(sessionKey: "agy:c", at: Date(timeIntervalSince1970: 3))
        #expect(first)
        let row = try #require(ledger.sessions.first)
        #expect(row.state == .ended)
        #expect(row.replyEventID == nil)
        let again = ledger.end(sessionKey: "agy:c", at: Date(timeIntervalSince1970: 4))
        #expect(!again)
        let missing = ledger.end(sessionKey: "agy:missing", at: Date(timeIntervalSince1970: 4))
        #expect(!missing)
        // Ended sessions expire after the ended retention.
        ledger.expire(now: Date(timeIntervalSince1970: 3 + AgentSessionLedger.endedRetention + 1))
        #expect(ledger.sessions.isEmpty)
    }

    @Test("overlaying changes only the state and the message")
    func overlaying() throws {
        var ledger = AgentSessionLedger()
        ledger.apply(try event("PreInvocation", at: 1))
        let row = try #require(ledger.sessions.first)
        let waiting = row.overlaying(state: .waitingForPermission, message: "Approve Bash: ls")
        #expect(waiting.state == .waitingForPermission)
        #expect(waiting.notificationMessage == "Approve Bash: ls")
        #expect(waiting.rowID == row.rowID)
        #expect(waiting.updatedAt == row.updatedAt)
        #expect(ledger.sessions.first?.state == .working)
    }
}
