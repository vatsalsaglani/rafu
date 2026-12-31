import Foundation
import Testing

@testable import RafuCore

// Every value here is invented. The key names are those of real session files,
// read on 2026-12-23 for their names only.

private let peerID = "7A1B2C3D-0000-4000-8000-000000000001"

/// What Rafu's bridge writes for one message.
private func framed(_ text: String, mention: String? = "@builder") -> String {
    CanvasBridgeMessage(id: "m1", source: peerID, text: text, sourceMention: mention).framedText
}

private func json(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}

/// Runs whole lines through a reader, as the feed does.
private func read(_ reader: some ChatLineReader, _ lines: [[String: Any]]) throws -> [ChatEvent] {
    var reader = reader
    var result: [ChatEvent] = []
    for (number, line) in lines.enumerated() {
        let entry = try #require(AgentHistoryJSON.object(json(line)))
        var events = ChatLineEvents(sessionID: "s", line: UInt64(number))
        reader.read(entry, into: &events)
        result += events.events
    }
    return result
}

private func received(
    _ text: String, from name: String = "@builder", _ form: ChatPeerMessage.Form
) -> ChatEvent.Kind {
    .peerMessage(
        ChatPeerMessage(
            direction: .received, peerName: name, text: text, state: .delivered, form: form))
}

@Suite("Ensemble Chat: Claude Code lines")
struct ClaudeCodeChatReaderTests {
    private func user(_ content: Any, _ extra: [String: Any] = [:]) -> [String: Any] {
        var line: [String: Any] = [
            "type": "user", "isSidechain": false, "timestamp": "2026-01-02T10:00:00.000Z",
            "message": ["role": "user", "content": content],
        ]
        line.merge(extra) { $1 }
        return line
    }

    private func assistant(_ blocks: [[String: Any]], usage: [String: Any]? = nil) -> [String: Any]
    {
        var message: [String: Any] = ["role": "assistant", "content": blocks]
        message["usage"] = usage
        return ["type": "assistant", "timestamp": "2026-01-02T10:00:01.000Z", "message": message]
    }

