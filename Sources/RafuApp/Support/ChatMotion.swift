import SwiftUI

/// Whether the chat may move now.
nonisolated enum ChatMotion {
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

    /// Brings in a row that came while the user looks. It moves no other row.
    func chatRise(isNew: Bool, arrived: @escaping () -> Void) -> some View {
        modifier(ChatRise(isNew: isNew, arrived: arrived))
    }
}

private struct ChatValueMotion<Value: Equatable>: ViewModifier {
    let value: Value
    let animation: Animation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    func body(content: Content) -> some View {
        content.animation(
            ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
                ? animation : nil, value: value)
    }
}

private struct ChatRise: ViewModifier {
    let arrived: () -> Void
    @State private var isShown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    init(isNew: Bool, arrived: @escaping () -> Void) {
        self.arrived = arrived
        _isShown = State(initialValue: !isNew)
    }

    func body(content: Content) -> some View {
        let isOn = ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
        content
            .opacity(isShown || !isOn ? 1 : 0)
            .offset(y: isShown || !isOn ? 0 : 6)
            .onAppear {
                guard !isShown else { return }
                if isOn {
                    withAnimation(.easeOut(duration: 0.26)) { isShown = true }
                } else {
                    isShown = true
                }
                arrived()
            }
    }
}
