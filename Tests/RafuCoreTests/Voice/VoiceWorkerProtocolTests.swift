import Foundation
import Testing

@testable import RafuCore

@Suite("Voice worker arguments and request")
struct VoiceWorkerProtocolTests {
    @Test("The made argument list is the one voice mode accepts")
    func arguments() throws {
        let made = VoiceWorkerArguments.make()
        #expect(VoiceWorkerArguments.isVoiceMode(made))
        try VoiceWorkerArguments.parse(made)
    }

    @Test("Each other shape is refused")
    func badArguments() {
        #expect(throws: MeetingWorkerUsageError.wrongArguments) {
            try VoiceWorkerArguments.parse(["--mode", "voice"])
        }
        #expect(throws: MeetingWorkerUsageError.unsupportedProtocol) {
            try VoiceWorkerArguments.parse(["--mode", "voice", "--protocol", "2"])
        }
        #expect(!VoiceWorkerArguments.isVoiceMode(["--mode", "live-text", "--protocol", "1"]))
    }

    @Test("A request with neither part is refused")
    func neitherPart() {
        #expect(throws: VoiceWorkerRequestError.neitherPartPresent) {
            try VoiceWorkerRequest().validated()
        }
    }

    @Test("A good speak request validates")
    func goodSpeak() throws {
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "F1"))
        #expect(try request.validated() == request)
    }

    @Test("A voice code that is not ^[FM][1-5]$ is refused")
    func badVoiceCode() {
        for bad in ["F0", "F6", "G1", "f1", "F11", "FM1", ""] {
            #expect(throws: VoiceWorkerRequestError.badVoice, "\(bad)") {
                try VoiceWorkerRequest(
                    speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: bad)
                ).validated()
            }
        }
    }

    @Test("Steps outside 2 to 16 are refused")
    func badSteps() {
        #expect(throws: VoiceWorkerRequestError.badSteps) {
            try VoiceWorkerRequest(
                speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "F1", steps: 1)
            ).validated()
        }
        #expect(throws: VoiceWorkerRequestError.badSteps) {
            try VoiceWorkerRequest(
                speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "F1", steps: 17)
            ).validated()
        }
    }

    @Test("Speed outside 0.7 to 1.5 is refused")
    func badSpeed() throws {
        #expect(throws: VoiceWorkerRequestError.badSpeed) {
            try VoiceWorkerRequest(
                speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "F1", speed: 0.6)
            ).validated()
        }
        #expect(throws: VoiceWorkerRequestError.badSpeed) {
            try VoiceWorkerRequest(
                speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "F1", speed: 1.6)
            ).validated()
        }
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "F1", speed: 0.7))
        #expect(try request.validated() == request)
    }

    @Test("A model folder that is not absolute, or has . or .., is refused")
    func badModelFolder() {
        for bad in ["voice", "/tmp/../voice", "/tmp/./voice", "/tmp/voice/.."] {
            #expect(throws: VoiceWorkerRequestError.badModelFolder, "\(bad)") {
                try VoiceWorkerRequest(
                    speak: VoiceWorkerSpeakRequest(modelFolder: bad, voice: "F1")
                ).validated()
            }
        }
    }

    @Test("A chunk tier other than 1,120 ms is refused")
    func badChunk() throws {
        #expect(throws: VoiceWorkerRequestError.badChunkMilliseconds) {
            try VoiceWorkerRequest(
                hear: VoiceWorkerHearRequest(modelFolder: "/tmp/hear", chunkMilliseconds: 560)
            ).validated()
        }
        _ = try VoiceWorkerRequest(
            hear: VoiceWorkerHearRequest(modelFolder: "/tmp/hear", chunkMilliseconds: 1_120)
        ).validated()
    }

    @Test("The request is Codable, both ways")
    func codable() throws {
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: "/tmp/voice", voice: "M1"),
            hear: VoiceWorkerHearRequest(modelFolder: "/tmp/hear"))
        let data = try JSONEncoder().encode(request)
        #expect(data.count <= VoiceWorkerProtocol.maximumRequestBytes)
        let decoded = try JSONDecoder().decode(VoiceWorkerRequest.self, from: data)
        #expect(decoded == request)
    }

    /// A temporary folder with no symbolic link in its path. `/var` is a
    /// link to `/private/var`; `realpath(3)` resolves it, matching what
    /// `MeetingWorkerPathCheck.check` walks.
    private func makeRoot(_ name: String) throws -> URL {
        let raw = FileManager.default.temporaryDirectory.appending(
            path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        guard let resolved = realpath(raw.path, nil) else { return raw }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private func makeCatalogFolder() throws -> URL {
        let folder = try makeRoot("rafu-voice-model-\(UUID().uuidString)")
        for entry in VoiceModelLayout.requiredEntries() {
            let url = folder.appending(path: entry)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        return folder
    }

    @Test("A folder with every catalog file present validates")
    func validateWithAllFiles() throws {
        let folder = try makeCatalogFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(VoiceModelLayout.missingEntries(in: folder).isEmpty)
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: folder.path, voice: "F1"))
        #expect(try request.validate() == request)
    }

    @Test("A missing catalog file is refused before any library call")
    func validateWithMissingFile() throws {
        let folder = try makeCatalogFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let configEntry = "\(VoiceNaturalVoiceCatalog.localFolderName)/tts.json"
        try FileManager.default.removeItem(at: folder.appending(path: configEntry))
        #expect(VoiceModelLayout.missingEntries(in: folder) == [configEntry])
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: folder.path, voice: "F1"))
        #expect(throws: VoiceWorkerRequestError.modelMissing) {
            try request.validate()
        }
    }

    @Test("A part with no usable files goes, and the other part stays")
    func validateOnePart() throws {
        let voice = try makeCatalogFolder()
        let ears = try makeRoot("rafu-voice-ears-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: voice)
            try? FileManager.default.removeItem(at: ears)
        }
        let speak = VoiceWorkerSpeakRequest(modelFolder: voice.path, voice: "F1")
        let hear = VoiceWorkerHearRequest(modelFolder: ears.path)
        let both = VoiceWorkerRequest(speak: speak, hear: hear)
        #expect(try both.validate() == VoiceWorkerRequest(speak: speak))
        #expect(throws: VoiceWorkerRequestError.modelMissing) {
            try VoiceWorkerRequest(hear: hear).validate()
        }
        for entry in MeetingWorkerModelLayout.requiredEntries(for: .nemotronEnglish) {
            try FileManager.default.createDirectory(
                at: ears.appending(path: entry), withIntermediateDirectories: true)
        }
        #expect(try both.validate() == both)
        try FileManager.default.removeItem(at: voice)
        #expect(try both.validate() == VoiceWorkerRequest(hear: hear))
        // A bad shape is a fault of the app, so nothing starts.
        var bad = both
        bad.hear?.chunkMilliseconds = 560
        #expect(throws: VoiceWorkerRequestError.badChunkMilliseconds) { try bad.validate() }
    }

    @Test("A model folder that does not exist is refused")
    func validateWithNoFolder() throws {
        let root = try makeRoot("rafu-voice-missing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "no-such-model", directoryHint: .isDirectory)
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: folder.path, voice: "F1"))
        #expect(throws: VoiceWorkerRequestError.modelMissing) {
            try request.validate()
        }
    }

    @Test("A symbolic link in the model path is refused")
    func validateWithSymbolicLink() throws {
        let real = try makeCatalogFolder()
        defer { try? FileManager.default.removeItem(at: real) }
        let root = try makeRoot("rafu-voice-link-root-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appending(path: "link", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: link.path, voice: "F1"))
        #expect(throws: VoiceWorkerRequestError.symbolicLinkInPath) {
            try request.validate()
        }
    }
}
