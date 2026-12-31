import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat: the checkouts of a repository")
struct ChatWorktreesTests {
    private final class Repository {
        /// With no link in it.
        let base: String
        var main: String { base + "/app" }

        init() throws {
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "rafu-worktrees-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let real = try #require(realpath(folder.path, nil))
            defer { free(real) }
            base = String(cString: real)
            try write("app/.git/HEAD", "ref: refs/heads/main\n")
        }

        deinit { try? FileManager.default.removeItem(atPath: base) }

        func write(_ path: String, _ text: String) throws {
            let url = URL(filePath: base + "/" + path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        /// As Git writes it.
        func add(_ path: String, name: String, back: String? = nil) throws {
            try write("app/.git/worktrees/\(name)/gitdir", "\(base)/\(path)/.git\n")
            try write(
                "\(path)/.git", "gitdir: \(back ?? "\(main)/.git/worktrees/\(name)")\n")
        }

        func roots(from folder: String) -> [String] {
            ChatWorktrees.all(from: folder, home: base + "/home").map(\.root)
        }
    }

    @Test("Each folder of the repository gives all its checkouts, its own one first")
    func all() throws {
        let repository = try Repository()
        let base = repository.base
        try repository.add("fix-login", name: "fix-login")
        try repository.add("app/.claude/worktrees/agent-1", name: "agent-1")
        try repository.write("app/Sources/a.swift", "")
        let inner = "\(base)/app/.claude/worktrees/agent-1"
        for folder in [repository.main, repository.main + "/Sources"] {
            let found = repository.roots(from: folder)
            #expect(found.first == repository.main)
            #expect(Set(found) == [repository.main, "\(base)/fix-login", inner])
        }
        let found = ChatWorktrees.all(from: inner, home: base + "/home")
        #expect(found.first == ChatWorktree(root: inner) && found.count == 3)
        #expect(found.contains(ChatWorktree(root: repository.main, isMain: true)))
        #expect(found[0].name == "agent-1")

        #expect(ChatWorktrees.containing(inner + "/a", in: found)?.root == inner)
        #expect(ChatWorktrees.containing(repository.main + "/a", in: found)?.isMain == true)
        #expect(ChatWorktrees.containing("\(base)/fix-login-2/a", in: found) == nil)
    }

    @Test("Git itself writes the files in this form")
    func git() throws {
        let repository = try Repository()
        try FileManager.default.removeItem(atPath: repository.main)
        try repository.write("app/README.md", "main")
        func git(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = URL(filePath: repository.main)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try git("init", "-q")
        try git("add", ".")
        try git("-c", "user.name=T", "-c", "user.email=t@example.invalid", "commit", "-qm", "A")
        let fix = repository.base + "/fix"
        try git("worktree", "add", "-q", "--detach", fix)
        #expect(repository.roots(from: repository.main) == [repository.main, fix])
        #expect(repository.roots(from: fix) == [fix, repository.main])
    }

    @Test("An entry counts only when its folder names this repository too")
    func pointsBack() throws {
        let repository = try Repository()
        let base = repository.base
        try repository.add("other", name: "other", back: "\(base)/elsewhere/.git/worktrees/other")
        try repository.write("app/.git/worktrees/gone/gitdir", "\(base)/gone/.git\n")
        try repository.write("app/.git/worktrees/plain/gitdir", "\(base)/plain/.git\n")
        try repository.write("plain/a.md", "")
        try repository.write("app/.git/worktrees/relative/gitdir", "../x/.git\n")
        try repository.write(
            "app/.git/worktrees/long/gitdir", String(repeating: "/a", count: 4_000) + "/.git\n")
        // The home folder is no project, also when it has a `.git`.
        try repository.add("home", name: "home")
        #expect(repository.roots(from: repository.main) == [repository.main])
        #expect(repository.roots(from: base + "/home").isEmpty)
        #expect(repository.roots(from: base).isEmpty)
        #expect(repository.roots(from: base + "/none").isEmpty)
        #expect(repository.roots(from: "").isEmpty || repository.roots(from: "") != ["/"])
    }

    @Test("A link to a checkout counts as the folder itself")
    func link() throws {
        let repository = try Repository()
        try repository.add("fix", name: "fix")
        try FileManager.default.createSymbolicLink(
            atPath: repository.base + "/short", withDestinationPath: repository.main)
        #expect(
            repository.roots(from: repository.base + "/short") == [
                repository.main, repository.base + "/fix",
            ])
    }

    @Test("A checkout is as the project, but not in a hidden folder or in the Library")
    func place() {
        let places = ChatSharedFilePlaces(
            projects: ["/Users/ann/app"],
            worktrees: [
                "/Users/ann/app-fix", "/Users/ann/.codex/worktrees/1/app",
                "/Users/ann/Library/x", "/Users/ann", "/Users", "/opt/fix",
                "/Users/ann/app/.worktrees/a",
            ], attachments: nil, temporaries: [], home: "/Users/ann")
        for (path, place) in [
            ("/Users/ann/app-fix/a.md", ChatSharedFilePlace.worktree),
            ("/Users/ann/app-fix/.rafu/plan.md", .worktree),
            ("/opt/fix/a.md", .worktree),
            ("/Users/ann/app/.worktrees/a/b.md", .project),
            ("/Users/ann/app/.rafu/plan.md", .project),
            ("/Users/ann/.codex/worktrees/1/app/a.md", .hidden),
            ("/Users/ann/Library/x/a.md", .library),
            ("/Users/ann/other/a.md", .home),
            ("/Users/bob/a.md", .other),
        ] {
            #expect(places.place(of: path) == place, "\(path)")
        }
        #expect(ChatSharedFilePlace.worktree.rule == .atOnce)
    }
}
