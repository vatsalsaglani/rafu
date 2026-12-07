import Foundation
import RafuCore
import Testing

private let paths = AgentTrackingPaths(
    root: URL(fileURLWithPath: "/Users/me/Library/Application Support/Rafu/AgentTracking"))
private let destination = URL(fileURLWithPath: "/Users/me/.grok/hooks/rafu.json")

private func json(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func payload(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

private func grokPlan(_ existing: Data?, removing: Bool = false) throws -> AgentHookChange {
    try AgentHookConfiguration.plan(
        provider: .grok, destination: destination, existing: existing, helper: paths.helper,
        spool: paths.spool, removing: removing)
}

/// The key shapes of `grok` 2.0.13's hook input (a live capture), with
/// invented values: camelCase keys and Claude Code's snake_case beside them.
private func grokPayload(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
    var object: [String: Any] = [
        "hook_event_name": event, "hookEventName": "x", "session_id": "g-1",
        "sessionId": "g-1", "cwd": "/Users/me/proj", "workspaceRoot": "/Users/me/proj",
        "permission_mode": "default", "permissionMode": "default",
        "timestamp": "2026-12-07T10:00:00Z", "transcript_path": "/x/t.jsonl",
    ]
    object.merge(extra) { _, new in new }
    return object
}

@Suite("Grok Build hook input")
struct GrokHookInputTests {
    @Test("The live payloads map to the shared names")
    func livePayloads() throws {
        let start = try AgentHookEvent(
            provider: .grok, payload: payload(grokPayload("SessionStart", ["source": "new"])))
        #expect(start.hookEventName == "SessionStart")
        #expect(start.sessionID == "g-1")
        #expect(start.cwd == "/Users/me/proj")

        let prompt = try AgentHookEvent(
            provider: .grok,
            payload: payload(grokPayload("UserPromptSubmit", ["prompt": "secret prompt"])))
        #expect(prompt.hookEventName == "UserPromptSubmit")

        let pre = try AgentHookEvent(
            provider: .grok,
            payload: payload(
                grokPayload(
                    "PreToolUse",
                    [
                        "tool_name": "run_terminal_command",
                        "tool_input": ["command": "ls", "description": "List"],
                        "tool_use_id": "call-abc-0\nfc_def",
                    ])))
        #expect(pre.toolName == "run_terminal_command")
        // The id holds a line break; the event keeps no control character.
        #expect(pre.toolUseID == "call-abc-0fc_def")
        #expect(pre.requestSummary == nil)

        let post = try AgentHookEvent(
            provider: .grok,
            payload: payload(
                grokPayload(
                    "PostToolUse", ["tool_name": "write", "tool_response": "secret output"])))
        #expect(post.hookEventName == "PostToolUse")

        let notice = try AgentHookEvent(
            provider: .grok,
            payload: payload(
                grokPayload(
                    "Notification",
                    [
                        "notification_type": "permission_prompt",
                        "message": "Allow Edit to /secret/path?",
                    ])))
        #expect(notice.notificationType == "permission_prompt")
        #expect(notice.notificationMessage == nil)

        let cancelled = try AgentHookEvent(
            provider: .grok,
            payload: payload(
                grokPayload(
                    "StopCancelled",
                    ["reason": "permission_rejected", "last_assistant_message": "Hi"])))
        #expect(cancelled.hookEventName == "Interrupt")
        #expect(cancelled.lastAssistantMessage == nil)

        let end = try AgentHookEvent(
            provider: .grok, payload: payload(grokPayload("SessionEnd", ["reason": "shutdown"])))
        #expect(end.hookEventName == "SessionEnd")
    }

    @Test("A Stop keeps its reply only at a normal turn end; the shutdown Stop is dropped")
    func stopReasons() throws {
        let stop = try AgentHookEvent(
            provider: .grok,
            payload: payload(
                grokPayload(
                    "Stop", ["reason": "end_turn", "last_assistant_message": "Done"])))
        #expect(stop.hookEventName == "Stop")
        #expect(stop.lastAssistantMessage == "Done")
        #expect(throws: AgentHookEventError.unknownEvent) {
            try AgentHookEvent(
                provider: .grok,
                payload: payload(grokPayload("Stop", ["reason": "shutdown"])))
        }
        #expect(throws: AgentHookEventError.unknownEvent) {
            try AgentHookEvent(provider: .grok, payload: payload(grokPayload("Stop")))
        }
    }

    @Test("A sub-agent's own session is dropped; its start and stop are kept")
    func subagentSessions() throws {
        #expect(throws: AgentHookEventError.unknownEvent) {
            try AgentHookEvent(
                provider: .grok,
                payload: payload(grokPayload("PreToolUse", ["subagentType": "explore"])))
        }
        let start = try AgentHookEvent(
            provider: .grok,
            payload: payload(grokPayload("SubagentStart", ["subagentType": "explore"])))
        #expect(start.hookEventName == "SubagentStart")
    }

    @Test("Unknown events and the old Cursor names are refused")
    func unknownEvents() {
        for name in ["PermissionDenied", "PreCompact", "stop", "sessionStart"] {
            #expect(throws: AgentHookEventError.unknownEvent) {
                try AgentHookEvent(provider: .grok, payload: payload(grokPayload(name)))
            }
        }
        #expect(AgentHookProvider(rawValue: "cursor") == nil)
        #expect(AgentHookProvider.grok.displayName == "Grok Build")
    }
}

