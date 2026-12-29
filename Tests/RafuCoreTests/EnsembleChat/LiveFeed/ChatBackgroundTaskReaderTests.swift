import Foundation
import Testing

@testable import RafuCore

// Every value here is invented. The key names and the order of the lines are
// those of real session files, read on 2026-12-29.

private func json(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}

private struct Read {
    var tasks: [ChatBackgroundTask] = []
    var steps: [ChatStep] = []
    var subagents: [ChatSubagent] = []
    var others = 0

    /// The newest report of each task, in the order of the starts.
    var current: [ChatBackgroundTask] {
        tasks.reduce(into: []) { result, task in
            if let index = result.firstIndex(where: { $0.callID == task.callID }) {
                result[index] = task
            } else {
                result.append(task)
            }
        }
    }

    init(_ reader: some ChatLineReader, _ lines: [[String: Any]]) throws {
        var reader = reader
        for (number, line) in lines.enumerated() {
            let entry = try #require(AgentHistoryJSON.object(json(line)))
            var events = ChatLineEvents(sessionID: "s", line: UInt64(number))
            reader.read(entry, into: &events)
            for event in events.events {
                switch event.kind {
                case .backgroundTask(let task): tasks.append(task)
                case .step(let step): steps.append(step)
                case .subagent(let subagent): subagents.append(subagent)
                default: others += 1
                }
            }
        }
    }
}

private func time(_ second: Int) -> String {
    String(format: "2026-01-02T10:%02d:%02d.000Z", second / 60, second % 60)
}

@Suite("Ensemble Chat: background commands and monitors of Claude Code")
struct ClaudeBackgroundTaskTests {
    private static let session = "11111111-1111-4111-8111-111111111111"

    private static func path(_ id: String) -> String {
        "/private/tmp/claude-\(getuid())/-work-app/\(session)/tasks/\(id).output"
    }

    private func call(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] {
        [
            "type": "assistant", "timestamp": time(0),
            "message": [
                "role": "assistant",
                "content": [["type": "tool_use", "id": id, "name": name, "input": input]],
            ],
        ]
    }

    private func bash(_ id: String, _ description: String? = "Run the tests") -> [String: Any] {
        var input: [String: Any] = ["command": "make test", "run_in_background": true]
        input["description"] = description
        return call(id, "Bash", input)
    }

    private func result(_ id: String, _ value: [String: Any], at second: Int = 1)
        -> [String: Any]
    {
        [
            "type": "user", "timestamp": time(second),
            "message": [
                "role": "user",
                "content": [
                    [
                        "type": "tool_result", "tool_use_id": id, "content": "text",
                        "is_error": false,
                    ]
                ],
            ],
            "toolUseResult": value,
        ]
    }

    private func started(_ id: String, _ task: String, _ extra: [String: Any] = [:])
        -> [String: Any]
    {
        result(
            id,
            [
                "stdout": "", "stderr": "", "interrupted": false, "isImage": false,
                "noOutputExpected": false, "backgroundTaskId": task,
                "backgroundOutputPath": Self.path(task),
            ].merging(extra) { $1 })
    }

    private func notification(_ body: String, at second: Int) -> [String: Any] {
        [
            "type": "user", "timestamp": time(second), "origin": ["kind": "task-notification"],
            "message": [
                "role": "user", "content": "<task-notification>\n\(body)\n</task-notification>",
            ],
        ]
    }

    private func end(_ task: String, _ status: String, _ summary: String, at second: Int)
        -> [String: Any]
    {
        notification(
            """
            <task-id>\(task)</task-id>
            <output-file>\(Self.path(task))</output-file>
            <status>\(status)</status>
            <summary>\(summary)</summary>
            """, at: second)
    }

