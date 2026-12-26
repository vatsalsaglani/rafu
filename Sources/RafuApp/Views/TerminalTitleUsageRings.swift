import RafuWidgetShared
import SwiftUI

/// The numbers one terminal title bar shows as rings. Values only: nothing
/// here reads a store, a file, or a clock. A percent that is `nil` or not
/// finite counts as absent, and an absent window draws no mark (its track
/// only, never a made-up zero arc).
nonisolated struct TerminalTitleUsageRingsValue: Equatable, Sendable {
    /// The account's display name, or `nil` when it has none.
    var accountName: String?
    /// The account's 5-hour window, used percent.
    var fiveHourUsedPercent: Double?
    /// The account's weekly window, used percent.
    var weeklyUsedPercent: Double?
    /// The part of the account's 5-hour tokens that this terminal made. An
    /// estimate (see `SessionTokenShare`).
    var terminalSharePercent: Double?

    init(
        accountName: String? = nil, fiveHourUsedPercent: Double? = nil,
        weeklyUsedPercent: Double? = nil, terminalSharePercent: Double? = nil
    ) {
        self.accountName = accountName
        self.fiveHourUsedPercent = fiveHourUsedPercent
        self.weeklyUsedPercent = weeklyUsedPercent
        self.terminalSharePercent = terminalSharePercent
    }

    /// `percent` when it is a finite number, else `nil`.
    static func finite(_ percent: Double?) -> Double? {
        guard let percent, percent.isFinite else { return nil }
        return percent
    }

    var hasAccountRings: Bool {
        Self.finite(fiveHourUsedPercent) != nil || Self.finite(weeklyUsedPercent) != nil
    }

    var hasTerminalRing: Bool { Self.finite(terminalSharePercent) != nil }

    var isEmpty: Bool { !hasAccountRings && !hasTerminalRing }

    /// The larger used percent of the two account windows when it is at or
    /// above the warning threshold, else `nil`.
    var warningPercent: Double? {
        let largest = [Self.finite(fiveHourUsedPercent), Self.finite(weeklyUsedPercent)]
            .compactMap { $0 }.max()
        guard let largest, largest >= UsageLevelThresholds.high else { return nil }
        return largest
    }
}

/// How much of the rings a terminal title bar has room for. The rings are the
/// first thing to give way when the header is narrow, after the elapsed time.
nonisolated enum TerminalTitleRingsLayout: Equatable, Sendable {
    case hidden
    case rings
    case ringsAndText

    /// From this width on screen, the percent text shows next to the rings.
    static let textMinimumWidth: Double = 440
    /// From this width on screen, the rings show.
    static let ringsMinimumWidth: Double = 380
    /// The same, while the "Return to Board" button shows in the header.
    static let ringsMinimumWidthWithReturn: Double = 500
    /// The account mark's size (two concentric rings), in points.
    static let accountRingSize: Double = 16
    /// The terminal mark's size (one ring), in points.
    static let terminalRingSize: Double = 14
    /// A zoomed-out board draws no rings when the account mark would be
    /// smaller than this on screen.
    static let minimumRingScreenSize: Double = 12

    /// `headerWidth` is the width on screen (board width times zoom), as the
    /// elapsed-time rule uses. `scale` is the board zoom.
    static func resolve(
        headerWidth: Double, showsReturnToBoard: Bool, scale: Double, isOn: Bool
    ) -> TerminalTitleRingsLayout {
        guard isOn else { return .hidden }
        guard accountRingSize * scale >= minimumRingScreenSize else { return .hidden }
        let minimum = showsReturnToBoard ? ringsMinimumWidthWithReturn : ringsMinimumWidth
        guard headerWidth >= minimum else { return .hidden }
        return headerWidth >= textMinimumWidth ? .ringsAndText : .rings
    }

    /// The spoken value of the whole mark. Percent numbers are whole numbers.
    static func accessibilityValue(for value: TerminalTitleUsageRingsValue) -> String {
        var sentences: [String] = []
        if let name = value.accountName, !name.isEmpty {
            sentences.append("\(name) account.")
        }
        if let fiveHour = TerminalTitleUsageRingsValue.finite(value.fiveHourUsedPercent) {
            sentences.append("5-hour limit \(whole(fiveHour)) percent used.")
        }
        if let weekly = TerminalTitleUsageRingsValue.finite(value.weeklyUsedPercent) {
            sentences.append("Weekly limit \(whole(weekly)) percent used.")
        }
        if let share = TerminalTitleUsageRingsValue.finite(value.terminalSharePercent) {
            sentences.append(
                "This terminal: about \(whole(share)) percent of this account's tokens in the 5-hour window, estimate."
            )
        }
        if value.warningPercent != nil { sentences.append("Warning.") }
        return sentences.joined(separator: " ")
    }

    static func whole(_ percent: Double) -> Int {
        Int(min(max(percent, 0), 100).rounded())
    }
}

