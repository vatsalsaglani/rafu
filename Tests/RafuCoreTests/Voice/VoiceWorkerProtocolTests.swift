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
        try VoiceWorkerRequest(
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
}