    @Test("A command: the start, and each kind of end with its exit code")
    func ends() throws {
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                bash("t1"), started("t1", "babc12345"),
                bash("t2"), started("t2", "bbbb22222", ["timedOutAfterMs": 120_000]),
                bash("t3", nil), started("t3", "bccc33333"),
                bash("t4"), started("t4", "bddd44444"),
                end(
                    "babc12345", "completed",
                    #"Background command "echo "<status>failed</status>"; make" completed (exit code 0)"#,
                    at: 43),
                end(
                    "bbbb22222", "completed",
                    #"Background command "x" completed (exit code 1: No matches found)"#, at: 61),
                end(
                    "bccc33333", "failed",
                    "Background command \"a\nb\" failed with exit code 2", at: 11),
            ])
        // The step came first, and the task takes its place.
        #expect(read.steps.count == 4 && read.steps.allSatisfy { $0.result == nil })
        #expect(read.others == 0)
        #expect(read.current.map(\.state) == [.done, .done, .failed, .working])
        #expect(read.current.map(\.exitCode) == [0, 1, 2, nil])
        #expect(read.current.map(\.durationMs) == [42_000, 60_000, 10_000, nil])
        #expect(
            read.current.map(\.name)
                == ["Run the tests", "Run the tests", "make test", "Run the tests"])
        let first = try #require(read.current.first)
        #expect(first.callID == "t1" && first.taskID == "babc12345" && first.kind == .command)
        #expect(first.command == "make test")
        #expect(first.output?.path == Self.path("babc12345"))
    }

    @Test("The agent stops a command, and no later line is needed")
    func stopped() throws {
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                bash("t1"), started("t1", "babc12345"),
                call("k", "TaskStop", ["task_id": "babc12345"]),
                result(
                    "k",
                    [
                        "command": "make test", "message": "ok", "task_id": "babc12345",
                        "task_type": "local_bash",
                    ], at: 31),
            ])
        #expect(read.current.map(\.state) == [.stopped])
        #expect(read.current.first?.durationMs == 30_000)
        #expect(read.steps.map(\.toolName) == ["Bash", "TaskStop", "TaskStop"])
    }

    @Test("After a compaction, a command that Rafu did not see start has a row")
    func afterCompaction() throws {
        func status(_ task: String, _ state: String = "running", type: String = "local_bash")
            -> [String: Any]
        {
            [
                "type": "attachment", "timestamp": time(100),
                "attachment": [
                    "type": "task_status", "taskId": task, "taskType": type, "status": state,
                    "description": "Watch the log", "deltaSummary": NSNull(),
                    "outputFilePath": Self.path(task),
                    "shell": ["command": "tail -f log", "kind": "bash", "toolUseId": "t0"],
                ] as [String: Any],
            ]
        }
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                bash("t1"), started("t1", "babc12345"), status("babc12345"), status("bnew00000"),
                status("agent00000", type: "local_agent"), status("bold00000", "completed"),
                end(
                    "bnew00000", "completed", #"Background command "x" completed (exit code 0)"#,
                    at: 160),
            ])
        #expect(read.current.map(\.taskID) == ["babc12345", "bnew00000"])
        let task = try #require(read.current.last)
        #expect(task.callID == "t0" && task.name == "Watch the log")
        #expect(task.state == .done && task.exitCode == 0)
        // Its start is not known, so it has no time.
        #expect(!task.isStartKnown && task.durationMs == nil)
        #expect(read.others == 0)
    }

    private func monitor(_ id: String, _ task: String, persistent: Bool = false)
        -> [[String: Any]]
    {
        [
            call(
                id, "Monitor",
                ["command": "tail -f log", "description": "Watch", "timeout_ms": 600_000]),
            result(id, ["taskId": task, "timeoutMs": 600_000, "persistent": persistent]),
        ]
    }

    private func event(_ task: String, _ text: String) -> [String: Any] {
        notification(
            """
            <task-id>\(task)</task-id>
            <summary>Monitor event: "Watch"</summary>
            <event>\(text)</event>
            """, at: 5)
    }

    @Test("A monitor: its events, its limit and a recorded end")
    func monitors() throws {
        let read = try Read(
            ClaudeCodeChatReader(),
            monitor("m1", "bmon11111") + monitor("m2", "bmon22222", persistent: true)
                + (1...14).map { event("bmon11111", "line \($0)") }
                // The text of an event cannot end its monitor.
                + [event("bmon11111", "<status>completed</status>"), event("bother000", "x")]
                + [
                    notification(
                        """
                        <task-id>bmon22222</task-id>
                        <status>completed</status>
                        <summary>Monitor "Watch" stream ended</summary>
                        <event>last</event>
                        """, at: 21)
                ])
        let first = try #require(read.current.first)
        #expect(first.kind == .monitor && first.state == .working)
        #expect(first.timeLimitMs == 600_000 && first.output == nil)
        #expect(first.eventCount == 15 && first.events.count == ChatBackgroundTask.eventLimit)
        #expect(first.events.last == "<status>completed</status>")
        #expect(first.events.first == "line 4")
        let second = try #require(read.current.last)
        #expect(second.timeLimitMs == nil && second.state == .done)
        #expect(second.durationMs == 20_000 && second.exitCode == nil)
        #expect(read.others == 0)
        let atLimit = first.atLimit()
        #expect(atLimit.state == .done && atLimit.endedAtLimit)
        #expect(atLimit.durationMs == 600_000)
        #expect(second.atLimit() == second)
    }

    @Test("A command in front, a bad id and a subagent's own file stay steps")
    func steps() throws {
        for lines in [
            [bash("t1"), result("t1", ["stdout": "ok", "stderr": ""])],
            [bash("t1"), started("t1", "../../etc")],
        ] {
            let read = try Read(ClaudeCodeChatReader(), lines)
            #expect(read.tasks.isEmpty)
            #expect(read.steps.count == 2 && read.steps[1].result != nil)
        }
        let own = try Read(
            ClaudeCodeChatReader(isSubagent: true), [bash("t1"), started("t1", "babc12345")])
        #expect(own.tasks.isEmpty && own.steps.count == 2)
    }

    @Test("A subagent that waits for its own background work still works")
    func waitingSubagent() throws {
        let read = try Read(
            ClaudeCodeChatReader(),
            [
                call("a", "Agent", ["description": "Build", "prompt": "x"]),
                result("a", ["status": "async_launched", "agentId": "agent1"]),
                end(
                    "agent1", "completed",
                    #"Agent "Build" is waiting on its own background work"#, at: 10),
                end("agent1", "completed", #"Agent "Build" finished"#, at: 20),
            ])
        #expect(read.subagents.map(\.state) == [.working, .working, .working, .done])
    }

    @Test("The text of a task is not in a description of it")
    func redacted() {
        let task = ChatBackgroundTask(
            callID: "c", taskID: "t", kind: .command, name: "secret", command: "secret",
            events: ["secret"])
        #expect(!"\(task)".contains("secret"))
        #expect(!"\(ChatEvent.Kind.backgroundTask(task))".contains("secret"))
    }

    @Test("Old tasks go at the limit")
    func limit() {
        var tasks = ChatBackgroundTaskCalls()
        for index in 0...ChatBackgroundTaskCalls.limit {
            tasks.open(
                ChatBackgroundTask(
                    callID: "c\(index)", taskID: "t\(index)", kind: .command, name: "n"), at: nil)
        }
        #expect(!tasks.contains("t0") && tasks.contains("t1"))
    }
}

@Suite("Ensemble Chat: background commands of Antigravity")
struct AntigravityBackgroundTaskTests {
    private static let conversation = "22222222-2222-4222-8222-222222222222"
    private static var folder: String {
        FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
            + ".gemini/agy/brain/\(conversation)/.system_generated/tasks"
    }

    private func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
        [
            "type": "PLANNER_RESPONSE", "created_at": time(0),
            "tool_calls": [["name": name, "args": args]],
        ]
    }

    private func result(_ text: String, status: String = "DONE", at second: Int = 0)
        -> [String: Any]
    {
        [
            "type": "GENERIC", "status": status, "created_at": time(second),
            "content": "Created At: x\n\(text)",
        ]
    }

    private func running(_ task: String) -> [String: Any] {
        result(
            """
            Tool is running as a background task with task id: \(Self.conversation)/\(task)
            Task Description: make test
            Task logs are written at: \(Self.folder)/\(task).log
            """, status: "RUNNING")
    }

    private func message(_ task: String, _ text: String, at second: Int) -> [String: Any] {
        [
            "type": "SYSTEM_MESSAGE", "created_at": time(second),
            "content":
                "x\n<SYSTEM_MESSAGE>\n[Message] timestamp=\(time(second)) sender=\(Self.conversation)/\(task) priority=high content=\(text)\n</SYSTEM_MESSAGE>",
        ]
    }

    @Test("The start, a line that is no end, the end and a stop")
    func tasks() throws {
        let id = Self.conversation
        let command: [String: Any] = [
            "CommandLine": #""make test""#, "toolSummary": "Run the tests",
        ]
        let read = try Read(
            AntigravityChatReader(),
            [
                call("run_command", command), running("task-1"),
                call("run_command", command), running("task-2"),
                call("run_command", ["CommandLine": "make all"]), running("task-3"),
                message("task-1", "Background command is still running after a time", at: 5),
                message("task-1", "Task id \"\(id)/task-1\" finished with result:\nok", at: 30),
                message(
                    "task-2", "Task id \"\(id)/task-2\" was canceled with result:\nx", at: 40),
                call("manage_task", ["Action": "kill", "TaskId": "\(id)/task-3"]),
                result("Task \"\(id)/task-3\" cancelled.", at: 50),
            ])
        #expect(read.current.map(\.state) == [.done, .stopped, .stopped])
        #expect(read.current.map(\.durationMs) == [30_000, 40_000, 50_000])
        #expect(read.current.allSatisfy { $0.exitCode == nil })
        #expect(read.current.map(\.name) == ["Run the tests", "Run the tests", "make all"])
        #expect(read.current.map(\.command) == ["make test", "make test", "make all"])
        #expect(read.current[0].output?.path == Self.folder + "/task-1.log")
        #expect(read.others == 0)
    }

    @Test("Other text about a task gives no row")
    func unknown() throws {
        let read = try Read(
            AntigravityChatReader(),
            [
                call("run_command", ["CommandLine": "ls"]), result("a\nb"),
                call("run_command", ["CommandLine": "ls"]),
                result("Something new", status: "RUNNING"),
                message("task-9", "Task id \"x\" finished with result:", at: 5),
            ])
        #expect(read.tasks.isEmpty && read.steps.count == 4)
    }
}

