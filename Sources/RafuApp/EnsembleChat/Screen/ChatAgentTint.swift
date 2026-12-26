import RafuCore
import SwiftUI

/// The colour of each agent program. A name or a word always stands beside it,
/// so it is never the only sign, and it never colours body text.
nonisolated enum ChatAgentTint {
    /// The brand colour of Claude. The marks of Codex and Grok Build are black
    /// and white, so the other programs get a colour of the theme.
    static let claudeHex = "#D97757"
    /// The minimum contrast of a mark (WCAG 1.4.11).
    static let markContrast = ChatTone.markContrast

    static func hex(for cli: ConductorCLIID, ui: RafuTheme.UIColors, isDark: Bool) -> String {
        switch cli {
        case .claudeCode: claudeHex
        case .codex: ui.info ?? RafuTheme.defaultInfoHex
        case .antigravity: ui.remoteIndicator ?? ui.info ?? RafuTheme.defaultInfoHex
        case .grokBuild: ui.violet ?? RafuTheme.defaultVioletHex(isDark: isDark)
        default: ui.textSecondary
        }
    }

    static func readable(
        _ tint: ChatTone, on background: ChatTone, text: ChatTone, minimum: Double = markContrast
    ) -> ChatTone {
        tint.readable(on: background, text: text, minimum: minimum)
    }
}
