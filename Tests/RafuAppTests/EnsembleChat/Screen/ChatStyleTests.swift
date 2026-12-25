import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Chat colours")
@MainActor
struct ChatStyleTests {
    private static let themes: [RafuTheme] = RafuThemeChoice.allCases.filter { $0 != .system }
        .map { RafuThemeCatalog.resolved(choice: $0, systemScheme: .dark) }
    private static let programs: [ConductorCLIID] = [
        .claudeCode, .codex, .antigravity, .grokBuild, .cline,
    ]

    private func tint(_ cli: ConductorCLIID, _ theme: RafuTheme) -> ChatTone {
        ChatAgentTint.readable(
            ChatTone(hex: ChatAgentTint.hex(for: cli, ui: theme.ui, isDark: theme.isDark)),
            on: ChatTone(hex: theme.ui.editorBackground), text: ChatTone(hex: theme.ui.textPrimary))
    }

    @Test("Each agent mark reaches 3:1 in each bundled theme, and the four differ")
    func marks() {
        #expect(Self.themes.count == 10)
        for theme in Self.themes {
            let background = ChatTone(hex: theme.ui.editorBackground)
            for cli in Self.programs {
                let ratio = tint(cli, theme).contrast(with: background)
                #expect(ratio >= 3, "\(theme.name): \(cli) is \(ratio):1")
            }
            #expect(Set(Self.programs.prefix(4).map { tint($0, theme) }).count == 4)
        }
    }

    @Test("Claude keeps its orange where that orange is readable")
    func claude() {
        for theme in Self.themes where theme.name != RafuThemeCatalog.khadi.name {
            #expect(tint(.claudeCode, theme) == ChatTone(hex: "#D97757"), "\(theme.name)")
        }
    }

    @Test("Text on the bubbles and cards reaches 4.5:1 in each bundled theme")
    func bubbles() {
        for theme in Self.themes {
            let background = ChatTone(hex: theme.ui.editorBackground)
            let text = ChatTone(hex: theme.ui.textPrimary)
            var surfaces = [ChatStyle.userBubble(ui: theme.ui)]
            for cli in Self.programs {
                surfaces.append(background.mixed(with: tint(cli, theme), ChatStyle.markFill))
            }
            for surface in surfaces {
                let ratio = text.contrast(with: surface)
                #expect(ratio >= 4.5, "\(theme.name): \(ratio):1")
            }
        }
    }

    @Test("The quiet text of the header stays readable on the light of each agent")
    func wash() {
        for theme in Self.themes {
            let background = ChatTone(hex: theme.ui.editorBackground)
            let muted = ChatTone(hex: theme.ui.textMuted ?? theme.ui.textSecondary)
            for cli in Self.programs {
                let ratio = muted.contrast(
                    with: background.mixed(with: tint(cli, theme), ChatStyle.washFill))
                #expect(ratio >= 4.5, "\(theme.name), \(cli): \(ratio):1")
            }
        }
    }

    @Test("A state word has its colour only when it is readable as text")
    func stateWord() {
        let white = ChatTone(hex: "#FFFFFF")
        let gray = ChatTone(hex: "#4C5667")
        let dark = ChatTone(hex: "#9A4B00")
        #expect(ChatStyle.stateWord(dark, on: white, otherwise: gray) == dark)
        #expect(
            ChatStyle.stateWord(ChatTone(hex: "#E8894A"), on: white, otherwise: gray) == gray)
    }

    @Test("A theme of low contrast still gives a readable mark, or its text colour")
    func guardedTint() {
        let background = ChatTone(hex: "#808080")
        let text = ChatTone(hex: "#101010")
        let mark = ChatAgentTint.readable(
            ChatTone(hex: "#8A8A8A"), on: background, text: text)
        #expect(mark.contrast(with: background) >= 3)
        // Nothing reaches the limit here, so the text colour is the answer.
        let weak = ChatTone(hex: "#909090")
        #expect(
            ChatAgentTint.readable(ChatTone(hex: "#858585"), on: background, text: weak) == weak)
    }

    @Test("Motion needs Reduce Motion off and a screen that somebody can see")
    func motion() {
        #expect(ChatMotion.isOn(reduceMotion: false, motionAllowed: true))
        #expect(!ChatMotion.isOn(reduceMotion: true, motionAllowed: true))
        #expect(!ChatMotion.isOn(reduceMotion: false, motionAllowed: false))
    }

    @Test("Only the names of known agents are marked in a message")
    func mentions() {
        let agents = ChatFixtures.agents
        func names(_ text: String) -> [String] {
            ChatRouting.mentions(in: text, agents: agents).map { String(text[$0]) }
        }
        #expect(names("@codex ask @Neon, not me@codex or @nobody") == ["@codex", "@Neon"])
        #expect(names("no names, @").isEmpty)
        let styled = ChatMentionText.styled("Hi @codex", agents: agents, color: nil)
        #expect(styled.runs.count == 2)
        #expect(String(styled.characters) == "Hi @codex")
    }
}