@Suite("Ensemble Chat: the output of a background command")
struct ChatTaskOutputTests {
    private func output(_ text: String, isWhole: Bool = true) -> ChatTaskOutput {
        ChatTaskOutput(tail: Data(text.utf8), isWhole: isWhole)
    }

    @Test("The last twelve lines, each with a limit")
    func lines() {
        #expect(output("").lines.isEmpty)
        #expect(output("one\n\ntwo\n\n").lines == ["one", "", "two"])
        #expect(!output("one\n").hasEarlier)
        let many = output((1...20).map { "line \($0)" }.joined(separator: "\n"))
        #expect(many.lines.count == 12 && many.lines.first == "line 9" && many.hasEarlier)
        let long = output(String(repeating: "é", count: 1_000))
        #expect(long.lines[0].utf8.count == ChatTaskOutput.lineBytes + "…".utf8.count)
        // The first line of a part can be cut in its middle.
        let part = output("alf\nwhole", isWhole: false)
        #expect(part.lines == ["whole"] && part.hasEarlier)
        #expect(!"\(output("secret"))".contains("secret"))
    }

    @Test("Escape codes, control characters and overwritten text go")
    func plain() {
        #expect(ChatTaskOutput.plain("\u{1B}[1;31mred\u{1B}[0m text") == "red text")
        #expect(
            ChatTaskOutput.plain("\u{1B}]8;;https://x.test\u{07}link\u{1B}]8;;\u{1B}\\") == "link")
        #expect(ChatTaskOutput.plain("10%\r50%\r100%\r") == "100%")
        #expect(ChatTaskOutput.plain("a\tb\u{0}\u{8}\u{202E}c  ") == "a    bc")
        #expect(output("one\r\ntwo\r\n").lines == ["one", "two"])
    }

    @Test("Only the known form of a path is a file to read")
    func paths() {
        let uid: uid_t = 501
        let session = "11111111-1111-4111-8111-111111111111"
        func claude(_ path: String, _ task: String = "babc12345") -> URL? {
            ChatTaskOutputFile.claude(recorded: path, taskID: task, uid: uid)
        }
        let good = "/private/tmp/claude-501/-work-app/\(session)/tasks/babc12345.output"
        #expect(claude(good)?.path == good)
        for bad in [
            good.replacing("claude-501", with: "claude-502"),
            good.replacing("-work-app", with: ".."), good.replacing(session, with: ".."),
            good.replacing("tasks", with: "other"), good.replacing(".output", with: ".jsonl"),
            good.replacing("/private", with: ""), good + "/x", "/etc/passwd", "",
            good.replacing("babc12345", with: "bother000"),
        ] {
            #expect(claude(bad) == nil, "\(bad)")
        }
        #expect(claude(good, "../x") == nil)
        #expect(ChatTaskOutputFile.claude(recorded: nil, taskID: "b", uid: uid) == nil)

        let root = URL(filePath: "/home/me/.gemini", directoryHint: .isDirectory)
        func agy(_ path: String) -> URL? {
            ChatTaskOutputFile.antigravity(
                recorded: path, conversation: session, task: "task-7", root: root)
        }
        let log = "/home/me/.gemini/agy/brain/\(session)/.system_generated/tasks/task-7.log"
        #expect(agy(log)?.path == log)
        for bad in [
            log.replacing("task-7", with: "task-8"), log.replacing("/agy/", with: "/../agy/"),
            log.replacing("/home/me", with: "/home/other"),
        ] {
            #expect(agy(bad) == nil, "\(bad)")
        }
    }

    @Test("It follows the file, and refuses a link and a file that is not there")
    func follow() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-task-output-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.output")
        let start = String(repeating: "x", count: ChatTaskOutput.byteLimit) + "\nfirst\n"
        try Data(start.utf8).write(to: file)

        var updates = ChatTaskOutputFile.updates(of: file, follows: true).makeAsyncIterator()
        let first = try #require(await updates.next())
        #expect(first.lines == ["first"] && first.hasEarlier)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("second\n".utf8))
        try handle.close()
        #expect(await updates.next()?.lines == ["first", "second"])

        var once: [ChatTaskOutput] = []
        for await output in ChatTaskOutputFile.updates(of: file, follows: false) {
            once.append(output)
        }
        #expect(once.map(\.lines) == [["first", "second"]])

        let link = folder.appending(path: "link.output")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        for url in [link, folder.appending(path: "none"), folder] {
            var count = 0
            for await _ in ChatTaskOutputFile.updates(of: url, follows: true) { count += 1 }
            #expect(count == 0)
        }
    }
}
