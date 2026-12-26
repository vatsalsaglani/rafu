import SwiftUI

/// A gearbox: each gate is one level, and the user shifts the lever through the
/// slots. In a gate it applies when the pointer lets go. In neutral nothing
/// changes and the lever goes back.
struct EffortGearLever: View {
    let input: EffortControlInput

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var press: EffortGearPress?
    /// The last way of the lever. Empty until it moves: it rests in its gate.
    @State private var route: [CGPoint] = []
    /// `progress` goes from `leg - 1` to `leg` on the way.
    @State private var leg = 0.0
    @State private var progress = 0.0

    private struct Place: Equatable {
        let count: Int
        let index: Int?
    }

    private var stops: [String] { input.levels.drawnStops }
    private var isHeld: Bool { press?.target == .lever }

    var body: some View {
        let box = EffortGearbox(count: stops.count)
        let index = input.levels.drawnIndex
        VStack(alignment: .leading, spacing: 5) {
            EffortHeader(input: input, hint: hint)
            plate(box, index)
                .frame(width: EffortGearbox.size.width, height: EffortGearbox.size.height)
                .opacity(input.levels.isEnabled ? 1 : 0.6)
                .contentShape(.rect)
                .effortPointer(pointer(box, index))
                .onChange(of: Place(count: stops.count, index: index)) { old, new in
                    // The lever is under the pointer.
                    guard !isHeld else { return }
                    let isSamePlate = old.count == new.count
                    travel(
                        box.route(from: route.last ?? box.rest(old.index), to: box.rest(new.index)),
                        isSamePlate ? input.motion(reduceMotion, RafuMotion.leverTravel) : nil)
                }
                .effortControlElement(input, cornerRadius: 9)
                .rafuScaledDrawing(EffortGearbox.size)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }

    private var hint: String? {
        guard let press, isHeld, press.hasShifted else { return nil }
        if press.gate != nil { return "let go to apply" }
        guard let chosen = input.levels.chosen, !input.levels.isAuto else { return "neutral" }
        return "neutral: keeps \(ChatStartForm.effortName(chosen))"
    }

    // MARK: Drawing

    private func plate(_ box: EffortGearbox, _ index: Int?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let palette = theme.palette
        return ZStack(alignment: .topLeading) {
            ForEach(box.slots.indices, id: \.self) { slot in
                let groove = box.slots[slot].groove
                RoundedRectangle(cornerRadius: 4)
                    .fill(palette.appBackground.mix(with: palette.borderStrong, by: 0.38))
                    .frame(width: groove.width, height: groove.height)
                    .offset(x: groove.minX, y: groove.minY)
            }
            ForEach(box.gates.indices, id: \.self) { gate in
                gateMark(gate, index)
                    .offset(x: box.gates[gate].x - 12, y: box.gates[gate].y - 11)
            }
            lever
                .modifier(
                    EffortLeverPlace(
                        progress: progress, leg: leg,
                        route: press.flatMap { isHeld ? [$0.lever] : nil }
                            ?? (route.isEmpty ? [box.rest(index)] : route)))
        }
        // The line of the plate is 1 pt, and the gates are measured inside it.
        .offset(x: 1, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shape.fill(palette.editorBackground))
        .overlay(shape.strokeBorder(palette.borderSubtle))
    }

    private func gateMark(_ gate: Int, _ index: Int?) -> some View {
        let palette = theme.palette
        let isNear = isHeld && press?.gate == gate
        let isOn = gate <= (index ?? -1)
        let isChosen = gate == index
        return HStack(spacing: 0) {
            Circle()
                .fill(
                    isOn
                        ? palette.editorBackground.mix(with: input.tint, by: 0.35)
                        : palette.editorBackground
                )
                .strokeBorder(
                    isNear
                        ? input.tint
                        : isOn ? input.tint.opacity(0.75) : palette.borderStrong.opacity(0.6),
                    lineWidth: 1.5
                )
                .frame(width: 12, height: 12)
                .background(
                    Circle().fill(input.tint.opacity(isNear ? 0.3 : 0)).padding(-3)
                )
                .animation(
                    RafuMotion.resolve(RafuMotion.targetHighlight, reduceMotion: reduceMotion),
                    value: isNear
                )
                .padding(6)
            Text(EffortLevels.gateName(stops[gate]))
                .font(.rafu(9.5, weight: isChosen ? .semibold : .regular))
                .foregroundStyle(isChosen ? palette.textPrimary : palette.textSecondary)
                .fixedSize()
        }
        .frame(width: 52, height: 22, alignment: .leading)
    }

    private var lever: some View {
        let light = Color(red: 0.914, green: 0.914, blue: 0.933)
        let shade = Color(red: 0.788, green: 0.792, blue: 0.827)
        return Circle()
            .fill(
                RadialGradient(
                    stops: [
                        .init(color: .white, location: 0), .init(color: light, location: 0.6),
                        .init(color: shade, location: 1),
                    ], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: 18)
            )
            .strokeBorder(input.tint, lineWidth: 1.5)
            .overlay {
                Circle().fill(Color.white.mix(with: input.tint, by: 0.7)).frame(width: 7, height: 7)
            }
            .frame(width: 20, height: 20)
            .shadow(
                color: isHeld ? input.tint.opacity(0.6) : .black.opacity(0.45),
                radius: isHeld ? 3.5 : 1.5, y: isHeld ? 2 : 1
            )
            .scaleEffect(isHeld && !reduceMotion ? 1.08 : 1)
            .animation(RafuMotion.pressRelease, value: isHeld)
    }

    // MARK: Pointer

    private func pointer(_ box: EffortGearbox, _ index: Int?) -> EffortPointer {
        EffortPointer(
            moved: { start, location in
                guard input.levels.isEnabled else { return }
                var press =
                    press
                    ?? EffortGearPress(
                        at: Self.inner(start), lever: box.rest(index), in: box)
                if press.move(to: Self.inner(location), in: box) {
                    if press.gate != nil { RafuHaptics.effortStop() }
                    input.preview(press.gate.map { stops[$0] })
                }
                self.press = press
            },
            ended: { location in
                guard let press else { return }
                self.press = nil
                let gate = press.result(at: Self.inner(location), in: box)
                if press.target == .lever {
                    travel(
                        [press.lever, box.rest(gate ?? index)],
                        RafuMotion.resolve(RafuMotion.resizeReturn, reduceMotion: reduceMotion))
                }
                if let gate { input.choose(stops[gate]) }
            }, stopped: { press = nil })
    }

    private static func inner(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - 1, y: point.y - 1)
    }

    private func travel(_ route: [CGPoint], _ animation: Animation?) {
        self.route = route
        leg += 1
        if let animation {
            withAnimation(animation) { progress = leg }
        } else {
            progress = leg
        }
    }
}

/// Puts the lever on its way. The share of the way animates, thus the lever
/// stays in the slots.
private struct EffortLeverPlace: ViewModifier, Animatable {
    var progress: Double
    let leg: Double
    let route: [CGPoint]

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let point =
            route.count > 1
            ? EffortGearbox.point(on: route, at: progress - (leg - 1)) : route.first ?? .zero
        content.offset(x: point.x - 10, y: point.y - 10)
    }
}
