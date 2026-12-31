import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The real `AVPlayer` engine, with no call to `start()`: no test here plays
/// through the speakers.
@Suite("Ensemble Chat: the real engine keeps its file open while it could still play")
@MainActor
struct ChatMediaEngineTests {
    private func held(_ folder: ChatSharedTestFolder, _ path: String) throws
        -> ChatMediaSource.Held
    {
        try ChatMediaSource.asset(
            ChatSharedFileRequest(
                file: try #require(
                    ChatSharedFile(
                        path: folder.home.path(percentEncoded: false) + path, kind: .file)),
                places: folder.places(), isGranted: false))
    }

    @Test("Held lives while the engine owns it, with no other owner, and is gone after stop")
    func keepsDescriptorOpen() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        weak var weakHeld: ChatMediaSource.Held?
        let engine: AVPlayerMediaEngine = try {
            let held = try held(folder, "Code/app/a.wav")
            weakHeld = held
            return AVPlayerMediaEngine(held: held)
        }()
        #expect(weakHeld != nil, "the engine must keep Held, not only its asset")
        engine.stop()
        #expect(weakHeld == nil, "stop() must release Held once the player item is gone")
    }
}
