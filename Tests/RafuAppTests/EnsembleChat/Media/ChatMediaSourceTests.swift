import Darwin
import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: a sound or a video for AVFoundation") @MainActor
struct ChatMediaSourceTests {
    private func request(
        _ folder: ChatSharedTestFolder, _ path: String, isGranted: Bool = false,
        places: ChatSharedFilePlaces? = nil
    ) throws -> ChatSharedFileRequest {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(path: folder.home.path(percentEncoded: false) + path, kind: .file)),
            places: places ?? folder.places(), isGranted: isGranted)
    }

    private func openDescriptorCount() -> Int {
        (0..<256).reduce(0) { count, fd in fcntl(Int32(fd), F_GETFD) >= 0 ? count + 1 : count }
    }

    @Test("A sound in the project opens, and AVFoundation reads the file that was examined")
    func opens() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/cedar.wav", ChatMediaFixtures.wav())
        let held = try ChatMediaSource.asset(try request(folder, "Code/app/cedar.wav"))
        #expect(held.kind == .sound)
        #expect(held.asset.url.path.hasPrefix("/dev/fd/"))
    }

    @Test("A name with no known sound or video extension is refused")
    func unknownExtension() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/notes.pdf", Data("x".utf8))
        #expect(throws: ChatSharedRefusal.notAPicture) {
            _ = try ChatMediaSource.asset(try request(folder, "Code/app/notes.pdf"))
        }
    }

    @Test("Outside the project a sound is refused until the click, as a picture is")
    func needsClick() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Music/take.wav", ChatMediaFixtures.wav())
        #expect(throws: ChatSharedRefusal.needsClick) {
            _ = try ChatMediaSource.asset(try request(folder, "Music/take.wav"))
        }
        _ = try ChatMediaSource.asset(try request(folder, "Music/take.wav", isGranted: true))
    }

    @Test("A link, a pipe and a folder are refused, as for a picture")
    func specialFiles() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("secret/a.wav", ChatMediaFixtures.wav())
        try FileManager.default.createSymbolicLink(
            at: folder.project.appending(path: "link.wav"),
            withDestinationURL: folder.home.appending(path: "secret/a.wav"))
        #expect(throws: ChatSharedRefusal.link) {
            _ = try ChatMediaSource.asset(try request(folder, "Code/app/link.wav"))
        }
        try folder.write("Code/app/dir.wav/a.txt", Data())
        #expect(throws: ChatSharedRefusal.notAPicture) {
            _ = try ChatMediaSource.asset(try request(folder, "Code/app/dir.wav"))
        }
        let pipe = folder.project.appending(path: "pipe.wav").path(percentEncoded: false)
        #expect(mkfifo(pipe, 0o600) == 0)
        #expect(throws: ChatSharedRefusal.notAPicture) {
            _ = try ChatMediaSource.asset(try request(folder, "Code/app/pipe.wav"))
        }
    }

    @Test("The descriptor closes when Held goes away")
    func closesDescriptor() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/cedar.wav", ChatMediaFixtures.wav())
        let before = openDescriptorCount()
        do {
            let held = try ChatMediaSource.asset(try request(folder, "Code/app/cedar.wav"))
            #expect(openDescriptorCount() == before + 1)
            _ = held
        }
        #expect(openDescriptorCount() == before)
    }
}
