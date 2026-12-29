import Foundation
import Testing

@testable import RafuCore

// Every value here is invented. The key names and the order of the lines are
// those of real session files, read on 2026-12-26.

private func json(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}

/// The subagent reports and the names of the other events.
private struct Read {
    var reports: [ChatSubagent] = []
    var steps: [ChatStep] = []
    var others = 0

    /// The newest report of each subagent, as the chat keeps it.
    var current: [ChatSubagent] {
        reports.reduce(into: []) { result, report in
            if let index = result.firstIndex(where: { $0.callID == report.callID }) {
                result[index] = report.merged(over: result[index])
            } else {
                result.append(report)
            }
        }
    }

    init(_ reader: some ChatLineReader, session: String = "s", _ lines: [[String: Any]]) throws {
        var reader = reader
        for (number, line) in lines.enumerated() {
            let entry = try #require(AgentHistoryJSON.object(json(line)))
            var events = ChatLineEvents(sessionID: session, line: UInt64(number))
            reader.read(entry, into: &events)
            for event in events.events {
                switch event.kind {
                case .subagent(let subagent): reports.append(subagent)
                case .step(let step): steps.append(step)
                default: others += 1
                }
            }
        }
    }
}

@Suite("Ensemble Chat: subagents of Claude Code")
struct ClaudeCodeSubagentTests {
    private func call(
        _ id: String, _ name: String, _ extra: [String: Any] = [:], side: Bool = false
    ) -> [String: Any] {
        var input: [String: Any] = [
            "description": name, "subagent_type": "helper", "prompt": "Do it",
        ]
        input.merge(extra) { $1 }
        return [
            "type": "assistant", "isSidechain": side, "timestamp": "2026-01-02T10:00:00.000Z",
            "message": [
                "role": "assistant",
                "content": [["type": "tool_use", "id": id, "name": "Agent", "input": input]],
            ],
        ]
    }

    private func result(
        _ id: String, _ extra: [String: Any]?, isError: Bool = false, side: Bool = false
    ) -> [String: Any] {
        var block: [String: Any] = [
            "type": "tool_result", "tool_use_id": id,
            "content": [["type": "text", "text": "internal text"]],
        ]
        if isError { block["is_error"] = true }
        var line: [String: Any] = [
            "type": "user", "isSidechain": side, "timestamp": "2026-01-02T10:00:01.000Z",
            "message": ["role": "user", "content": [block]],
        ]
        line["toolUseResult"] = extra
        return line
    }

    private func launched(_ id: String, _ agent: String, side: Bool = false) -> [String: Any] {
        result(
            id,
            ["status": "async_launched", "agentId": agent, "resolvedModel": "model-a"], side: side)
    }

    private func notification(
        _ task: String, _ status: String = "completed", call: String? = nil,
        result: String? = "All good", isQueued: Bool = false
    ) -> [String: Any] {
        var text = "<task-notification>\n<task-id>\(task)</task-id>\n"
        if let call { text += "<tool-use-id>\(call)</tool-use-id>\n" }
        text += "<status>\(status)</status>\n<summary>Agent \"x\" finished</summary>\n"
        if let result {
            text += "<result>\(result)</result>\n<usage><subagent_tokens>900</subagent_tokens>"
            text += "<tool_uses>4</tool_uses><duration_ms>11931</duration_ms></usage>\n"
        }
        text += "</task-notification>"
        let origin = ["kind": "task-notification"]
        if isQueued {
            return [
                "type": "attachment",
                "attachment": [
                    "type": "queued_command", "commandMode": "task-notification", "prompt": text,
                    "origin": origin,
                ],
            ]
        }
        return [
            "type": "user", "origin": origin, "message": ["role": "user", "content": text],
        ]
    }

    private func message(_ agent: String, _ origin: [String: Any]) -> [String: Any] {
        var origin = origin
        origin["kind"] = "peer"
        origin["senderTaskId"] = agent
        return [
            "type": "user", "isMeta": true, "origin": origin,
            "message": ["role": "user", "content": "Another Claude session sent a message"],
        ]
    }

