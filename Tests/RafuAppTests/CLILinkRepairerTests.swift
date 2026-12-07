import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Writes an executable stand-in for the bundled `rafu` under
/// `<folder>/<appName>.app/Contents/SharedSupport/bin/` and returns its URL.
func makeFakeBundledCLI(in folder: URL, appName: String = "Rafu") throws -> URL {
    let source = folder.appending(path: "\(appName).app/Contents/SharedSupport/bin/rafu")
    try FileManager.default.createDirectory(
        at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: source)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
    return source
}

private func standardized(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
}

@Suite("Bundled CLI path repair policy")
struct BundledCLIPathRepairPolicyTests {
    private let home = "/Users/someone"
    private let installed = "/Users/someone/Applications/Rafu.app/Contents/SharedSupport/bin/rafu"

    private func decision(
        link: String?, exists: Bool = false, target: String? = nil, executable: Bool = true
    ) -> BundledCLIPathRepairPolicy.Decision {
        BundledCLIPathRepairPolicy.decision(
            linkDestination: link, destinationExists: exists, newTargetPath: target ?? installed,
            newTargetIsExecutable: executable, homeDirectory: home)
    }

    @Test func theBundlePathNeedsTheExactTail() {
        let policy = BundledCLIPathRepairPolicy.self
        #expect(
            policy.bundlePath(ofBundledCLI: installed) == "/Users/someone/Applications/Rafu.app")
        #expect(
            policy.bundlePath(ofBundledCLI: "/A/Rafu Lightning.app/Contents/SharedSupport/bin/rafu")
                == "/A/Rafu Lightning.app")
        #expect(policy.bundlePath(ofBundledCLI: "Rafu.app/Contents/SharedSupport/bin/rafu") == nil)
        #expect(policy.bundlePath(ofBundledCLI: "/A/Rafu.app/Contents/MacOS/rafu") == nil)
        #expect(policy.bundlePath(ofBundledCLI: "/A/Rafu/Contents/SharedSupport/bin/rafu") == nil)
        #expect(policy.bundlePath(ofBundledCLI: "/A/.app/Contents/SharedSupport/bin/rafu") == nil)
        #expect(policy.bundlePath(ofBundledCLI: "/usr/bin/true") == nil)
    }

    @Test func rule1ATranslocatedRunnerNeverBecomesATarget() {
        let target =
            "/private/var/folders/x/AppTranslocation/ABC/d/Rafu.app/Contents/SharedSupport/bin/rafu"
        #expect(
            decision(link: "/gone/Rafu.app/Contents/SharedSupport/bin/rafu", target: target)
                == .leave(.temporaryRunningCopy))
    }

    @Test func rule2ARunnerWithNoCommandLeaves() {
        #expect(
            decision(link: "/gone/Rafu.app/Contents/SharedSupport/bin/rafu", executable: false)
                == .leave(.missingBundledCLI))
    }

    @Test func rule3NoLinkLeaves() {
        #expect(decision(link: nil) == .leave(.notALink))
    }

    @Test func rule4AForeignLinkLeaves() {
        #expect(decision(link: "/usr/bin/true", exists: true) == .leave(.notARafuLink))
        #expect(decision(link: "rafu.app/Contents/SharedSupport/bin/rafu") == .leave(.notARafuLink))
    }

    @Test func rule5TheCurrentTargetLeaves() {
        #expect(decision(link: installed, exists: true) == .leave(.alreadyCurrent))
        #expect(
            decision(
                link: "/Users/someone/Applications/./Rafu.app/Contents/SharedSupport/bin/rafu",
                exists: true) == .leave(.alreadyCurrent))
    }

    @Test func rule6ABrokenLinkIsRepointed() {
        #expect(
            decision(link: "/Users/someone/Downloads/Rafu.app/Contents/SharedSupport/bin/rafu")
                == .repoint)
        #expect(
            decision(link: "/Applications/Rafu.app/Contents/SharedSupport/bin/rafu") == .repoint)
    }

    @Test func rule7ATemporaryCopyThatExistsIsRepointedToAPermanentRunner() {
        for old in [
            "/Users/someone/Downloads/Rafu.app/Contents/SharedSupport/bin/rafu",
            "/Users/someone/Desktop/Rafu.app/Contents/SharedSupport/bin/rafu",
            "/private/var/folders/x/AppTranslocation/A/d/Rafu.app/Contents/SharedSupport/bin/rafu",
        ] {
            #expect(decision(link: old, exists: true) == .repoint, "\(old)")
        }
        // Two copies in temporary places do not take the link from each other.
        let downloads = "/Users/someone/Downloads/Rafu.app/Contents/SharedSupport/bin/rafu"
        let desktop = "/Users/someone/Desktop/Rafu.app/Contents/SharedSupport/bin/rafu"
        #expect(
            decision(link: downloads, exists: true, target: desktop) == .leave(.otherInstalledCopy))
    }

    @Test func rule8TheCopyThatTheUserLinkedWins() {
        #expect(
            decision(link: "/Applications/Rafu.app/Contents/SharedSupport/bin/rafu", exists: true)
                == .leave(.otherInstalledCopy))
    }
}

