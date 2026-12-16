import Foundation
import Testing

@testable import RafuCore

private let cliTranscript = "/Users/me/.gemini/antigravity-cli/conversations/c1.jsonl"

private func stopPayload(
    reason: String? = "NO_TOOL_CALL", transcript: String? = cliTranscript,
    event: String = "Stop"
) throws -> Data {
    var object: [String: Any] = [
        "hookEventName": event, "conversationId": "c1", "cwd": "/repo",
        "continuationActive": false, "executionNum": 0, "fullyIdle": true,
        "lastUserInput": "SECRET-PROMPT", "modelName": "gemini-x",
    ]
    if let reason { object["terminationReason"] = reason }
    if let transcript { object["transcriptPath"] = transcript }
    return try JSONSerialization.data(withJSONObject: object)
}

private let ensemble = ["RAFU_CANVAS_TOKEN": "token-abc"]

private func temporaryNote() -> (AntigravityMessageNote, URL) {
    let root = FileManager.default.temporaryDirectory
        .appending(path: "rafu-note-\(UUID().uuidString)", directoryHint: .isDirectory)
    let spool = root.appending(path: "AgentTracking/spool", directoryHint: .isDirectory)
    return (AntigravityMessageNote(spool: spool), root)
}

private func mode(_ url: URL) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        as? NSNumber)?.intValue
}

