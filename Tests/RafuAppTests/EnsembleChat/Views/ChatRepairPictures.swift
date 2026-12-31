import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Four blocks that agents wrote with a small fault, before and after the reader
/// repairs them. Set `RAFU_REPAIR_PICTURES` to a folder. Invented text only.
@Suite(
    "Pictures of repaired blocks", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_REPAIR_PICTURES"] != nil))
@MainActor
struct ChatRepairPictures {
    /// The reason and the line are those of Rafu 0.1.41.
    private static let blocks: [(source: String, reason: String, line: Int)] = [
        (
            """
            steps: Three lanes
            > Read the settings | lane 1
            > Draw the menu | lane 2
            - Write the tests
            """, "Only one step can be the step in work.", 3
        ),
        (
            """
            tests: 136 passed | 0 failed | 0 skipped | the panel's own tests
            ! PanelTests.hold | slow on a busy Mac
            """,
            "The first row gives the counts, for example: 412 passed | 1 failed | 3 skipped | 41 s.",
            2
        ),
        (
            """
            link: Read more
            The plan | /Users/ann/app-menu/docs/plan.md
            """, "The second cell is an https address, or a path in the project.", 2
        ),
        (
            """
            facts: Release
            Version | 0.2.0 |
            + Tests | 8611 passed |
            """, "A row has an empty cell.", 2
        ),
    ]

    /// Repairs that change what a view has in it.
    private static let others = [
        "steps: No marks\nRead the code\nWrite the menu",
        "tests: No counts\nx MenuTests.opens | expected 2, got 1\nMenuTests.closes",
        "tests\n13 tests failed, 1,204 passed in 41 s",
        "timeline: Today\n09:10 Build started\nThen all was quiet",
        "chart: Two units\nDebug | 107 s\nRelease | 2 min",
        "compare: Uneven\n| Option | Speed | Risk |\n|---|---|---|\n| > SQLite | fast |\n| Files | slow | low | old |",
        "facts: A note\nVersion | 0.2.0\nonly for testers\nSize |",
    ]

    @Test("Before and after", arguments: ["indigo", "khadi"], ["before", "after", "others"])
    func draw(theme name: String, page: String) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let size = CGSize(width: 520, height: page == "others" ? 800 : 640)
        let view = NSHostingView(
            rootView: column(page, theme)
                .frame(width: size.width, height: size.height, alignment: .top)
                .background(theme.palette.editorBackground)
                .rafuTheme(theme)
                .environment(\.rafuMotionAllowed, false)
                .environment(\.colorScheme, theme.colorScheme))
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        defer { window.close() }
        await PreviewRig.settle(view, 40)
        try write(try #require(PreviewRig.draw(view)), "\(page)-\(name)")
    }

    @Test("The panel names the worktree", arguments: ["indigo", "khadi"])
    func worktree(theme name: String) async throws {
        var root = ""
        let stage = try await WhatsNewChatStills.Stage(
            RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark),
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                )
            ],
            events: { folder in
                let file = folder.appending(path: "plan.md")
                root = folder.path(percentEncoded: false)
                try Data("# The plan\n\n1. Read the settings\n2. Draw the menu\n".utf8).write(
                    to: file)
                return [
                    .userMessage(text: "Where is the plan?", attachments: []),
                    .agentReply(
                        text: "Here it is.\n\n```rafu\nlink: Read more\nThe plan | plan.md\n```"),
                ]
            })
        defer { stage.close() }
        try stage.mount(CGSize(width: 960, height: 420))
        try await stage.rest(20)
        stage.panel.openFile(
            try #require(
                ChatOpenFile(
                    path: root + "/plan.md", sessionID: "s",
                    worktree: ChatWorktree(root: "/Users/ann/fix-login"))))
        try await stage.rest(120)
        try write(stage.picture(), "worktree-\(name)")
    }

    private func write(_ picture: NSBitmapImageRep, _ name: String) throws {
        let folder = URL(
            filePath: try #require(
                ProcessInfo.processInfo.environment["RAFU_REPAIR_PICTURES"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(picture.representation(using: .png, properties: [:])).write(
            to: folder.appending(path: "forgiving-views-\(name).png"))
    }

    private func column(_ page: String, _ theme: RafuTheme) -> some View {
        let sources = page == "others" ? Self.others : Self.blocks.map(\.source)
        return VStack(alignment: .leading, spacing: 14) {
            Text(page == "before" ? "Before" : "After")
                .font(.rafu(13, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
            ForEach(sources.indices, id: \.self) { index in
                let source = "```rafu\n\(sources[index])\n```"
                if page == "before" {
                    ChatWrongBlockView(
                        source: source, reason: Self.blocks[index].reason,
                        line: Self.blocks[index].line)
                } else {
                    ChatReplyPartsView(
                        parts: ChatReplySplitter.parts(of: source), views: .tint,
                        agentName: "Claude Code", program: .claudeCode,
                        choice: { _ in .earlier }, openLink: { _ in }, openFile: { _ in })
                }
            }
        }
        .padding(18)
    }
}
