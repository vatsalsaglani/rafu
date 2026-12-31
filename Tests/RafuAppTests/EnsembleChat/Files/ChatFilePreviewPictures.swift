import AppKit
import Foundation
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
        .init(name: "picture-indigo", files: ["shots/launch-time.png"]),
        .init(name: "picture-khadi", files: ["shots/launch-time.png"], theme: "khadi"),
        .init(name: "missing-indigo", files: ["docs/none.md"]),
        .init(name: "missing-khadi", files: ["docs/none.md"], theme: "khadi"),
        .init(name: "narrow-indigo", files: ["docs/release-plan.md"], width: 300),
        .init(
            name: "back-khadi", files: ["docs/release-plan.md", "Sources/LaunchTimer.swift"],
            line: 12, theme: "khadi", width: 360),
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
            let path = root.appending(path: file).path(percentEncoded: false)
            stage.panel.openFile(
                try #require(ChatOpenFile(path: path, line: shot.line, sessionID: "s")))
            // The panel takes the kept width when it opens.
            try await stage.rest(10)
            stage.panel.width = shot.width
            try await stage.rest(60)
        }
        try await stage.rest(60)
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try #require(stage.picture().representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: "file-preview-\(shot.name).png"))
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
        try write(
            "shots/launch-time.png", ChatSharedArt.png(.chart, 1_300, 800, .blue, variant: 0))
    }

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
