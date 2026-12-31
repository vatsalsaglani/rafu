import Darwin
import Foundation
import Synchronization
import Testing

@testable import RafuApp

/// Which conversation a tool helper serves. The processes are made up, except in
/// the last test, which reads the test process itself.
@Suite("The conversation of the process behind a tool helper")
struct CanvasLinkPeerTests {
    private static let id = "a1b2c3d4-2222-4222-8222-222222222222"
    private static let release = "/Applications/Made Up.app/Contents/SharedSupport/bin/rafu"
    private static let lightning = "/made-up/Made Up Lightning.app/Contents/SharedSupport/bin/rafu"
    private static let peer = ProcessIdentity(processID: 501, startedAt: 8)
    private static let claude = ProcessIdentity(processID: 500, startedAt: 7)

    private final class Flag: Sendable { let isSet = Mutex(false) }

    private struct World: Sendable {
        var records: [Int32: CanvasLinkPeer.Record] = [
            501: CanvasLinkPeer.Record(identity: peer, parent: 500),
            500: CanvasLinkPeer.Record(identity: claude, parent: 499),
        ]
        /// What the kernel says after the arguments were read.
        var later: [Int32: CanvasLinkPeer.Record?] = [:]
        var paths = [release]
        var name = "claude"
        var arguments = [
            "claude", "--session-id", id, "--fork-session", "--resume", "/made-up/file",
        ]
        var tool = release

        func conversation() async -> CanvasLinkPeer.Conversation? {
            await CanvasLinkPeer.conversation(
                of: peer, commandLineTool: URL(filePath: tool), processes: processes)
        }

        func claudeProcess() async -> ProcessIdentity? {
            await CanvasLinkPeer.claude(
                of: peer, commandLineTool: URL(filePath: tool), processes: processes)
        }

        private var processes: CanvasLinkPeer.Processes {
            let world = self
            let flag = Flag()
            return CanvasLinkPeer.Processes(
                record: { processID in
                    if flag.isSet.withLock({ $0 }), let later = world.later[processID] {
                        return later
                    }
                    return world.records[processID]
                }, programPaths: { _ in world.paths },
                describe: { _ in
                    flag.isSet.withLock { $0 = true }
                    return TerminalProcessDescription(
                        name: world.name, arguments: world.arguments)
                })
        }

        func with(_ change: (inout World) -> Void) -> World {
            var world = self
            change(&world)
            return world
        }
    }

    @Test("The parent of the helper gives the conversation, in lower case")
    func found() async {
        let expected = CanvasLinkPeer.Conversation(id: Self.id, process: Self.claude)
        #expect(await World().conversation() == expected)
        for arguments in [
            ["claude", "--session-id=\(Self.id.uppercased())"],
            ["claude", "--model", "opus", "--session-id", Self.id],
        ] {
            #expect(await World().with { $0.arguments = arguments }.conversation() == expected)
        }
    }

    @Test("The tool of this app passes by its path, also after an update replaced the file")
    func programPath() async {
        func passes(_ paths: [String], tool: String = Self.release) async -> Bool {
            await World().with {
                $0.paths = paths
                $0.tool = tool
            }.conversation() != nil
        }
        // The kernel gives the new place of a moved file, or nothing for a
        // deleted one. The path at the start of the process is still there.
        #expect(await passes(["/made-up/old/Made Up.app/bin/rafu", Self.release]))
        #expect(await passes([Self.release]))
        #expect(await !passes([]))
        #expect(await !passes(["/usr/bin/true"]))
        #expect(await !passes([Self.release + "2"]))
        // A helper of Rafu Lightning has no link in Rafu, and the other way.
        #expect(await !passes([Self.lightning, Self.lightning]))
        #expect(await !passes([Self.release, Self.release], tool: Self.lightning))
        #expect(await passes([Self.lightning], tool: Self.lightning))
    }

    @Test("A process that ended, or an id that another process has now, gives nothing")
    func reusedIDs() async {
        func gives(_ change: (inout World) -> Void) async -> Bool {
            await World().with(change).conversation() != nil
        }
        let newPeer = CanvasLinkPeer.Record(
            identity: ProcessIdentity(processID: 501, startedAt: 99), parent: 500)
        let newClaude = CanvasLinkPeer.Record(
            identity: ProcessIdentity(processID: 500, startedAt: 99), parent: 499)
        // Before the reads, and after them.
        #expect(await !gives { $0.records[501] = nil })
        #expect(await !gives { $0.records[501] = newPeer })
        #expect(await !gives { $0.records[500] = nil })
        #expect(await !gives { $0.later[501] = .some(nil) })
        #expect(await !gives { $0.later[501] = newPeer })
        #expect(await !gives { $0.later[500] = .some(nil) })
        #expect(await !gives { $0.later[500] = newClaude })
        // The parent ended: the helper has another parent now.
        #expect(
            await !gives {
                $0.later[501] = CanvasLinkPeer.Record(identity: Self.peer, parent: 1)
            })
    }

    @Test(
        "Another parent, or arguments with no single conversation, give nothing",
        arguments: [
            ["claude"], ["claude", "--session-id"], ["claude", "--session-id", "not-an-id"],
            ["claude", "--resume", id], ["claude", "--", "--session-id", id],
            ["claude", "--session-id", id, "--session-id=\(id)"],
        ])
    func arguments(_ arguments: [String]) async {
        #expect(await World().with { $0.arguments = arguments }.conversation() == nil)
    }

    @Test("A shell or another agent as the parent gives nothing")
    func otherParents() async {
        for name in ["zsh", "codex", "made-up"] {
            let world = World().with {
                $0.name = name
                $0.arguments[0] = name
            }
            #expect(await world.conversation() == nil)
        }
    }

    @Test("The Claude Code that started a helper needs no conversation id")
    func claudeProcess() async {
        #expect(await World().claudeProcess() == Self.claude)
        #expect(await World().with { $0.arguments = ["claude"] }.claudeProcess() == Self.claude)
        let changes: [(inout World) -> Void] = [
            {
                $0.name = "zsh"
                $0.arguments = ["zsh"]
            },
            {
                $0.name = "codex"
                $0.arguments = ["codex"]
            },
            { $0.paths = ["/usr/bin/true"] },
            { $0.records[501] = nil },
            { $0.later[500] = .some(nil) },
            { $0.later[501] = CanvasLinkPeer.Record(identity: Self.peer, parent: 1) },
        ]
        for change in changes { #expect(await World().with(change).claudeProcess() == nil) }
    }

    @Test("The kernel reads give the facts of the test process")
    func ownProcess() throws {
        let record = try #require(CanvasLinkPeer.Processes.record(of: getpid()))
        #expect(record.parent == getppid())
        #expect(record == CanvasLinkPeer.Processes.record(of: getpid()))
        let start = Date(timeIntervalSince1970: Double(record.identity.startedAt) / 1e6)
        #expect(start < Date() && start > Date(timeIntervalSince1970: 1_000_000_000))
        #expect(CanvasLinkPeer.Processes.record(of: 1) == nil)

        let inspector = DarwinTerminalProcessInspector()
        #expect(inspector.programPaths(processID: getpid()).count == 2)
        #expect(inspector.describe(processID: getpid(), argumentLimit: 1)?.arguments.count == 1)
        // argc, the path of the program, then the arguments.
        let block: [UInt8] = [1, 0, 0, 0] + Array("/made-up/rafu\0\0\0rafu\0".utf8)
        #expect(TerminalProcessArguments.launchPath(block[...]) == "/made-up/rafu")
        #expect(TerminalProcessArguments.launchPath([]) == nil)
    }
}
