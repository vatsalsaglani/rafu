import RafuCore
import SwiftUI

/// An opaque sRGB colour with the arithmetic of the contrast rules.
nonisolated struct ChatTone: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The alpha of an eight-digit value is not used.
    init(hex: String) {
        let color = NSColor(rafuHex: hex)
        self.init(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// This colour with `part` (0 to 1) of `other` in it.
    func mixed(with other: ChatTone, _ part: Double) -> ChatTone {
        ChatTone(
            red: red + (other.red - red) * part, green: green + (other.green - green) * part,
            blue: blue + (other.blue - blue) * part)
    }

    /// The WCAG contrast, from 1 to 21.
    func contrast(with other: ChatTone) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/// The colour of each agent program. A name or a word always stands beside it,
/// so it is never the only sign, and it never colours body text.
nonisolated enum ChatAgentTint {
    /// The brand colour of Claude. The marks of Codex and Grok Build are black
    /// and white, so the other programs get a colour of the theme.
    static let claudeHex = "#D97757"
    /// The minimum contrast of a mark (WCAG 1.4.11).
    static let markContrast = 3.0

    static func hex(for cli: ConductorCLIID, ui: RafuTheme.UIColors, isDark: Bool) -> String {
        switch cli {
        case .claudeCode: claudeHex
        case .codex: ui.info ?? RafuTheme.defaultInfoHex
        case .antigravity: ui.remoteIndicator ?? ui.info ?? RafuTheme.defaultInfoHex
        case .grokBuild: ui.violet ?? RafuTheme.defaultVioletHex(isDark: isDark)
        default: ui.textSecondary
        }
    }

    /// `tint`, mixed with `text` in small steps until it is readable.
    static func readable(
        _ tint: ChatTone, on background: ChatTone, text: ChatTone, minimum: Double = markContrast
    ) -> ChatTone {
        for step in 0..<50 {
            let mixed = tint.mixed(with: text, Double(step) / 50)
            if mixed.contrast(with: background) >= minimum { return mixed }
        }
        return text
    }
}