    @Test("A reply has the folder of its line")
    func folder() throws {
        func reply(_ text: String, _ cwd: Any?) -> [String: Any] {
            var line = assistant([["type": "text", "text": text]])
            line["cwd"] = cwd
            return line
        }
        let events = try read(
            ClaudeCodeChatReader(),
            [
                reply("a", nil), reply("b", "/p/app"), reply("c", "/p/fix"),
                // It stays when a line has none, or one that is no folder.
                reply("d", nil), reply("e", 4), reply("f", "p/fix"), user("Hello", ["cwd": "/p"]),
            ])
        #expect(
            events.map(\.folder) == [nil, "/p/app", "/p/fix", "/p/fix", "/p/fix", "/p/fix", nil])
        #expect(!"\(events[1])".contains("app"))
    }

    @Test("A reply of Codex has the folder of its turn")
    func codexFolder() throws {
        func reply(_ text: String) -> [String: Any] {
            [
                "type": "response_item",
                "payload": [
                    "type": "message", "role": "assistant",
                    "content": [["type": "output_text", "text": text]],
                ],
            ]
        }
        let events = try read(
            CodexChatReader(),
            [
                ["type": "session_meta", "payload": ["id": "s", "cwd": "/p/app"]], reply("a"),
                ["type": "turn_context", "payload": ["cwd": "/p/fix"]], reply("b"),
            ])
        #expect(events.map(\.folder) == ["/p/app", "/p/fix"])
    }

    @Test("An empty thinking block has no text")
    func thinking() throws {
        let events = try read(
            ClaudeCodeChatReader(),
            [
                assistant([["type": "thinking", "thinking": "", "signature": "x"]]),
                assistant([["type": "thinking", "thinking": "A plan"]]),
            ])
        #expect(events.map(\.kind) == [.thinking(text: nil), .thinking(text: "A plan")])
    }

    @Test("A call and its result are two steps with one id, and the second is complete")
    func steps() throws {
        let events = try read(
            ClaudeCodeChatReader(),
            [
                assistant([
                    ["type": "text", "text": "I look."],
                    ["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "ls"]],
                ]),
                user([
                    [
                        "type": "tool_result", "tool_use_id": "t1", "content": "no such file",
                        "is_error": true,
                    ]
                ]),
            ])
        try #require(events.count == 3)
        #expect(events[0].kind == .agentReply(text: "I look."))
        guard case .step(let call) = events[1].kind, case .step(let done) = events[2].kind else {
            Issue.record("Expected two steps")
            return
        }
        #expect(call.callID == "t1" && call.result == nil && call.summary == "ls")
        #expect(done.callID == "t1" && done.toolName == "Bash" && done.summary == "ls")
        #expect(done.detail == call.detail)
        #expect(done.result == ChatStepResult(text: "no such file") && done.isError)
        #expect(events.map(\.id.line) == [0, 0, 1] && events.map(\.id.part) == [0, 1, 0])
        #expect(events.map(\.order) == events.map(\.order).sorted())
    }

    @Test("A channel line from Rafu is a peer message")
    func channel() throws {
        let origin: [String: Any] = ["kind": "channel", "server": "rafu"]
        let open = #"<channel source="rafu" message_id="m1" source_id="\#(peerID)""#
        let new = open + #" source_mention="@builder">"# + "\n\(framed("Is it 1 < 2?"))\n</channel>"
        let old = open + ">\nPlain text\n</channel>"
        let events = try read(
            ClaudeCodeChatReader(),
            [
                user(new, ["isMeta": true, "origin": origin]),
                user(old, ["isMeta": true, "origin": origin]),
                user(new, ["isMeta": true, "origin": ["kind": "channel", "server": "other"]]),
                user("Injected", ["isMeta": true]),
            ])
        #expect(
            events.map(\.kind) == [
                received("Is it 1 < 2?", .channelUserLine),
                received("Plain text", from: peerID, .channelUserLine),
            ])
    }

    @Test("A line taken from the queue during a turn is not lost")
    func queuedCommand() throws {
        func queued(_ prompt: Any, _ extra: [String: Any]) -> [String: Any] {
            var attachment: [String: Any] = [
                "type": "queued_command", "commandMode": "prompt", "prompt": prompt,
            ]
            attachment.merge(extra) { $1 }
            return ["type": "attachment", "attachment": attachment]
        }
        let channel = #"<channel source="rafu" message_id="m1">"# + "\n\(framed("Go"))\n</channel>"
        let events = try read(
            ClaudeCodeChatReader(),
            [
                queued("Also do this", ["origin": ["kind": "human"]]),
                queued(
                    [["type": "text", "text": "See this"], ["type": "image", "source": [:]]],
                    ["origin": ["kind": "human"]]),
                queued(
                    channel, ["isMeta": true, "origin": ["kind": "channel", "server": "rafu"]]),
                queued(
                    "<task-notification>x</task-notification>",
                    ["commandMode": "task-notification", "origin": ["kind": "task-notification"]]),
                queued("No origin", [:]),
                ["type": "attachment", "attachment": ["type": "date"]],
            ])
        #expect(
            events.map(\.kind) == [
                .userMessage(text: "Also do this", attachments: []),
                .userMessage(text: "See this", attachments: []),
                received("Go", .channelUserLine),
            ])
    }

    @Test("A compaction is one event and never a user message")
    func compaction() throws {
        let boundary: [String: Any] = ["type": "system", "subtype": "compact_boundary"]
        let summary = user("The summary", ["isCompactSummary": true])
        let events = try read(
            ClaudeCodeChatReader(),
            [
                boundary, ["type": "data-flow-records"], summary,
                boundary, user("Next"),
            ])
        #expect(
            events.map(\.kind) == [
                .compaction(summary: "The summary"), .compaction(summary: nil),
                .userMessage(text: "Next", attachments: []),
            ])
        // The held boundary keeps the number of its own line.
        #expect(events.map(\.id.line) == [2, 3, 4])
        #expect(events.map(\.order) == events.map(\.order).sorted())
    }

    @Test("A derived-from record gives no session change")
    func derivedFrom() throws {
        let events = try read(
            ClaudeCodeChatReader(),
            [["type": "derived-from", "sessions": [["type": "x", "id": "old", "via": "y"]]]])
        #expect(events.isEmpty)
    }

    @Test("Commands show; injected lines, notifications and sidechains do not")
    func userLines() throws {
        let events = try read(
            ClaudeCodeChatReader(),
            [
                user(
                    "<command-name>/review</command-name><command-args>all</command-args>",
                    ["origin": ["kind": "human"]]),
                user("Hello", ["origin": ["kind": "human"]]),
                user([["type": "image", "source": [:]]]),
                user("A note", ["origin": ["kind": "task-notification"]]),
                user("<system-reminder>x</system-reminder>"),
                user("Side", ["isSidechain": true]),
                ["type": "future-type"],
            ])
        #expect(
            events.map(\.kind) == [
                .userMessage(text: "/review all", attachments: []),
                .userMessage(text: "Hello", attachments: []),
                .userMessage(text: "[Image]", attachments: []),
            ])
    }

    @Test("The tags around a long paste go, and only that exact form")
    func pastedContent() throws {
        let open = #"<pasted_content id="f244">"#
        let close = #"</pasted_content id="f244">"#
        func text(_ content: String) throws -> String? {
            let events = try read(ClaudeCodeChatReader(), [user(content)])
            guard case .userMessage(let text, _)? = events.first?.kind else { return nil }
            return text
        }
        #expect(try text("\n\n\(open)\nLine one\nLine two\n\(close)\n") == "Line one\nLine two")
        #expect(try text("Look: \(open)\nBody\n\(close)\nthanks") == "Look: Body\nthanks")
        // The user pasted a tag. It is still the text of the user.
        #expect(try text("\(open)\n<note>x</note>\n\(close)") == "<note>x</note>")
        for other in [
            "See \(open)\nno end", "See \(open)\nx\n</pasted_content>",
            "See \(open)\nx\n</pasted_content id=\"a1\">",
            "See <pasted_content id=\"\">\nx\n</pasted_content id=\"\">",
        ] {
            #expect(try text(other) == other)
        }
    }

    @Test("Usage is the sum of the token figures, one time for each change")
    func usage() throws {
        let usage = [
            "input_tokens": 1, "cache_creation_input_tokens": 20, "cache_read_input_tokens": 300,
            "output_tokens": 4000,
        ]
        let block = ["type": "text", "text": "a"]
        let events = try read(
            ClaudeCodeChatReader(),
            [assistant([block], usage: usage), assistant([block], usage: usage)])
        #expect(
            events.map(\.kind) == [
                .agentReply(text: "a"),
                .usage(
                    ChatUsage(
                        tokens: 4321, input: 1, cacheRead: 300, cacheWrite: 20, output: 4000,
                        scope: .lastCall)),
                .agentReply(text: "a"),
            ])
    }

    @Test("The model and the effort come one time for each change, and never from a side line")
    func settings() throws {
        func line(_ model: String, _ effort: String?, side: Bool = false) -> [String: Any] {
            var line: [String: Any] = [
                "type": "assistant", "isSidechain": side,
                "message": ["role": "assistant", "model": model, "content": [[String: Any]]()],
            ]
            line["effort"] = effort
            return line
        }
        let events = try read(
            ClaudeCodeChatReader(),
            [
                line("claude-opus-5-6", "high"), line("claude-opus-5-6", "high"),
                line("<synthetic>", nil), line("claude-haiku-5-1", "low", side: true),
                line("claude-opus-5-6", "high"), line("claude-opus-5-6", "low"),
            ])
        #expect(
            events.map(\.kind)
                == ["high", "low"].map {
                    .settings(
                        ChatAgentSettings(
                            program: .claudeCode, model: "claude-opus-5-6", effort: $0))
                })
    }
}

