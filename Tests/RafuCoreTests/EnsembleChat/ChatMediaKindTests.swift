import Testing

@testable import RafuCore

@Suite("Ensemble Chat: the kind of a sound or a video")
struct ChatMediaKindTests {
    @Test(
        "Each known extension gives its kind, upper case included",
        arguments: [
            ("a.wav", ChatMediaKind.sound), ("a.WAV", .sound), ("a.mp3", .sound),
            ("a.m4a", .sound), ("a.aac", .sound), ("a.flac", .sound), ("a.aif", .sound),
            ("a.aiff", .sound), ("a.mp4", .video), ("a.MOV", .video), ("a.m4v", .video),
        ])
    func known(_ pair: (path: String, kind: ChatMediaKind)) {
        #expect(ChatMediaKind(path: "/tmp/\(pair.path)") == pair.kind)
    }

    @Test(
        "No extension, an unknown one, a double extension and an unplayable kind give nil",
        arguments: ["a", "a.txt", "a.mp4.txt", "a.webm", "a.mkv", "a.ogg", "a.caf"])
    func unknown(_ name: String) {
        #expect(ChatMediaKind(path: "/tmp/\(name)") == nil)
    }

    @Test("The MIME type table has an entry for each known extension, and no other")
    func mime() {
        let known = [
            "wav": "audio/vnd.wave", "mp3": "audio/mpeg", "m4a": "audio/x-m4a",
            "aac": "audio/aac", "flac": "audio/flac", "aif": "audio/aiff",
            "aiff": "audio/aiff", "mp4": "video/mp4", "mov": "video/quicktime",
            "m4v": "video/x-m4v",
        ]
        for (fileExtension, mime) in known {
            #expect(ChatMediaKind.mimeType(forPath: "/tmp/a.\(fileExtension)") == mime)
        }
        #expect(ChatMediaKind.mimeType(forPath: "/tmp/a.webm") == nil)
        #expect(ChatMediaKind.mimeType(forPath: "/tmp/a") == nil)
    }

    @Test(
        "The time text",
        arguments: [
            (0.0, "0:00"), (4.0, "0:04"), (4.6, "0:05"), (11.0, "0:11"), (65.0, "1:05"),
            (3_727.0, "1:02:07"),
        ])
    func time(_ pair: (seconds: Double, text: String)) {
        #expect(ChatMediaTime.text(pair.seconds) == pair.text)
    }

    @Test("The key step is 2 seconds up to a minute, then 10")
    func step() {
        #expect(ChatMediaTime.step(forLength: 11) == 2)
        #expect(ChatMediaTime.step(forLength: 60) == 2)
        #expect(ChatMediaTime.step(forLength: 61) == 10)
    }
}
