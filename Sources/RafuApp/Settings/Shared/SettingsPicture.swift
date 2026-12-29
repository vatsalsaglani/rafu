import SwiftUI

/// The frame of a picture that shows what the settings of a page do: the
/// controls of the example, the drawing, one line with a fact, and the
/// "Preview" mark while the pointer is on a choice.
///
///     SettingsPicture(result: description.words) {
///         CustomizeSegments(title: "Show", …)
///     } drawing: {
///         MacTopEdge(description)
///     }
///
/// `result` says in words what the drawing shows, made from the output of the
/// same policy. VoiceOver reads it in place of the drawing, and one time after
/// a change.
struct SettingsPicture<Controls: View, Drawing: View>: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    private let result: String
    private let fact: String?
    private let controls: Controls
    private let drawing: Drawing

    init(
        result: String, fact: String? = nil, @ViewBuilder controls: () -> Controls,
        @ViewBuilder drawing: () -> Drawing
    ) {
        self.result = result
        self.fact = fact
        self.controls = controls()
        self.drawing = drawing()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let isPreview = preview?.isPreview == true
        VStack(alignment: .leading, spacing: 7) {
            controls
            drawing
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(isPreview ? "If you choose this: \(result)" : result)
            if let fact {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "info.circle").accessibilityHidden(true)
                    Text(fact).fixedSize(horizontal: false, vertical: true)
                }
                .font(.rafu(11.5))
                .foregroundStyle(theme.palette.textSecondary)
            }
        }
        .padding(9)
        .background(theme.palette.editorBackground, in: shape)
        .overlay {
            shape.strokeBorder(
                isPreview ? theme.palette.accent : theme.palette.borderSubtle,
                lineWidth: isPreview ? 1.5 : 1)
        }
        // On the edge, so that it does not move the controls.
        .overlay(alignment: .topTrailing) {
            if isPreview { SettingsPreviewTag().offset(x: -12, y: -8) }
        }
        .modifier(SettingsChangeRing(serial: preview?.changeSerial ?? 0))
        .onChange(of: preview?.changeSerial) {
            AccessibilityNotification.Announcement(result).post()
        }
    }
}

extension SettingsPicture where Controls == EmptyView {
    init(result: String, fact: String? = nil, @ViewBuilder drawing: () -> Drawing) {
        self.init(result: result, fact: fact, controls: { EmptyView() }, drawing: drawing)
    }
}

private struct SettingsPreviewTag: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text("Preview")
            .font(.rafu(10.5, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .padding(EdgeInsets(top: 1, leading: 7, bottom: 1, trailing: 7))
            .background(theme.palette.accent.opacity(0.22), in: .capsule)
            .background(theme.palette.editorBackground, in: .capsule)
            .overlay { Capsule().strokeBorder(theme.palette.accent, lineWidth: 1.5) }
            .accessibilityHidden(true)
    }
}

/// One accent ring that goes away after a change, only with full motion.
private struct SettingsChangeRing: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    let serial: Int

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(theme.palette.accent, lineWidth: 3)
                    .phaseAnimator([0, 0.6, 0], trigger: serial) { ring, opacity in
                        ring.opacity(opacity)
                    } animation: { opacity in
                        opacity == 0 ? .easeOut(duration: 0.8) : .easeOut(duration: 0.1)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