@Suite("Ensemble Chat: Codex lines")
struct CodexChatReaderTests {
    private func item(_ payload: [String: Any]) -> [String: Any] {
        ["type": "response_item", "timestamp": "2026-01-02T10:00:00.000Z", "payload": payload]
    }

    private func message(_ role: String, _ texts: String..., image: Bool = false) -> [String: Any] {
        var content: [[String: Any]] = texts.map { ["type": "input_text", "text": $0] }
        if image { content.append(["type": "input_image", "image_url": "data:"]) }
        return item(["type": "message", "role": role, "content": content])
    }

    @Test("Typed text, a peer message and injected context are told apart")
    func userLines() throws {
        let events = try read(
            CodexChatReader(),
            [
                message("user", "<environment_context>x</environment_context>"),
                message("user", "# AGENTS.md instructions for /work"),
                message("developer", "Rules"),
                message("user", "Hello"),
                message("user", "See this", image: true),
                message("user", image: true),
                message("user", framed("Two\nlines")),
                message("user", "Ensemble message from my boss: hi"),
                message("assistant", "Done"),
            ])
        #expect(
            events.map(\.kind) == [
                .userMessage(text: "Hello", attachments: []),
                .userMessage(text: "See this", attachments: []),
                .userMessage(text: "[Image]", attachments: []),
                received("Two\nlines", .prefixedUserLine),
                .userMessage(text: "Ensemble message from my boss: hi", attachments: []),
                .agentReply(text: "Done"),
            ])
        #expect(events.allSatisfy { $0.timestamp != nil })
    }

    @Test("A compacted record is a compaction, also with an empty message")
    func compacted() throws {
        let events = try read(
            CodexChatReader(),
            [
                ["type": "compacted", "payload": ["message": "", "replacement_history": []]],
                ["type": "compacted", "payload": ["message": "Short"]],
            ])
        #expect(events.map(\.kind) == [.compaction(summary: nil), .compaction(summary: "Short")])
    }

    @Test("A token count gives tokens, window and the fuller limit, one time for each change")
    func usage() throws {
        func count(_ info: Any, secondary: Any = NSNull()) -> [String: Any] {
            [
                "type": "event_msg",
                "payload": [
                    "type": "token_count", "info": info,
                    "rate_limits": ["primary": ["used_percent": 12.5], "secondary": secondary],
                ],
            ]
        }
        let info: [String: Any] = [
            "total_token_usage": ["total_tokens": 900_000],
            "last_token_usage": [
                "input_tokens": 4_600, "cached_input_tokens": 4_000,
                "cache_write_input_tokens": 7, "output_tokens": 400,
                "reasoning_output_tokens": 90, "total_tokens": 5_000,
            ], "model_context_window": 200_000,
        ]
        let events = try read(
            CodexChatReader(),
            [
                count(NSNull()), count(info), count(info),
                count(info, secondary: ["used_percent": 40.0]),
            ])
        #expect(
            events.map(\.kind) == [
                usage(12.5), usage(40),
            ])
    }

    /// The cached input is not in the new input.
    private func usage(_ limit: Double) -> ChatEvent.Kind {
        .usage(
            ChatUsage(
                tokens: 5_000, contextWindow: 200_000, limitPercent: limit, input: 600,
                cacheRead: 4_000, output: 400, scope: .lastCall))
    }

    @Test("The model and the effort of a turn come one time for each change")
    func settings() throws {
        func turn(_ model: String, _ effort: String) -> [String: Any] {
            ["type": "turn_context", "payload": ["model": model, "effort": effort]]
        }
        let events = try read(
            CodexChatReader(),
            [turn("gpt-a", "low"), turn("gpt-a", "low"), turn("gpt-b", "low")])
        #expect(
            events.map(\.kind)
                == ["gpt-a", "gpt-b"].map {
                    .settings(ChatAgentSettings(program: .codex, model: $0, effort: "low"))
                })
    }

    @Test("The speed comes from the applied settings, before and after the turn line")
    func speed() throws {
        func applied(_ tier: String?) -> [String: Any] {
            var settings: [String: Any] = ["model": "gpt-a"]
            settings["service_tier"] = tier
            return [
                "type": "event_msg",
                "payload": ["type": "thread_settings_applied", "thread_settings": settings],
            ]
        }
        let turn: [String: Any] = [
            "type": "turn_context", "payload": ["model": "gpt-a", "effort": "low"],
        ]
        let events = try read(
            CodexChatReader(),
            [
                applied("priority"), turn, applied("priority"), applied("default"), turn,
                applied(nil),
            ])
        #expect(
            events.map(\.kind)
                == [CodexSpeed.fast, .normal, nil].map {
                    .settings(
                        ChatAgentSettings(
                            program: .codex, model: "gpt-a", effort: "low", speed: $0))
                })
    }

    @Test("A call and its output are one step, and an event line adds nothing")
    func steps() throws {
        let events = try read(
            CodexChatReader(),
            [
                item([
                    "type": "function_call", "call_id": "c1", "name": "shell",
                    "arguments": #"{"command":"ls"}"#,
                ]),
                item([
                    "type": "function_call_output", "call_id": "c1",
                    "output": #"{"output":"bad","metadata":{"exit_code":1}}"#,
                ]),
                item(["type": "reasoning", "summary": [], "encrypted_content": "x"]),
                ["type": "event_msg", "payload": ["type": "agent_message", "message": "again"]],
                ["type": "world_state", "payload": [:]],
            ])
        let steps = events.compactMap { if case .step(let step) = $0.kind { step } else { nil } }
        #expect(events.count == 2)
        #expect(steps.map(\.callID) == ["c1", "c1"])
        #expect(steps.map(\.summary) == ["ls", "ls"])
        #expect(steps.last?.result?.text == "bad" && steps.last?.isError == true)
    }
}