@Suite("Grok Build hook helper policy")
struct GrokHookHelperPolicyTests {
    @Test("Claude Code's entry run by Grok writes nothing; grok writes; cursor writes nothing")
    func eventProvider() {
        let grokRun = ["GROK_HOOK_EVENT": "session_start", "GROK_SESSION_ID": "g-1"]
        #expect(
            AgentHookHelperPolicy.eventProvider(argument: "claude", environment: grokRun) == nil)
        #expect(
            AgentHookHelperPolicy.eventProvider(argument: "claude", environment: [:]) == .claude)
        #expect(
            AgentHookHelperPolicy.eventProvider(argument: "grok", environment: grokRun) == .grok)
        #expect(
            AgentHookHelperPolicy.eventProvider(argument: "codex", environment: grokRun) == .codex)
        #expect(AgentHookHelperPolicy.eventProvider(argument: "cursor", environment: [:]) == nil)
        #expect(
            AgentHookHelperPolicy.eventProvider(argument: "cursor", environment: grokRun) == nil)
    }

    @Test("grok's kernel process name matches by its prefix")
    func agentProcessName() {
        #expect(
            AgentHookHelperPolicy.isAgentProcessName(
                "agent-host-2.0.13-macos-aarch64", provider: .grok))
        #expect(AgentHookHelperPolicy.isAgentProcessName("agent-host-2.0.1", provider: .grok))
        #expect(AgentHookHelperPolicy.isAgentProcessName("grok", provider: .grok))
        #expect(!AgentHookHelperPolicy.isAgentProcessName("node", provider: .grok))
        #expect(!AgentHookHelperPolicy.isAgentProcessName("agent", provider: .grok))
        #expect(AgentHookHelperPolicy.isAgentProcessName("agy", provider: .agy))
        #expect(!AgentHookHelperPolicy.isAgentProcessName("agent-host-x", provider: .agy))
        #expect(!AgentHookHelperPolicy.isAgentProcessName("claude", provider: .claude))
    }
}

