import Darwin
import Foundation
import Testing

@testable import RafuCore

@Suite("Grok session lease")
struct GrokSessionLeaseTests {
    static let home = "/Users/someone"
    static let folder = "/Users/someone/.grok/agent-host/session-leases/"
    static let first = "0f8fad5b-d9cb-469f-a165-70867728950e"
    static let second = "7c9e6679-7425-40de-944b-e07fc1f90ae7"

    private func resolve(_ paths: [String], home: String = home) -> GrokSessionLease.Result {
        GrokSessionLease.resolve(openPaths: paths, home: home)
    }

    @Test("No lease path among the open files")
    func none() {
        #expect(resolve([]) == .none)
        #expect(resolve(["/dev/null", "/Users/someone/.grok/agent-host/data.sqlite"]) == .none)
    }

    @Test("Exactly one lease, also when two descriptors open it")
    func one() {
        let lease = Self.folder + Self.first + ".lock"
        #expect(resolve(["/dev/ttys001", lease]) == .one(Self.first))
        #expect(resolve([lease, lease]) == .one(Self.first))
        // A trailing slash on the home folder does not change the rule.
        #expect(resolve([lease], home: Self.home + "/") == .one(Self.first))
    }

    @Test("Two leases are ambiguous")
    func many() {
        #expect(
            resolve([Self.folder + Self.first + ".lock", Self.folder + Self.second + ".lock"])
                == .many)
    }

    @Test("Look-alikes are not leases")
    func lookAlikes() {
        let cases = [
            // A sub-folder of the lease folder.
            Self.folder + "old/" + Self.first + ".lock",
            // Not a UUID.
            Self.folder + "session.lock",
            Self.folder + "0f8fad5b-d9cb-469f-a165-70867728950.lock",
            Self.folder + "0f8fad5bxd9cb-469f-a165-70867728950e.lock",
            // Upper case.
            Self.folder + Self.first.uppercased() + ".lock",
            // Another home.
            "/Users/other/.grok/agent-host/session-leases/" + Self.first + ".lock",
            // A prefix look-alike folder.
            "/Users/someone/.grok/agent-host/session-leases-old/" + Self.first + ".lock",
            // Another suffix.
            Self.folder + Self.first + ".lock.tmp",
            Self.folder + Self.first,
        ]
        for path in cases {
            #expect(resolve([path]) == .none, "\(path)")
        }
        // A look-alike beside the real lease does not make it ambiguous.
        #expect(resolve(cases + [Self.folder + Self.first + ".lock"]) == .one(Self.first))
    }

    @Test("The reader sees a file this process opened, and not after close")
    func readerSeesOwnFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-lease-\(UUID().uuidString).lock")
        #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: url) }
        let resolved = try #require(realpath(url.path, nil))
        let path = String(cString: resolved)
        free(resolved)
        let descriptor = open(path, O_RDONLY)
        #expect(descriptor >= 0)
        let listed = try #require(ProcessOpenFiles.paths(processID: getpid()))
        #expect(listed.contains(path))
        close(descriptor)
        let closed = try #require(ProcessOpenFiles.paths(processID: getpid()))
        #expect(!closed.contains(path))
    }

    @Test("The reader gives nil for a process that does not exist")
    func readerMissingProcess() {
        #expect(ProcessOpenFiles.paths(processID: 0x7FFF_FFF0) == nil)
        #expect(ProcessOpenFiles.paths(processID: 0) == nil)
    }

    @Test("The home folder is resolved and absolute")
    func home() throws {
        let home = try #require(GrokHome.resolved())
        #expect(home.hasPrefix("/"))
        #expect(!home.hasSuffix("/"))
    }
}