@Suite("Ensemble Chat: Antigravity lines")
struct AntigravityChatReaderTests {
    private static let times =
        "Created At: 2026-01-02T10:00:00Z\nCompleted At: 2026-01-02T10:00:01Z\n"

    private func calls(_ calls: [[String: Any]], _ extra: [String: Any] = [:]) -> [String: Any] {
        var line: [String: Any] = [
            "type": "PLANNER_RESPONSE", "created_at": "2026-01-02T10:00:00Z", "tool_calls": calls,
        ]
        line.merge(extra) { $1 }
        return line
    }

    private func result(_ content: String, status: String = "DONE") -> [String: Any] {
        [
            "type": "GENERIC", "status": status, "created_at": "2026-01-02T10:00:02Z",
            "content": Self.times + content,
        ]
    }

    private var receive: [String: Any] {
        [
            "name": "call_mcp_tool",
            "args": ["ServerName": "rafu", "ToolName": "receive_messages", "Arguments": [:]],
        ]
    }

    @Test("A result of receive_messages is a peer message; an empty inbox shows nothing")
    func peerMessage() throws {
        let events = try read(
            AntigravityChatReader(),
            [
                calls([receive]), result(Self.times + framed("Check it", mention: nil)),
                calls([receive]), result("No message waits."),
            ])
        #expect(events.map(\.kind) == [received("Check it", from: peerID, .receiveToolResult)])
    }

