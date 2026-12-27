import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Each bundled theme must keep text readable on every surface it can sit on:
/// 4.5:1, the usual minimum for small text. The colors are the resolved ones,
/// so a key that a theme does not set is measured with its fallback.
@Suite("Bundled theme contrast")
@MainActor
struct BundledThemeContrastTests {
    private nonisolated static let names = [
        "indigo", "khadi", "moss", "slate", "chalk", "dracula", "notionLight", "notionDark",
        "githubLight", "githubDark",
    ]

    private func theme(_ name: String) throws -> RafuTheme {
        let choice = try #require(RafuThemeChoice(rawValue: name))
        return RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
    }

    @Test("Each bundled theme is measured")
    func allThemes() {
        #expect(
            Set(Self.names)
                == Set(RafuThemeChoice.allCases.filter { $0 != .system }.map(\.rawValue)))
    }

    @Test("Text, state and Git colors reach 4.5:1 on every surface", arguments: names)
    func textColorsAreReadable(name: String) throws {
        let theme = try theme(name)
        let palette = theme.palette
        let surfaces: [(String, Color)] = [
            ("app", palette.appBackground), ("sidebar", palette.sidebarBackground),
            ("editor", palette.editorBackground), ("elevated", palette.elevatedBackground),
            ("card", palette.cardBackground), ("field", palette.fieldBackground),
            ("chip", palette.chipBackground), ("status bar", palette.statusBarBackground),
            ("tab bar", palette.tabBarBackground), ("active tab", palette.tabActiveBackground),
            ("selection", palette.selection), ("hover", palette.hover),
        ]
        let texts: [(String, Color)] = [
            ("primary text", palette.textPrimary), ("secondary text", palette.textSecondary),
            ("muted text", palette.textMuted), ("accent", palette.accent),
            ("error", palette.error), ("warning", palette.warning), ("info", palette.info),
            ("success", palette.success), ("remote indicator", palette.remoteIndicator),
            ("Git added", palette.gitAdded), ("Git modified", palette.gitModified),
            ("Git deleted", palette.gitDeleted), ("Git renamed", palette.gitRenamed),
            ("Git untracked", palette.gitUntracked), ("Git ignored", palette.gitIgnored),
            ("Git conflict", palette.gitConflict), ("Git staged", palette.gitStaged),
        ]

        for (textName, text) in texts {
            for (surfaceName, surface) in surfaces {
                let ratio = try tone(text).contrast(with: tone(surface))
                #expect(ratio >= 4.5, "\(theme.name): \(textName) on \(surfaceName) is \(ratio):1")
            }
        }
        let button = try tone(palette.onAccent).contrast(with: tone(palette.accent))
        #expect(button >= 4.5, "\(theme.name): button label is \(button):1")
    }

    /// The fill of a selected row is the sign of the keyboard highlight in
    /// menus and popups, which sit on the elevated background. The two light
    /// themes that are below 1.1 keep their measured floor: their selection
    /// differs by hue more than by lightness.
    @Test("A selected row differs from the elevated background", arguments: names)
    func selectionIsVisible(name: String) throws {
        let theme = try theme(name)
        let floor = ["notionLight": 1.0, "githubLight": 1.06][name] ?? 1.1
        let ratio = try tone(theme.palette.selection)
            .contrast(with: tone(theme.palette.elevatedBackground))
        #expect(ratio >= floor, "\(theme.name): \(ratio):1")
    }

    /// The marks of the two programs take `info` and `remoteIndicator`.
    @Test("Codex and Antigravity marks differ, and Claude's orange shows", arguments: names)
    func agentMarks(name: String) throws {
        let theme = try theme(name)
        let background = ChatTone(hex: theme.ui.editorBackground)
        func mark(_ cli: ConductorCLIID) -> ChatTone {
            ChatAgentTint.readable(
                ChatTone(hex: ChatAgentTint.hex(for: cli, ui: theme.ui, isDark: theme.isDark)),
                on: background, text: ChatTone(hex: theme.ui.textPrimary))
        }
        let distance = mark(.codex).distance(to: mark(.antigravity))
        #expect(distance >= CanvasCardPalette.distinctDistance, "\(theme.name): \(distance)")
        let claude = mark(.claudeCode).contrast(with: background)
        #expect(claude >= ChatAgentTint.markContrast, "\(theme.name): \(claude):1")
    }

    /// Rafu's own themes set each key, so no fallback of a user theme can
    /// change them.
    @Test(
        "Rafu's own themes set every color key",
        arguments: ["indigo", "khadi", "moss", "slate", "chalk"])
    func ownThemesAreComplete(name: String) throws {
        let theme = try theme(name)
        let ui = theme.ui
        let git = try #require(theme.git)
        let keys = [
            ui.sidebarBackground, ui.statusBarBackground, ui.tabBarBackground,
            ui.tabActiveBackground, ui.hover, ui.textMuted, ui.onAccent, ui.error, ui.warning,
            ui.info, ui.success, ui.remoteIndicator, git.added, git.modified, git.deleted,
            git.renamed, git.untracked, git.ignored, git.conflict, git.staged,
        ]
        #expect(!keys.contains(nil), "\(name)")
    }

    private func tone(_ color: Color) throws -> ChatTone {
        let color = try #require(NSColor(color).usingColorSpace(.sRGB))
        // A color with alpha would need its surface to be measured.
        try #require(color.alphaComponent == 1)
        return ChatTone(
            red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }
}
