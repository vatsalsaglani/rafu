import RafuCore
import SwiftUI

/// The speed of a Codex model: a switch for Fast, or three steps when the model
/// has Ultrafast too. The words are always there. In Fun mode a guard covers each
/// faster speed.
struct ModelPickerSpeedRow: View {
    let modelID: ModelPickerRow.ID
    let hasGuard: Bool
    let speeds: [CodexSpeed]
    let chosen: CodexSpeed
    let detail: (CodexSpeed) -> String
    let tint: Color
    let choose: (CodexSpeed) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.effortPointerProbe) private var probe
    @State private var speedGuard = CodexSpeedGuard()

    var body: some View {
        let _ = probe?.set(speed: ask)
        let detail = detail(chosen)
        let hint = isCovered ? "\(detail). The guard is closed. Press to lift it first." : detail
        Group {
            if speeds.count > 2 {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        bolt
                        RafuSegmentedPicker(
                            items: speeds, selection: Binding(get: { chosen }, set: { ask($0) }),
                            fillsWidth: true
                        ) { $0.displayName }
                        .overlay { segmentsLid }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Speed")
                        .accessibilityHint(hint)
                    }
                    words(chosen == .normal ? "Fast: \(detail)" : detail)
                }
            } else if let fast = speeds.last {
                HStack(spacing: 5) {
                    bolt
                    Text(fast.displayName)
                        .font(.rafu(11, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .accessibilityHidden(true)
                    words(detail)
                    Spacer(minLength: 0)
                    Toggle(
                        fast.displayName,
                        isOn: Binding(
                            get: { chosen == fast }, set: { ask($0 ? fast : .normal) })
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                    .tint(tint)
                    .overlay { if hasLid { lid(hasStripes: true).padding(-2) } }
                    .accessibilityLabel("\(fast.displayName) speed")
                    .accessibilityHint(hint)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .help(isCovered ? "Lift the guard first. \(detail)" : detail)
        .onChange(of: chosen) { speedGuard.close() }
        .onChange(of: modelID) { speedGuard.close() }
    }

    // MARK: Guard

    private var hasLid: Bool {
        hasGuard && CodexSpeedGuard.covered(speeds, chosen: chosen) > 0
    }
    private var isCovered: Bool { hasLid && !speedGuard.isOpen }

    /// Also the way of VoiceOver and of the space bar.
    private func ask(_ speed: CodexSpeed) {
        guard hasGuard else { return choose(speed) }
        if speedGuard.permits(speed, from: chosen) {
            choose(speed)
        } else {
            AccessibilityNotification.Announcement("Guard lifted. Press again to change the speed.")
                .post()
        }
    }

    private func lid(hasStripes: Bool) -> some View {
        CodexSpeedGuardLid(isOpen: speedGuard.isOpen, hasStripes: hasStripes) { speedGuard.lift() }
    }

    /// Over the faster segments, which are at the right.
    @ViewBuilder
    private var segmentsLid: some View {
        if hasLid {
            GeometryReader { proxy in
                let covered = CGFloat(CodexSpeedGuard.covered(speeds, chosen: chosen))
                lid(hasStripes: false)
                    .frame(width: proxy.size.width * covered / CGFloat(speeds.count))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var bolt: some View {
        Image(systemName: chosen == .normal ? "bolt" : "bolt.fill")
            .font(.rafu(10, weight: .semibold))
            .foregroundStyle(
                chosen == .normal
                    ? theme.palette.textSecondary
                    : theme.palette.textPrimary.mix(with: tint, by: 0.45)
            )
            .accessibilityHidden(true)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.rafu(10))
            .foregroundStyle(theme.palette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .accessibilityHidden(true)
    }
}
