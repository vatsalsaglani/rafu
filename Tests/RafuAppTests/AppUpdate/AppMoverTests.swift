import Darwin
import Foundation
import Synchronization
import Testing

@testable import RafuApp

private actor TrashLog {
    var trashed: [URL] = []
    func record(_ url: URL) { trashed.append(url) }
}

struct AppMoverTests {
    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(
            path: "rafu-mover-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func makeBundle(at url: URL, marker: String) throws {
        let contents = url.appending(path: "Contents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data(marker.utf8).write(to: contents.appending(path: "marker"))
    }

    private func marker(at url: URL) throws -> String {
        String(
            decoding: try Data(contentsOf: url.appending(path: "Contents/marker")), as: UTF8.self)
    }

    /// A trash function that records each URL and removes it.
    private func removingTrash(_ log: TrashLog) -> @Sendable (URL) async throws -> Void {
        { url in
            await log.record(url)
            try FileManager.default.removeItem(at: url)
        }
    }

    @Test func createsApplicationsCopiesTheBundleAndTrashesTheSource() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)
        let log = TrashLog()

        try await AppMover().move(
            source: source, to: destination, replaceExisting: false,
            trash: removingTrash(log), isReadOnlyVolume: { _ in false })

        #expect(try marker(at: destination) == "new")
        // Only the source goes to the Trash: nothing was at the destination.
        #expect(await log.trashed == [source])
        #expect(!FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
        let folder = AppLocationPolicy.applicationsFolder(homeDirectory: home)
        let permissions =
            try FileManager.default.attributesOfItem(
                atPath: folder.path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(permissions == 0o755)
    }

