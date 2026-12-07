import Foundation
import RafuCore
import Testing

private let writePath =
    "/private/tmp/claude-501/s/354736071762/scratchpad/grokadv/proj/note.txt"
private let longCommand =
    "chmod 755 capture-dir && echo a-long-marker-to-make-this-command-wrap-over-more-than-one-row-of-the-dialog-box-at-eighty-columns"

/// An answer-mode `PreToolUse` payload with the key shapes of `grok` 2.0.13.
private func pretool(_ tool: String, _ input: [String: Any], extra: [String: Any] = [:]) throws
    -> AgentHookEvent
{
    var object: [String: Any] = [
        "hookEventName": "pre_tool_use", "sessionId": "g-1", "cwd": "/proj",
        "hook_event_name": "PreToolUse", "session_id": "g-1", "tool_name": tool,
        "toolName": tool, "tool_input": input, "toolInput": input,
        "toolInputTruncated": false, "tool_use_id": "call-1\nfc_1",
    ]
    object.merge(extra) { _, new in new }
    return try AgentHookEvent(
        provider: .grok, payload: JSONSerialization.data(withJSONObject: object),
        includesRequestSummary: true)
}

private func commandEvent(
    _ command: String = "chmod 700 capture-dir",
    description: String = "Set capture-dir permissions to 700", extra: [String: Any] = [:]
) throws -> AgentHookEvent {
    try pretool(
        "run_terminal_command", ["command": command, "description": description], extra: extra)
}

private func writeEvent(path: String = writePath, content: String = "hi\n") throws
    -> AgentHookEvent
{
    try pretool("write", ["file_path": path, "content": content])
}

private func questionEvent(
    prompt: String = "Pick a colour", labels: [String] = ["Red", "Blue"],
    title: String = "Pick a colour", questionExtra: [String: Any] = [:]
) throws -> AgentHookEvent {
    var question: [String: Any] = [
        "id": "q1", "prompt": prompt,
        "options": labels.enumerated().map { ["id": "o\($0.offset)", "label": $0.element] },
    ]
    question.merge(questionExtra) { _, new in new }
    return try pretool("ask_user_question", ["title": title, "questions": [question]])
}

private func permission(_ message: String, exact: Bool = true) -> AntigravityTerminalStatus {
    AntigravityTerminalStatus(
        state: .blocked, kind: .permission, message: message, messageIsExact: exact, app: .grok)
}

private func question(_ message: String) -> AntigravityTerminalStatus {
    AntigravityTerminalStatus(state: .blocked, kind: .question, message: message, app: .grok)
}

@Suite("Grok Build request summary")
struct GrokRequestSummaryTests {
    @Test("A shell command keeps its command and description")
    func command() throws {
        let summary = try #require(try commandEvent().requestSummary)
        #expect(summary.classification == .command)
        #expect(summary.command == "chmod 700 capture-dir")
        #expect(summary.description == "Set capture-dir permissions to 700")
        #expect(summary.isComplete)
    }

