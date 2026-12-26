import AppKit
import SwiftUI

/// How much Rafu moves. Keyboard actions never animate, at any level.
///
/// Full: travel, springs and loops. Calm: short fades only, as with Reduce
/// Motion. Off: no animation.
nonisolated enum RafuMotionLevel: String, CaseIterable, Sendable {
    case full, calm, off

    /// Reduce Motion gives Calm at most.
    func limited(reduceMotion: Bool) -> RafuMotionLevel {
        reduceMotion && self == .full ? .calm : self
    }

    /// The one rule for motion that repeats: only at Full, and only while
    /// `RafuMotionGate` says that a person can see the window. A view does not
    /// call this; it reads `\.rafuMotionAllowed`, which holds the answer, and
    /// shows its still pose on `false`. `RafuMotionLevelTests` fails on a new
    /// loop that does not read it.
    func allowsLoop(gateOpen: Bool) -> Bool { self == .full && gateOpen }

    /// The animation of one discrete change: it runs once and has an end.
    /// Calm gives `reduced`, a short fade.
    @MainActor func once(_ animation: Animation, reduced: Animation? = RafuMotion.reducedFade)
        -> Animation?
    {
        switch self {
        case .full: animation
        case .calm: reduced
        case .off: nil
        }
    }
}

extension EnvironmentValues {
    /// The motion level of the window, with Reduce Motion in it. Set by
    /// `rafuMotionScope()`.
    @Entry var rafuMotionLevel = RafuMotionLevel.full

    /// True at Calm and Off, and with Reduce Motion also in a root with no
    /// `rafuMotionScope()`. A view reads this and not
    /// `\.accessibilityReduceMotion`, which does not know the motion option.
    var rafuReduceMotion: Bool { accessibilityReduceMotion || rafuMotionLevel != .full }
}

extension RafuMotionLevel {
    /// The same answer for code outside a view. A view reads the environment.
    @MainActor static var isReduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || AppearanceSettings.shared.effective.motion != .full
    }
}

extension View {
    /// Animates one change of `value`, once, as the motion level permits.
    /// For travel and scale, pass `reduced: nil` when a fade makes no sense.
    /// Never pass a repeating animation.
    func rafuAnimateOnce<Value: Equatable>(
        _ animation: Animation, reduced: Animation? = RafuMotion.reducedFade, value: Value
    ) -> some View {
        modifier(RafuAnimateOnce(animation: animation, reduced: reduced, value: value))
    }
}

private struct RafuAnimateOnce<Value: Equatable>: ViewModifier {
    @Environment(\.rafuMotionLevel) private var level
    // A root with no `rafuMotionScope()` still obeys Reduce Motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let reduced: Animation?
    let value: Value

    func body(content: Content) -> some View {
        content.animation(
            level.limited(reduceMotion: reduceMotion).once(animation, reduced: reduced),
            value: value)
    }
}
