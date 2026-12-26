import SwiftUI

/// The top of the page: the ready-made looks, what changed from the look in
/// use, Undo and Reset. The looks go below each other in a narrow window.
struct CustomizeLooksRow: View {
    let settings: AppearanceSettings
    let showsLooks: Bool
    let arrangement: CustomizeArrangement
    let choose: (AppearanceLook) -> Void
    let undo: () -> Void
    let reset: () -> Void

    var body: some View {
        Group {
            if arrangement == .sideBySide {
                HStack(spacing: RafuMetrics.space3) {
                    if showsLooks { looks }
                    VStack(alignment: .leading, spacing: 2) {
                        statusText
                        buttons
                    }
                    .fixedSize()
                    if !showsLooks { Spacer(minLength: 0) }
                }
            } else {
                VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                    if showsLooks { looks }
                    HStack {
                        statusText
                        buttons
                    }
                }
            }
        }
        .padding(.horizontal, RafuMetrics.space5)
        .padding(.top, RafuMetrics.space4)
    }

    private var looks: some View {
        HStack(spacing: RafuMetrics.space2) {
            ForEach(AppearanceLook.picks, id: \.self) { look in
                CustomizeLookCard(
                    look: look, isSelected: settings.look == look,
                    changes: settings.look == look ? settings.changesOfLook : 0
                ) { choose(look) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Looks")
    }

    private var statusText: some View {
        Text(Self.statusText(look: settings.look, changes: settings.changesOfLook))
            .font(.rafu(12))
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            RafuIconButton(
                "Undo", icon: "arrow.uturn.backward",
                tooltip: "Undo the last change on this page", action: undo
            )
            .disabled(!settings.canUndo)
            RafuIconButton(
                "Reset", icon: "arrow.counterclockwise",
                tooltip: Self.resetTooltip(look: settings.look), action: reset
            )
            .disabled(settings.changesOfLook == 0)
        }
    }

    nonisolated static func statusText(look: AppearanceLook, changes: Int) -> String {
        switch changes {
        case 0: look == .custom ? look.title : "\(look.title), no changes"
        case 1: "\(look.title), 1 change"
        default: "\(look.title), \(changes) changes"
        }
    }

    nonisolated static func resetTooltip(look: AppearanceLook) -> String {
        look == .custom
            ? "Go back to the standard values. Text sizes and density stay."
            : "Reset to \(look.title). Text sizes and density stay."
    }
}

/// One look, as a radio button: a ring and a check mark when it is in use,
/// a pencil when the user changed something in it.
private struct CustomizeLookCard: View {
    @Environment(\.rafuTheme) private var theme
    let look: AppearanceLook
    let isSelected: Bool
    let changes: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: RafuMetrics.space1) {
                    Text(look.title).font(.rafu(13, weight: .semibold))
                    Spacer(minLength: 0)
                    if changes > 0 {
                        Image(systemName: "pencil").font(.rafu(11))
                            .foregroundStyle(theme.palette.textSecondary)
                    }
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill").font(.rafu(12))
                            .foregroundStyle(theme.palette.accent)
                    }
                }
                Text(look.summary)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(theme.palette.textPrimary)
            .multilineTextAlignment(.leading)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette.elevatedBackground, in: shape)
            .overlay {
                shape.strokeBorder(
                    isSelected ? theme.palette.accent : theme.palette.borderSubtle,
                    lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help("Use the \(look.title) look")
        .accessibilityLabel("\(look.title) look")
        .accessibilityValue(changes > 0 ? "Changed" : "")
        .accessibilityHint(look.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
    }
}
