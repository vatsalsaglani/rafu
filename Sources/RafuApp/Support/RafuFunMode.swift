import SwiftUI

// Fun mode: playful drawings in a few places. They do the same work, VoiceOver
// does not read them, and with the option off nothing changes.

extension EnvironmentValues {
    /// The Fun mode of the window. Set by `rafuTypeScope()`; `false` in a root
    /// that sets nothing (the notch and the menu bar keep their drawings).
    @Entry var rafuFunMode = false
    /// Only tests set it: how long each Fun mode drawing stays, so that a
    /// test does not depend on the clock.
    @Entry var funThreadHold: Double?
}

/// The times of one drawing that runs once and then goes away. Pure.
nonisolated struct FunThreadPlan: Equatable, Sendable {
    /// The thread draws. 0: it is complete at once.
    var draw: Double
    /// The complete drawing fades in.
    var fadeIn: Double
    /// The complete drawing stays.
    var hold: Double
    var fadeOut: Double

    var lifetime: Double { draw + fadeIn + hold + fadeOut }

    /// Calm gives a short fade and no travel. Off gives the result alone, with
    /// no animation. Reduce Motion alone gives Calm.
    init(level: RafuMotionLevel, reduceMotion: Bool, draw: Double, hold: Double, fade: Double) {
        let level = level.limited(reduceMotion: reduceMotion)
        self.draw = level == .full ? draw : 0
        self.hold = hold
        switch level {
        case .full:
            fadeIn = 0
            fadeOut = fade
        case .calm:
            fadeIn = Self.shortFade
            fadeOut = Self.shortFade
        case .off:
            fadeIn = 0
            fadeOut = 0
        }
    }

    /// The length of `RafuMotion.reducedFade`.
    static let shortFade = 0.12
}

/// Runs one drawing once: draw, hold, fade, end. One sleeping task and no
/// repeat. Give it a new `id` for each run.
struct FunThread<Drawing: View>: View {
    let draw: Double
    let hold: Double
    let fade: Double
    /// Also when the view goes away first, so that no run starts again.
    let ended: () -> Void
    @ViewBuilder let drawing: (_ progress: Double) -> Drawing

    @Environment(\.rafuMotionLevel) private var level
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.funThreadHold) private var holdOfTest
    @State private var progress = 0.0
    @State private var opacity = 0.0

    var body: some View {
        drawing(progress)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task { await run() }
    }

    private func run() async {
        defer { ended() }
        let plan = FunThreadPlan(
            level: level, reduceMotion: reduceMotion, draw: draw, hold: holdOfTest ?? hold,
            fade: fade)
        if plan.draw > 0 {
            opacity = 1
            withAnimation(.easeOut(duration: plan.draw)) { progress = 1 }
        } else {
            progress = 1
            withAnimation(plan.fadeIn > 0 ? RafuMotion.reducedFade : nil) { opacity = 1 }
        }
        let shown = plan.draw + plan.fadeIn + plan.hold
        guard (try? await Task.sleep(for: .seconds(shown))) != nil else { return }
        withAnimation(plan.fadeOut > 0 ? .easeOut(duration: plan.fadeOut) : nil) { opacity = 0 }
        try? await Task.sleep(for: .seconds(plan.fadeOut))
    }
}
