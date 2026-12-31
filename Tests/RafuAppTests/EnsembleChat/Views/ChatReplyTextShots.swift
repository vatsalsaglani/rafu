import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of a reply with MarkdownUI at the left and the text view at the right. Set
/// `RAFU_SELECT_PICTURES` to a folder. Invented content only.
@Suite(
    "Pictures of the text of a reply", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_SELECT_PICTURES"] != nil))
@MainActor
struct ChatReplyTextShots {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_SELECT_PICTURES"] ?? "/nonexistent")

    @Test(
        "One long reply", arguments: ["indigo", "khadi"],
        [
            AppearanceReadingTextSize.standard, .large,
        ])
    func long(theme: String, reading: AppearanceReadingTextSize) async throws {
        try await shoot(
            ChatReplyTextSamples.long, theme, reading, width: 740,
            to: "chat-select-long-\(theme)-\(reading.rawValue).png")
    }

    @Test("A chat of 420 points", arguments: ["indigo", "khadi"])
    func narrow(theme: String) async throws {
        try await shoot(
            ChatReplyTextSamples.long, theme, .standard, width: 420,
            to: "chat-select-narrow-420-\(theme).png")
    }

    @Test("The small parts")
    func parts() async throws {
        try await shoot(
            ChatReplyTextSamples.small.dropFirst(2).joined(separator: "\n\nNext.\n\n"), "indigo",
            .standard, width: 560, to: "chat-select-parts-indigo.png")
    }

    @Test("A selection from a paragraph into the code", arguments: ["indigo", "khadi"])
    func selection(theme: String) async throws {
        try await shoot(
            ChatReplyTextSamples.long, theme, .standard, width: 740,
            selecting: ("warp plan", "let count"), to: "chat-select-selection-\(theme).png")
    }

    /// Prints numbers. They are of the build of the tests, so compare only the two.
    @Test("The time for a long reply and for 40 rows")
    func speed() async throws {
        let clock = ContinuousClock()
        let text = ChatReplyTextSamples.veryLong
        let theme = RafuThemeCatalog.indigo
        var style = ChatReplyTextStyle(size: 15, text: .white, link: .blue, rule: .gray)
        for round in 1...3 {
            var built = NSAttributedString()
            let plain = clock.measure { built = ChatReplyTextBuilder(style: style).build(text) }
            var builder = ChatReplyTextBuilder(style: style)
            builder.highlight = { code, language in
                nonisolated(unsafe) var colors: NSAttributedString?
                MainActor.assumeIsolated {
                    colors = TreeSitterCodeSyntaxHighlighter.attributedString(
                        code: code, language: language, theme: theme)
                }
                return colors
            }
            let colored = clock.measure { built = builder.build(text) }
            let view = ChatReplyTextView.make()
            let show = clock.measure { view.show(built) }
            var height: CGFloat = 0
            let layout = clock.measure { height = view.height(width: 684) }
            let again = clock.measure { _ = view.height(width: 420) }
            print(
                "MEASURE long reply round \(round): \(text.utf8.count) bytes, build \(plain), with code colours \(colored), set \(show), layout \(layout), other width \(again), height \(height)"
            )
        }
        style = ChatReplyTextStyle(size: 17, text: .white, link: .blue, rule: .gray)
        for isSelectable in [false, true, false, true] {
            for (name, text) in [("40 small", ""), ("40 long", ChatReplyTextSamples.long)] {
                var size = CGSize.zero
                let time = clock.measure {
                    let rig = ChatViewRig(
                        width: 684,
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<40, id: \.self) { row in
                                ChatReplyText(
                                    text: text.isEmpty
                                        ? ChatReplyTextSamples.small[row % 16]
                                        : "Row \(row). " + text)
                            }
                        }
                        .environment(\.chatSelectableReplies, isSelectable))
                    size = rig.hosting.frame.size
                }
                print(
                    "MEASURE \(name) rows selectable=\(isSelectable): \(time), height \(size.height)"
                )
            }
        }
    }

    private func shoot(
        _ text: String, _ name: String, _ reading: AppearanceReadingTextSize, width: CGFloat,
        selecting: (String, String)? = nil, to file: String
    ) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        var images: [NSBitmapImageRep] = []
        for isSelectable in [false, true] {
            let rig = ChatReplyTextRig.rig(
                text, isSelectable: isSelectable, width: width, theme: theme, reading: reading,
                padding: 28)
            rig.hosting.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            await PreviewRig.settle(rig.hosting, 5)
            rig.fitHeight()
            if let selecting, let view = ChatReplyTextRig.textViews(in: rig.hosting).first {
                let words = view.string as NSString
                view.setSelectedRange(
                    NSUnionRange(words.range(of: selecting.0), words.range(of: selecting.1)))
                rig.hosting.window?.makeFirstResponder(view)
            }
            await PreviewRig.settle(rig.hosting, 5)
            images.append(try #require(PreviewRig.draw(rig.hosting)))
        }
        let gap = 16.0
        let size = CGSize(
            width: images[0].size.width * 2 + gap,
            height: max(images[0].size.height, images[1].size.height))
        let result = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        result.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: result)
        NSColor.gray.setFill()
        CGRect(origin: .zero, size: size).fill()
        for (index, image) in images.enumerated() {
            image.draw(
                in: CGRect(
                    x: Double(index) * (image.size.width + gap),
                    y: size.height - image.size.height, width: image.size.width,
                    height: image.size.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(
            at: Self.folder, withIntermediateDirectories: true)
        try #require(result.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: file))
    }
}
