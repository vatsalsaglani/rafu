import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The repair of Rafu's Antigravity tool entry. Every file is in a temporary
/// home: no test reads or writes the real `~/.gemini` or `~/.local/bin`.
@Suite("Antigravity tool server repairer")
struct AntigravityToolServerRepairerTests {
    private struct Home {
        let root: URL
        let runner: URL
        let config: URL

        init(root: URL, runnerFolder: String = "Applications", appName: String = "Rafu") throws {
            self.root = root
            runner = try makeFakeBundledCLI(
                in: root.appending(path: runnerFolder), appName: appName)
            config = AntigravityToolServerConfiguration.destination(home: root)
        }

        func repairer(identity: RafuAppIdentity = .release) -> AntigravityToolServerRepairer {
            AntigravityToolServerRepairer(source: runner, homeDirectory: root, identity: identity)
        }

        /// Writes the file with Rafu's exact entry under `name`, plus another
        /// server and a top-level key. Returns the bytes.
        @discardableResult
        func write(command: String, name: String = "rafu", extra: String = "") throws -> Data {
            let text = """
                {"theme": "dark", "mcpServers": {"github": {"command": "gh", "args": ["mcp"]}, \
                "\(name)": {"args": ["_canvas-mcp", "agy"], "command": "\(command)"\(extra)}}}
                """
            return try writeRaw(text)
        }

        @discardableResult
        func writeRaw(_ text: String) throws -> Data {
            try FileManager.default.createDirectory(
                at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data(text.utf8)
            try data.write(to: config)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o640], ofItemAtPath: config.path)
            return data
        }

        func document() throws -> [String: Any] {
            try #require(
                try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        }

        func command(_ name: String = "rafu") throws -> String? {
            let servers = try #require(try document()["mcpServers"] as? [String: Any])
            return (servers[name] as? [String: Any])?["command"] as? String
        }

        func backups() throws -> [String] {
            try FileManager.default.contentsOfDirectory(
                atPath: config.deletingLastPathComponent().path
            ).filter { $0.contains(".rafu-backup-") }
        }