    @Test func anExistingCopyStaysWithoutConfirmation() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Desktop/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)
        try makeBundle(at: destination, marker: "old")
        #expect(AppMover().destinationExists(destination))

        await #expect(throws: AppMover.MoveError.destinationExists(destination)) {
            try await AppMover().move(
                source: source, to: destination, replaceExisting: false, trash: { _ in })
        }
        #expect(try marker(at: destination) == "old")
        #expect(try marker(at: source) == "new")
    }

    @Test func aConfirmedReplaceTrashesTheOldCopyFirst() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)
        try makeBundle(at: destination, marker: "old")
        let log = TrashLog()

        try await AppMover().move(
            source: source, to: destination, replaceExisting: true,
            trash: removingTrash(log), isReadOnlyVolume: { _ in false })

        // The old copy first, then the source after the copy.
        #expect(await log.trashed == [destination, source])
        #expect(try marker(at: destination) == "new")
    }

    @Test func aSourceOnAReadOnlyVolumeStays() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Volumes/Rafu/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)
        let checked = Mutex<[URL]>([])

        try await AppMover().move(
            source: source, to: destination, replaceExisting: false,
            trash: { _ in Issue.record("a read-only source is never trashed") },
            isReadOnlyVolume: { url in
                checked.withLock { $0.append(url) }
                return true
            })

        #expect(checked.withLock { $0 } == [source])
        #expect(try marker(at: destination) == "new")
        #expect(try marker(at: source) == "new")
    }

    @Test func aFailedSourceTrashDoesNotFailTheInstall() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)

        let cleared = try await AppMover().move(
            source: source, to: destination, replaceExisting: false,
            trash: { _ in throw CocoaError(.fileWriteNoPermission) },
            clearQuarantine: { _ in }, isReadOnlyVolume: { _ in false })

        #expect(cleared)
        #expect(try marker(at: destination) == "new")
        #expect(try marker(at: source) == "new")
    }

    @Test func theCopyHasNewInodesAndKeepsSymbolicLinks() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        // A framework layout: `Current` and the top-level binary are links.
        let framework = source.appending(
            path: "Contents/Frameworks/Sparkle.framework", directoryHint: .isDirectory)
        let versionA = framework.appending(path: "Versions/A", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: versionA, withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: versionA.appending(path: "Sparkle"))
        try FileManager.default.createSymbolicLink(
            atPath: framework.appending(path: "Versions/Current").path(percentEncoded: false),
            withDestinationPath: "A")
        try FileManager.default.createSymbolicLink(
            atPath: framework.appending(path: "Sparkle").path(percentEncoded: false),
            withDestinationPath: "Versions/Current/Sparkle")
        // A hard link, as a sync app can make one: the copy must not share it.
        let markerPath = source.appending(path: "Contents/marker").path(percentEncoded: false)
        try FileManager.default.linkItem(
            atPath: markerPath,
            toPath: home.appending(path: "sync-mirror-marker").path(percentEncoded: false))
        let sourceInode = try inode(atPath: markerPath)
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)

        try await AppMover().move(
            source: source, to: destination, replaceExisting: false, trash: { _ in },
            clearQuarantine: { _ in }, isReadOnlyVolume: { _ in true })

        let copied = destination.appending(
            path: "Contents/Frameworks/Sparkle.framework", directoryHint: .isDirectory)
        let manager = FileManager.default
        #expect(
            try manager.destinationOfSymbolicLink(
                atPath: copied.appending(path: "Versions/Current").path(percentEncoded: false))
                == "A")
        #expect(
            try manager.destinationOfSymbolicLink(
                atPath: copied.appending(path: "Sparkle").path(percentEncoded: false))
                == "Versions/Current/Sparkle")
        let copiedMarker = destination.appending(path: "Contents/marker")
            .path(percentEncoded: false)
        #expect(try inode(atPath: copiedMarker) != sourceInode)
        let links = try manager.attributesOfItem(atPath: copiedMarker)[.referenceCount] as? Int
        #expect(links == 1)
    }

    private func inode(atPath path: String) throws -> Int {
        try #require(
            FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int)
    }

    private static let quarantine = "com.apple.quarantine"

    private func setQuarantine(at url: URL) throws {
        let value = Array("0081;00000000;Safari;".utf8)
        let status = url.path(percentEncoded: false).withCString { path in
            setxattr(path, Self.quarantine, value, value.count, 0, 0)
        }
        try #require(status == 0)
    }

    private func hasQuarantine(at url: URL) -> Bool {
        url.path(percentEncoded: false).withCString { path in
            getxattr(path, Self.quarantine, nil, 0, 0, 0) >= 0
        }
    }

    @Test func theMovedBundleLosesTheQuarantineAttribute() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        try setQuarantine(at: source)
        try setQuarantine(at: source.appending(path: "Contents/marker"))
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)

        let cleared = try await AppMover().move(
            source: source, to: destination, replaceExisting: false, trash: { _ in })

        #expect(cleared)
        #expect(!hasQuarantine(at: destination))
        #expect(!hasQuarantine(at: destination.appending(path: "Contents/marker")))
    }

    @Test func theQuarantineStepGetsTheMovedBundle() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)
        let seen = Mutex<[URL]>([])

        try await AppMover().move(
            source: source, to: destination, replaceExisting: false,
            trash: removingTrash(TrashLog()),
            clearQuarantine: { url in
                // The bundle is already at the destination when this runs.
                #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
                seen.withLock { $0.append(url) }
            },
            isReadOnlyVolume: { _ in false })

        #expect(seen.withLock { $0 } == [destination])
        #expect(!FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
    }

    @Test func aFailedQuarantineStepKeepsTheMove() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "Downloads/Rafu.app", directoryHint: .isDirectory)
        try makeBundle(at: source, marker: "new")
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)

        let cleared = try await AppMover().move(
            source: source, to: destination, replaceExisting: false, trash: { _ in },
            clearQuarantine: { _ in throw AppMover.QuarantineError.xattrFailed })

        #expect(!cleared)
        #expect(try marker(at: destination) == "new")
    }

    @Test func theQuarantineCommandIsAnArgumentArray() {
        let bundle = URL(filePath: "/Users/someone/Applications/Rafu \"x\"; rm.app")
        #expect(AppMover.xattrExecutable.path(percentEncoded: false) == "/usr/bin/xattr")
        #expect(
            AppMover.quarantineArguments(for: bundle) == [
                "-dr", "com.apple.quarantine", "/Users/someone/Applications/Rafu \"x\"; rm.app",
            ])
    }

    @Test func theRelaunchScriptTakesThePathsAsArguments() {
        let app = URL(filePath: "/Users/someone/Applications/Rafu \"x\"; rm.app")
        let arguments = AppRelauncher.arguments(processIdentifier: 4321, appURL: app)
        #expect(AppRelauncher.executable.path(percentEncoded: false) == "/bin/sh")
        #expect(arguments.count == 5)
        #expect(arguments[0] == "-c")
        #expect(arguments[1] == AppRelauncher.script)
        #expect(arguments[2] == "rafu-relaunch")
        #expect(arguments[3] == "4321")
        #expect(arguments[4] == "/Users/someone/Applications/Rafu \"x\"; rm.app")
        #expect(!AppRelauncher.script.contains("Rafu"))
    }
}
