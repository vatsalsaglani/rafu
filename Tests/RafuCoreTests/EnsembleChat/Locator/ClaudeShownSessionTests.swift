import Foundation
import Testing

@testable import RafuCore

/// The lines have the shape of one capture (Claude Code 2.1.358). All ids and
/// texts are made up.
@Suite("The conversation that Claude Code shows after /resume", .timeLimit(.minutes(1)))
struct ClaudeShownSessionTests {
    private static let start = "11111111-1111-4111-8111-111111111111"
    private static let shown = "a1b2c3d4-2222-4222-8222-222222222222"
    private static let fork = "33333333-3333-4333-8333-333333333333"

    private final class Fixture {
        let folder: URL
        var file: URL { folder.appending(path: "\(start).jsonl") }

        init(others: [String] = [shown]) throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "shown-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for id in others {
                try Data("{}\n".utf8).write(to: folder.appending(path: "\(id).jsonl"))
            }
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func write(_ lines: [String]) throws {
            try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: file)
        }

        func append(_ lines: [String]) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(lines.map { $0 + "\n" }.joined().utf8))
        }

        /// The id of the conversation that the file names now.
        func shownID() async -> String? {
            let state = await ClaudeShownSession.state(startFile: file, startSessionID: start)
            guard case .background(let session) = state else { return nil }
            return session.sessionID
        }
    }

    private static func opened(
        _ shortID: String = "a1b2c3d4", title: String = "Made up", session: String = start,
        run: String = #""commandRun":{"command":"resume","args":""},"#, sidechain: Bool = false
    ) -> String {
        #"{"type":"system","subtype":"local_command",\#(run)"isSidechain":\#(sidechain),"sessionId":"\#(session)","content":"<local-command-stdout>Opening \"\#(title)\", running in the background (\#(shortID))</local-command-stdout>"}"#
    }

    private static let before = [
        #"{"type":"mode","mode":"default","sessionId":"\#(start)"}"#,
        #"{"type":"permission-mode","permissionMode":"default","sessionId":"\#(start)"}"#,
        #"{"type":"session-owner","sessionId":"\#(start)"}"#,
        #"{"type":"system","subtype":"local_command","isSidechain":false,"sessionId":"\#(start)","content":"<command-name>/resume</command-name>"}"#,
    ]
    private static let after = [
        #"{"type":"data-flow-records","sessionId":"\#(start)","records":[],"snapshot":true}"#,
        #"{"type":"attachment","isSidechain":false,"sessionId":"\#(start)","attachment":{"type":"session_cron_carry"}}"#,
        #"{"type":"cost-state","sessionId":"\#(start)"}"#,
        #"{"type":"data-flow-records","sessionId":"\#(start)","records":[]}"#,
        #"{"type":"continued-in","sessionId":"\#(start)","continuedInSessionId":"\#(fork)"}"#,
    ]
    private static let typed =
        #"{"type":"user","sessionId":"\#(start)","message":{"content":"Hi"}}"#

    @Test("The recorded shape gives the opened conversation, and never the parked copy")
    func recordedShape() async throws {
        let fixture = try Fixture(others: [Self.shown, Self.fork])
        try fixture.write(Self.before + [Self.opened()] + Self.after)
        #expect(await fixture.shownID() == Self.shown)
        // Without the record, `continued-in` alone says nothing.
        try fixture.write(Self.before + Self.after)
        #expect(await fixture.shownID() == nil)
    }

    @Test("A title with a quote, or with the words of the record, does not matter")
    func titles() async throws {
        let fixture = try Fixture()
        for title in [#"A \"b\" c"#, #"x\", running in the background (ffffffff) y"#, ""] {
            try fixture.write([Self.opened(title: title)])
            #expect(await fixture.shownID() == Self.shown)
        }
    }

    @Test(
        "Every other form leaves the terminal on its own session",
        arguments: [
            opened(run: ""), opened(run: #""commandRun":{"command":"clear","args":""},"#),
            opened("a1b2c3d"), opened("A1B2C3D4"), opened("a1b2c3dg"), opened("a1b2c3d45"),
            opened(sidechain: true), opened(session: shown),
            opened().replacingOccurrences(of: "local_command", with: "other"),
            opened().replacingOccurrences(of: "Opening", with: "Opened"),
            opened().replacingOccurrences(of: ")</local", with: ") now</local"),
        ])
    func otherForms(line: String) async throws {
        let fixture = try Fixture()
        try fixture.write([line])
        #expect(await fixture.shownID() == nil)
    }

    @Test(
        "A later line of another kind, also an unknown one, ends the link",
        arguments: [
            typed, #"{"type":"future"}"#, "not JSON",
            #"{"type":"attachment","attachment":{"type":"queued_command"}}"#,
        ])
    func laterLine(line: String) async throws {
        let fixture = try Fixture()
        try fixture.write([Self.opened()] + Self.after + [line])
        #expect(await fixture.shownID() == nil)
        try fixture.append([Self.opened()])
        #expect(await fixture.shownID() == Self.shown)
    }

    @Test("Only one file of that folder with this start of its id is an answer")
    func files() async throws {
        let twin = "a1b2c3d4-4444-4444-8444-444444444444"
        for others in [[], [Self.shown, twin], ["a1b2c3d4-notes"]] {
            let fixture = try Fixture(others: others)
            try fixture.write([Self.opened()])
            #expect(await fixture.shownID() == nil)
        }
        let own = try Fixture(others: [])
        try own.write([Self.opened("11111111")])
        #expect(await own.shownID() == nil)
    }

    @Test("The states follow the file: opened, another one, and back")
    func states() async throws {
        let other = "b1b2c3d4-5555-4555-8555-555555555555"
        let fixture = try Fixture(others: [Self.shown, other])
        try fixture.write(Self.before)
        var states = ClaudeShownSession.states(
            startFile: fixture.file, startSessionID: Self.start
        ).makeAsyncIterator()
        func session(_ id: String) -> ClaudeShownSession.State {
            .background(
                ChatSessionRef(
                    program: .claudeCode, sessionID: id,
                    fileURL: fixture.folder.appending(
                        path: "\(id).jsonl", directoryHint: .notDirectory)))
        }
        try fixture.append([Self.opened()] + Self.after)
        #expect(await states.next() == session(Self.shown))
        try fixture.append([Self.opened("b1b2c3d4")])
        #expect(await states.next() == session(other))
        try fixture.append([Self.typed])
        #expect(await states.next() == .own)
    }

    @Test("The start file is found by its id in each account")
    func startFile() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.before)
        let empty = fixture.folder.appending(path: "none", directoryHint: .isDirectory)
        let projects = fixture.folder.deletingLastPathComponent()
            .appending(path: "shown-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: projects) }
        let project = projects.appending(path: "-made-up", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixture.file, to: project.appending(path: "\(Self.start).jsonl"))
        func find(_ id: String) async -> String? {
            await ClaudeShownSession.startFile(
                sessionID: id, projectsDirectories: [empty, projects])?.lastPathComponent
        }
        #expect(await find(Self.start) == "\(Self.start).jsonl")
        #expect(await find(Self.fork) == nil)
        #expect(await find("../\(Self.start)") == nil)
    }
}