@Suite("Antigravity message note")
struct AntigravityMessageNoteTests {
    @Test("The marker folder is a sibling of the spool; the name is the token's hash")
    func markerPath() throws {
        let paths = AgentTrackingPaths(
            root: URL(fileURLWithPath: "/Users/me/Library/Application Support/Rafu/AgentTracking"))
        #expect(paths.antigravityMessageNotes.lastPathComponent == "messages-antigravity")
        #expect(
            paths.antigravityMessageNotes.deletingLastPathComponent()
                == paths.spool.deletingLastPathComponent())
        let note = AntigravityMessageNote(spool: paths.spool)
        let url = note.markerURL(token: "token-abc")
        #expect(!url.path.contains("token-abc"))
        #expect(url.lastPathComponent.count == 64)
        #expect(url.lastPathComponent == AntigravityMessageNote.markerName(token: "token-abc"))
        #expect(AntigravityMessageNote.isMarkerName(url.lastPathComponent))
        #expect(
            AntigravityMessageNote.markerName(token: "a")
                != AntigravityMessageNote.markerName(token: "b"))
    }

    @Test("The spool path names the app identity")
    func identityFromSpool() {
        let lightning = AgentTrackingPaths(identity: .lightning).spool
        let release = AgentTrackingPaths(identity: .release).spool
        #expect(AgentTrackingPaths.identity(forSpool: lightning) == .lightning)
        #expect(AgentTrackingPaths.identity(forSpool: release) == .release)
        #expect(
            AgentTrackingPaths.identity(forSpool: URL(fileURLWithPath: "/tmp/AgentTracking/spool"))
                == .release)
    }

    @Test("Arm writes an empty 0600 file in a 0700 folder; consume wins once")
    func armAndConsume() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!note.consume(token: "token-abc"))
        #expect(note.arm(token: "token-abc"))
        #expect(note.arm(token: "token-abc"))
        let marker = note.markerURL(token: "token-abc")
        #expect(mode(marker) == 0o600)
        #expect(mode(note.directory) == 0o700)
        #expect(try Data(contentsOf: marker).isEmpty)
        #expect(note.consume(token: "token-abc"))
        #expect(!note.consume(token: "token-abc"))
        #expect(!note.arm(token: ""))
    }

    @Test("Clear all removes only marker files")
    func clearAll() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(note.arm(token: "one"))
        #expect(note.arm(token: "two"))
        let other = note.directory.appending(path: "keep.txt")
        try Data("x".utf8).write(to: other)
        note.clearAll()
        let left = try FileManager.default.contentsOfDirectory(atPath: note.directory.path)
        #expect(left == ["keep.txt"])
    }

    @Test("A folder that is a symbolic link is refused")
    func symlinkRefused() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appending(path: "elsewhere", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: note.directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: note.directory, withDestinationURL: real)
        #expect(!note.arm(token: "token-abc"))
        #expect(!note.consume(token: "token-abc"))
    }

    @Test("Only a normal Stop of the command line program in an Ensemble terminal continues")
    func decisionTable() throws {
        let token = AgentHookAntigravityInput.messageNoteToken
        #expect(try token(stopPayload(), ensemble) == "token-abc")
        for reason in ["ERROR", "USER_CANCELED", "MAX_STEPS", "TERMINAL_STEP_TYPE", "unknown"] {
            #expect(try token(stopPayload(reason: reason), ensemble) == nil)
        }
        #expect(try token(stopPayload(reason: nil), ensemble) == nil)
        #expect(try token(stopPayload(), [:]) == nil)
        #expect(try token(stopPayload(), ["RAFU_CANVAS_TOKEN": ""]) == nil)
        #expect(
            try token(
                stopPayload(),
                ["RAFU_CANVAS_TOKEN": "t", AgentHookHelperPolicy.ignoreEventsKey: "1"])
                == nil)
        #expect(try token(stopPayload(transcript: nil), ensemble) == nil)
        #expect(
            try token(
                stopPayload(transcript: "/Users/me/.gemini/antigravity/conversations/c.jsonl"),
                ensemble) == nil)
        for event in ["SessionStart", "PreInvocation", "PostInvocation", "PreToolUse"] {
            #expect(try token(stopPayload(event: event), ensemble) == nil)
        }
        #expect(token(Data("not json".utf8), ensemble) == nil)
        #expect(token(Data("[1]".utf8), ensemble) == nil)
    }

    @Test("The Stop output continues once for one marker, then prints {}")
    func stopOutputIsOneShot() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try stopPayload()
        // No marker: no continue.
        #expect(
            note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
                == AntigravityMessageNote.emptyOutput)
        #expect(note.arm(token: "token-abc"))
        let first = note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
        #expect(first == AntigravityMessageNote.continueOutput(entryName: "rafu"))
        let second = note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
        #expect(second == AntigravityMessageNote.emptyOutput)
        // A refused event never deletes the marker.
        #expect(note.arm(token: "token-abc"))
        _ = note.stopOutput(
            payload: try stopPayload(reason: "ERROR"), environment: ensemble, entryName: "rafu")
        #expect(note.consume(token: "token-abc"))
        #expect(
            note.stopOutput(payload: nil, environment: ensemble, entryName: "rafu")
                == AntigravityMessageNote.emptyOutput)
    }

    @Test("The continue output is one JSON object with the fixed note and no peer text")
    func continueOutput() throws {
        let data = AntigravityMessageNote.continueOutput(entryName: "rafu-lightning")
        #expect(data.last == 0x0A)
        let object = try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(object.keys.sorted() == ["decision", "reason"])
        #expect(object["decision"] == "continue")
        #expect(object["reason"] == AntigravityMessageNote.noteText(entryName: "rafu-lightning"))
        #expect(
            object["reason"]?.contains("receive_messages tool of the rafu-lightning server") == true
        )
        #expect(AntigravityMessageNote.emptyOutput == Data("{}\n".utf8))
    }

    @Test("The typed line is one line with no control characters")
    func typedLine() {
        let line = AntigravityMessageNote.typedLine(entryName: "rafu")
        #expect(!line.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        #expect(line.contains("receive_messages tool of the rafu server"))
    }

    @Test("The helper prints nothing at once in the message note mode")
    func noImmediateOutputForNote() {
        #expect(
            AgentHookHelperPolicy.immediateOutput(
                provider: .agy, answering: false, messageNote: true)
                == nil)
        #expect(
            AgentHookHelperPolicy.immediateOutput(provider: .agy, answering: false)
                == Data("{}\n".utf8))
    }

    // MARK: The arm marker (`rafu-wait-messages`)

    private func reason(_ output: Data) throws -> String? {
        let object = try JSONSerialization.jsonObject(with: output) as? [String: String]
        return object?["reason"]
    }

    @Test("The arm marker folder is a sibling of the spool, with the same rules")
    func waitMarkerFolder() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try #require(note.waitDirectory)
        #expect(folder.lastPathComponent == "wait-antigravity")
        #expect(folder.deletingLastPathComponent() == note.directory.deletingLastPathComponent())
        #expect(note.armWait(token: "token-abc"))
        let marker = folder.appending(path: AntigravityMessageNote.markerName(token: "token-abc"))
        #expect(mode(marker) == 0o600)
        #expect(mode(folder) == 0o700)
        // The message marker is separate.
        #expect(!note.consume(token: "token-abc"))
        #expect(note.consumeWait(token: "token-abc"))
        #expect(!note.consumeWait(token: "token-abc"))
        // A note with no arm folder writes nothing.
        let bare = AntigravityMessageNote(directory: note.directory)
        #expect(!bare.armWait(token: "token-abc"))
    }

    @Test("Clear all removes the arm markers too")
    func clearAllWaitMarkers() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(note.armWait(token: "one"))
        #expect(note.arm(token: "two"))
        note.clearAll()
        #expect(!note.consumeWait(token: "one"))
        #expect(!note.consume(token: "two"))
    }

    @Test("The Stop output asks for the waiter once for the arm marker alone")
    func stopOutputArmOnly() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try stopPayload()
        #expect(note.armWait(token: "token-abc"))
        let first = note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
        #expect(try reason(first) == CanvasBridgeMessageWait.armText)
        #expect(
            note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
                == AntigravityMessageNote.emptyOutput)
        // An error end never continues and keeps the marker.
        #expect(note.armWait(token: "token-abc"))
        #expect(
            note.stopOutput(
                payload: try stopPayload(reason: "ERROR"), environment: ensemble,
                entryName: "rafu") == AntigravityMessageNote.emptyOutput)
        #expect(note.consumeWait(token: "token-abc"))
    }

    @Test("With both markers the Stop output is one continue with the note and the arm sentence")
    func stopOutputBothMarkers() throws {
        let (note, root) = temporaryNote()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try stopPayload()
        #expect(note.arm(token: "token-abc"))
        #expect(note.armWait(token: "token-abc"))
        let output = note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
        // One JSON object, one line.
        #expect(output.filter { $0 == 10 }.count == 1)
        let text = try #require(try reason(output))
        #expect(
            text
                == AntigravityMessageNote.noteText(entryName: "rafu") + " "
                + CanvasBridgeMessageWait.armText)
        #expect(!note.consume(token: "token-abc"))
        #expect(!note.consumeWait(token: "token-abc"))
        // The message marker alone keeps the old note.
        #expect(note.arm(token: "token-abc"))
        #expect(
            note.stopOutput(payload: payload, environment: ensemble, entryName: "rafu")
                == AntigravityMessageNote.continueOutput(entryName: "rafu"))
    }
}