@Suite("Grok Build hook file")
struct GrokHookConfigurationTests {
    @Test("Connect on an absent file writes exactly Rafu's document")
    func connectAbsent() throws {
        let change = try grokPlan(nil)
        #expect(change.provider == .grok)
        #expect(change.changedEvents == AgentHookGrokInput.eventNames)
        let spool = paths.spool.path
        let helper = paths.helper.path
        func group(_ args: String, timeout: Int) -> String {
            """
                  {
                    "hooks" : [
                      {
                        "args" : [
            \(args)
                        ],
                        "command" : "\(helper)",
                        "timeout" : \(timeout),
                        "type" : "command"
                      }
                    ]
                  }
            """
        }
        let plain = "              \"grok\",\n              \"\(spool)\""
        let note = plain + ",\n              \"--message-note\""
        let events = AgentHookGrokInput.eventNames.sorted().map { event in
            "    \"\(event)\" : [\n"
                + group(event == "Stop" ? note : plain, timeout: event == "Stop" ? 2 : 1)
                + "\n    ]"
        }
        let expected = "{\n  \"hooks\" : {\n" + events.joined(separator: ",\n") + "\n  }\n}\n"
        #expect(String(decoding: change.after, as: UTF8.self) == expected)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: change.after, helper: paths.helper) == .connected)
    }

    @Test("Connect on {} adds; Connect again changes nothing")
    func connectEmptyAndAgain() throws {
        let change = try grokPlan(Data("{}\n".utf8))
        #expect(!change.isNoOp)
        let again = try grokPlan(change.after)
        #expect(again.isNoOp)
    }

    @Test("Another hook in the file stays through Connect and Disconnect")
    func otherHookStays() throws {
        let other = Data(
            #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/bin/true"}]}]},"x":1}"#
                .utf8)
        let connected = try grokPlan(other)
        let stop = try #require(
            (try json(connected.after)["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        let removed = try grokPlan(connected.after, removing: true)
        let document = try json(removed.after)
        #expect(document["x"] as? Int == 1)
        let left = try #require(
            (document["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        #expect(left.count == 1)
        #expect(
            ((left.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String)
                == "/usr/bin/true")
        #expect(removed.changedEvents == AgentHookGrokInput.eventNames)
    }

    @Test("Disconnect of Rafu's own file writes {}")
    func disconnectWritesEmptyObject() throws {
        let connected = try grokPlan(nil)
        let removed = try grokPlan(connected.after, removing: true)
        #expect(String(decoding: removed.after, as: UTF8.self) == "{}\n")
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: removed.after, helper: paths.helper) == .notConnected)
    }

    @Test("One event absent reads as outdated; Connect adds it")
    func outdatedWhenAnEventIsAbsent() throws {
        let connected = try grokPlan(nil)
        var document = try json(connected.after)
        var hooks = try #require(document["hooks"] as? [String: Any])
        hooks.removeValue(forKey: "SessionEnd")
        document["hooks"] = hooks
        let partial = try JSONSerialization.data(withJSONObject: document)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: partial, helper: paths.helper) == .outdated)
        let update = try grokPlan(partial)
        #expect(update.changedEvents == ["SessionEnd"])
    }

    @Test("A Stop handler without the message note flag reads as outdated")
    func outdatedStopForm() throws {
        let connected = try grokPlan(nil)
        let text = String(decoding: connected.after, as: UTF8.self)
            .replacingOccurrences(of: ",\n              \"--message-note\"", with: "")
        #expect(!text.contains("--message-note"))
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: Data(text.utf8), helper: paths.helper) == .outdated)
    }

    @Test("Another app copy's handlers are not Rafu's")
    func otherCopy() throws {
        let lightning = AgentTrackingPaths(
            identity: .lightning, baseDirectory: URL(fileURLWithPath: "/L"))
        let theirs = try AgentHookConfiguration.plan(
            provider: .grok, destination: destination, existing: nil, helper: lightning.helper,
            spool: lightning.spool, removing: false)
        #expect(
            !AgentHookConfiguration.referencesHelper(
                provider: .grok, existing: theirs.after, helper: paths.helper))
        let removed = try grokPlan(theirs.after, removing: true)
        #expect(removed.isNoOp)
    }

    @Test("The installer refuses a hooks folder that is a symbolic link")
    func symlinkRefused() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-grok-hooks-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appending(path: "real", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let grokHome = root.appending(path: "grok", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: grokHome, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: grokHome.appending(path: "hooks"), withDestinationURL: real)
        let target = AgentHookConfiguration.destination(
            provider: .grok, home: root, environment: ["GROK_HOME": grokHome.path],
            identity: .release)
        #expect(target.path == grokHome.appending(path: "hooks/rafu.json").path)
        #expect(throws: AgentHookConfigurationError.symlinkedConfiguration) {
            try AgentHookInstaller.prepare(
                provider: .grok, destination: target,
                paths: AgentTrackingPaths(root: root.appending(path: "AgentTracking")),
                removing: false, identity: .release)
        }
    }
}

