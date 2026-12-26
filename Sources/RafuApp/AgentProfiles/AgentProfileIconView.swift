import AppKit
import RafuCore
import SwiftUI

/// Whether this Mac can draw an SF Symbol of a given name. The answer is
/// cached, so the lookup runs once for each name and not in each `body` pass.
enum AgentProfileSymbolAvailability {
    private static var cache: [String: Bool] = [:]

    static func isAvailable(_ name: String) -> Bool {
        if let known = cache[name] { return known }
        let found = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        cache[name] = found
        return found
    }

    /// `name`, or the fallback symbol when this system has no such symbol.
    static func resolved(_ name: String) -> String {
        isAvailable(name) ? name : AgentProfileIcon.fallback.value
    }
}

/// Draws one agent profile icon at a size. A symbol takes the icon's tint,
/// or the primary text colour with none; an emoji keeps its own colours.
/// Decorative: the caller gives the accessibility label.
struct AgentProfileIconView: View {
    @Environment(\.rafuTheme) private var theme
    let icon: AgentProfileIcon
    let size: CGFloat

    init(_ icon: AgentProfileIcon, size: CGFloat) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        Group {
            switch icon.kind {
            case .symbol:
                Image(systemName: AgentProfileSymbolAvailability.resolved(icon.value))
                    .font(.rafu(size * 0.85))
                    .foregroundStyle(symbolColour)
            case .emoji:
                Text(icon.value)
                    .font(.rafu(size * 0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
        .rafuFrame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var symbolColour: Color {
        icon.sessionColor.map { theme.palette.color(for: $0) } ?? theme.palette.textPrimary
    }
}
