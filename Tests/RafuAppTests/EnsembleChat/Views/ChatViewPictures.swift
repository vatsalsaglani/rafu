import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The prototype beside the app. It runs only with `RAFU_REPLY_VIEW_PICS`, a
/// folder that has `slots.json` and `proto/<set>-<theme>-<look>-<width>.png`
/// from headless Chrome.
@Suite("Pictures of views in replies", .serialized)
@MainActor
struct ChatViewPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_REPLY_VIEW_PICS"]
    private static let looks: [(ChatViewLook, String)] = [
        (.flat, "a"), (.card, "b"), (.tint, "c"),
    ]

    @Test(
        "Prototype at the left, app at the right", .enabled(if: folder != nil),
        arguments: ["indigo", "khadi"], [true, false])
    func sheets(theme: String, isWide: Bool) throws {
        let folder = URL(filePath: try #require(Self.folder))
        let slots = try JSONDecoder().decode(
            [String: [String: CGFloat]].self,
            from: Data(contentsOf: folder.appending(path: "slots.json")))
        let width = isWide ? "w" : "n"
        func slot(_ name: String) throws -> CGFloat { try #require(slots[name]?[width]) }
        let place = isWide ? "wide" : "420"

        for (look, letter) in Self.looks {
            var rows: [(CGFloat, AnyView)] = []
            for kind in ChatViewKind.allCases {
                let sample = try ChatViewSamples.sample(kind)
                rows.append(
                    (
                        try slot(kind.rawValue),
                        AnyView(view(sample, look))
                    ))
            }
            try write(
                rows, proto: "kinds-\(theme)-\(letter)-\(width)", theme: theme, isWide: isWide,
                title: "\(look.rawValue.capitalized), \(theme.capitalized), \(place)",
                to: folder.appending(path: "out/reply-views-\(look.rawValue)-\(place)-\(theme).png")
            )
        }

        let choice = try ChatViewSamples.sample(.choice)
        let tests = try ChatViewSamples.sample(.tests)
        try write(
            [
                (try slot("choice"), AnyView(view(choice, .tint, .open(marked: "b")))),
                (try slot("choice"), AnyView(view(choice, .tint, .answered("b")))),
                (try slot("choice"), AnyView(view(choice, .tint, .earlier))),
                (
                    try slot("source"),
                    AnyView(
                        ChatViewContainer(
                            heading: .init(
                                title: "Release build, serial", icon: .tests,
                                kind: "Test result"),
                            look: .tint, agentName: "Claude Code", program: .claudeCode,
                            source: tests.source, copy: {}, maxWidth: 620, showsSource: true
                        ) {
                        } content: {
                        })
                ),
            ],
            proto: "states-\(theme)-c-\(width)", theme: theme, isWide: isWide,
            title: "Marked, answered, earlier, source, \(theme.capitalized), \(place)",
            to: folder.appending(path: "out/reply-views-states-\(place)-\(theme).png"))
    }

    /// The app alone: the largest reading size at 420 points, a narrow side,
    /// and links with a title.
    @Test(
        "Large text, a narrow place", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func large(theme: String) throws {
        let folder = URL(filePath: try #require(Self.folder))
        let links = try ChatViewSamples.view([
            "link: Read this", "Decision record | docs/decisions/0079-views.md | new, 64 lines",
            "The page | https://a.example/x",
        ])
        let kinds = try ChatViewKind.allCases.map(ChatViewSamples.sample) + [links]
        for (name, width, reading) in [
            ("large-420", 420, AppearanceReadingTextSize.large), ("narrow-260", 260, .standard),
        ] {
            try ChatViewRig(
                width: CGFloat(width),
                theme: RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark),
                reading: reading,
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(kinds.indices, id: \.self) { view(kinds[$0], .tint) }
                }
                .padding(10)
            ).png().write(to: folder.appending(path: "out/reply-views-\(name)-\(theme).png"))
        }
    }

    private func view(
        _ sample: (block: ChatViewBlock, source: String), _ look: ChatViewLook,
        _ choice: ChatViewChoiceState = .open(marked: nil)
    ) -> some View {
        ChatViewBlockView(
            sample.block, source: sample.source, look: look, agentName: "Claude Code",
            program: .claudeCode, choice: choice, openLink: { _ in }, openFile: { _ in },
            choose: { _ in }, copy: { _ in })
    }

    private func write(
        _ rows: [(CGFloat, AnyView)], proto: String, theme: String, isWide: Bool, title: String,
        to url: URL
    ) throws {
        let folder = URL(filePath: try #require(Self.folder))
        let width: CGFloat = isWide ? 700 : 420
        let height = rows.reduce(0) { $0 + $1.0 }
        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        let app = try ChatViewRig(
            width: width, height: height, theme: resolved,
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    rows[index].1.padding(10)
                        .frame(width: width, height: rows[index].0, alignment: .topLeading)
                }
            }
        ).image()
        let left = try #require(
            NSImage(contentsOf: folder.appending(path: "proto/\(proto).png")))
        let head: CGFloat = 28
        let gap: CGFloat = 16
        let size = CGSize(width: 2 * width + gap, height: height + head)
        let scale: CGFloat = 1.5
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(white: resolved.isDark ? 0 : 0.75, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        for (index, image) in [left, app].enumerated() {
            let x = CGFloat(index) * (width + gap)
            image.draw(in: CGRect(x: x, y: 0, width: width, height: height))
            let name = index == 0 ? "Prototype" : "App"
            ("\(name)  ·  \(title)" as NSString).draw(
                at: CGPoint(x: x + 10, y: height + 7),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: resolved.isDark ? NSColor.white : .black,
                ])
        }
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