    @Test("Two in the background: working after the launch, done at the notification")
    func background() throws {
        let start = [
            call("t1", "First", ["run_in_background": "true", "model": "small"]),
            call("t2", "Second"), launched("t1", "a1"), launched("t2", "a2"),
        ]
        let working = try Read(ClaudeCodeChatReader(), start)
        #expect(working.steps.isEmpty && working.others == 0)
        #expect(
            working.current == [
                ChatSubagent(
                    callID: "t1", agentID: "a1", name: "First", type: "helper", model: "model-a",
                    state: .working, isBackground: true),
                ChatSubagent(
                    callID: "t2", agentID: "a2", name: "Second", type: "helper",
                    model: "model-a", state: .working, isBackground: true),
            ])
        // One has no `tool-use-id`, and one comes from the queue of the program.
        let done = try Read(
            ClaudeCodeChatReader(),
            start + [
                notification("a2"), notification("a1", "failed", call: "t1", isQueued: true),
            ]
        ).current
        #expect(done.map(\.state) == [.failed, .done])
        #expect(done[1].result == ChatStepResult(text: "All good"))
        #expect(done[1].tokens == 900 && done[1].toolUseCount == 4)
        #expect(done[1].durationMs == 11_931 && done[1].name == "Second")
    }

    @Test("The report comes in its own line, and the newest one counts")
    func handBack() throws {
        let pointer =
            #"This agent's report was delivered to you as a message from "a1" (its call)."#
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                call("t1", "First"), launched("t1", "a1"),
                message(
                    "a1",
                    [
                        "body": "[Subagent hand-back] …", "handback": true,
                        "handbackReportText": "One",
                    ]
                ),
                message("other", ["body": "Not a subagent of this session"]),
                notification("a1", result: pointer),
                message("a1", ["body": "Two"]),
            ])
        #expect(read.reports.map { $0.result?.text } == [nil, nil, "One", nil, "Two"])
        #expect(read.reports.map(\.state) == [.working, .working, .working, .done, .done])
        #expect(read.current.map { $0.result?.text } == ["Two"])
        #expect(read.others == 0)
    }

    @Test("One that the agent waits for has its result at once, without the note of the program")
    func foreground() throws {
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                call("t1", "First"),
                result(
                    "t1",
                    [
                        "status": "completed", "agentId": "a1", "agentType": "Explore",
                        "totalDurationMs": 29_343, "totalTokens": 72_230, "totalToolUseCount": 4,
                        "content": [
                            ["type": "text", "text": "Found it"],
                            ["type": "text", "text": "[Harness note, not part of the report]"],
                        ],
                    ]),
            ])
        #expect(
            read.current == [
                ChatSubagent(
                    callID: "t1", agentID: "a1", name: "First", type: "Explore", state: .done,
                    durationMs: 29_343, toolUseCount: 4, tokens: 72_230,
                    result: ChatStepResult(text: "Found it"))
            ])
    }

    @Test("Stopped has no result, an error result is failed, and other tasks are ignored")
    func otherEnds() throws {
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                call("t1", "First"), launched("t1", "a1"),
                notification("a1", "stopped", result: nil),
                call("t2", "Second"), result("t2", nil, isError: true),
                // An unknown status says nothing.
                call("t3", "Third"), result("t3", ["status": "new"]),
                notification("shell-1"), notification("a1", "future"),
            ])
        #expect(read.current.map(\.state) == [.stopped, .failed, .working])
        #expect(read.current[0].result == nil)
        #expect(read.current[1].result?.text == "internal text")
        #expect(read.reports.count == 6)
    }

    @Test("A call with another form stays a step")
    func unknownCall() throws {
        let read = try Read(
            ClaudeCodeChatReader(), [call("t1", ""), result("t1", ["status": "completed"])])
        #expect(read.reports.isEmpty)
        #expect(read.steps.map(\.toolName) == ["Agent", "Agent"])
    }

    @Test("The file of a subagent gives its steps and its own subagents, and only then")
    func childFile() throws {
        let lines = [
            call("t1", "Inner", side: true), launched("t1", "a2", side: true),
            [
                "type": "assistant", "isSidechain": true,
                "message": [
                    "role": "assistant",
                    "content": [
                        [
                            "type": "tool_use", "id": "t2", "name": "Bash",
                            "input": ["command": "date"],
                        ]
                    ],
                ],
            ],
        ]
        let child = try Read(ClaudeCodeChatReader(isSubagent: true), lines)
        #expect(child.current.map(\.name) == ["Inner"])
        #expect(child.steps.map(\.summary) == ["date"])
        let parent = try Read(ClaudeCodeChatReader(), lines)
        #expect(parent.reports.isEmpty && parent.steps.isEmpty)
    }

    @Test("The notification keeps tags in the result, and refuses any other text")
    func notificationText() throws {
        let body = "See <status>failed</status> and </result> in <usage>"
        let text = """
            <task-notification>
            <task-id>a1</task-id>
            <status>completed</status>
            <result>\(body)</result>
            <usage><tool_uses>x</tool_uses><duration_ms>5</duration_ms></usage>
            </task-notification>
            """
        let end = try #require(ClaudeTaskNotification(text))
        #expect(end.state == .done && end.result == body)
        #expect(end.durationMs == 5 && end.toolUseCount == nil && end.toolUseID == nil)
        let killed = text.replacing("<status>completed", with: "<status>killed")
        #expect(ClaudeTaskNotification(killed)?.state == .stopped)
        for other in [
            "", " " + text, "<task-notification>",
            "<task-notification><task-id>a</task-id></task-notification>",
            "<task-notification><status>completed</status></task-notification>",
        ] {
            #expect(ClaudeTaskNotification(other) == nil)
        }
        // The reader cuts a long result.
        let long = String(repeating: "x", count: ChatReaderText.stepBytes + 1)
        let read = try Read(
            ClaudeCodeChatReader(),
            [call("t1", "First"), launched("t1", "a1"), notification("a1", result: long)])
        #expect(read.current[0].result?.isTruncated == true)
        #expect(read.current[0].result?.text.utf8.count == ChatReaderText.stepBytes)
    }
}

