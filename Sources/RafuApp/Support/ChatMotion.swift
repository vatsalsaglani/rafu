import SwiftUI

/// Whether the chat may move now.
nonisolated enum ChatMotion {
    /// How long a new row counts as new. Longer than its fade.
    static let arrivalTime = Duration.milliseconds(600)

    static func isOn(reduceMotion: Bool, motionAllowed: Bool) -> Bool {
        !reduceMotion && motionAllowed
    }
}

extension View {
    /// Fades a change of `value` in 0.2 s, when motion is on.
    func chatFade(on value: some Equatable) -> some View {
        modifier(ChatValueMotion(value: value, animation: .easeOut(duration: 0.2)))
    }

    func chatMotion(_ animation: Animation, on value: some Equatable) -> some View {
        modifier(ChatValueMotion(value: value, animation: animation))
    }

    /// Brings in a row that came while the user looks. It moves no other row, and
    /// shows in full when `isNew` ends, also if its fade did not run.
    func chatRise(isNew: Bool) -> some View {
        modifier(ChatRise(isNew: isNew))
    }
}

private struct ChatValueMotion<Value: Equatable>: ViewModifier {
    let value: Value
    let animation: Animation
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    func body(content: Content) -> some View {
        content.animation(
            ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
                ? animation : nil, value: value)
    }
}

private struct ChatRise: ViewModifier {
    let isNew: Bool
    @State private var isShown: Bool
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    init(isNew: Bool) {
        self.isNew = isNew
        _isShown = State(initialValue: !isNew)
    }

    func body(content: Content) -> some View {
        let isOn = ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
        let isVisible = isShown || !isNew || !isOn
        content
            // Not from zero: a tall reply can be all that is on the page.
            .opacity(isVisible ? 1 : 0.3)
            .offset(y: isVisible ? 0 : 6)
            .onAppear {
                guard !isShown else { return }
                if isOn {
                    withAnimation(.easeOut(duration: 0.26)) { isShown = true }
                } else {
                    isShown = true
                }
            }
    }
}