/// The idle-prompt rule on hand captures of `agy` 1.5.20 (80 columns).
@Suite("Antigravity prompt screen")
struct AntigravityPromptScreenTests {
    private let header = [
        "  Antigravity CLI 1.5.20", "  Gemini 4 Neon (Medium)", "",
        String(repeating: "─", count: 80),
    ]
    private let rule = String(repeating: "─", count: 80)

    private func screen(_ rows: [String], trailingBlank: Int = 3) -> [String] {
        header + rows + Array(repeating: "", count: trailingBlank)
    }

    @Test("An empty input in each mode is the idle prompt, also with placeholder text")
    func idle() {
        let bottoms = [
            "? for shortcuts                                    auto · Gemini 4 Neon · medium",
            "? for shortcuts                                    plan · Gemini 4 Neon · medium",
            "? for shortcuts                                           Gemini 4 Neon · medium",
            "? for shortcuts                            accept-edits · Gemini 4 Neon · medium",
        ]
        let inputs = [
            "> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)",
            "> Plan mode: research & plan only (shift+tab to cycle)", ">",
            "> Accept-edits mode: file edits auto-approved (shift+tab to cycle)",
        ]
        for (input, bottom) in zip(inputs, bottoms) {
            #expect(AntigravityPromptScreen.showsIdlePrompt(screen([input, rule, bottom])))
        }
    }

    @Test("User text, a menu, a picker, the effort slider and work are not the idle prompt")
    func notIdle() {
        let mode =
            "                                           accept-edits · Gemini 4 Neon · medium"
        let cases: [[String]] = [
            ["> some user text", rule, mode],
            // The `/` menu.
            [
                "> /", rule, "> /add-dir                Add a directory to the workspace",
                "  ↑/↓ Navigate · enter Select · tab Complete",
                "esc to cancel                              accept-edits · Gemini 4 Neon · medium",
            ],
            // The `/model` picker.
            [
                "  Claude Opus 5.5", "",
                "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back", "", mode,
            ],
            // The `/effort` slider.
            ["Set Effort", "", "Keyboard: ←/→ Effort  enter Select  esc Go Back", "", mode],
            // After Escape from `/`: the input keeps `/`.
            ["> /", rule, mode],
            // Working.
            ["✻ Thinking…", rule, "esc to cancel"],
        ]
        for rows in cases {
            #expect(!AntigravityPromptScreen.showsIdlePrompt(screen(rows)))
        }
        #expect(!AntigravityPromptScreen.showsIdlePrompt([]))
        #expect(!AntigravityPromptScreen.showsIdlePrompt(["", "   "]))
    }

    @Test("A hint that is not on the last row does not count")
    func hintAboveTheLastRow() {
        #expect(
            !AntigravityPromptScreen.showsIdlePrompt(
                screen(["? for shortcuts", rule, "Do you want to run this command?"])))
    }
}