    @Test("A failed receive_messages shows as a step")
    func failedReceive() throws {
        let events = try read(
            AntigravityChatReader(), [calls([receive]), result("refused", status: "ERROR")])
        try #require(events.count == 1)
        guard case .step(let step) = events[0].kind else {
            Issue.record("Expected a step")
            return
        }
        #expect(step.toolName == "receive_messages" && step.isError)
    }

    @Test("update_steps is a task list, and the results go to the right calls")
    func taskList() throws {
        let events = try read(
            AntigravityChatReader(),
            [
                calls([
                    [
                        "name": "update_steps",
                        "args": [
                            "steps": [
                                ["title": "One", "status": "done"],
                                ["title": "Two", "status": "in_progress"],
                                ["title": "Three", "status": "pending"],
                                ["title": "Four", "status": "new"],
                            ]
                        ],
                    ],
                    ["name": "run_command", "args": ["CommandLine": "ls"]],
                    ["name": "read_file", "args": ["Path": "/work/a"]],
                ]),
                result("Updated"), result("file list"), result("file text"),
            ])
        try #require(events.count == 5)
        #expect(
            events[0].kind
                == .taskList([
                    ChatTask(title: "One", state: .completed),
                    ChatTask(title: "Two", state: .inProgress),
                    ChatTask(title: "Three", state: .pending),
                    ChatTask(title: "Four", state: .other),
                ]))
        let steps = events.compactMap { if case .step(let step) = $0.kind { step } else { nil } }
        #expect(steps.map(\.summary) == ["ls", "/work/a", "ls", "/work/a"])
        #expect(steps[2].result?.text == "file list" && steps[3].result?.text == "file text")
        #expect(steps[0].callID == steps[2].callID && steps[1].callID == steps[3].callID)
        #expect(steps[0].callID != nil && steps[0].callID != steps[1].callID)
    }

    @Test("Typed text, thinking, reply and usage")
    func reply() throws {
        let events = try read(
            AntigravityChatReader(),
            [
                [
                    "type": "USER_INPUT",
                    "content":
                        "<USER_REQUEST>\nHello\n</USER_REQUEST>\n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>",
                ],
                calls(
                    [],
                    [
                        "thinking": "Hm", "content": "Hi", "model": "gemini-a-medium",
                        "input_tokens": 10,
                        "cache_read_tokens": 500, "output_tokens": 3,
                    ]),
                ["type": "SYSTEM_MESSAGE", "content": "x"], ["type": "CHECKPOINT", "content": "x"],
            ])
        #expect(
            events.map(\.kind) == [
                .userMessage(text: "Hello", attachments: []), .thinking(text: "Hm"),
                .agentReply(text: "Hi"),
                .usage(
                    ChatUsage(
                        tokens: 513, input: 10, cacheRead: 500, output: 3, scope: .lastCall)),
                .settings(ChatAgentSettings(program: .antigravity, model: "gemini-a-medium")),
            ])
        #expect(events[1].timestamp != nil)
    }
}

