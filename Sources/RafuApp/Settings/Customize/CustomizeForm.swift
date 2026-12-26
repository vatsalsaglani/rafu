import SwiftUI

/// Draws the sections of an ordinary `Form` as the groups of the Customize
/// page: a small title, one raised surface with hairlines, and a quiet text
/// below it.
struct CustomizeFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(sections: configuration.content) { section in
                    CustomizeFormSection(section: section)
                }
            }
            .padding(CustomizeArrangement.inset)
        }
        .labeledContentStyle(CustomizeLabeledStyle())
        .toggleStyle(CustomizeFormSwitchStyle())
        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        .textFieldStyle(.plain)
        .font(.rafu(12.5))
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
