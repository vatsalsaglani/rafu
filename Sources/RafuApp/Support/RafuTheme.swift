import AppKit
import SwiftUI

enum RafuThemeChoice: String, CaseIterable, Identifiable {
    case system
    case indigo
    case khadi
    case moss
    case slate
    case chalk
    case dracula
    case notionLight
    case notionDark
    case githubLight
    case githubDark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .indigo: "Indigo"
        case .khadi: "Khadi"
        case .moss: "Moss"
        case .slate: "Slate"
        case .chalk: "Chalk"
        case .dracula: "Dracula"
        case .notionLight: "Notion Light"
        case .notionDark: "Notion Dark"
        case .githubLight: "GitHub Light"
        case .githubDark: "GitHub Dark"
        }
    }
}

/// Pre-resolved SwiftUI colors for every theme token. Built once at decode so
/// view bodies never parse hex strings.
nonisolated struct RafuThemePalette: Sendable {
    // ui
    let appBackground: Color
    let sidebarBackground: Color
    let editorBackground: Color
    let elevatedBackground: Color
    let statusBarBackground: Color
    let tabBarBackground: Color
    let tabActiveBackground: Color
    let selection: Color
    let hover: Color
    let borderSubtle: Color
    let borderStrong: Color
    // Flat-refresh surfaces (UI plan U0). Optional in JSON with derived
    // fallbacks, so every existing theme renders identically until a theme
    // opts in.
    let cardBackground: Color
    let fieldBackground: Color
    let chipBackground: Color
    let accentSoft: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let accent: Color
    let accentHover: Color
    let onAccent: Color
    let focusRing: Color
    let error: Color
    let warning: Color
    let info: Color
    let success: Color
    let remoteIndicator: Color
    /// A second cool colour, for marks only: Grok Build and subagents in the chat.
    let violet: Color

    // editor extras used by chrome
    let gutterForeground: Color
    let gutterActiveForeground: Color
    let lineHighlight: Color

    // git
    let gitAdded: Color
    let gitModified: Color
    let gitDeleted: Color
    let gitRenamed: Color
    let gitUntracked: Color
    let gitIgnored: Color
    let gitConflict: Color
    let gitStaged: Color

    // diff
    let diffAddedBackground: Color
    let diffRemovedBackground: Color
    let diffAddedGutter: Color
    let diffRemovedGutter: Color
    let diffAddedWordBackground: Color
    let diffRemovedWordBackground: Color
}

