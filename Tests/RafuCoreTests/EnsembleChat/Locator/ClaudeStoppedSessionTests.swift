import Foundation
import Testing

@testable import RafuCore

/// The lines have the shape of two captures (Claude Code 2.1.358). All ids and
/// texts are made up.
@Suite("The conversation that a stopped Claude Code session leads to", .timeLimit(.minutes(1)))
struct ClaudeStoppedSessionTests {
    private static let start = "11111111-1111-4111-8111-111111111111"
    private static let shown = "a1b2c3d4-2222-4222-8222-222222222222"
    private static let other = "b1b2c3d4-3333-4333-8333-333333333333"

    private final class Fixture {
        let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "stopped-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func file(_ id: String) -> URL { folder.appending(path: "\(id).jsonl") }

        func write(_ lines: [String], to id: String = start, end: String = "\n") throws {
            try Data((lines.joined(separator: "\n") + end).utf8).write(to: file(id))
        }

        /// "own", "empty", "unknown", or the id of the other conversation.
        func result() async -> String {
            switch await ClaudeStoppedSession.conversation(file: file(start), sessionID: start) {
            case .own: "own"
            case .other(let session): session.sessionID
            case .empty: "empty"
            case nil: "unknown"
            }
        }
    }

    private static func opened(_ shortID: String = "a1b2c3d4", in session: String = start) -> String
    {
        #"{"type":"system","subtype":"local_command","commandRun":{"command":"resume","args":""},"isSidechain":false,"sessionId":"\#(session)","content":"<local-command-stdout>Opening \"Made up\", running in the background (\#(shortID))</local-command-stdout>"}"#
    }

    private static func line(_ type: String, _ rest: String = "") -> String {
        #"{"type":"\#(type)"\#(rest),"sessionId":"\#(start)"}"#
    }

    private static let user = #"{"type":"user","message":{"content":"Hi"}}"#
    private static let reply =
        #"{"type":"assistant","message":{"model":"claude-made-up","content":[]}}"#
    private static let synthetic =
        #"{"type":"assistant","message":{"model":"<synthetic>","content":[]}}"#

    /// The case of the user: 22 lines, two `/resume` records, one synthetic line
    /// between them, and a `last-prompt` line after the first record.
    private static let userCase: [String] =
        [
            line("mode"), line("permission-mode"), line("session-owner"),
            #"{"type":"system","subtype":"local_command","isSidechain":false,"sessionId":"\#(start)","content":"<command-name>/resume</command-name>"}"#,
            opened(), line("data-flow-records"),
            line("attachment", #","attachment":{"type":"session_cron_carry"}"#),
            line("cost-state"), line("data-flow-records"), line("continued-in"),
            line("last-prompt"), line("atis-latch"), line("mode"), line("permission-mode"),
            line("api-request-route"), line("session-owner"), synthetic,
        ] + [
            opened(), line("data-flow-records"), line("cost-state"), line("last-prompt"),
            line("continued-in"),
        ]

    @Test("A session that was only the door to a conversation gives that conversation")
    func userCase() async throws {
        #expect(Self.userCase.count == 22)
        let fixture = try Fixture()
        try fixture.write([Self.user, Self.reply], to: Self.shown)
        // Also as it was before the second `/resume`.
        for lines in [Self.userCase, Array(Self.userCase.prefix(17))] {
            try fixture.write(lines)
            #expect(await fixture.result() == Self.shown)
        }
        // The rule for the live chat stays strict: `last-prompt` ends its link.
        let live = await ClaudeShownSession.state(
            startFile: fixture.file(Self.start), startSessionID: Self.start)
        #expect(live == .own)
    }

    @Test("A real message after the record makes it a session of its own")
    func ownMessages() async throws {
        let fixture = try Fixture()
        try fixture.write([Self.user], to: Self.shown)
        for message in [Self.user, Self.reply] {
            try fixture.write([Self.opened(), message, Self.line("last-prompt")])
            #expect(await fixture.result() == "own")
        }
        // Lines that Claude Code writes by itself are not messages.
        for line in [
            Self.synthetic, #"{"type":"user","isMeta":true,"message":{"content":"x"}}"#,
            #"{"type":"user","isSidechain":true,"message":{"content":"x"}}"#,
            #"{"type":"future"}"#,
        ] {
            try fixture.write([Self.opened(), line])
            #expect(await fixture.result() == Self.shown)
            try fixture.write([Self.line("mode"), line])
            #expect(await fixture.result() == "empty")
        }
        try fixture.write([], end: "")
        #expect(await fixture.result() == "empty")
    }

    @Test("With no single target it is empty, and never when it has older messages")
    func noTarget() async throws {
        let fixture = try Fixture()
        try fixture.write([Self.opened()])
        #expect(await fixture.result() == "empty")
        try fixture.write([Self.user, Self.opened()])
        #expect(await fixture.result() == "own")

        try fixture.write([Self.user], to: Self.shown)
        try fixture.write([Self.user], to: "a1b2c3d4-4444-4444-8444-444444444444")
        #expect(await fixture.result() == "own")
        try fixture.write([Self.opened()])
        #expect(await fixture.result() == "empty")
    }

    @Test("It follows a door behind a door, and a circle ends")
    func chain() async throws {
        let fixture = try Fixture()
        try fixture.write([Self.opened()])
        try fixture.write([Self.opened("b1b2c3d4", in: Self.shown)], to: Self.shown)
        try fixture.write([Self.user], to: Self.other)
        #expect(await fixture.result() == Self.other)
        try fixture.write([Self.opened("a1b2c3d4", in: Self.other)], to: Self.other)
        #expect(await fixture.result() == "empty")
        try fixture.write([Self.line("mode")], to: Self.other)
        #expect(await fixture.result() == "empty")
    }

    @Test("A file that does not tell it surely gives no answer")
    func unknown() async throws {
        let fixture = try Fixture()
        #expect(await fixture.result() == "unknown")
        try fixture.write([Self.line("mode"), #"{"type":"us"#], end: "")
        #expect(await fixture.result() == "unknown")
        try fixture.write([Self.opened(), #"{"type":"us"#], end: "")
        #expect(await fixture.result() == "unknown")
        // The message is before the part that Rafu reads.
        try fixture.write([Self.user] + Array(repeating: Self.line("mode"), count: 40))
        let file = fixture.file(Self.start)
        func ending(_ windows: [Int]) -> ClaudeStoppedSession.Ending? {
            ClaudeStoppedSession.ending(file: file, sessionID: Self.start, windows: windows)
        }
        #expect(ending([64, 512]) == nil)
        #expect(ending([64, 1 << 20]) == .ownMessages)
    }
}
