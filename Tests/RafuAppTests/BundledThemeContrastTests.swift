import Foundation
import Testing

@testable import RafuApp

/// Rafu's own themes must keep text readable on every surface it can sit on:
/// 4.5:1, the usual minimum for small text.
@Suite("Bundled theme contrast")
@MainActor
struct BundledThemeContrastTests {
    @Test(
        "Text, state and Git colors reach 4.5:1 on every surface",
        arguments: ["indigo", "khadi", "moss", "slate", "chalk"])
    func textColorsAreReadable(name: String) throws {
        let choice = try #require(RafuThemeChoice(rawValue: name))
        let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
        let ui = theme.ui
        let surfaces = [
            ui.appBackground, ui.editorBackground, ui.elevatedBackground, ui.selection,
            try #require(ui.sidebarBackground), try #require(ui.statusBarBackground),
            try #require(ui.tabBarBackground), try #require(ui.tabActiveBackground),
            try #require(ui.hover),
        ]
        let git = try #require(theme.git)
        let optional = [
            ui.textMuted, ui.error, ui.warning, ui.info, ui.success, ui.remoteIndicator,
            git.added, git.modified, git.deleted, git.renamed, git.untracked, git.ignored,
            git.conflict, git.staged,
        ]
        let texts =
            try [ui.textPrimary, ui.textSecondary, ui.accent] + optional.map { try #require($0) }

        for text in texts {
            for surface in surfaces {
                let ratio = try contrast(text, surface)
                #expect(ratio >= 4.5, "\(name): \(text) on \(surface) is \(ratio):1")
            }
        }
        let button = try contrast(try #require(ui.onAccent), ui.accent)
        #expect(button >= 4.5, "\(name): button label is \(button):1")
    }

    private func contrast(_ first: String, _ second: String) throws -> Double {
        let a = try luminance(first)
        let b = try luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func luminance(_ hex: String) throws -> Double {
        let value = try #require(UInt32(hex.dropFirst().prefix(6), radix: 16))
        let channels = [16, 8, 0].map { shift -> Double in
            let channel = Double((value >> shift) & 0xFF) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }
}
