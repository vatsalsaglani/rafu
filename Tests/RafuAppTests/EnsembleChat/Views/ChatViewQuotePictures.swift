import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Before | after pictures of the quote icon of a native view: the whole view
/// (its number, once it is in the message) and one row. Set
/// `RAFU_QUOTE_VIEW_PICTURES` to a folder.
@Suite(
    "Pictures of the quote icon of a view", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_QUOTE_VIEW_PICTURES"] != nil))
@MainActor
struct ChatViewQuotePictures {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_QUOTE_VIEW_PICTURES"] ?? "/nonexistent"
    )

    @Test("Before and after, wide and narrow, in both themes")
    func pictures() throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for width: CGFloat in [700, 420] {
                try draw(theme: theme, width: width, isAfter: false, files: folder.files)
                try draw(theme: theme, width: width, isAfter: true, files: folder.files)
            }
        }
    }

    private func draw(theme: RafuTheme, width: CGFloat, isAfter: Bool, files: ChatAttachmentFiles)
        throws
    {
        let model = ChatScreenModel(files: files)
        let spot = ChatReplySpot(card: CanvasCardID(), row: .pending(UUID()))
        let sample = try ChatViewSamples.sample(.files)
        let content = ChatViewBlockView(
            sample.block, source: sample.source, look: .card, agentName: "Claude Code",
            program: .claudeCode
        )
        .environment(\.chatReplyQuoting, isAfter ? ChatReplyQuoting(model: model, spot: spot) : nil)
        let rig = ChatViewRig(width: width, theme: theme, content)
        if isAfter {
            // Quotes the whole view and its first row, so that both numbers show:
            // the clearest, and the only state that does not need a live hover.
            model.selection.viewBar = .ofView(spot, words: sample.block.plainText)
            model.perform(.add)
            let row = try #require(sample.block.plainText(ofRow: 0))
            model.selection.viewBar = .ofView(spot, rowIndex: 0, words: row)
            model.perform(.add)
            rig.fitHeight()
        }
        let name =
            "chat-quote-view-\(isAfter ? "after" : "before")-\(Int(width))-\(theme.isDark ? "indigo" : "khadi")"
        let data = try rig.png()
        try data.write(to: Self.folder.appending(path: "\(name).png"))
    }
}
