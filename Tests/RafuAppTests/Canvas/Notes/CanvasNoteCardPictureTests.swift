import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_NOTE_PICS=<folder>` draws whole notes with their
/// cover, icon, picture, agent change and live Markdown for a side-by-side
/// sheet. No file is read: each picture is the drawn sample.
@Suite("Pictures of whole notes", .serialized)
@MainActor
struct CanvasNoteCardPictureTests {
    private nonisolated static let isOn =
        ProcessInfo.processInfo.environment["RAFU_NOTE_PICS"] != nil

    private nonisolated static func flow(_ picture: String) -> String {
        flowText
            .replacingOccurrences(of: "# Board flow", with: "# 🧵 Board flow")
            .replacingOccurrences(of: "## Open questions", with: picture + "\n\n## Open questions")
    }
    private nonisolated static let flowText = CanvasNotePictureTests.flow
    private nonisolated static let picture =
        "![The link between two terminals](assets/board-flow.png)"

    private static func replaced(_ source: String) -> String {
        source
            .replacingOccurrences(
                of: "2. Rafu holds it until Codex ends its turn.",
                with: "2. Rafu holds it until Codex ends its turn (30 s at most)."
            )
            .replacingOccurrences(
                of: "- [ ] Show the hold time on the edge",
                with:
                    "- [x] Show the hold time on the edge\n- [ ] Tell the sender when the message goes out"
            )
    }

    @MainActor private struct Note {
        var isCard = false
        var source = flow(picture)
        var cover: CanvasNoteCover? = .thread
        var isEditing = false
        var isLive = false
        var hasCovers = true
        var scale = 1.0
        var prepare: (CanvasNoteBuffer) -> Void = { _ in }
    }

    private func draw(_ note: Note, _ size: CGSize, _ part: String, _ theme: RafuTheme)
        async throws
    {
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.note-pictures"),
                bookmarkMaker: { _ in throw CancellationError() }))
        var card = CanvasCard(
            title: "Board flow", rect: .init(x: 0, y: 0, width: 420, height: 460),
            content: .note(snapshot: note.source))
        card.noteCover = note.cover?.rawValue
        var document = CanvasDocument(title: "Board")
        document.cards = [card]
        let board = CanvasBoardState(document: document)
        let resources = CanvasBoardResources(board: board, session: session)
        session.canvasResources[board.id] = resources
        let owner = UUID()
        resources.present(owner: owner)
        let buffer = try #require(resources.note(for: card))
        note.prepare(buffer)
        try await CanvasNotePictureTests.save(
            CanvasNoteCard(
                card: card, board: board, session: session, presentationID: owner,
                isCurrentPresentation: true, scale: note.scale, showsInlineChrome: !note.isCard
            )
            .environment(\.canvasNoteCovers, note.hasCovers)
            .environment(\.canvasNoteFormatBar, true)
            .environment(\.canvasNoteLiveMarkdown, note.isLive)
            .environment(\.canvasNoteSamplePicture, CanvasNoteSamplePicture.image)
            .environment(\.canvasNoteSampleEditing, note.isEditing),
            size, part, theme)
    }

    @Test("Draw whole notes", .enabled(if: isOn), arguments: ["indigo", "khadi"])
    func draw(_ name: String) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let panel = CGSize(width: 440, height: 760)
        let card = CGSize(width: 392, height: 420)
        try await draw(Note(), panel, "n2-panel-read", theme)
        try await draw(Note(isCard: true), card, "n2-card-read", theme)
        try await draw(Note(cover: nil, hasCovers: false), panel, "n2-panel-off", theme)
        try await draw(
            Note(cover: nil), CGSize(width: 440, height: 170), "n2-icon-only", theme)
        for cover in CanvasNoteCover.allCases {
            try await draw(
                Note(cover: cover), CGSize(width: 440, height: 170), "n2-cover-\(cover.rawValue)",
                theme)
            try await draw(
                Note(isCard: true, cover: cover), CGSize(width: 392, height: 90),
                "n2-cover-card-\(cover.rawValue)", theme)
        }
        for width in CanvasNotePicture.Width.allCases {
            var picture = CanvasNotePicture(
                caption: "The link between two terminals", path: "a.png")
            picture.width = width
            let source = "\(picture.markdown)\n\nText\n"
            try await draw(
                Note(source: source, cover: nil), CGSize(width: 440, height: 230),
                "n2-width-\(width.rawValue)", theme)
            try await CanvasNotePictureTests.save(
                Tools(picture: picture, drag: width == .medium ? 0.58 : nil),
                CGSize(width: 440, height: 200), "n2-tools-\(width.rawValue)", theme)
        }
        for isCard in [false, true] {
            try await draw(
                Note(isCard: isCard, source: "One line\n\n![]()\n\nText\n", cover: nil),
                CGSize(width: isCard ? 392 : 440, height: 140),
                "n2-\(isCard ? "card" : "panel")-frame", theme)
        }
        try await CanvasNotePictureTests.save(
            CanvasNoteIconPicker { _ in }.padding(8), nil, "n2-icons", theme)
        try await draw(
            Note(isCard: true, scale: 0.4), CGSize(width: 515, height: 420), "n2-mini", theme)

        let claude = CanvasNoteAgent(name: "Claude", cli: .claudeCode)
        for isCard in [false, true] {
            let place = isCard ? "card" : "panel"
            let size = isCard ? card : panel
            try await draw(
                Note(isCard: isCard) {
                    _ = $0.agentChanges.write(
                        $0.markdown + "\n- [ ] Test the paused link with two agents\n", by: claude)
                }, CGSize(width: size.width, height: isCard ? 720 : 860), "n2-\(place)-fresh",
                theme)
            try await draw(
                Note(isCard: isCard) {
                    _ = $0.agentChanges.write(Self.replaced($0.markdown), by: claude)
                    $0.agentChanges.showsMarkDiff = true
                }, size, "n2-\(place)-mark", theme)
            for isOpen in [false, true] {
                try await draw(
                    Note(isCard: isCard) {
                        _ = $0.agentChanges.hold(
                            .init(agent: claude, text: Self.replaced($0.markdown)) { _ in })
                        $0.agentChanges.showsDiff = isOpen
                    }, size, "n2-\(place)-banner\(isOpen ? "-open" : "")", theme)
            }
            for (part, isLive) in [("live", true), ("styled", false)] {
                try await draw(
                    Note(isCard: isCard, isEditing: true, isLive: isLive) {
                        $0.textView.setSelectedRange(NSRange(location: 4, length: 0))
                    }, size, "n2-\(place)-\(part)", theme)
                try await draw(
                    Note(
                        isCard: isCard, source: CanvasNotePictureTests.blocks + "\n\nText\n",
                        cover: nil, isEditing: true, isLive: isLive
                    ) {
                        $0.textView.setSelectedRange(
                            NSRange(location: $0.markdown.utf16.count, length: 0))
                    }, size, "n2-\(place)-\(part)-blocks", theme)
            }
        }
        // The signs show at the caret: before, in and after a bold word.
        for (step, word) in [("start", "How"), ("middle", "plain"), ("end", "Steps")] {
            try await draw(
                Note(isEditing: true, isLive: true) {
                    let text = $0.markdown as NSString
                    $0.textView.setSelectedRange(
                        NSRange(location: text.range(of: word).location + 1, length: 0))
                }, CGSize(width: 440, height: 400), "n2-caret-\(step)", theme)
        }
    }

    /// The tools need the pointer, so they are drawn over a picture here.
    private struct Tools: View {
        let picture: CanvasNotePicture
        let drag: CGFloat?
        var body: some View {
            Image(nsImage: CanvasNoteSamplePicture.image).resizable()
                .aspectRatio(640 / 250, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                .overlay {
                    CanvasNotePictureTools(
                        picture: picture, container: 400, dragShare: .constant(drag),
                        change: { _ in })
                }
                .frame(width: 400 * (drag ?? picture.width.share))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(20)
        }
    }
}
