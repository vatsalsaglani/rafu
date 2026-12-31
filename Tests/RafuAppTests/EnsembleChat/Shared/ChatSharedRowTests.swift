import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: shared files in the list of rows")
struct ChatSharedRowTests {
    static func file(
        _ path: String, _ width: Int? = 1_600, _ height: Int? = 1_000, bytes: Int64? = nil,
        kind: ChatAttachmentRef.Kind = .image
    ) throws -> ChatSharedFile {
        try #require(
            ChatSharedFile(path: path, kind: kind, byteCount: bytes, width: width, height: height))
    }

    private func step(_ callID: String, result: String? = "ok") -> ChatEvent.Kind {
        .step(
            ChatStep(
                callID: callID, toolName: "Read", summary: "a",
                result: result.map { ChatStepResult(text: $0) }))
    }

    @Test("Shared files take the row of their call, between the steps")
    func between() throws {
        let shared = ChatSharedFiles(
            callID: "b", caption: "Looks", files: [try Self.file("/work/a.png")])
        let kinds = [
            step("a"), step("b", result: nil), .sharedFiles(shared), step("c"),
            .agentReply(text: "Done"),
        ]
        let rows = ChatRowMapper(
            events: ChatFixtures.events(kinds), capabilities: .verified(for: .claudeCode)
        ).content().rows
        let words = rows.map { row in
            switch row.content {
            case .step(let step, _): step.callID ?? ""
            case .sharedFiles(let files): files.countText
            case .reply: "reply"
            default: "?"
            }
        }
        #expect(words == ["a", "1 picture", "c", "reply"])
    }

    @Test("The log keeps one event for a call and its files, at the place of the call")
    func log() throws {
        let shared = ChatSharedFiles(
            callID: "b", caption: nil, files: [try Self.file("/work/a.png")])
        let events = ChatFixtures.events([
            step("b", result: nil), step("c"), .sharedFiles(shared),
        ])
        var log = ChatConversationLog()
        log.append(events, arrival: nil)
        let kept = log.content(with: []).events
        #expect(kept.map(\.kind) == [.sharedFiles(shared), events[1].kind])
        #expect(kept.first?.id == events[0].id)
    }

    @Test("The count in words")
    func count() throws {
        let picture = try Self.file("/work/a.png")
        let other = try Self.file("/work/a.pdf", nil, nil, kind: .file)
        func words(_ files: [ChatSharedFile]) -> String {
            ChatSharedFiles(callID: nil, caption: nil, files: files).countText
        }
        #expect(words([picture]) == "1 picture")
        #expect(words([picture, picture, other]) == "2 pictures, 1 file")
        #expect(words([other, other]) == "2 files")
    }

    @Test("Sounds and videos get their own words")
    func countWithMedia() throws {
        let sound = try Self.file("/work/a.wav", nil, nil, kind: .file)
        let video = try Self.file("/work/a.mp4", nil, nil, kind: .file)
        let other = try Self.file("/work/a.pdf", nil, nil, kind: .file)
        let shared = ChatSharedFiles(
            callID: nil, caption: nil, files: [sound, sound, video, other])
        #expect(shared.countText == "2 sounds, 1 video, 1 file")
    }
}
