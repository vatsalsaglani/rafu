import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Views in replies: colours")
@MainActor
struct ChatViewInkTests {
    private static let themes = RafuThemeChoice.allCases.filter { $0 != .system }
        .map { RafuThemeCatalog.resolved(choice: $0, systemScheme: .dark) }
    private static let programs: [ConductorCLIID?] = [
        .claudeCode, .codex, .antigravity, .grokBuild, .cline, nil,
    ]

    @Test("Each text reaches 4.5:1 in each theme, look and agent colour", arguments: [false, true])
    func contrast(isFlat: Bool) {
        #expect(Self.themes.count == 10)
        for theme in Self.themes {
            for look in ChatViewLook.allCases {
                for program in Self.programs {
                    let ink = ChatViewInk(
                        .init(theme: theme, look: look, program: program, isFlat: isFlat))
                    let name = "\(theme.name), \(look), \(program?.rawValue ?? "none")"
                    let texts = [
                        ("text", ink.text), ("secondary", ink.secondary), ("good", ink.good),
                        ("bad", ink.bad), ("warning", ink.warning), ("info", ink.info),
                        ("accent", ink.accent),
                    ]
                    for (word, tone) in texts {
                        for (index, surface) in ink.textSurfaces.enumerated() {
                            let ratio = tone.contrast(with: surface)
                            #expect(ratio >= 4.5, "\(name): \(word) on \(index) is \(ratio)")
                        }
                    }
                    for tone in [ink.strongLine, ink.good, ink.bad] {
                        #expect(ink.text.contrast(with: ink.chipFill(tone)) >= 4.5, "\(name)")
                    }
                    #expect(ink.onAgent.contrast(with: ink.agent) >= 4.5, "\(name)")
                }
            }
        }
    }

    @Test("Indigo and Khadi keep the colours of the theme where they are readable")
    func themeColours() {
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let ink = ChatViewInk(
                .init(theme: theme, look: .card, program: .claudeCode, isFlat: false))
            #expect(ink.secondary == ChatTone(hex: theme.ui.textSecondary))
            #expect(ink.surface == ChatTone(hex: theme.ui.elevatedBackground))
        }
    }

    @Test("Increase Contrast and Reduce Transparency remove each tinted fill")
    func flat() {
        for look in ChatViewLook.allCases {
            let ink = ChatViewInk(
                .init(
                    theme: RafuThemeCatalog.indigo, look: look, program: .codex, isFlat: true))
            #expect(Set([ink.surface, ink.surfaceTop, ink.option, ink.optionMarked]).count == 1)
            #expect(ink.borderWidth == 1.5)
        }
    }
}
