import RafuCore
import SwiftUI

/// The guard on the Codex speed in Fun mode. The first try to go to a faster
/// speed, which uses more of the plan, only lifts the guard. The second one
/// changes the speed. A slower speed is always free. Pure.
nonisolated struct CodexSpeedGuard: Equatable, Sendable {
    private(set) var isOpen = false

    /// True when the change can go on.
    mutating func permits(_ new: CodexSpeed, from chosen: CodexSpeed) -> Bool {
        guard Self.isFaster(new, than: chosen), !isOpen else {
            isOpen = false
            return true
        }
        isOpen = true
        return false
    }

    mutating func lift() { isOpen = true }
    mutating func close() { isOpen = false }

    /// The speeds below the guard: they are at the end of the row.
    static func covered(_ speeds: [CodexSpeed], chosen: CodexSpeed) -> Int {
        speeds.count { isFaster($0, than: chosen) }
    }

    private static func isFaster(_ speed: CodexSpeed, than other: CodexSpeed) -> Bool {
        let order = CodexSpeed.allCases
        return (order.firstIndex(of: speed) ?? 0) > (order.firstIndex(of: other) ?? 0)
    }
}

/// The cover of a guarded switch: see-through, with a hinge at the top. Lifted,
/// only its edge shows above the switch.
struct CodexSpeedGuardLid: View {
    let isOpen: Bool
    /// False over words, which must stay readable.
    var hasStripes = true
    let lift: () -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        shape
            .fill(
                hasStripes
                    ? theme.palette.cardBackground.opacity(0.2)
                    : theme.palette.warning.opacity(0.1)
            )
            .overlay {
                if hasStripes {
                    CodexSpeedGuardStripes()
                        .stroke(theme.palette.warning.opacity(0.4), lineWidth: 2)
                        .clipShape(shape)
                }
            }
            .overlay(shape.strokeBorder(theme.palette.warning.opacity(0.75), lineWidth: 1))
            .overlay(alignment: .top) {
                Capsule().fill(theme.palette.warning).frame(width: 10, height: 2)
            }
            .contentShape(.rect)
            .onTapGesture {
                withAnimation(
                    RafuMotion.resolve(RafuMotion.pressRelease, reduceMotion: reduceMotion), lift)
            }
            .scaleEffect(y: isOpen ? 0.2 : 1, anchor: .top)
            .offset(y: isOpen ? -2 : 0)
            .allowsHitTesting(!isOpen)
            // The switch below is the one element for VoiceOver.
            .accessibilityHidden(true)
    }
}

private struct CodexSpeedGuardStripes: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path { path in
            for x in stride(from: rect.minX - rect.height, to: rect.maxX, by: 7) {
                path.move(to: CGPoint(x: x, y: rect.maxY))
                path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            }
        }
    }
}