@Suite("CLI link repairer")
struct CLILinkRepairerTests {
    /// A temporary home with `Applications`, `Downloads` and `.local/bin`.
    private struct Home {
        let root: URL
        let bin: URL
        let runner: URL

        init(root: URL, runnerFolder: String = "Applications", appName: String = "Rafu") throws {
            self.root = root
            bin = root.appending(path: ".local/bin", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            runner = try makeFakeBundledCLI(
                in: root.appending(path: runnerFolder), appName: appName)
        }

        func repairer(identity: RafuAppIdentity = .release) -> CLILinkRepairer {
            CLILinkRepairer(
                source: runner, binDirectory: bin, identity: identity, homeDirectory: root)
        }

        func link(_ name: String = "rafu") -> URL { bin.appending(path: name) }

        func makeLink(to path: String, name: String = "rafu") throws {
            try FileManager.default.createSymbolicLink(
                atPath: link(name).path, withDestinationPath: path)
        }

        func destination(_ name: String = "rafu") throws -> String {
            try FileManager.default.destinationOfSymbolicLink(atPath: link(name).path)
        }

        func isSymbolicLink(_ name: String = "rafu") throws -> Bool {
            try link(name).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true
        }

        func leftovers() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: bin.path)
                .filter { $0.hasSuffix(".tmp") }
        }
    }

    @Test func aBrokenLinkIsRepointedAndStaysALink() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            try home.makeLink(
                to: root.appending(path: "Downloads/Rafu.app/Contents/SharedSupport/bin/rafu").path)
            #expect(await home.repairer().repairIfNeeded() == .repoint)
            #expect(try home.isSymbolicLink())
            #expect(standardized(try home.destination()) == standardized(home.runner.path))
            #expect(try home.leftovers().isEmpty)
            // A second call finds nothing to do.
            #expect(await home.repairer().repairIfNeeded() == .leave(.alreadyCurrent))
        }
    }

    @Test func aLinkIntoAnExistingDownloadsCopyIsRepointed() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let downloads = try makeFakeBundledCLI(in: root.appending(path: "Downloads"))
            try home.makeLink(to: downloads.path)
            #expect(await home.repairer().repairIfNeeded() == .repoint)
            #expect(standardized(try home.destination()) == standardized(home.runner.path))
            #expect(try home.leftovers().isEmpty)
        }
    }

    @Test func aLinkToASecondInstalledCopyIsKept() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let other = try makeFakeBundledCLI(in: root.appending(path: "System Applications"))
            try home.makeLink(to: other.path)
            #expect(await home.repairer().repairIfNeeded() == .leave(.otherInstalledCopy))
            #expect(try home.destination() == other.path)
        }
    }

    @Test func aRegularFileIsNotChanged() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            let bytes = Data("my own script".utf8)
            try bytes.write(to: home.link())
            #expect(await home.repairer().repairIfNeeded() == .leave(.notALink))
            #expect(try Data(contentsOf: home.link()) == bytes)
            #expect(try !home.isSymbolicLink())
        }
    }

    @Test func aDirectoryIsNotChanged() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            try FileManager.default.createDirectory(
                at: home.link(), withIntermediateDirectories: true)
            #expect(await home.repairer().repairIfNeeded() == .leave(.notALink))
            var isDirectory: ObjCBool = false
            #expect(
                FileManager.default.fileExists(atPath: home.link().path, isDirectory: &isDirectory)
                    && isDirectory.boolValue)
        }
    }

    @Test func noLinkIsCreated() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            #expect(await home.repairer().repairIfNeeded() == .leave(.notALink))
            #expect(try FileManager.default.contentsOfDirectory(atPath: home.bin.path).isEmpty)
        }
    }

    @Test func aForeignLinkIsNotChanged() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root)
            try home.makeLink(to: "/usr/bin/true")
            #expect(await home.repairer().repairIfNeeded() == .leave(.notARafuLink))
            #expect(try home.destination() == "/usr/bin/true")
        }
    }

    @Test func lightningReadsOnlyItsOwnLinkName() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root, appName: "Rafu Lightning")
            let gone = root.appending(path: "gone/Rafu.app/Contents/SharedSupport/bin/rafu").path
            try home.makeLink(to: gone, name: "rafu")
            try home.makeLink(to: gone, name: "rafu-lightning")
            #expect(await home.repairer(identity: .lightning).repairIfNeeded() == .repoint)
            #expect(
                standardized(try home.destination("rafu-lightning"))
                    == standardized(home.runner.path))
            // The release link belongs to the other app copy.
            #expect(try home.destination("rafu") == gone)
        }
    }

    @Test func aTranslocatedRunnerChangesNothing() async throws {
        try await withTemporaryDirectory { root in
            let home = try Home(root: root, runnerFolder: "AppTranslocation/ABC/d")
            let gone = root.appending(path: "gone/Rafu.app/Contents/SharedSupport/bin/rafu").path
            try home.makeLink(to: gone)
            #expect(await home.repairer().repairIfNeeded() == .leave(.temporaryRunningCopy))
            #expect(try home.destination() == gone)
        }
    }
}
