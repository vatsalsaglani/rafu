import SwiftUI

/// One option: its name, why the choice does not apply, a button back to the
/// look when it is changed, and the control.
struct CustomizeOptionRow: View {
    let option: AppearanceOption
    let settings: AppearanceSettings
    /// `nil` goes back to the value of the look.
    let change: (AppearanceRaw?) -> Void

    var body: some View {
        let note = settings.note(for: option)
        LabeledContent {
            HStack(spacing: RafuMetrics.space1) {
                if settings.changed.contains(option) {
                    RafuIconButton(
                        "\(option.title): go back to \(standardName)",
                        icon: "arrow.uturn.backward",
                        tooltip: "Changed. Go back to \(standardName)", size: 20, iconSize: 10
                    ) { change(nil) }
                }
                CustomizeOptionControl(option: option, settings: settings, change: change)
                    .disabled(
                        !AppearanceResolver.isAvailable(option, effective: settings.effective))
            }
        } label: {
            Text(option.title)
            if let note {
                Label {
                    Text(note.text)
                } icon: {
                    Image(systemName: note.isFromMacOS ? "lock" : "info.circle")
                        .accessibilityHidden(true)
                }
                .font(.rafu(11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var standardName: String {
        settings.look == .custom || !option.isSetByLook
            ? "the standard value" : settings.look.title
    }
}

private struct CustomizeOptionControl: View {
    @Environment(\.rafuTheme) private var theme
    let option: AppearanceOption
    let settings: AppearanceSettings
    let change: (AppearanceRaw?) -> Void

    var body: some View {
        let field = option.field
        switch field.kind {
        case .flag:
            Toggle(
                option.title,
                isOn: Binding(
                    get: { field.read(settings.chosen) == .flag(true) },
                    set: { change(.flag($0)) })
            )
            .labelsHidden()
            // Beside another view a form gives a checkbox.
            .toggleStyle(.switch)
            .controlSize(.mini)
        case .choice(let items):
            let selection = Binding<String>(
                get: {
                    if case .text(let raw) = field.read(settings.chosen) { raw } else { "" }
                },
                set: { change(.text($0)) })
            if items.count > 3 {
                menu(items, selection: selection)
            } else {
                // The words of a larger text size can need the menu.
                ViewThatFits(in: .horizontal) {
                    RafuSegmentedPicker(
                        items: items.map(\.raw), selection: selection,
                        title: { raw in items.first { $0.raw == raw }?.title ?? raw }
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(option.title)
                    menu(items, selection: selection)
                }
            }
        case .points:
            points(field)
        }
    }

    private func menu(
        _ items: [AppearanceChoiceItem], selection: Binding<String>
    ) -> some View {
        Picker(option.title, selection: selection) {
            ForEach(items, id: \.raw) { Text($0.title).tag($0.raw) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    private func points(_ field: AppearanceField) -> some View {
        let code = settings.chosen.codeFontSize ?? Double(theme.editorFontSize)
        let own: Double? =
            if case .points(let value) = field.read(settings.chosen) { value } else { nil }
        let text = "\((own ?? code).formatted()) pt"
        return Stepper(
            value: Binding(get: { own ?? code }, set: { change(.points($0)) }),
            in: AppearanceValues.pointRange
        ) {
            Text(text).monospacedDigit()
        }
        .accessibilityLabel(option.title)
        .accessibilityValue(text)
        .fixedSize()
    }
}
