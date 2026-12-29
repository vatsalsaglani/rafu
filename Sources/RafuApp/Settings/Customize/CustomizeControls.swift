import SwiftUI

// A disabled plain button dims its label itself, thus no control here does.

/// What one segment of `CustomizeSegments` draws.
enum CustomizeSegmentFace {
    case word
    /// The letter A at this size.
    case letter(CGFloat)
    case lines(CustomizeLinesIcon)
}

/// One choice of a row. `title` is the VoiceOver name, `help` the tooltip.
struct CustomizeSegment: Identifiable {
    let id: String
    let title: String
    var help: String?
    var face = CustomizeSegmentFace.word
    var isDisabled = false
}

/// The segmented control of the page: a quiet track with one raised segment.
struct CustomizeSegments: View {
    let title: String
    let segments: [CustomizeSegment]
    let selection: String
    /// Tells which segment the pointer enters and leaves.
    var hover: ((_ id: String, _ isInside: Bool) -> Void)?
    let select: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(segments) { segment in
                Button {
                    select(segment.id)
                } label: {
                    CustomizeSegmentLabel(segment: segment, isSelected: segment.id == selection)
                }
                .buttonStyle(.plain)
                .disabled(segment.isDisabled)
                .onHover { hover?(segment.id, $0) }
                .help(segment.help ?? "")
                .accessibilityLabel(segment.title)
                .accessibilityAddTraits(segment.id == selection ? .isSelected : [])
            }
        }
        .customizeTrack()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct CustomizeSegmentLabel: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @RafuScaled(20) private var height
    let segment: CustomizeSegment
    let isSelected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        face
            .foregroundStyle(isSelected ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: height, maxHeight: height)
            .background {
                if isSelected {
                    shape.fill(theme.palette.tabActiveBackground)
                        .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.18), radius: 1, y: 1)
                    if contrast == .increased { shape.strokeBorder(theme.palette.borderStrong) }
                }
            }
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var face: some View {
        switch segment.face {
        case .word:
            Text(segment.title).font(.rafu(12, weight: isSelected ? .semibold : .regular))
                .lineLimit(1).fixedSize()
        case .letter(let size):
            Text("A").font(.rafu(size, weight: .semibold))
        case .lines(let icon):
            icon.stroke(style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(width: 14, height: 14)
        }
    }
}

/// Four or three lines: the two row densities.
struct CustomizeLinesIcon: Shape {
    let isDense: Bool

    nonisolated func path(in rect: CGRect) -> Path {
        let lines: [CGFloat] = isDense ? [6.5, 10.2, 13.8, 17.5] : [6.5, 12, 17.5]
        return Path { path in
            for y in lines {
                path.move(to: CGPoint(x: 5, y: y))
                path.addLine(to: CGPoint(x: 19, y: y))
            }
        }
        .applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / 24, y: rect.height / 24))
    }
}

/// A size in points between "Smaller" and "Larger".
struct CustomizeSizeStepper: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    let value: Double
    /// The text for a value that follows another one, for example "Same".
    let followingText: String?
    let change: (Double) -> Void

    var body: some View {
        let range = AppearanceValues.pointRange
        let text = followingText ?? "\(value.formatted()) pt"
        HStack(spacing: 1) {
            button("Smaller", symbol: "minus", next: value - 1).disabled(value <= range.lowerBound)
            Text(text)
                .font(.rafu(12).monospacedDigit())
                .foregroundStyle(theme.palette.textPrimary)
                .padding(.horizontal, 3)
                .rafuFrame(minWidth: 44)
                .accessibilityLabel("\(title): \(text)")
            button("Larger", symbol: "plus", next: value + 1).disabled(value >= range.upperBound)
        }
        .customizeTrack()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func button(_ name: String, symbol: String, next: Double) -> some View {
        Button {
            change(
                min(
                    max(next, AppearanceValues.pointRange.lowerBound),
                    AppearanceValues.pointRange.upperBound))
        } label: {
            CustomizeStepLabel(symbol: symbol)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

private struct CustomizeStepLabel: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @RafuScaled(20) private var side
    @State private var isHovering = false
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.rafu(10, weight: .medium))
            .foregroundStyle(isHovering ? theme.palette.textPrimary : theme.palette.textSecondary)
            .frame(width: side, height: side)
            .background(
                isHovering ? theme.palette.tabActiveBackground : .clear, in: .rect(cornerRadius: 5)
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 && isEnabled }
    }
}

/// A pop-up choice in the colours of the page.
struct CustomizeMenu: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(22) private var height
    let title: String
    let items: [AppearanceChoiceItem]
    let selection: String
    let select: (String) -> Void

    var body: some View {
        let current = items.first { $0.raw == selection }?.title ?? ""
        // "Real frost · experimental" shows its name; the menu has the words.
        let name = current.components(separatedBy: " · ").first ?? current
        Menu {
            Picker(title, selection: Binding(get: { selection }, set: { select($0) })) {
                ForEach(items, id: \.raw) { Text($0.title).tag($0.raw) }
            }
            .labelsHidden()
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(name).font(.rafu(12)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.rafu(9, weight: .semibold))
            }
            .foregroundStyle(theme.palette.textPrimary)
            .padding(.horizontal, 8)
            .rafuFrame(minWidth: 96, maxWidth: 130)
            .frame(height: height)
            .background(theme.palette.hover, in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help(current)
        .accessibilityLabel(title)
        .accessibilityValue(current)
    }
}

/// A 28 x 16 pt switch in the accent colour, also in a window that is not key.
struct CustomizeSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Switch(configuration: configuration)
            .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }
    }

    private struct Switch: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.colorSchemeContrast) private var contrast
        let configuration: Configuration

        var body: some View {
            Button {
                configuration.isOn.toggle()
            } label: {
                Capsule()
                    .fill(
                        configuration.isOn
                            ? theme.palette.accent : theme.palette.borderStrong.opacity(0.45)
                    )
                    .frame(width: 28, height: 16)
                    .overlay {
                        if contrast == .increased { Capsule().stroke(theme.palette.borderStrong) }
                    }
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white)
                            .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                            .frame(width: 13, height: 13)
                            .padding(1.5)
                    }
                    .rafuAnimateOnce(
                        RafuMotion.pressRelease, reduced: nil, value: configuration.isOn
                    )
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
        }
    }
}

extension View {
    fileprivate func customizeTrack() -> some View { modifier(CustomizeTrack()) }
}

private struct CustomizeTrack: ViewModifier {
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        content.padding(2)
            .background(theme.palette.hover, in: .rect(cornerRadius: 7, style: .continuous))
            .fixedSize()
    }
}