/// Two small marks for a terminal title bar: one ring for this terminal's
/// share, and two concentric rings for the account (5-hour window outside,
/// weekly window inside). A leaf view that takes values and reads no store.
struct TerminalTitleUsageRings: View {
    let value: TerminalTitleUsageRingsValue
    let layout: TerminalTitleRingsLayout
    let ink: UsageCardInk
    var action: (() -> Void)? = nil
    @Environment(\.rafuFunMode) private var funMode

    private static let lineWidth: CGFloat = 2
    private static let markSpacing: CGFloat = 4

    var body: some View {
        if layout == .hidden || value.isEmpty {
            EmptyView()
        } else if let action {
            Button(action: action) { marks }
                .buttonStyle(.plain)
                .help("Usage")
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Usage")
                .accessibilityValue(TerminalTitleRingsLayout.accessibilityValue(for: value))
        } else {
            marks
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Usage")
                .accessibilityValue(TerminalTitleRingsLayout.accessibilityValue(for: value))
        }
    }

    private var marks: some View {
        HStack(spacing: Self.markSpacing) {
            if value.hasTerminalRing {
                mark(
                    [
                        .init(
                            fraction: UsageRingLevel.fraction(percent: value.terminalSharePercent),
                            color: ink.color(for: .tertiary))
                    ],
                    size: TerminalTitleRingsLayout.terminalRingSize, gap: 0,
                    // A share of the tokens is not a limit.
                    showsRedZone: false)
            }
            if value.hasAccountRings {
                mark(
                    [
                        .init(
                            fraction: UsageRingLevel.fraction(percent: value.fiveHourUsedPercent),
                            color: ink.color(for: .primary), track: ink.trackColor),
                        .init(
                            fraction: UsageRingLevel.fraction(percent: value.weeklyUsedPercent),
                            color: ink.color(for: .secondary), track: ink.trackColor),
                    ],
                    size: TerminalTitleRingsLayout.accountRingSize, gap: 1,
                    showsRedZone: true)
            }
            if layout == .ringsAndText, let warning = value.warningPercent {
                warningMark(percent: warning)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func mark(
        _ arcs: [RafuProgressRing.Arc], size: Double, gap: CGFloat, showsRedZone: Bool
    ) -> some View {
        if funMode {
            UsageRevCounter(arcs: arcs, size: size, showsRedZone: showsRedZone)
        } else {
            RafuProgressRing(arcs: arcs, size: size, lineWidth: Self.lineWidth, gap: gap)
        }
    }

    /// A shape and text, never colour alone.
    private func warningMark(percent: Double) -> some View {
        let level: UsageRingLevel =
            percent >= UsageLevelThresholds.critical ? .critical : .warning
        return HStack(spacing: 2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(ink.warningTint(for: level))
            Text("\(TerminalTitleRingsLayout.whole(percent))%")
                .foregroundStyle(ink.secondary)
        }
        .font(.rafu(.caption2).monospacedDigit())
    }
}