@Suite("Ensemble Chat: Grok Build lines")
struct GrokChatReaderTests {
    private func line(_ role: String, _ items: [[String: Any]]) -> [String: Any] {
        ["role": role, "message": ["content": items]]
    }

    private func call(_ tool: String, _ arguments: [String: Any]) -> [String: Any] {
        [
            "type": "tool_use", "id": "g1", "name": "CallDynamicTool",
            "input": ["namespace": "n", "toolName": tool, "arguments": arguments],
        ]
    }

    @Test("Text and steps have no time and no result")
    func lines() throws {
        let events = try read(
            GrokChatReader(),
            [
                line(
                    "user",
                    [
                        [
                            "type": "text",
                            "text": "<timestamp>x</timestamp><user_query>Hello</user_query>",
                        ]
                    ]
                ),
                line(
                    "assistant",
                    [
                        ["type": "text", "text": "I think, then reply."],
                        [
                            "type": "tool_use", "id": "g0", "name": "Shell",
                            "input": ["command": "ls"],
                        ],
                    ]),
                line("system", [["type": "text", "text": "x"]]),
            ])
        try #require(events.count == 3)
        #expect(events[0].kind == .userMessage(text: "Hello", attachments: []))
        #expect(events[1].kind == .agentReply(text: "I think, then reply."))
        guard case .step(let step) = events[2].kind else {
            Issue.record("Expected a step")
            return
        }
        #expect(step.callID == "g0" && step.summary == "ls" && step.result == nil)
        #expect(events.allSatisfy { $0.timestamp == nil })
    }

    @Test("TodoWrite is a task list, and a merge changes items by id")
    func taskList() throws {
        let events = try read(
            GrokChatReader(),
            [
                line(
                    "assistant",
                    [
                        call(
                            "TodoWrite",
                            [
                                "merge": false,
                                "todos": [
                                    ["id": "1", "content": "One", "status": "in_progress"],
                                    ["id": "2", "content": "Two", "status": "pending"],
                                ],
                            ])
                    ]),
                line(
                    "assistant",
                    [
                        call(
                            "TodoWrite",
                            [
                                "merge": true,
                                "todos": [
                                    ["id": "1", "status": "completed"],
                                    ["id": "9", "status": "completed"],
                                ],
                            ])
                    ]),
            ])
        #expect(
            events.map(\.kind) == [
                .taskList([
                    ChatTask(title: "One", state: .inProgress),
                    ChatTask(title: "Two", state: .pending),
                ]),
                .taskList([
                    ChatTask(title: "One", state: .completed),
                    ChatTask(title: "Two", state: .pending),
                ]),
            ])
    }

    @Test("receive_messages is a step and never a peer message")
    func noPeerMessage() throws {
        let events = try read(
            GrokChatReader(), [line("assistant", [call("receive_messages", [:])])])
        try #require(events.count == 1)
        guard case .step(let step) = events[0].kind else {
            Issue.record("Expected a step")
            return
        }
        #expect(step.toolName == "receive_messages")
    }
}

@Suite("Ensemble Chat: reader text")
struct ChatReaderTextTests {
    @Test("A cut keeps whole characters and says so")
    func cut() {
        #expect(ChatReaderText.cut("aé", bytes: 2).text == "a")
        #expect(ChatReaderText.cut("aé", bytes: 2).isTruncated)
        #expect(ChatReaderText.cut("aé", bytes: 3).text == "aé")
        #expect(!ChatReaderText.cut("aé", bytes: 3).isTruncated)
    }

    @Test("Rafu's first line is read in each of its forms")
    func frames() throws {
        func name(_ message: CanvasBridgeMessage) -> String? {
            ChatPeerFrame.message(in: message.framedText, form: .bridgeLog)?.peerName
        }
        #expect(
            name(.init(id: "1", source: peerID, text: "x", sourceMention: "@a-1")) == "@a-1")
        #expect(name(.init(id: "1", source: "?", text: "x", sourceMention: "@a-1")) == "@a-1")
        #expect(name(.init(id: "1", source: peerID, text: "x")) == peerID)
        #expect(name(.init(id: "1", source: "?", text: "x")) == "a connected peer")
        #expect(ChatPeerFrame.message(in: "Hello", form: .bridgeLog) == nil)
    }
}