@Suite("Grok Build message note")
struct GrokMessageNoteTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "rafu-grok-note-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private let token = "token-1"
    private var environment: [String: String] { ["RAFU_CANVAS_TOKEN": token] }

    private func stop(_ extra: [String: Any] = [:]) throws -> Data {
        try payload(grokPayload("Stop", ["reason": "end_turn"]).merging(extra) { _, new in new })
    }

    @Test("A marker gives one block output; the second run prints nothing")
    func oneBlockForOneMarker() throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = GrokMessageNote(markers: AntigravityMessageNote(directory: folder))
        #expect(note.markers.arm(token: token))
        let first = note.stopOutput(
            payload: try stop(), environment: environment, entryName: "rafu")
        let object = try json(first)
        #expect(object["decision"] as? String == "block")
        #expect(
            object["reason"] as? String
                == "Rafu Ensemble messages wait for you. Call the rafu__receive_messages tool now, one message for each call until none waits, and do what the messages ask."
        )
        #expect(first.last == UInt8(ascii: "\n"))
        let second = note.stopOutput(
            payload: try stop(), environment: environment, entryName: "rafu")
        #expect(second.isEmpty)
    }

    @Test("Each rule that fails gives no output and keeps the marker")
    func rules() throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = GrokMessageNote(markers: AntigravityMessageNote(directory: folder))
        #expect(note.markers.arm(token: token))
        let cases: [(Data?, [String: String])] = [
            (nil, environment),
            (try stop(["reason": "shutdown"]), environment),
            (try payload(grokPayload("SessionEnd", ["reason": "end_turn"])), environment),
            (try stop(["subagentType": "explore"]), environment),
            (try stop(), [:]),
            (try stop(), ["RAFU_CANVAS_TOKEN": ""]),
            (try stop(), environment.merging(["RAFU_AGENT_EVENTS_IGNORE": "1"]) { _, new in new }),
            (Data("not json".utf8), environment),
        ]
        for (body, keys) in cases {
            #expect(note.stopOutput(payload: body, environment: keys, entryName: "rafu").isEmpty)
        }
        // The marker is still there: the good case consumes it now.
        #expect(
            !note.stopOutput(payload: try stop(), environment: environment, entryName: "rafu")
                .isEmpty)
    }

    @Test("No marker: no output")
    func noMarker() throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = GrokMessageNote(markers: AntigravityMessageNote(directory: folder))
        #expect(
            note.stopOutput(payload: try stop(), environment: environment, entryName: "rafu")
                .isEmpty)
    }

    @Test("The note names the tool with the entry of the app copy")
    func entryName() {
        #expect(
            GrokMessageNote.noteText(entryName: "rafu-lightning").contains(
                "rafu-lightning__receive_messages"))
    }
}

@Suite("Old Cursor CLI hook entries")
struct LegacyCursorHookCleanupTests {
    private let cursorFile = URL(fileURLWithPath: "/Users/me/.cursor/hooks.json")

    private func entry(_ helper: URL, _ spool: URL) -> [String: Any] {
        [
            "command": AgentHookConfiguration.shellQuoted(helper.path) + " cursor "
                + AgentHookConfiguration.shellQuoted(spool.path),
            "timeout": 1,
        ]
    }

