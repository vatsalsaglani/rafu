import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: what Rafu reads from a sound or a video") @MainActor
struct ChatMediaInfoTests {
    private func request(_ folder: ChatSharedTestFolder, _ path: String) throws
        -> ChatSharedFileRequest
    {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(path: folder.home.path(percentEncoded: false) + path, kind: .file)),
            places: folder.places(), isGranted: false)
    }

    @Test("The length of a sound, close to what it was written with")
    func length() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/cedar.wav", ChatMediaFixtures.wav(seconds: 2))
        let held = try ChatMediaSource.asset(try request(folder, "Code/app/cedar.wav"))
        let info = try await ChatMediaReader.read(held)
        #expect(abs(info.length - 2) < 0.1)
        #expect(info.pixelSize == nil)
        #expect(info.hasSound)
    }

    @Test("A text file with the name of a sound is not playable")
    func notASound() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/words.mp3", Data("not a sound".utf8))
        let held = try ChatMediaSource.asset(try request(folder, "Code/app/words.mp3"))
        await #expect(throws: ChatMediaProblem.notPlayable) {
            _ = try await ChatMediaReader.read(held)
        }
    }
}
