import AppKit
import RafuCore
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
        var cover: CanvasNoteCoverChoice? = .drawn(.thread)
        var symbol: String?
        var isEditing = false
        var isLive = false
        var hasCovers = true
        var scale = 1.0
        var others: [CanvasCard] = []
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
        card.noteCover = note.cover?.value
        card.noteIcon = note.symbol
        var document = CanvasDocument(title: "Board")
        document.cards = [card] + note.others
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
            .environment(
                \.canvasNoteSamplePicture, note.others.isEmpty ? CanvasNoteSamplePicture.image : nil
            )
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
                Note(cover: .drawn(cover)), CGSize(width: 440, height: 170),
                "n2-cover-\(cover.rawValue)",
                theme)
            try await draw(
                Note(isCard: true, cover: .drawn(cover)), CGSize(width: 392, height: 90),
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

    // MARK: Icons and covers

    /// A part of an older sheet with the prototype, which has 1.5 pixels for
    /// each point.
    private static func prototype(_ sheet: String, _ part: CGRect, _ theme: RafuTheme) throws
        -> NSImage
    {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../docs/plans/look-and-feel/comparisons").standardized
            .appending(path: "\(sheet)-\(theme.isDark ? "indigo" : "khadi").png")
        let data = try Data(contentsOf: url)
        let image = try #require(NSBitmapImageRep(data: data)?.cgImage?.cropping(to: part))
        return NSImage(
            cgImage: image, size: CGSize(width: part.width / 1.5, height: part.height / 1.5))
    }

    private static func app(_ part: String, _ theme: RafuTheme) throws -> NSImage {
        let folder = try #require(ProcessInfo.processInfo.environment["RAFU_NOTE_PICS"])
        return try #require(
            NSImage(
                contentsOf: URL(filePath: folder)
                    .appending(path: "\(part)-\(theme.isDark ? "indigo" : "khadi").png")))
    }

    private struct Sheet: View {
        struct Item: Identifiable {
            let title: String
            let image: NSImage
            var id: String { title }
        }
        @Environment(\.rafuTheme) private var theme
        let rows: [[Item]]

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(rows[row]) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(theme.palette.textPrimary)
                                Image(nsImage: item.image)
                            }
                        }
                    }
                }
            }
            .fixedSize()
            .padding(20)
            .background(theme.palette.appBackground)
        }
    }

    /// Four covers in a row, as the band of the side panel.
    private struct Covers: View {
        @Environment(\.rafuTheme) private var theme
        var body: some View {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(440)), count: 2), spacing: 14) {
                ForEach(CanvasNoteCover.allCases, id: \.self) { cover in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(cover.title).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.palette.textPrimary)
                        CanvasNoteCoverBand(cover: cover).frame(height: 60)
                        CanvasNoteCoverBand(cover: cover).frame(width: 392, height: 5)
                    }
                }
            }
            .padding(20)
            .fixedSize()
        }
    }

    private struct Icons: View {
        let icon: CanvasNoteHeaderIcon?
        let recents: AgentProfileIconRecents
        var body: some View {
            CanvasNoteIconList(icon: icon, recents: recents, pick: { _, _ in }, close: {})
                .padding(8)
        }
    }

    @Test(
        "Draw the icon picker, the gallery and the covers", .enabled(if: isOn),
        arguments: ["indigo", "khadi"])
    func drawLook(_ name: String) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let suite = TestDefaultsSuite.name("dev.rafu.note-look-pictures")
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { TestDefaultsSuite.remove(suite) }
        let recents = AgentProfileIconRecents(defaults: defaults)
        for icon in ["🧵", "🚀"] {
            recents.record(try #require(AgentProfileIcon(kind: .emoji, value: icon)))
        }
        func save(_ view: some View, _ part: String) async throws {
            try await CanvasNotePictureTests.save(view, nil, part, theme)
        }
        let panel = CGSize(width: 440, height: 759)
        let card = CGSize(width: 392, height: 419)

        try await save(Icons(icon: nil, recents: recents), "look-emoji")
        try await save(Icons(icon: .symbol("briefcase.fill"), recents: recents), "look-symbols")
        try await save(
            Sheet(rows: [
                [
                    .init(
                        title: "Icon picker: prototype",
                        image: try Self.prototype(
                            "notes-covers", CGRect(x: 1_413, y: 1_699, width: 299, height: 164),
                            theme)),
                    .init(title: "App, no icon", image: try Self.app("look-emoji", theme)),
                    .init(title: "App, a symbol", image: try Self.app("look-symbols", theme)),
                ]
            ]), "note-icon-picker")

        for (part, cover) in [
            ("look-gallery-none", nil), ("look-gallery-drawn", .drawn(.stitch)),
            ("look-gallery-own", .picture("a.png")),
        ] as [(String, CanvasNoteCoverChoice?)] {
            try await save(
                CanvasNoteCoverGallery(
                    model: CanvasNoteCoverGalleryModel(selected: cover) { _ in },
                    picture: CanvasNoteSamplePicture.image
                ) {}.padding(8), part)
        }
        try await save(
            Sheet(rows: [
                [
                    .init(
                        title: "App, no cover (the prototype has no gallery)",
                        image: try Self.app("look-gallery-none", theme)),
                    .init(
                        title: "App, a drawn cover",
                        image: try Self.app("look-gallery-drawn", theme)),
                ],
                [
                    .init(
                        title: "App, a picture of the user",
                        image: try Self.app("look-gallery-own", theme))
                ],
            ]), "note-cover-gallery")

        for (sheet, cover) in [
            ("note-drawn-cover", .drawn(.dawn)), ("note-picture-cover", .picture("a.png")),
        ] as [(String, CanvasNoteCoverChoice)] {
            try await draw(Note(cover: cover), panel, "look-panel", theme)
            try await draw(
                Note(source: Self.flowText, cover: cover, symbol: "map"), panel, "look-symbol",
                theme)
            try await draw(Note(isCard: true, cover: cover), card, "look-card", theme)
            try await save(
                Sheet(rows: [
                    [
                        .init(
                            title: "Side panel: prototype (cover Thread)",
                            image: try Self.prototype(
                                "notes-cover", CGRect(x: 30, y: 95, width: 660, height: 1_138),
                                theme)),
                        .init(title: "App", image: try Self.app("look-panel", theme)),
                        .init(
                            title: "App, a symbol as the icon",
                            image: try Self.app("look-symbol", theme)),
                    ],
                    [
                        .init(
                            title: "Board card: prototype (cover Thread)",
                            image: try Self.prototype(
                                "notes-cover", CGRect(x: 30, y: 1_300, width: 587, height: 628),
                                theme)),
                        .init(title: "App", image: try Self.app("look-card", theme)),
                    ],
                ]), sheet)
        }
        // Live Markdown is off: the emoji shows in the title only.
        try await draw(
            Note(cover: .drawn(.mist), isEditing: true), CGSize(width: 440, height: 260),
            "note-raw-edit", theme)
        try await save(Covers(), "look-covers")
    }

    /// What the user saw in Edit mode with Live Markdown off.
    @Test("Draw the lines of Edit mode", .enabled(if: isOn), arguments: ["indigo", "khadi"])
    func drawEditMode(_ name: String) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let others = [CanvasNoteLookTests.agentCard(), CanvasNoteLookTests.plainCard()]
        let gone = UUID()
        let words = """
            # 🔒 Hello

            _hello_ and __bold__, but snake_case_name

            Ask [@Codex — Mahjong](rafu://node/\(others[0].id.rawValue.uuidString.lowercased())) \
            about [@Plan](rafu://node/\(others[1].id.rawValue.uuidString.lowercased())), not \
            [@Old card](rafu://node/\(gone.uuidString.lowercased())).

            ![]()
            """
        for (part, source) in [("last", words), ("line", words + "\n")] {
            for isCard in [false, true] {
                try await draw(
                    Note(
                        isCard: isCard, source: source, cover: nil, isEditing: true, others: others
                    ) {
                        $0.textView.setSelectedRange(
                            NSRange(location: source.utf16.count, length: 0))
                    }, CGSize(width: isCard ? 392 : 440, height: 360),
                    "edit-\(part)-\(isCard ? "card" : "panel")", theme)
            }
        }
        // `before-…` is the same picture from the code before the change.
        let rows = try ["panel", "card"].flatMap { place in
            try ["last", "line"].map { part in
                let words =
                    (place == "panel" ? "Side panel" : "Board card")
                    + (part == "last" ? ", box on the last line" : ", a line below the box")
                return try [("before-", "before"), ("", "after")].map { prefix, state in
                    Sheet.Item(
                        title: "\(words): \(state)",
                        image: try Self.app("\(prefix)edit-\(part)-\(place)", theme))
                }
            }
        }
        try await CanvasNotePictureTests.save(
            Sheet(rows: rows), nil, "note-edit-lines", theme)
    }

    @Test("Draw all covers in one sheet", .enabled(if: isOn))
    func drawCovers() async throws {
        let themes = ["indigo", "khadi"].map {
            RafuThemeCatalog.resolved(identifier: $0, systemScheme: .dark)
        }
        try await CanvasNotePictureTests.save(
            HStack(spacing: 0) {
                ForEach(themes, id: \.name) { theme in
                    Covers().background(theme.palette.editorBackground).rafuTheme(theme)
                }
            }.fixedSize(), nil, "note-covers-all", themes[0])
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
