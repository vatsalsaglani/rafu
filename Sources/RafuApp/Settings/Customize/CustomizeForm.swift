import SwiftUI

/// Draws the sections of an ordinary `Form` as the groups of the Customize
/// page: a small title, one raised surface with hairlines, and a quiet text
/// below it.
struct CustomizeFormStyle: FormStyle {
    /// False in a page that scrolls itself.
    var scrolls = true

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if scrolls {
                ScrollView { sections(configuration).padding(CustomizeArrangement.inset) }
                    .textFieldStyle(.plain)
            } else {
                sections(configuration).textFieldStyle(CustomizeFormFieldStyle())
            }
        }
        .labeledContentStyle(CustomizeLabeledStyle())
        .toggleStyle(CustomizeFormSwitchStyle())
        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        .font(.rafu(12.5))
    }

    private func sections(_ configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(sections: configuration.content) { section in
                CustomizeFormSection(section: section)
            }
        }
    }
}

private struct CustomizeFormSection: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(28) private var minimumHeight
    let section: SectionConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !section.header.isEmpty {
                section.header
                    .font(.rafu(11, weight: .semibold))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            CustomizeRowGroup {
                ForEach(section.content) { row in
                    row
                        .foregroundStyle(theme.palette.textPrimary)
                        .padding(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 8))
                        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                }
            }
            if !section.footer.isEmpty {
                section.footer
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// The name at the left and the control at the right.
private struct CustomizeLabeledStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label.lineLimit(1)
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

/// A field that shows its edge, so that a name and a value differ. The colour
/// of the row is also the colour of a prompt: give the prompt its own.
private struct CustomizeFormFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .modifier(Edge())
    }

    private struct Edge: ViewModifier {
        @Environment(\.rafuTheme) private var theme

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            content
                .padding(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                .background(theme.palette.editorBackground, in: shape)
                .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
        }
    }
}

/// The name and the switch of the page.
private struct CustomizeFormSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 0)
            Toggle(configuration).toggleStyle(CustomizeSwitchStyle())
        }
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }
    }
}
