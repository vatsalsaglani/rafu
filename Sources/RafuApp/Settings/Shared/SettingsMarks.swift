import SwiftUI

/// A short fact about a row: an icon and words, never a colour alone.
nonisolated struct SettingsMark: Hashable, Sendable, Identifiable {
    enum Tone: Hashable, Sendable {
        case quiet, leaves, cost, risk, good
    }

    let text: String
    let symbol: String
    var tone = Tone.quiet

    var id: String { text }

    static let leavesThisMac = SettingsMark(
        text: "Leaves this Mac", symbol: "arrow.up.right", tone: .leaves)
    static let costsMoney = SettingsMark(
        text: "Costs money", symbol: "dollarsign", tone: .cost)
    static let agentPlan = SettingsMark(
        text: "Uses your agent’s plan", symbol: "person.crop.circle", tone: .cost)
    static let needsDownload = SettingsMark(text: "Needs a download", symbol: "arrow.down.circle")
    static let needsKey = SettingsMark(text: "Needs a key", symbol: "key")

    static func risk(_ text: String) -> SettingsMark {
        SettingsMark(text: text, symbol: "exclamationmark.shield", tone: .risk)
    }

    /// For example "After restart".
    static func applies(_ text: String) -> SettingsMark {
        SettingsMark(text: text, symbol: "clock")
    }
}

nonisolated extension SettingsRowInfo {
    /// The marks from the list of rows. `leavesNow` is false while the setting
    /// is off, because then nothing leaves this Mac.
    func marks(leavesNow: Bool = true) -> [SettingsMark] {
        var marks: [SettingsMark] = []
        if let risk { marks.append(.risk(risk)) }
        if leavesThisMac != nil, leavesNow { marks.append(.leavesThisMac) }
        switch cost {
        case .money: marks.append(.costsMoney)
        case .agentPlan: marks.append(.agentPlan)
        case nil: break
        }
        if let applies { marks.append(.applies(applies)) }
        return marks
    }
}

struct SettingsMarkView: View {
    @Environment(\.rafuTheme) private var theme
    let mark: SettingsMark

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: mark.symbol)
                .font(.rafu(9, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(mark.text)
                .font(.rafu(10.5, weight: .medium))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
        }
        .padding(EdgeInsets(top: 1, leading: 5, bottom: 1, trailing: 6))
        .background(mark.tone == .risk ? tint.opacity(0.1) : .clear, in: .capsule)
        .overlay {
            Capsule().strokeBorder(
                mark.tone == .risk || mark.tone == .leaves
                    ? tint.opacity(0.65) : theme.palette.borderSubtle)
        }
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch mark.tone {
        case .quiet: theme.palette.textMuted
        case .leaves: theme.palette.info
        case .cost: theme.palette.violet
        case .risk: theme.palette.warning
        case .good: theme.palette.success
        }
    }
}