    @Test("A cut input, or an unknown key, is incomplete")
    func incomplete() throws {
        let cut = try #require(
            try commandEvent(extra: ["toolInputTruncated": true]).requestSummary)
        #expect(!cut.isComplete)
        let extraKey = try #require(
            try pretool(
                "run_terminal_command",
                ["command": "ls", "description": "List", "is_background": true]
            ).requestSummary)
        #expect(!extraKey.isComplete)
        let write = try #require(
            try pretool("write", ["file_path": "/a", "content": "x", "append": true])
                .requestSummary)
        #expect(!write.isComplete)
    }

    @Test("A write is one overwrite with its whole content")
    func write() throws {
        let summary = try #require(try writeEvent().requestSummary)
        #expect(summary.classification == .fileChange)
        #expect(summary.filePath == writePath)
        #expect(summary.fileChanges.first?.body == "hi\n")
        #expect(summary.fileChanges.first?.kind == .overwrite)
        #expect(summary.isComplete)
    }

    @Test("A question keeps its id, prompt and labels; single choice, no free text")
    func questionSummary() throws {
        let summary = try #require(try questionEvent().requestSummary)
        #expect(summary.classification == .questions)
        let first = try #require(summary.questions.first)
        #expect(first.id == "q1")
        #expect(first.text == "Pick a colour")
        #expect(first.header == "Pick a colour")
        #expect(first.choices.map(\.label) == ["Red", "Blue"])
        #expect(!first.allowsMultiple)
        #expect(!first.allowsFreeText)
        #expect(summary.isComplete)
        let multi = try #require(
            try questionEvent(questionExtra: ["multiSelect": true]).requestSummary)
        #expect(!multi.isComplete)
    }

    @Test("Another tool keeps only its name")
    func otherTool() throws {
        let summary = try #require(
            try pretool("probe__receive_messages", ["tool_input": [:]]).requestSummary)
        #expect(summary.classification == .unclassified)
        #expect(summary.unclassifiedToolName == "probe__receive_messages")
        #expect(!summary.isComplete)
    }

    @Test("The summary survives the spool round trip")
    func roundTrip() throws {
        for event in [try commandEvent(), try writeEvent(), try questionEvent()] {
            let data = try JSONEncoder().encode(event)
            let decoded = try JSONDecoder().decode(AgentHookEvent.self, from: data)
            #expect(decoded.requestSummary == event.requestSummary)
        }
    }

    @Test("The activity mode reads no request")
    func activityReadsNothing() throws {
        let object: [String: Any] = [
            "hook_event_name": "PreToolUse", "session_id": "g-1", "tool_name": "write",
            "tool_input": ["file_path": "/a", "content": "secret"],
        ]
        let event = try AgentHookEvent(
            provider: .grok, payload: JSONSerialization.data(withJSONObject: object))
        #expect(event.requestSummary == nil)
    }

    @Test("The answer mode writes only while watched, never with the ignore key")
    func answerEventRules() throws {
        let object: [String: Any] = [
            "hook_event_name": "PreToolUse", "session_id": "g-1",
            "tool_name": "run_terminal_command",
            "tool_input": ["command": "ls", "description": "List"],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        let watched = AgentHookGrokInput.answerEvent(
            payload: data, watched: true, environment: [:])
        #expect(watched?.requestSummary?.command == "ls")
        #expect(
            AgentHookGrokInput.answerEvent(payload: data, watched: false, environment: [:]) == nil)
        #expect(
            AgentHookGrokInput.answerEvent(
                payload: data, watched: true,
                environment: [AgentHookHelperPolicy.ignoreEventsKey: "1"]) == nil)
        #expect(
            AgentHookGrokInput.answerEvent(payload: nil, watched: true, environment: [:]) == nil)
        let stop = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "Stop", "session_id": "g-1", "reason": "end_turn",
        ])
        #expect(
            AgentHookGrokInput.answerEvent(payload: stop, watched: true, environment: [:]) == nil)
        // The helper prints nothing for Grok, in either mode.
        #expect(AgentHookHelperPolicy.immediateOutput(provider: .grok, answering: true) == nil)
        #expect(AgentHookHelperPolicy.immediateOutput(provider: .grok, answering: false) == nil)
    }
}

@Suite("Grok Build answer match")
struct GrokPermissionMatchTests {
    private typealias Captures = GrokScreenCaptures