nonisolated struct RafuTheme: Decodable, Sendable {
    nonisolated struct UIColors: Decodable, Sendable {
        let appBackground: String
        let editorBackground: String
        let elevatedBackground: String
        let textPrimary: String
        let textSecondary: String
        let accent: String
        let borderSubtle: String
        let selection: String
        // Optional richer tokens; fall back to derived values when absent so
        // older user themes keep loading.
        let sidebarBackground: String?
        let statusBarBackground: String?
        let tabBarBackground: String?
        let tabActiveBackground: String?
        let hover: String?
        let borderStrong: String?
        /// ANSI black in the terminal. Only for dark themes whose strong
        /// border is too light to hold white text.
        let terminalBlack: String?
        let cardBackground: String?
        let fieldBackground: String?
        let chipBackground: String?
        let accentSoft: String?
        let textMuted: String?
        let accentHover: String?
        let onAccent: String?
        let focusRing: String?
        let error: String?
        let warning: String?
        let info: String?
        let success: String?
        let remoteIndicator: String?
        let violet: String?
    }

    nonisolated struct EditorColors: Decodable, Sendable {
        let background: String
        let foreground: String
        let cursor: String
        let selectionBackground: String
        let lineHighlight: String
        let inactiveSelectionBackground: String?
        let gutterBackground: String?
        let gutterForeground: String?
        let gutterActiveForeground: String?
        let indentGuide: String?
        let indentGuideActive: String?
        let matchingBracketBorder: String?
        let findMatchBackground: String?
        let findMatchActiveBackground: String?
        let whitespace: String?
        let rulerBorder: String?
    }

    nonisolated struct GitColors: Decodable, Sendable {
        let added: String?
        let modified: String?
        let deleted: String?
        let renamed: String?
        let untracked: String?
        let ignored: String?
        let conflict: String?
        let staged: String?
    }

    nonisolated struct DiffColors: Decodable, Sendable {
        let addedBackground: String?
        let removedBackground: String?
        let addedGutter: String?
        let removedGutter: String?
        let addedWordBackground: String?
        let removedWordBackground: String?
    }

    nonisolated struct ThemeFonts: Decodable, Sendable {
        nonisolated struct EditorFont: Decodable, Sendable {
            let family: String?
            let size: Double?
            let lineHeightMultiple: Double?
        }

        let editor: EditorFont?
    }

    nonisolated struct SyntaxToken: Decodable, Sendable {
        let color: String?
        let fontStyle: String?
        let underline: Bool?
        let background: String?
    }

    let name: String
    let appearance: String
    let ui: UIColors
    let editor: EditorColors
    let git: GitColors?
    let diff: DiffColors?
    let fonts: ThemeFonts?
    let syntax: [String: SyntaxToken]
    let palette: RafuThemePalette
    /// The sizes that the user chose, `nil` for the size of the theme.
    private var sizes = RafuTextSizes()

    private enum CodingKeys: String, CodingKey {
        case name, appearance, ui, editor, git, diff, fonts, syntax
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        appearance = try container.decode(String.self, forKey: .appearance)
        ui = try container.decode(UIColors.self, forKey: .ui)
        editor = try container.decode(EditorColors.self, forKey: .editor)
        git = try container.decodeIfPresent(GitColors.self, forKey: .git)
        diff = try container.decodeIfPresent(DiffColors.self, forKey: .diff)
        fonts = try? container.decodeIfPresent(ThemeFonts.self, forKey: .fonts)
        syntax = try container.decode([String: SyntaxToken].self, forKey: .syntax)
        palette = Self.makePalette(
            ui: ui, editor: editor, git: git, diff: diff, isDark: appearance == "dark")
    }

    var colorScheme: ColorScheme { appearance == "dark" ? .dark : .light }
    var isDark: Bool { appearance == "dark" }

    /// The theme with the code and terminal sizes of the user.
    func sized(_ sizes: RafuTextSizes) -> RafuTheme {
        var theme = self
        theme.sizes = sizes
        return theme
    }

    var editorFontSize: CGFloat {
        sizes.code ?? CGFloat(fonts?.editor?.size ?? 13)
    }

    var terminalFontSize: CGFloat { sizes.terminal ?? editorFontSize }

    var editorLineHeightMultiple: CGFloat {
        CGFloat(fonts?.editor?.lineHeightMultiple ?? 1.4)
    }

    /// Resolves the theme's editor font. "SF Mono"/"system"/missing map to the
    /// system monospaced font, which is SF Mono on macOS.
    func resolvedEditorFont(weight: NSFont.Weight = .regular) -> NSFont {
        let size = editorFontSize
        if let family = fonts?.editor?.family,
            !["system", "SF Mono", ""].contains(family),
            let font = NSFont(name: family, size: size)
        {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Status colours for a theme that does not set them.
    static let defaultErrorHex = "#E06C75"
    static let defaultWarningHex = "#E8894A"
    static let defaultInfoHex = "#82A7F0"
    static let defaultSuccessHex = "#7CC08A"
    static func defaultVioletHex(isDark: Bool) -> String { isDark ? "#9D8CE8" : "#6B55C9" }

    /// The usage ring and warning colours as hex, for the widget snapshot
    /// (the extension never parses theme JSON). The same tokens and
    /// fallbacks `palette` resolves.
    var widgetInkSet: WidgetUsageSnapshot.InkSet {
        WidgetUsageSnapshot.InkSet(
            accent: ui.accent, info: ui.info ?? Self.defaultInfoHex,
            success: ui.success ?? Self.defaultSuccessHex,
            warning: ui.warning ?? Self.defaultWarningHex,
            critical: ui.error ?? Self.defaultErrorHex)
    }

    private static func makePalette(
        ui: UIColors,
        editor: EditorColors,
        git: GitColors?,
        diff: DiffColors?,
        isDark: Bool
    ) -> RafuThemePalette {
        func color(_ hex: String) -> Color { Color(rafuHex: hex) }
        func color(_ hex: String?, fallback: String) -> Color {
            color(hex ?? fallback)
        }

        let errorHex = ui.error ?? defaultErrorHex
        let warningHex = ui.warning ?? defaultWarningHex
        let infoHex = ui.info ?? defaultInfoHex
        let successHex = ui.success ?? defaultSuccessHex
        let accentHex = ui.accent

        return RafuThemePalette(
            appBackground: color(ui.appBackground),
            sidebarBackground: color(ui.sidebarBackground, fallback: ui.appBackground),
            editorBackground: color(ui.editorBackground),
            elevatedBackground: color(ui.elevatedBackground),
            statusBarBackground: color(ui.statusBarBackground, fallback: ui.appBackground),
            // The tab shelf sits inside the deck card, so a theme that does
            // not set it gets the card tone, never the frame colour.
            tabBarBackground: color(ui.tabBarBackground, fallback: ui.editorBackground),
            tabActiveBackground: color(ui.tabActiveBackground, fallback: ui.editorBackground),
            selection: color(ui.selection),
            hover: color(ui.hover, fallback: ui.selection),
            borderSubtle: color(ui.borderSubtle),
            borderStrong: color(ui.borderStrong, fallback: ui.borderSubtle),
            // Cards are the elevated surface; fields recess to the canvas so a
            // field on a card reads as a well; chips reuse the hover wash;
            // accentSoft is the scarce ~14% tint for selected nav/segments.
            cardBackground: color(ui.cardBackground, fallback: ui.elevatedBackground),
            fieldBackground: color(ui.fieldBackground, fallback: ui.appBackground),
            chipBackground: color(ui.chipBackground, fallback: ui.hover ?? ui.selection),
            accentSoft: color(ui.accentSoft, fallback: accentHex + "24"),
            textPrimary: color(ui.textPrimary),
            textSecondary: color(ui.textSecondary),
            textMuted: color(ui.textMuted, fallback: ui.textSecondary),
            accent: color(accentHex),
            accentHover: color(ui.accentHover, fallback: accentHex),
            onAccent: color(ui.onAccent, fallback: ui.appBackground),
            focusRing: color(ui.focusRing, fallback: accentHex + "66"),
            error: color(errorHex),
            warning: color(warningHex),
            info: color(infoHex),
            success: color(successHex),
            remoteIndicator: color(ui.remoteIndicator, fallback: infoHex),
            violet: color(ui.violet, fallback: defaultVioletHex(isDark: isDark)),
            gutterForeground: color(
                editor.gutterForeground, fallback: ui.textMuted ?? ui.textSecondary),
            gutterActiveForeground: color(
                editor.gutterActiveForeground, fallback: ui.textSecondary),
            lineHighlight: color(editor.lineHighlight),
            gitAdded: color(git?.added, fallback: successHex),
            gitModified: color(git?.modified, fallback: warningHex),
            gitDeleted: color(git?.deleted, fallback: errorHex),
            gitRenamed: color(git?.renamed, fallback: infoHex),
            gitUntracked: color(git?.untracked, fallback: infoHex),
            gitIgnored: color(git?.ignored, fallback: ui.textMuted ?? ui.textSecondary),
            gitConflict: color(git?.conflict, fallback: errorHex),
            gitStaged: color(git?.staged, fallback: successHex),
            diffAddedBackground: color(diff?.addedBackground, fallback: successHex + "26"),
            diffRemovedBackground: color(diff?.removedBackground, fallback: errorHex + "26"),
            diffAddedGutter: color(diff?.addedGutter, fallback: successHex),
            diffRemovedGutter: color(diff?.removedGutter, fallback: errorHex),
            diffAddedWordBackground: color(diff?.addedWordBackground, fallback: successHex + "4D"),
            diffRemovedWordBackground: color(diff?.removedWordBackground, fallback: errorHex + "4D")
        )
    }
}

enum RafuThemeCatalog {
    static let indigo = load(named: "indigo")
    static let khadi = load(named: "khadi")
    static let moss = load(named: "moss")
    static let slate = load(named: "slate")
    static let chalk = load(named: "chalk")
    static let dracula = load(named: "dracula")
    static let notionLight = load(named: "notion-light")
    static let notionDark = load(named: "notion-dark")
    static let githubLight = load(named: "github-light")
    static let githubDark = load(named: "github-dark")

    static func resolved(choice: RafuThemeChoice, systemScheme: ColorScheme) -> RafuTheme {
        switch choice {
        case .system: systemPairTheme(systemScheme: systemScheme)
        case .indigo: indigo
        case .khadi: khadi
        case .moss: moss
        case .slate: slate
        case .chalk: chalk
        case .dracula: dracula
        case .notionLight: notionLight
        case .notionDark: notionDark
        case .githubLight: githubLight
        case .githubDark: githubDark
        }
    }

    static func resolved(identifier: String, systemScheme: ColorScheme) -> RafuTheme {
        if let choice = RafuThemeChoice(rawValue: identifier) {
            return resolved(choice: choice, systemScheme: systemScheme)
        }
        if identifier.hasPrefix("user:") {
            let filename = String(identifier.dropFirst("user:".count))
            let url = ThemeFileService.themesDirectory.appending(path: filename)
            if let data = try? Data(contentsOf: url),
                let theme = try? JSONDecoder().decode(RafuTheme.self, from: data)
            {
                return theme
            }
        }
        return resolved(choice: .system, systemScheme: systemScheme)
    }

    /// The theme a non-scene surface (the notch HUD, terminal-notch-hud.md
    /// N-4) uses right now: resolved from the same inputs
    /// `WorkspaceSceneRoot` binds through the SwiftUI environment — the
    /// `themeChoice` default and the app's effective appearance. Captured
    /// by the HUD at show time; it does not live-update while the HUD is
    /// up (documented, accepted).
    @MainActor
    static func resolvedForCurrentAppearance() -> RafuTheme {
        let identifier =
            UserDefaults.standard.string(forKey: "themeChoice")
            ?? RafuThemeChoice.system.rawValue
        let scheme: ColorScheme =
            NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .dark : .light
        return resolved(identifier: identifier, systemScheme: scheme)
    }

    static func resourceURL(for choice: RafuThemeChoice) -> URL? {
        guard choice != .system else { return nil }
        let resourceName: String =
            switch choice {
            case .system: ""
            case .indigo: "indigo"
            case .khadi: "khadi"
            case .moss: "moss"
            case .slate: "slate"
            case .chalk: "chalk"
            case .dracula: "dracula"
            case .notionLight: "notion-light"
            case .notionDark: "notion-dark"
            case .githubLight: "github-light"
            case .githubDark: "github-dark"
            }
        return Bundle.main.url(
            forResource: resourceName,
            withExtension: "json",
            subdirectory: "Themes"
        )
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appending(path: "Resources/Themes/\(resourceName).json")
    }

    private static func load(named name: String) -> RafuTheme {
        let candidates = [
            Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Themes"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appending(path: "Resources/Themes/\(name).json"),
        ]

        for candidate in candidates.compactMap({ $0 }) {
            if let data = try? Data(contentsOf: candidate),
                let theme = try? JSONDecoder().decode(RafuTheme.self, from: data)
            {
                return theme
            }
        }
        fatalError("Missing bundled Rafu theme: \(name)")
    }
}

extension RafuThemePalette {
    /// Resolves a terminal session's color TAG to this theme's token
    /// (terminal-manager.md T-D) — never a raw hex value, so every theme
    /// restyles tagged sessions automatically.
    /// Presets resolve through the theme so they restyle with it; a
    /// `.custom` hex is used verbatim, which is the point of letting the
    /// user pick one.
    func color(for sessionColor: TerminalSessionColor) -> Color {
        switch sessionColor {
        case .accent: accent
        case .info: info
        case .success: success
        case .warning: warning
        case .error: error
        case .muted: textMuted
        case .custom(let hex): Color(rafuHex: hex)
        }
    }
}

extension Color {
    nonisolated init(rafuHex: String) {
        self.init(nsColor: NSColor(rafuHex: rafuHex))
    }

    /// `#RRGGBB` in sRGB, or nil when the color has no RGB representation
    /// (a pattern or catalog color that fails to convert). The inverse of
    /// `init(rafuHex:)`, used to store a color picked from the system
    /// picker — which yields device/P3 components that must be converted
    /// before they mean anything as hex.
    nonisolated var rafuHexString: String? {
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let channel = { (value: CGFloat) in Int((max(0, min(1, value)) * 255).rounded()) }
        return String(
            format: "#%02X%02X%02X",
            channel(srgb.redComponent),
            channel(srgb.greenComponent),
            channel(srgb.blueComponent)
        )
    }
}

extension NSColor {
    nonisolated convenience init(rafuHex value: String) {
        let hex = value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var parsed: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&parsed)
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let alpha: CGFloat
        if hex.count == 8 {
            red = CGFloat((parsed >> 24) & 0xff) / 255
            green = CGFloat((parsed >> 16) & 0xff) / 255
            blue = CGFloat((parsed >> 8) & 0xff) / 255
            alpha = CGFloat(parsed & 0xff) / 255
        } else {
            red = CGFloat((parsed >> 16) & 0xff) / 255
            green = CGFloat((parsed >> 8) & 0xff) / 255
            blue = CGFloat(parsed & 0xff) / 255
            alpha = 1
        }
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

extension EnvironmentValues {
    @Entry var rafuTheme: RafuTheme = RafuThemeCatalog.indigo
}
