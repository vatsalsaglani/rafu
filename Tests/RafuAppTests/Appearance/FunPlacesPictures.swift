import AppKit
import RafuCore
import RafuWidgetShared
import SwiftUI
import Testing

@testable import RafuApp

/// Draws the sheets of the Fun mode drawings. It runs only with
/// `RAFU_FUN_PICTURES`, the folder for the pictures.
@Suite("Pictures of the Fun mode drawings", .serialized)
@MainActor
struct FunPlacesPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_FUN_PICTURES"]

    @Test("Draws each sheet", .enabled(if: folder != nil, "only with RAFU_FUN_PICTURES"))
    func draw() async throws {
        let folder = URL(filePath: try #require(Self.folder))
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let name = theme.name.lowercased()
            try await write(
                ringSheet(theme), size: CGSize(width: 800, height: 684), theme: theme,
                to: folder.appending(path: "fun-ring-\(name).png"))
            try await write(
                commitSheet(theme, panels: try await panels(theme)),
                size: CGSize(width: 800, height: 580), theme: theme,
                to: folder.appending(path: "fun-commit-\(name).png"))
            try await write(
                stitchSheet(theme), size: CGSize(width: 800, height: 480), theme: theme,
                to: folder.appending(path: "fun-card-stitch-\(name).png"))
        }
    }

    private func write(
        _ view: some View, size: CGSize, theme: RafuTheme, to url: URL
    ) async throws {
        let rig = FunRig(
            width: size.width, height: size.height,
            view.frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(theme.palette.appBackground)
                .rafuTheme(theme)
                .environment(\.colorScheme, theme.colorScheme))
        await PreviewRig.settle(rig.hosting, 5)
        let data = try #require(
            try rig.bitmap(pixels: 2).representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private func title(_ text: String, _ theme: RafuTheme) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
    }

    private func caption(_ text: String, _ theme: RafuTheme) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(theme.palette.textSecondary)
    }

    // MARK: Ring

    private func cluster(_ percents: [Double]) -> UsageRingCluster {
        let labels = ["5h", "7d", "monthly"]
        return UsageRingClusterBuilder.make(
            windows: zip(labels, percents).map {
                .init(label: $0, percent: $1, tokens: nil, resetsAt: nil)
            },
            observedAt: nil, mode: .used, displayName: "Claude", now: .now)!
    }

    private func ringSheet(_ theme: RafuTheme) -> some View {
        let ink = UsageCardInk.settings(theme: theme)
        let cases: [(String, [Double], Bool)] = [
            ("One window, 62 %", [62], false),
            ("Three windows", [62, 35, 12], false),
            ("Near the limit", [96, 88], false),
            ("Compact card (popover)", [62], true),
            ("Compact, two windows", [83, 40], true),
        ]
        func side(_ fun: Bool) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                title(fun ? "Fun mode on (app only)" : "Today (Fun mode off)", theme)
                ForEach(cases, id: \.0) { name, percents, compact in
                    VStack(alignment: .leading, spacing: 3) {
                        caption(name, theme)
                        UsageRingClusterView(
                            cluster: cluster(percents), ink: ink, compact: compact)
                    }
                }
                caption("Title bar marks (16 and 14 pt), 4 times larger", theme)
                HStack(spacing: 40) {
                    ForEach([(62.0, 35.0), (97.0, 82.0)], id: \.0) { five, week in
                        TerminalTitleUsageRings(
                            value: .init(
                                fiveHourUsedPercent: five, weeklyUsedPercent: week,
                                terminalSharePercent: 25),
                            layout: .rings, ink: ink
                        )
                        .scaleEffect(4, anchor: .topLeading)
                        .frame(width: 140, height: 66, alignment: .topLeading)
                    }
                }
            }
            .environment(\.rafuFunMode, fun)
            .frame(width: 380, alignment: .topLeading)
        }
        return HStack(alignment: .top, spacing: 16) {
            side(false)
            side(true)
        }
        .padding(12)
    }

    // MARK: Commit

    private func git(_ arguments: [String], at root: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = root
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
    }

    /// The panel before and after a commit: with more to commit, and clean.
    private func panels(_ theme: RafuTheme) async throws -> [(String, NSImage)] {
        var pictures: [(String, NSImage)] = []
        for (fun, isMore) in [(false, true), (true, true), (false, false), (true, false)] {
            let root = FileManager.default.temporaryDirectory.appending(
                path: "rafu-fun-pictures-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try git(["init", "-q", "-b", "main"], at: root)
            try git(["config", "user.name", "Rafu Tests"], at: root)
            try git(["config", "user.email", "rafu-tests@example.invalid"], at: root)
            try git(["config", "commit.gpgsign", "false"], at: root)
            try git(["config", "core.hooksPath", "/dev/null"], at: root)
            try Data("one\n".utf8).write(to: root.appending(path: "a.txt"))
            try git(["add", "a.txt"], at: root)
            if isMore { try Data("two\n".utf8).write(to: root.appending(path: "b.txt")) }
            let session = WorkspaceSession()
            session.descriptor = WorkspaceDescriptor(
                displayName: "Fun", location: .local(LocalWorkspaceReference(path: root.path)))
            await session.refreshGit()
            session.gitCommitMessage = "Sew one mark"
            let rig = FunRig(
                width: 260, height: 170,
                VStack(spacing: 0) {
                    Color.clear
                    GitCommitComposerView(session: session)
                }
                .environment(\.rafuFunMode, fun)
                .environment(\.funThreadHold, 600)
                .environment(\.rafuMotionLevel, .off)
                .rafuTheme(theme)
                .environment(\.colorScheme, theme.colorScheme)
                .background(theme.palette.sidebarBackground))
            _ = try await rig.picture()
            await session.commit()
            await PreviewRig.settle(rig.hosting, 8)
            let image = NSImage(size: rig.hosting.bounds.size)
            image.addRepresentation(try rig.bitmap(pixels: 2))
            let state = isMore ? "a file is left" : "a clean tree"
            pictures.append(("\(fun ? "Fun mode (app only)" : "Today"): \(state)", image))
        }
        return pictures
    }

    private func commitSheet(_ theme: RafuTheme, panels: [(String, NSImage)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            title("After a commit: the source control panel", theme)
            LazyVGrid(
                columns: [GridItem(.fixed(380)), GridItem(.fixed(380))], alignment: .leading,
                spacing: 12
            ) {
                ForEach(panels, id: \.0) { name, image in
                    VStack(alignment: .leading, spacing: 4) {
                        caption(name, theme)
                        Image(nsImage: image).resizable().frame(width: 260, height: 170)
                            .border(theme.palette.borderSubtle)
                    }
                }
            }
            title("The two stitches, 0.2 s (app only), 3 times larger", theme)
            HStack(spacing: 40) {
                ForEach([(0.0, "start"), (0.45, "middle"), (1.0, "end")], id: \.1) {
                    progress, name in
                    VStack(spacing: 4) {
                        CommitSewnCheck(progress: progress)
                            .scaleEffect(3)
                            .frame(width: 90, height: 90)
                        caption(name, theme)
                    }
                }
            }
        }
        .padding(12)
    }

    // MARK: Card stitch

    private func card(_ theme: RafuTheme, progress: Double?) -> some View {
        let palette = CanvasCardPalette.of(theme)
        let shape = RoundedRectangle(cornerRadius: CanvasCardMetrics.radius, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Claude Code · Done").font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
            Text("The tests pass. I changed two files.").font(.system(size: 11))
                .foregroundStyle(theme.palette.textSecondary)
        }
        .padding(12)
        .frame(width: 340, height: 90, alignment: .topLeading)
        .background(shape.fill(theme.palette.elevatedBackground))
        .overlay {
            CanvasCardBorder(
                look: .init(), status: .done, cli: nil, palette: palette,
                increaseContrast: false, strongBorder: theme.palette.borderStrong)
        }
        .overlay(alignment: .top) {
            if let progress {
                CanvasStitchThread(progress: progress, radius: CanvasCardMetrics.radius)
            }
        }
    }

    private func stitchSheet(_ theme: RafuTheme) -> some View {
        let frames: [(String, Double?)] = [
            ("Today (Fun mode off), and at rest in Fun mode", nil),
            ("Fun mode (app only): start", 0.04),
            ("middle", 0.5),
            ("end (also the still form at Calm and Off)", 1),
        ]
        return VStack(alignment: .leading, spacing: 22) {
            title("A long turn ends: one stitch on the top border", theme)
            ForEach(frames, id: \.0) { name, progress in
                HStack(spacing: 20) {
                    caption(name, theme).frame(width: 340, alignment: .leading)
                    card(theme, progress: progress)
                }
            }
        }
        .padding(12)
    }
}