        func gone(_ app: String = "Rafu") -> String {
            root.appending(path: "gone/\(app).app/Contents/SharedSupport/bin/rafu").path
        }
    }

    @Test func aMissingOldBundleIsRepointedAndEverythingElseIsKept() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            try home.write(command: home.gone())
            #expect(await home.repairer().repairIfNeeded() == .repoint)
            #expect(try home.command() == home.runner.path(percentEncoded: false))
            let document = try home.document()
            #expect(document["theme"] as? String == "dark")
            let servers = try #require(document["mcpServers"] as? [String: Any])
            #expect(servers.keys.sorted() == ["github", "rafu"])
            #expect((servers["github"] as? [String: Any])?["command"] as? String == "gh")
            #expect(try home.backups().count == 1)
            let attributes = try FileManager.default.attributesOfItem(atPath: home.config.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640)
            // A second call finds nothing to do.
            #expect(await home.repairer().repairIfNeeded() == .leave(.alreadyCurrent))
            #expect(try home.backups().count == 1)
        }
    }

    @Test func anEntryInAnExistingDownloadsCopyIsRepointed() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let downloads = try makeFakeBundledCLI(in: root.appending(path: "Downloads"))
            try home.write(command: downloads.path)
            #expect(await home.repairer().repairIfNeeded() == .repoint)
            #expect(try home.command() == home.runner.path(percentEncoded: false))
        }
    }

    @Test func anEntryForASecondInstalledCopyIsKept() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let other = try makeFakeBundledCLI(in: root.appending(path: "System Applications"))
            let bytes = try home.write(command: other.path)
            #expect(await home.repairer().repairIfNeeded() == .leave(.otherInstalledCopy))
            #expect(try Data(contentsOf: home.config) == bytes)
        }
    }

    @Test func entriesThatAreNotExactlyRafusAreNotChanged() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let gone = home.gone()
            let cases: [(String, BundledCLIPathRepairPolicy.Decision)] = [
                // The user added a key.
                (
                    #"{"mcpServers": {"rafu": {"args": ["_canvas-mcp", "agy"], "command": "\#(gone)", "env": {}}}}"#,
                    .leave(.notALink)
                ),
                // Other arguments.
                (
                    #"{"mcpServers": {"rafu": {"args": ["serve"], "command": "\#(gone)"}}}"#,
                    .leave(.notALink)
                ),
                // A command that is not a bundled Rafu command.
                (
                    #"{"mcpServers": {"rafu": {"args": ["_canvas-mcp", "agy"], "command": "/usr/local/bin/rafu"}}}"#,
                    .leave(.notARafuLink)
                ),
                // No entry.
                (#"{"mcpServers": {"github": {"command": "gh"}}}"#, .leave(.notALink)),
                // Not JSON.
                ("not json {", .leave(.notALink)),
            ]
            for (text, expected) in cases {
                let bytes = try home.writeRaw(text)
                #expect(await home.repairer().repairIfNeeded() == expected, "\(text)")
                #expect(try Data(contentsOf: home.config) == bytes)
            }
            #expect(try home.backups().isEmpty)
        }
    }

    @Test func noFileIsCreated() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            #expect(await home.repairer().repairIfNeeded() == .leave(.notALink))
            #expect(!FileManager.default.fileExists(atPath: home.config.path))
            #expect(
                !FileManager.default.fileExists(
                    atPath: home.config.deletingLastPathComponent().path))
        }
    }

    @Test func aSymbolicLinkedFileIsNotChanged() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let real = root.appending(path: "real.json")
            let text =
                #"{"mcpServers": {"rafu": {"args": ["_canvas-mcp", "agy"], "command": "\#(home.gone())"}}}"#
            try Data(text.utf8).write(to: real)
            try FileManager.default.createDirectory(
                at: home.config.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: home.config, withDestinationURL: real)
            #expect(await home.repairer().repairIfNeeded() == .leave(.notALink))
            #expect(try Data(contentsOf: real) == Data(text.utf8))
            #expect(
                try home.config.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
                    == true)
        }
    }

    @Test func eachAppCopyRepairsOnlyItsOwnEntry() async throws {
        try await withTemporaryDirectory { root in
            let lightning = try Home(root: root, appName: "Rafu Lightning")
            let text = """
                {"mcpServers": {\
                "rafu": {"args": ["_canvas-mcp", "agy"], "command": "\(lightning.gone("Rafu"))"}, \
                "rafu-lightning": {"args": ["_canvas-mcp", "agy"], \
                "command": "\(lightning.gone("Rafu Lightning"))"}}}
                """
            try lightning.writeRaw(text)
            #expect(await lightning.repairer(identity: .lightning).repairIfNeeded() == .repoint)
            #expect(
                try lightning.command("rafu-lightning")
                    == lightning.runner.path(percentEncoded: false))
            #expect(try lightning.command("rafu") == lightning.gone("Rafu"))
        }
        try await withTemporaryDirectory { root in
            let release = try Home(root: root)
            try release.write(command: release.gone("Rafu Lightning"), name: "rafu-lightning")
            let bytes = try Data(contentsOf: release.config)
            #expect(await release.repairer().repairIfNeeded() == .leave(.notALink))
            #expect(try Data(contentsOf: release.config) == bytes)
        }
    }

    @Test func aTranslocatedRunnerChangesNothing() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root, runnerFolder: "AppTranslocation/ABC/d")
            let bytes = try home.write(command: home.gone())
            #expect(await home.repairer().repairIfNeeded() == .leave(.temporaryRunningCopy))
            #expect(try Data(contentsOf: home.config) == bytes)
        }
    }

    @Test func oneRunRepairsTheLinkAndTheEntry() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            try home.write(command: home.gone())
            let bin = root.appending(path: ".local/bin", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                atPath: bin.appending(path: "rafu").path, withDestinationPath: home.gone())
            let result = await AppBundlePathRepair.run(
                bundledCLI: home.runner, binDirectory: bin, homeDirectory: root, environment: [:],
                identity: .release)
            #expect(result.link == .repoint)
            #expect(result.toolEntry == .repoint)
            // No Grok Build entry in this home: nothing to repair there.
            #expect(result.grokToolEntry != .repoint)
            #expect(
                try FileManager.default.destinationOfSymbolicLink(
                    atPath: bin.appending(path: "rafu").path)
                    == home.runner.path(percentEncoded: false))
            #expect(try home.command() == home.runner.path(percentEncoded: false))
        }
    }
}