@Suite("Ensemble Chat: subagents of Codex")
struct CodexSubagentTests {
    private static let secret = "gAAAA-secret"

    private func line(_ type: String, _ payload: [String: Any], at second: Int = 0) -> [String: Any]
    {
        [
            "type": type, "timestamp": String(format: "2026-01-02T10:00:%02d.000Z", second),
            "payload": payload,
        ]
    }

    private func collaboration(_ id: String, _ name: String, _ arguments: String = "{}")
        -> [String: Any]
    {
        line(
            "response_item",
            [
                "type": "function_call", "namespace": "collaboration", "name": name,
                "call_id": id, "arguments": arguments,
            ])
    }

    private func spawn(_ id: String, _ task: String) -> [String: Any] {
        collaboration(
            id, "spawn_agent", #"{"task_name":"\#(task)","message":"\#(Self.secret)"}"#)
    }

    private func output(_ id: String, _ text: String) -> [String: Any] {
        line("response_item", ["type": "function_call_output", "call_id": id, "output": text])
    }

    private func activity(
        _ kind: String, _ id: String, thread: String, path: String, at second: Int
    ) -> [String: Any] {
        let isStart = kind == "started"
        return line(
            "event_msg",
            [
                "type": "item_completed",
                "item": [
                    "type": "SubAgentActivity", "id": id, "kind": kind,
                    "agent_thread_id": thread, "agent_path": path,
                    "model": isStart ? "gpt-a" : NSNull(),
                ] as [String: Any],
            ], at: second)
    }

    private func message(_ path: String, _ kind: String, _ body: String) -> [String: Any] {
        line(
            "response_item",
            [
                "type": "agent_message", "author": path, "recipient": "/root",
                "content": [
                    [
                        "type": "input_text",
                        "text":
                            "Message Type: \(kind)\nTask name: /root\nSender: \(path)\nPayload:\n\(body)",
                    ],
                    ["type": "encrypted_content", "encrypted_content": Self.secret],
                ],
            ])
    }

    @Test("Two subagents: the start, the end with its time, then the result")
    func two() throws {
        let read = try Read(
            CodexChatReader(),
            [
                spawn("c1", "first"),
                activity("started", "c1", thread: "T1", path: "/root/first", at: 1),
                output("c1", #"{"task_name":"/root/first"}"#), spawn("c2", "second"),
                activity("started", "c2", thread: "T2", path: "/root/second", at: 4),
                output("c2", #"{"task_name":"/root/second"}"#),
                collaboration("w", "wait_agent", #"{"timeout_ms":25000}"#),
                line(
                    "event_msg",
                    [
                        "type": "item_completed",
                        "item": ["type": "CollabAgentToolCall", "id": "w", "tool": "wait"],
                    ]),
                output("w", #"{"message":"Wait completed.","timed_out":false}"#),
                message("/root/first", "MESSAGE", ""),
                activity("completed", "x1", thread: "T2", path: "/root/second", at: 20),
                activity("future", "x2", thread: "T1", path: "/root/first", at: 21),
                activity("completed", "x3", thread: "T9", path: "/root/other", at: 21),
                message("/root/second", "FINAL_ANSWER", "It is 10:00.\nPayload:\nmore"),
            ])
        #expect(read.steps.isEmpty && read.others == 0)
        #expect(
            read.current == [
                ChatSubagent(
                    callID: "c1", agentID: "T1", name: "first", model: "gpt-a", state: .working,
                    isBackground: true),
                ChatSubagent(
                    callID: "c2", agentID: "T2", name: "second", model: "gpt-a", state: .done,
                    isBackground: true, durationMs: 16_000,
                    result: ChatStepResult(text: "It is 10:00.\nPayload:\nmore")),
            ])
    }

    @Test("A spawn with no start is a step, and the encrypted text never shows")
    func failedSpawn() throws {
        let read = try Read(
            CodexChatReader(),
            [
                spawn("c1", "first"), output("c1", "no thread left"),
                collaboration(
                    "m", "send_message", #"{"target":"/root","message":"\#(Self.secret)"}"#),
                output("m", ""),
            ])
        #expect(read.reports.isEmpty)
        #expect(read.steps.map(\.toolName) == ["spawn_agent", "send_message", "send_message"])
        #expect(read.steps[0].result?.text == "no thread left")
        for step in read.steps {
            #expect(!step.summary.contains(Self.secret))
            #expect(step.detail?.contains(Self.secret) != true)
        }
    }

    // MARK: The second form

    private func threadStart(
        _ id: String, thread: String?, nickname: String = "Kepler", at second: Int = 0
    ) -> [String: Any] {
        line(
            "event_msg",
            [
                "type": "item_completed",
                "item": [
                    "type": "CollabAgentToolCall", "id": id, "tool": "spawn_agent",
                    "status": thread == nil ? "failed" : "completed", "sender_thread_id": "P",
                    "receiver_thread_ids": thread.map { [$0] } ?? [],
                    "receiver_agents": thread.map {
                        [["thread_id": $0, "agent_nickname": nickname]]
                    } ?? [],
                    "prompt": "Read the notes.\nThen write a list.", "model": "gpt-a",
                    "reasoning_effort": "low",
                    "agents_states": thread.map { [$0: "pending_init"] } ?? [:],
                ] as [String: Any],
            ], at: second)
    }

    private func threadEnd(_ thread: String, _ status: [String: Any], at second: Int = 0)
        throws -> [String: Any]
    {
        let body = String(
            decoding: try json(["agent_path": thread, "status": status]), as: UTF8.self)
        return line(
            "response_item",
            [
                "type": "message", "role": "user",
                "content": [
                    [
                        "type": "input_text",
                        "text": "<subagent_notification>\n\(body)\n</subagent_notification>",
                    ]
                ],
            ], at: second)
    }

    @Test("The second form: the start, a refused start, and the end with its result")
    func secondForm() throws {
        let read = try Read(
            CodexChatReader(),
            [
                threadStart("i1", thread: "T1", at: 1),
                threadStart("i2", thread: "T2", nickname: "Hopper", at: 2),
                threadStart("i3", thread: nil, at: 3),
                try threadEnd("T1", ["completed": "It is 10:00."], at: 21),
                // No other status was seen, so it says nothing.
                try threadEnd("T2", ["future": "x"], at: 22),
                try threadEnd("T9", ["completed": "Of another agent"], at: 23),
            ])
        #expect(read.steps.isEmpty && read.others == 0)
        #expect(
            read.current == [
                ChatSubagent(
                    callID: "i1", agentID: "T1", name: "Read the notes. Then write a list.",
                    type: "Kepler", model: "gpt-a", state: .done, isBackground: true,
                    durationMs: 20_000, result: ChatStepResult(text: "It is 10:00.")),
                ChatSubagent(
                    callID: "i2", agentID: "T2", name: "Read the notes. Then write a list.",
                    type: "Hopper", model: "gpt-a", state: .working, isBackground: true),
            ])
    }

    @Test("A subagent that both forms name shows one time")
    func bothForms() throws {
        let first = activity("started", "c1", thread: "T1", path: "/root/first", at: 1)
        let second = threadStart("i1", thread: "T1", at: 1)
        for lines in [[first, second], [second, first]] {
            let read = try Read(CodexChatReader(), lines)
            #expect(read.reports.count == 1)
            #expect(read.reports.first?.agentID == "T1")
        }
    }

    @Test("The own file of a subagent of the second form says when it is done")
    func secondFormFile() throws {
        func file(path: Any) throws -> Read {
            try Read(
                CodexChatReader(isSubagent: true), session: "T1",
                [
                    line(
                        "session_meta",
                        [
                            "id": "T1", "parent_thread_id": "P", "thread_source": "subagent",
                            "source": ["subagent": ["thread_spawn": ["agent_path": path]]],
                        ]),
                    line(
                        "event_msg",
                        [
                            "type": "task_started",
                            "turn_attribution": ["parent_turn_id": "turn-1"],
                        ]),
                    line(
                        "response_item",
                        [
                            "type": "custom_tool_call", "call_id": "s", "name": "exec",
                            "input": "date",
                        ]),
                    line("event_msg", ["type": "task_complete", "last_agent_message": "Done"]),
                ])
        }
        let second = try file(path: NSNull())
        #expect(second.steps.map(\.toolName) == ["exec"])
        #expect(second.reports == [.ownEnd()])
        // The session of the agent tells it in the first form.
        #expect(try file(path: "/root/first").reports.isEmpty)
    }

    @Test("The copy of the parent's history in the file of a subagent is skipped")
    func childFile() throws {
        func user(_ text: String) -> [String: Any] {
            line(
                "response_item",
                [
                    "type": "message", "role": "user",
                    "content": [["type": "input_text", "text": text]],
                ])
        }
        func settings(_ thread: String) -> [String: Any] {
            line(
                "event_msg",
                ["type": "thread_settings_applied", "thread_id": thread, "thread_settings": [:]])
        }
        func started(_ parent: Any) -> [String: Any] {
            line(
                "event_msg",
                ["type": "task_started", "turn_attribution": ["parent_turn_id": parent]])
        }
        let copy = [
            line("session_meta", ["id": "T1", "source": ["subagent": [:]]]),
            line("session_meta", ["id": "P", "source": "cli"]), settings("P"), started(NSNull()),
            user("The words of the user"), spawn("c1", "first"),
            line("event_msg", ["type": "turn_aborted"]),
        ]
        let own = [
            line(
                "response_item",
                [
                    "type": "custom_tool_call", "call_id": "s", "name": "exec", "input": "date",
                ])
        ]
        for start in [settings("T1"), started("turn-1")] {
            let read = try Read(
                CodexChatReader(isSubagent: true), session: "T1", copy + [start] + own)
            #expect(read.steps.map(\.toolName) == ["exec"])
            #expect(read.reports.isEmpty && read.others == 0)
        }
    }
}

@Suite("Ensemble Chat: subagents of Antigravity")
struct AntigravitySubagentTests {
    private static let first = "11111111-1111-4111-8111-111111111111"
    private static let second = "22222222-2222-4222-8222-222222222222"

    private func calls(_ roles: [String]) -> [String: Any] {
        [
            "type": "PLANNER_RESPONSE", "created_at": "2026-01-02T10:00:00Z",
            "tool_calls": roles.map {
                [
                    "name": "invoke_subagent",
                    "args": ["Role": $0, "TypeName": "self", "Prompt": "Do it"],
                ] as [String: Any]
            },
        ]
    }

    private func result(_ text: String, status: String = "DONE") -> [String: Any] {
        ["type": "GENERIC", "status": status, "content": "Created At: x\nCompleted At: y\n" + text]
    }

    private func started(_ id: String) -> [String: Any] {
        result(
            """
            Created the following subagent:
            {
              "conversationId":  "\(id)",
              "logAbsoluteUri":  "file:///elsewhere/\(id)/transcript.jsonl"
            }
            The subagent will send you a message when it has completed its task.
            """)
    }

    private func message(_ sender: String, _ text: String) -> [String: Any] {
        [
            "type": "SYSTEM_MESSAGE", "created_at": "2026-01-02T10:01:00Z",
            "content": """
            The following is a <SYSTEM_MESSAGE> not actually sent by the user.

            <SYSTEM_MESSAGE>
            [Message] timestamp=2026-01-02T10:00:22Z sender=\(sender) priority=HIGH content=\(text)
            </SYSTEM_MESSAGE>
            """,
        ]
    }

    @Test("The result of the call is the start, and the message is the end")
    func two() throws {
        let start = [calls(["One", "Two"]), started(Self.first), started(Self.second)]
        let working = try Read(AntigravityChatReader(), start)
        #expect(working.current.map(\.state) == [.working, .working])
        #expect(working.current.map(\.agentID) == [Self.first, Self.second])
        #expect(working.steps.isEmpty)
        let read = try Read(
            AntigravityChatReader(),
            start + [
                [
                    "type": "SYSTEM_MESSAGE",
                    "content": "<SYSTEM_MESSAGE>\nStop hook\n</SYSTEM_MESSAGE>",
                ],
                message("\(Self.first)/task-7", "A command ended"),
                message(Self.second, "It is\ncontent=10:00."),
            ])
        #expect(
            read.current == [
                ChatSubagent(
                    callID: "0-0", agentID: Self.first, name: "One", type: "self",
                    state: .working, isBackground: true),
                ChatSubagent(
                    callID: "0-1", agentID: Self.second, name: "Two", type: "self", state: .done,
                    isBackground: true, durationMs: 22_000,
                    result: ChatStepResult(text: "It is\ncontent=10:00.")),
            ])
    }

    @Test("A failed call is a failed subagent")
    func failed() throws {
        let read = try Read(
            AntigravityChatReader(), [calls(["One"]), result("No room", status: "ERROR")])
        #expect(read.current.map(\.state) == [.failed])
        #expect(read.current[0].agentID == nil && read.current[0].result?.text == "No room")
    }
}

@Suite("Ensemble Chat: subagents of Grok Build")
struct GrokSubagentTests {
    private func task(_ id: String, _ prompt: String, background: Bool = false) -> [String: Any] {
        [
            "type": "tool_use", "id": id, "name": "CallDynamicTool",
            "input": [
                "namespace": "cursor", "toolName": "Task",
                "arguments": [
                    "description": "Task \(id)", "subagent_type": "general", "prompt": prompt,
                    "run_in_background": background,
                ],
            ],
        ]
    }

    private func line(_ items: [[String: Any]]) -> [String: Any] {
        ["role": "assistant", "message": ["content": items]]
    }

    @Test("The next line of the agent is the end, but not of one in the background")
    func ends() throws {
        let start = [line([task("g1", "Do it"), task("g2", "Do it", background: true)])]
        let working = try Read(GrokChatReader(), start)
        #expect(working.current.map(\.state) == [.working, .working])
        #expect(working.current.map(\.name) == ["Task g1", "Task g2"])
        #expect(working.current[0].promptDigest == ChatSubagent.digest(ofPrompt: " Do it\n"))
        #expect(working.steps.isEmpty)
        let done = try Read(
            GrokChatReader(), start + [line([["type": "text", "text": "Both ended"]])])
        #expect(done.current.map(\.state) == [.done, .working])
        #expect(done.others == 1)
    }

    @Test("Only the file of a subagent has an end of its own")
    func ownEnd() throws {
        let end: [String: Any] = ["type": "turn_ended", "status": "success"]
        let child = try Read(GrokChatReader(isSubagent: true), [end])
        #expect(child.reports.map(\.isOwnReport) == [true])
        #expect(try Read(GrokChatReader(), [end]).reports.isEmpty)
        let other = try Read(
            GrokChatReader(isSubagent: true), [["type": "turn_ended", "status": "new"]])
        #expect(other.reports.isEmpty)
    }
}

@Suite("Ensemble Chat: the open subagents of a reader")
struct ChatSubagentCallsTests {
    @Test("The oldest call goes when there are too many")
    func limit() {
        var calls = ChatSubagentCalls()
        for number in 0...ChatSubagentCalls.limit {
            calls.open(
                ChatSubagent(
                    callID: "c\(number)", agentID: "a\(number)", name: "n", state: .working),
                at: nil)
        }
        #expect(!calls.contains(callID: "c0") && calls.callID(agentID: "a0") == nil)
        #expect(calls.contains(callID: "c1") && calls.callID(agentID: "a1") == "c1")
        #expect(calls.update("c0") { it, _ in it.state = .done } == nil)
    }
}
