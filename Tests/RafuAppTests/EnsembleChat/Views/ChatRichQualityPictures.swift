import AppKit
import JSONRenderCore
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of `ChatRichQualitySamples` to compare the app with an earlier build
/// and with the prototype. It runs only with `RAFU_RICH_QUALITY_PICS`, a folder.
@Suite("Pictures of the finish of rich views", .serialized)
@MainActor
struct ChatRichQualityPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_RICH_QUALITY_PICS"]
    private nonisolated static let names = ChatRichQualitySamples.specs.keys.sorted()

    @Test("Each sheet, narrow and wide", .enabled(if: folder != nil), arguments: names)
    func sheets(name: String) async throws {
        let isMain = name.hasPrefix("quality")
        for theme in ["indigo", "khadi"] {
            for width in [CGFloat(740), 420] {
                try await draw(name, theme, width)
            }
            try await draw(name, theme, 740, size: .large)
            guard isMain || name == "controls" else { continue }
            for look in [ChatViewLook.card, .flat] { try await draw(name, theme, 420, look: look) }
        }
    }

    private func draw(
        _ name: String, _ theme: String, _ width: CGFloat, look: ChatViewLook = .tint,
        size: AppearanceReadingTextSize = .standard
    ) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let theme = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        let window = try await ChatRichQualityRig.window(
            name, width: width, look: look, theme: theme, size: size)
        var file = "\(name)-\(Int(width))-\(theme.name.lowercased())"
        if look != .tint { file += "-\(look)" }
        if size != .standard { file += "-largest" }
        try window.png().write(to: folder.appending(path: file + ".png"))
    }
}

/// A sample in the row of the chat.
@MainActor
enum ChatRichQualityRig {
    static func window(
        _ name: String, width: CGFloat, look: ChatViewLook = .tint,
        theme: RafuTheme = RafuThemeCatalog.indigo, size: AppearanceReadingTextSize = .standard
    ) async throws -> ChatViewRig {
        try await window(
            spec: try #require(ChatRichQualitySamples.specs[name]), width: width, look: look,
            theme: theme, size: size)
    }

    static func window(
        spec text: String, width: CGFloat, look: ChatViewLook = .tint,
        theme: RafuTheme = RafuThemeCatalog.indigo, size: AppearanceReadingTextSize = .standard
    ) async throws -> ChatViewRig {
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        let response = try await rig.call([
            "title": "Results of the last run",
            "spec": try JSONSerialization.jsonObject(with: Data(text.utf8)),
        ])
        #expect(response.error == nil, "\(response.error ?? "")")
        let view = try #require(
            response.toolResult?.viewName.flatMap(ChatViewName.init(rawValue:)))
        _ = await rig.source(view, session: "s1")
        let row = ChatRichViewRow(
            reference: .init(place: rig.place(), session: "s1", name: view), title: nil,
            source: "", look: look, agentName: "Grok", program: .grokBuild,
            row: .event(.init(sessionID: "s1", line: 1)), part: 0, board: rig.board,
            draft: { _ in }, views: rig.views, models: ChatRichViewModels())
        let window = ChatViewRig(
            width: width, theme: theme, reading: size,
            // With Reduce Transparency the tones are others, and these tests name the tones.
            row.environment(\.rafuMotionAllowed, false)
                .chatStyled().allowsGlassInTests())
        window.hosting.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        await PreviewRig.settle(window.hosting, 12)
        window.fitHeight()
        await PreviewRig.settle(window.hosting, 8)
        return window
    }
}