    @Test("Rafu's entries go; a user entry and version stay")
    func removesOnlyRafu() throws {
        let document: [String: Any] = [
            "version": 1,
            "hooks": [
                "stop": [entry(paths.helper, paths.spool), ["command": "my-hook", "timeout": 5]],
                "sessionStart": [entry(paths.helper, paths.spool)],
            ],
        ]
        let before = try JSONSerialization.data(withJSONObject: document)
        let change = try #require(
            LegacyCursorHookCleanup.plan(
                existing: before, helper: paths.helper, destination: cursorFile))
        #expect(change.changedEvents == ["sessionStart", "stop"])
        #expect(change.before == before)
        let after = try json(change.after)
        #expect(after["version"] as? Int == 1)
        let hooks = try #require(after["hooks"] as? [String: Any])
        #expect(hooks["sessionStart"] == nil)
        let stop = try #require(hooks["stop"] as? [[String: Any]])
        #expect(stop.count == 1)
        #expect(stop.first?["command"] as? String == "my-hook")
        #expect(change.preview.contains(" cursor "))
        #expect(!change.preview.contains("my-hook"))
    }

    @Test("Nothing to remove, no file, or a file Rafu cannot read gives nil")
    func noChange() throws {
        let user = try JSONSerialization.data(
            withJSONObject: ["version": 1, "hooks": ["stop": [["command": "my-hook"]]]])
        #expect(
            LegacyCursorHookCleanup.plan(
                existing: user, helper: paths.helper, destination: cursorFile) == nil)
        #expect(
            LegacyCursorHookCleanup.plan(
                existing: nil, helper: paths.helper, destination: cursorFile) == nil)
        #expect(
            LegacyCursorHookCleanup.plan(
                existing: Data("not json".utf8), helper: paths.helper, destination: cursorFile)
                == nil)
    }

    @Test("The other app copy's entries stay")
    func otherCopyStays() throws {
        let lightning = AgentTrackingPaths(
            identity: .lightning, baseDirectory: URL(fileURLWithPath: "/Users/me/Library/AS"))
        let document: [String: Any] = [
            "version": 1,
            "hooks": [
                "stop": [
                    entry(paths.helper, paths.spool), entry(lightning.helper, lightning.spool),
                ]
            ],
        ]
        let before = try JSONSerialization.data(withJSONObject: document)
        let change = try #require(
            LegacyCursorHookCleanup.plan(
                existing: before, helper: paths.helper, destination: cursorFile))
        let stop = try #require(
            (try json(change.after)["hooks"] as? [String: Any])?["stop"] as? [[String: Any]])
        #expect(stop.count == 1)
        #expect((stop.first?["command"] as? String)?.contains("Rafu Lightning") == true)
        #expect(
            LegacyCursorHookCleanup.plan(
                existing: change.after, helper: paths.helper, destination: cursorFile) == nil)
    }

    @Test("Apply writes the reviewed bytes with a backup, and refuses a changed file")
    func apply() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-cursor-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "hooks.json")
        let before = try JSONSerialization.data(
            withJSONObject: ["version": 1, "hooks": ["stop": [entry(paths.helper, paths.spool)]]])
        try before.write(to: file)
        let change = try #require(
            LegacyCursorHookCleanup.prepare(destination: file, helper: paths.helper))
        let backup = try LegacyCursorHookCleanup.apply(change)
        #expect(try Data(contentsOf: file) == change.after)
        #expect(try Data(contentsOf: backup) == before)

        try before.write(to: file)
        let stale = try #require(
            LegacyCursorHookCleanup.prepare(destination: file, helper: paths.helper))
        try Data("{}".utf8).write(to: file)
        #expect(throws: AgentHookConfigurationError.changedSinceReview) {
            try LegacyCursorHookCleanup.apply(stale)
        }
    }
}