    @Test("A command matches d-perm1: Run is 3, Deny and stop is 4")
    func commandMatch() throws {
        let match = try #require(
            GrokPermissionMatch.match(
                status: permission("Set capture-dir permissions to 700"), event: commandEvent(),
                screen: Captures.dPerm1))
        #expect(
            match.subject
                == .command(
                    command: "chmod 700 capture-dir",
                    description: "Set capture-dir permissions to 700"))
        #expect(match.digit(for: .accept) == 3)
        #expect(match.digit(for: .cancel) == 4)
        #expect(match.digit(for: .decline) == nil)
        #expect(match.digit(for: .acceptForSession) == nil)
        #expect(match.digit(for: .acceptAndRemember(.always)) == nil)
    }

    @Test("The long command of e-perm-long matches: Run is 2")
    func longCommandMatch() throws {
        let match = try #require(
            GrokPermissionMatch.match(
                status: permission("chmod capture-dir and echo marker"),
                event: commandEvent(longCommand, description: "chmod capture-dir and echo marker"),
                screen: Captures.ePermLong))
        #expect(match.digit(for: .accept) == 2)
        #expect(match.digit(for: .cancel) == 3)
    }

    @Test("Each one-field mismatch of a command gives no match")
    func commandMismatches() throws {
        let status = permission("Set capture-dir permissions to 700")
        // Another command.
        #expect(
            GrokPermissionMatch.match(
                status: status, event: try commandEvent("chmod 777 capture-dir"),
                screen: Captures.dPerm1) == nil)
        // Another description.
        #expect(
            GrokPermissionMatch.match(
                status: status, event: try commandEvent(description: "Something else"),
                screen: Captures.dPerm1) == nil)
        // Another status message, or one that is not exact.
        #expect(
            GrokPermissionMatch.match(
                status: permission("Other"), event: try commandEvent(), screen: Captures.dPerm1)
                == nil)
        #expect(
            GrokPermissionMatch.match(
                status: permission("Set capture-dir permissions to 700", exact: false),
                event: try commandEvent(), screen: Captures.dPerm1) == nil)
        // A question status, an Antigravity status, a working status.
        #expect(
            GrokPermissionMatch.match(
                status: question("Set capture-dir permissions to 700"),
                event: try commandEvent(), screen: Captures.dPerm1) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: AntigravityTerminalStatus(
                    state: .blocked, kind: .permission,
                    message: "Set capture-dir permissions to 700"),
                event: try commandEvent(), screen: Captures.dPerm1) == nil)
        // Another screen, or none.
        #expect(
            GrokPermissionMatch.match(
                status: status, event: try commandEvent(), screen: Captures.dPerm2) == nil)
        #expect(
            GrokPermissionMatch.match(status: status, event: try commandEvent(), screen: nil)
                == nil)
        // A cut input.
        #expect(
            GrokPermissionMatch.match(
                status: status, event: try commandEvent(extra: ["toolInputTruncated": true]),
                screen: Captures.dPerm1) == nil)
    }

    @Test("A whole-file write matches d-perm2: Allow is 3, never the session row 2")
    func writeMatch() throws {
        let status = permission("Allow Edit to \(writePath)?")
        let match = try #require(
            GrokPermissionMatch.match(status: status, event: writeEvent(), screen: Captures.dPerm2))
        #expect(match.subject == .fileWrite(path: writePath))
        #expect(match.digit(for: .accept) == 3)
        #expect(match.digit(for: .cancel) == 4)
        // Another path, another title, or the command dialog.
        #expect(
            GrokPermissionMatch.match(
                status: status, event: try writeEvent(path: "/other/note.txt"),
                screen: Captures.dPerm2) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: permission("Allow Edit to /other?"), event: try writeEvent(),
                screen: Captures.dPerm2) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: status, event: try writeEvent(), screen: Captures.dPerm1) == nil)
    }

    @Test("A tool server tool never matches")
    func toolServerTool() throws {
        let event = try pretool("probe__receive_messages", ["tool_input": [:]])
        #expect(
            GrokPermissionMatch.match(
                status: permission("Allow (Probe) Receive Messages?"), event: event,
                screen: Captures.ePermMcp) == nil)
    }

    @Test("A single-choice question matches the card: each label to its digit")
    func questionMatch() throws {
        let match = try #require(
            GrokPermissionMatch.match(
                status: question("Pick a colour"), event: questionEvent(),
                screen: Captures.cQuestion))
        #expect(match.subject == .question(id: "q1", labels: ["Red", "Blue"]))
        #expect(match.digit(for: .answers(labels: ["q1": "Blue"])) == 2)
        #expect(match.digit(for: .answers(labels: ["q1": "Red"])) == 1)
        #expect(match.digit(for: .answers(labels: ["q1": "Green"])) == nil)
        #expect(match.digit(for: .answers(labels: ["q2": "Red"])) == nil)
        #expect(match.digit(for: .answers(["q1": QuestionAnswer(text: "Red")])) == nil)
        #expect(match.digit(for: .accept) == nil)
    }

    @Test("Each one-field mismatch of a question gives no match")
    func questionMismatches() throws {
        #expect(
            GrokPermissionMatch.match(
                status: question("Pick a fruit"), event: try questionEvent(),
                screen: Captures.cQuestion) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: question("Pick a colour"),
                event: try questionEvent(labels: ["Blue", "Red"]), screen: Captures.cQuestion)
                == nil)
        #expect(
            GrokPermissionMatch.match(
                status: question("Pick a colour"),
                event: try questionEvent(labels: ["Red", "Blue", "Green"]),
                screen: Captures.cQuestion) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: permission("Pick a colour"), event: try questionEvent(),
                screen: Captures.cQuestion) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: question("Pick a colour"),
                event: try questionEvent(questionExtra: ["multiSelect": true]),
                screen: Captures.cQuestion) == nil)
        #expect(
            GrokPermissionMatch.match(
                status: question("Pick a colour"), event: try questionEvent(),
                screen: Captures.cQAfter1) == nil)
    }
}

@Suite("Requests without a plain deny")
struct OffersDeclineTests {
    @Test("A Grok command offers Run and Deny and stop only")
    func grokCommand() {
        let request = CanvasAgentRequest(
            kind: .command, command: "ls", stopsTurnOnCancel: true, offersSessionAllow: false,
            offersDecline: false)
        #expect(request.options.map(\.decision) == [.accept, .cancel])
        #expect(request.options.map(\.label) == ["Run", "Deny and stop"])
        #expect(!request.permits(.decline))
        #expect(request.permits(.cancel))
    }

    @Test("A Grok file write offers Allow and Deny and stop only")
    func grokWrite() {
        let request = CanvasAgentRequest(
            kind: .fileChange,
            fileChanges: [.init(path: "/a", kind: .overwrite, body: "x", isDiff: false)],
            offersSessionAllow: false, offersDecline: false)
        #expect(request.options.map(\.label) == ["Allow", "Deny and stop"])
    }

    @Test("A stored value without the key decodes with a deny; a new value round-trips")
    func decoding() throws {
        let old = CanvasAgentRequest(kind: .command, command: "ls", offersSessionAllow: false)
        var object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object.removeValue(forKey: "offersDecline")
        let decoded = try JSONDecoder().decode(
            CanvasAgentRequest.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.offersDecline)
        #expect(decoded.options.map(\.decision).contains(.decline))

        let grok = CanvasAgentRequest(
            kind: .command, command: "ls", offersSessionAllow: false, offersDecline: false)
        let again = try JSONDecoder().decode(
            CanvasAgentRequest.self, from: JSONEncoder().encode(grok))
        #expect(again == grok)
        #expect(!again.offersDecline)
    }
}
