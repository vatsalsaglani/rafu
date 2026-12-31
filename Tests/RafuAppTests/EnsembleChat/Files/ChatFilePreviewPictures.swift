import AppKit
import Foundation
import PDFKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of the files beside the chat. Set `RAFU_FILE_PICTURES` to a folder.
/// Invented files only.
@Suite(
    "Pictures of files beside the chat", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_FILE_PICTURES"] != nil))
@MainActor
struct ChatFilePreviewPictures {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_FILE_PICTURES"] ?? "/nonexistent")

    struct Shot: Sendable, CustomTestStringConvertible {
        let name: String
        var files: [String]
        var line: Int?
        var theme = "indigo"
        var width = 520.0
        var testDescription: String { name }
    }

    nonisolated static let shots: [Shot] = [
        .init(name: "markdown-indigo", files: ["docs/release-plan.md"]),
        .init(name: "markdown-khadi", files: ["docs/release-plan.md"], theme: "khadi"),
        .init(name: "markdown-line", files: ["docs/release-plan.md"], line: 31),
        .init(name: "swift-line-indigo", files: ["Sources/LaunchTimer.swift"], line: 42),
        .init(
            name: "swift-line-khadi", files: ["Sources/LaunchTimer.swift"], line: 42,
            theme: "khadi"),
        .init(name: "csv-indigo", files: ["data/launch-times.csv"]),
        .init(name: "csv-khadi", files: ["data/launch-times.csv"], theme: "khadi"),
        .init(name: "csv-narrow", files: ["data/launch-times.csv"], width: 300),
        .init(name: "pdf-indigo", files: ["docs/release-report.pdf"]),
        .init(name: "pdf-khadi", files: ["docs/release-report.pdf"], theme: "khadi"),
        .init(name: "html-indigo", files: ["docs/coverage.html"]),
        .init(name: "html-khadi", files: ["docs/coverage.html"], theme: "khadi"),
        .init(name: "other-indigo", files: ["docs/startup.mov"]),
        .init(name: "outside-khadi", files: ["~/Documents/Trip/notes.md"], theme: "khadi"),
        .init(name: "picture-indigo", files: ["shots/launch-time.png"]),
        .init(name: "picture-khadi", files: ["shots/launch-time.png"], theme: "khadi"),
        .init(name: "missing-indigo", files: ["docs/none.md"]),
        .init(name: "missing-khadi", files: ["docs/none.md"], theme: "khadi"),
        .init(name: "narrow-indigo", files: ["docs/release-plan.md"], width: 300),
        .init(
            name: "back-khadi", files: ["docs/release-plan.md", "Sources/LaunchTimer.swift"],
            line: 12, theme: "khadi", width: 300),
    ]

    @Test("Each file in the real panel", arguments: shots)
    func scenes(_ shot: Shot) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: shot.theme, systemScheme: .dark)
        var root = URL(filePath: "/")
        let stage = try await WhatsNewChatStills.Stage(
            theme,
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                ),
                (ChatFixtures.agent("Codex", cli: .codex, program: .codex, status: .done), nil),
            ],
            events: { folder in
                root = folder
                try Self.write(to: folder)
                return [
                    .userMessage(text: "Is the release ready?", attachments: []),
                    .agentReply(
                        text:
                            "Almost. The plan is in [release-plan.md](docs/release-plan.md), and the timer starts at [LaunchTimer.swift:42](Sources/LaunchTimer.swift:42).\n\nThe numbers are in [launch-times.csv](data/launch-times.csv)."
                    ),
                ]
            })
        defer { stage.close() }
        try stage.mount(CGSize(width: shot.width + 480, height: 760))
        try await stage.rest(20)
        for file in shot.files {
            // Rafu answers for a place outside the project from the path alone.
            let path =
                file.hasPrefix("~")
                ? NSHomeDirectory() + file.dropFirst()
                : root.appending(path: file).path(percentEncoded: false)
            stage.panel.openFile(
                try #require(ChatOpenFile(path: path, line: shot.line, sessionID: "s")))
            // The panel takes the kept width when it opens.
            try await stage.rest(10)
            stage.panel.width = shot.width
            try await stage.rest(60)
        }
        try await stage.rest(60)
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let picture = try stage.picture()
        Self.drawPages(of: stage.view, in: picture)
        try #require(picture.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: "file-preview-\(shot.name).png"))
    }

    /// PDFKit draws the pages in layers of its own, which are empty in a window that
    /// never shows. This draws the same pages at the places that the view gives them.
    private static func drawPages(of view: NSView, in picture: NSBitmapImageRep) {
        func find(_ view: NSView) -> ChatFilePDFKitView? {
            (view as? ChatFilePDFKitView) ?? view.subviews.lazy.compactMap(find).first
        }
        guard let pdf = find(view), let document = pdf.document,
            let context = NSGraphicsContext(bitmapImageRep: picture)?.cgContext
        else { return }
        // The context has the points of the picture.
        let scale = picture.size.width / view.bounds.width
        func place(_ rect: CGRect) -> CGRect {
            let rect = pdf.convert(rect, to: view)
            let y = view.isFlipped ? view.bounds.height - rect.maxY : rect.minY
            return CGRect(
                x: rect.minX * scale, y: y * scale, width: rect.width * scale,
                height: rect.height * scale)
        }
        context.clip(to: place(pdf.bounds))
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let rect = place(pdf.convert(bounds, from: page))
            context.saveGState()
            context.setFillColor(.white)
            context.fill(rect)
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / bounds.width, y: rect.height / bounds.height)
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
        }
    }

    /// `RAFU_FILE_BEFORE` is a picture of the tab "Shared Files" with a PDF from the time
    /// before the previews.
    @Test("The tab Shared Files, before and now")
    func shared() async throws {
        let theme = RafuThemeCatalog.resolved(identifier: "indigo", systemScheme: .dark)
        var shared: ChatSharedFiles?
        var row: ChatRow.ID?
        let stage = try await WhatsNewChatStills.Stage(
            theme,
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                )
            ],
            events: { folder in
                try Self.write(to: folder)
                let files = ChatSharedFiles(
                    callID: "share", caption: "The report and the numbers of the release check.",
                    files: try [
                        "shots/launch-time.png", "docs/release-report.pdf",
                        "data/launch-times.csv", "docs/release-plan.md",
                        "Sources/LaunchTimer.swift", "docs/coverage.html", "docs/startup.mov",
                    ].map {
                        let path = folder.appending(path: $0).path(percentEncoded: false)
                        let bytes = try Data(contentsOf: URL(filePath: path)).count
                        return try #require(
                            ChatSharedFile(
                                path: path, kind: ChatAttachmentRef.kind(ofPath: path),
                                byteCount: Int64(bytes), width: 1_300, height: 800))
                    })
                shared = files
                let kinds: [ChatEvent.Kind] = [
                    .userMessage(
                        text: "Give me everything from the release check.", attachments: []),
                    .agentReply(text: "The release check made these files."), .sharedFiles(files),
                ]
                row = .event(ChatFixtures.events(kinds)[2].id)
                return kinds
            })
        defer { stage.close() }
        try stage.mount(CGSize(width: 1_045, height: 804))
        try await stage.rest(20)
        for (index, name) in [(1, "pdf"), (3, "markdown")] {
            stage.panel.openShared(
                .init(
                    shared: try #require(shared), index: index, card: stage.agents[0].id,
                    row: try #require(row), sessionID: "s"))
            try await stage.rest(100)
            let picture = try stage.picture()
            Self.drawPages(of: stage.view, in: picture)
            let old =
                index == 1
                ? ProcessInfo.processInfo.environment["RAFU_FILE_BEFORE"].flatMap {
                    NSImage(contentsOfFile: $0)
                } : nil
            try Self.write(picture, beside: old, to: "file-preview-shared-tab-\(name).png")
        }
    }

    private static func write(
        _ picture: NSBitmapImageRep, beside old: NSImage?, to name: String
    ) throws {
        let left = old == nil ? 0 : picture.size.width + 24
        let size = CGSize(width: left + picture.size.width, height: picture.size.height)
        let result = NSImage(size: size, flipped: false) { rect in
            NSColor.gray.setFill()
            rect.fill()
            old?.draw(in: CGRect(origin: .zero, size: picture.size))
            return picture.draw(
                in: CGRect(origin: CGPoint(x: left, y: 0), size: picture.size))
        }
        let data = try #require(result.tiffRepresentation)
        let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        try #require(png).write(to: folder.appending(path: name))
    }

    // MARK: The files

    static func write(to folder: URL) throws {
        func write(_ path: String, _ data: Data) throws {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        try write("docs/release-plan.md", Data(plan.utf8))
        try write("Sources/LaunchTimer.swift", Data(swift.utf8))
        let rows = (1...1_204).map { run in
            "\(run),\(["M1", "M3", "M4"][run % 3]),\(run % 2 == 0 ? "cold" : "warm"),0.\(410 + run * 37 % 390),\(118 + run % 23),\"Build \(run / 40 + 1), main\""
        }
        try write(
            "data/launch-times.csv",
            Data(("run,Mac,start,seconds,memory,build\n" + rows.joined(separator: "\n")).utf8))
        try write("docs/release-report.pdf", ChatFileTableTests.pdf(pages: 3))
        try write("docs/coverage.html", Data(page.utf8))
        try write("docs/startup.mov", Data(count: 8_200_000))
        try write(
            "shots/launch-time.png", ChatSharedArt.png(.chart, 1_300, 800, .blue, variant: 0))
    }

    private static let page = """
        <!doctype html>
        <html lang="en">
          <head>
            <title>Coverage</title>
            <style>
              body { font: 14px system-ui; margin: 24px; }
              .low { color: #b3261e; }
            </style>
          </head>
          <body>
            <h1>Coverage</h1>
            <!-- Made by the test run -->
            <p>LaunchTimer.swift: <b>94 %</b></p>
            <p class="low">WindowRestorer.swift: <b>61 %</b></p>
            <script>document.title = "Coverage of the last run"</script>
          </body>
        </html>
        """

    private static let plan = """
        ---
        title: Release plan
        status: in review
        ---
        # Release plan

        The release has **three** steps. Each step has an owner and a test, and the
        `LaunchTimer` gives the numbers.

        ## Steps

        | Step | Owner | State |
        | --- | --- | --- |
        | Build | Claude Code | Done |
        | Measure | Codex | Running |
        | Publish | You | Waiting |

        ## Path of a build

        ```mermaid
        flowchart LR
          A[Build] --> B[Measure]
          B --> C[Publish]
        ```

        ## Checks

        - [x] The build has no warnings
        - [x] The launch is below one second
        - [ ] The notes are ready

        ```swift
        let timer = LaunchTimer()
        timer.start()
        ```

        The numbers are in [launch-times.csv](../data/launch-times.csv).

        ![The launch time](../shots/launch-time.png)
        """

    private static let swift: String = {
        let head = """
            import Foundation

            /// Measures the time from the start of the process to the first window.
            struct LaunchTimer {
                enum Phase: String, CaseIterable {
                    case process, scene, window
                }

                private var marks: [Phase: Date] = [:]
                let limit: TimeInterval = 1.0

                mutating func mark(_ phase: Phase, at date: Date = .now) {
                    marks[phase] = date
                }

            """
        let body = (1...12).map {
            """

                /// The time of run \($0), in seconds.
                func run\($0)() -> TimeInterval? {
                    guard let start = marks[.process], let end = marks[.window] else { return nil }
                    return end.timeIntervalSince(start) / \($0).0
                }

            """
        }.joined()
        return head + body + "}\n"
    }()
}
