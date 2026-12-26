import RafuCore
import SwiftUI

/// The pointer on one effort control: each move of a press, the end of it, and
/// a press that the system stops. The points are in the control.
struct EffortPointer {
    /// The first point of the press, and the point of now.
    let moved: (_ start: CGPoint, _ location: CGPoint) -> Void
    let ended: (_ location: CGPoint) -> Void
    /// Also after `ended`.
    let stopped: () -> Void
}

/// Lets a test press a control. SwiftUI gives no gesture to a mouse event that
/// a test process makes. The app has none.
final class EffortPointerProbe {
    private(set) var pointer: EffortPointer?
    /// A press on the Codex speed, as the switch reports it.
    private(set) var speed: ((CodexSpeed) -> Void)?

    func set(_ pointer: EffortPointer) { self.pointer = pointer }
    func set(speed: @escaping (CodexSpeed) -> Void) { self.speed = speed }
}

extension EnvironmentValues {
    @Entry var effortPointerProbe: EffortPointerProbe?
}

extension View {
    func effortPointer(_ pointer: EffortPointer) -> some View {
        modifier(EffortPointerDrag(pointer: pointer))
    }
}

private struct EffortPointerDrag: ViewModifier {
    let pointer: EffortPointer
    @Environment(\.effortPointerProbe) private var probe
    /// False again also when the system cancels the drag.
    @GestureState private var isPressed = false

    func body(content: Content) -> some View {
        let _ = probe?.set(pointer)
        content
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressed) { _, state, _ in state = true }
                    .onChanged { pointer.moved($0.startLocation, $0.location) }
                    .onEnded { pointer.ended($0.location) }
            )
            .onChange(of: isPressed) { if !isPressed { pointer.stopped() } }
    }
}
