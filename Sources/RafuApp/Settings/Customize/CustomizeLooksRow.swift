import SwiftUI

/// The top of the page: the ready-made looks, what changed from the look in
/// use, Undo and Reset.
struct CustomizeLooksRow: View {
    @Environment(\.rafuTheme) private var theme
    let settings: AppearanceSettings
    let showsLooks: Bool
    let arrangement: CustomizeArrangement
    let choose: (AppearanceLook) -> Void
    let undo: () -> Void
    let reset: () -> Void

    var body: some View {
        if arrangement == .sideBySide {
            HStack(spacing: 8) {
                if showsLooks { cards(showSummary: true) }
                VStack(alignment: .leading, spacing: 3) {
                    status
                    buttons
                }
                .padding(.leading, 4)
                .rafuFrame(minWidth: 158, alignment: .leading)
                .fixedSize()
                if !showsLooks { Spacer(minLength: 0) }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if showsLooks { cards(showSummary: false) }
                HStack {
                    status
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
    }

    private func cards(showSummary: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(AppearanceLook.picks, id: \.self) { look in
                CustomizeLookCard(
                    look: look, isSelected: settings.look == look,
                    isChanged: settings.look == look && settings.changesOfLook > 0,
                    showsSummary: showSummary
                ) { choose(look) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Looks")
    }

    private var status: some View {
        let text = Self.statusText(look: settings.look, changes: settings.changesOfLook)
        let count = Text(text.count)
            .fontWeight(settings.changesOfLook > 0 ? .semibold : .regular)
            .foregroundStyle(
                settings.changesOfLook > 0 ? theme.palette.accent : theme.palette.textPrimary)
        return Text("\(text.look)\(count)")
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            RafuIconButton(
                "Undo", icon: "arrow.uturn.backward", tooltip: "Undo", shortcut: "⌘Z", size: 24,
                iconSize: 11, action: undo
            )
            .disabled(!settings.canUndo)
            RafuIconButton(
                "Reset", icon: "arrow.counterclockwise",
                tooltip: Self.resetTooltip(look: settings.look), size: 24, iconSize: 11,
                action: reset
            )
            .disabled(settings.changesOfLook == 0)
            Text("Applies at once")
                .font(.rafu(10.5))
                .foregroundStyle(theme.palette.textMuted)
                .help("Each change shows at once in all open windows")
        }
    }

    nonisolated static func statusText(
        look: AppearanceLook, changes: Int
    ) -> (look: String, count: String) {
        switch changes {
        case 0: look == .custom ? (look.title, "") : (look.title + ", ", "no changes")
        case 1: (look.title + ", ", "1 change")
        default: (look.title + ", ", "\(changes) changes")
        }
    }

    nonisolated static func resetTooltip(look: AppearanceLook) -> String {
        look == .custom ? "Go back to the standard values" : "Reset to \(look.title)"
    }
}

/// One look, as a radio button. The selected one has a thread of the accent
/// and the violet as its border, a softer one when the user changed it.
private struct CustomizeLookCard: View {
    @Environment(\.rafuTheme) private var theme
    let look: AppearanceLook
    let isSelected: Bool
    let isChanged: Bool
    let showsSummary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                CustomizeLookThumbnail(look: look, theme: theme)
                VStack(alignment: .leading, spacing: 1) {
                    Text(look.title).font(.rafu(12.5, weight: .semibold))
                    if showsSummary {
                        Text(look.summary)
                            .font(.rafu(10.5))
                            .foregroundStyle(theme.palette.textSecondary)
                            .rafuLineLimit(3)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .rafuFrame(maxWidth: .infinity, minHeight: 54, maxHeight: .infinity)
        }
        .buttonStyle(
            CustomizeLookCardStyle(isSelected: isSelected, isChanged: isChanged)
        )
        .help("Use the \(look.title) look")
        .accessibilityLabel("\(look.title) look")
        .accessibilityValue(isChanged ? "Changed" : "")
        .accessibilityHint(look.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CustomizeLookCardStyle: ButtonStyle {
    let isSelected: Bool
    let isChanged: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isSelected: isSelected, isChanged: isChanged)
    }

    private struct StyleBody: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @Environment(\.rafuMotionLevel) private var motion
        @State private var isHovering = false
        let configuration: Configuration
        let isSelected: Bool
        let isChanged: Bool

        var body: some View {
            let palette = theme.palette
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .background(
                    isHovering && !isSelected
                        ? palette.tabActiveBackground : palette.elevatedBackground, in: shape
                )
                .overlay {
                    if isFocused {
                        shape.strokeBorder(palette.focusRing, lineWidth: 2)
                    } else if isSelected {
                        shape.strokeBorder(thread(palette), lineWidth: 1.5)
                    } else {
                        shape.strokeBorder(isHovering ? palette.borderStrong : palette.borderSubtle)
                    }
                }
                .contentShape(shape)
                .onHover { isHovering = $0 }
                .scaleEffect(configuration.isPressed && motion == .full ? 0.98 : 1)
                .rafuAnimateOnce(
                    RafuMotion.pressRelease, reduced: nil, value: configuration.isPressed)
        }

        private func thread(_ palette: RafuThemePalette) -> LinearGradient {
            func soft(_ color: Color, _ part: Double) -> Color {
                palette.borderSubtle.mix(with: color, by: part, in: .device)
            }
            let stops: [Gradient.Stop] =
                isChanged
                ? [
                    .init(color: soft(palette.accent, 0.55), location: 0),
                    .init(color: palette.borderSubtle, location: 0.5),
                    .init(color: soft(palette.violet, 0.55), location: 1),
                ]
                : [
                    .init(color: palette.accent, location: 0),
                    .init(color: soft(palette.accent, 0.3), location: 0.45),
                    .init(color: palette.violet, location: 1),
                ]
            return LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// A small window that shows the parts of a look: the sidebar, a card with
/// its focus, the mascot, and the gear lever.
private struct CustomizeLookThumbnail: View {
    let look: AppearanceLook
    let theme: RafuTheme

    var body: some View {
        let values = look.values
        let palette = theme.palette
        // The colour of a focused agent card.
        let agent = palette.warning
        Canvas { context, _ in
            func box(
                _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat,
                fill: Color, stroke: Color? = nil, line: CGFloat = 1
            ) {
                let path = Path(
                    roundedRect: CGRect(x: x, y: y, width: width, height: height),
                    cornerRadius: radius)
                context.fill(path, with: .color(fill))
                if let stroke { context.stroke(path, with: .color(stroke), lineWidth: line) }
            }
            func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
                Path(
                    ellipseIn: CGRect(
                        x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            }
            let isDocked = values.sidebarStyle == .dock
            let x: CGFloat = isDocked ? 20 : 24
            box(
                0.5, 0.5, 45, 33, 5, fill: palette.appBackground, stroke: palette.borderSubtle)
            if isDocked {
                box(3, 4, 12, 26, 1.5, fill: palette.hover)
                box(4.5, 6, 9, 2.4, 1.2, fill: palette.borderStrong)
            } else {
                box(
                    2.5, 9, 4, 16, 2, fill: palette.elevatedBackground, stroke: palette.accent,
                    line: 0.7)
                box(
                    8, 4, 11, 26, 2.5, fill: palette.elevatedBackground,
                    stroke: palette.borderStrong, line: 0.6)
            }
            box(x - 3, 4, isDocked ? 26 : 22, 26, 2.5, fill: palette.editorBackground)
            if values.boardFocus == .spotlight {
                context.fill(disc(x + 8, 15, 11), with: .color(agent.opacity(0.22)))
            }
            box(
                x, 9, 16, 12, 2, fill: palette.elevatedBackground,
                stroke: values.boardFocus == .glow ? agent : palette.borderStrong, line: 0.8)
            if values.boardCards == .stateEdge {
                box(x, 9, 12, 1.6, 0.8, fill: palette.info)
            }
            if values.boardMascot {
                context.fill(disc(x + 13, 8, 2.6), with: .color(palette.accent))
            }
            if values.funMode {
                let gate = disc(x + 14, 26, 2.3)
                context.fill(gate, with: .color(palette.elevatedBackground))
                context.stroke(gate, with: .color(palette.accent), lineWidth: 1)
                context.stroke(
                    Path {
                        $0.move(to: CGPoint(x: x + 14, y: 26))
                        $0.addLine(to: CGPoint(x: x + 14, y: 21.5))
                    }, with: .color(palette.accent),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            }
        }
        .frame(width: 46, height: 34)
        .accessibilityHidden(true)
    }
}
