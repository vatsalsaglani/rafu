import SwiftUI

/// One line of text in the colours of the page, with a visible focus.
struct SettingsFormField: View {
    @Environment(\.rafuTheme) private var theme
    @FocusState private var isFocused: Bool
    let title: String
    let prompt: String
    @Binding var text: String
    /// Dots in place of the text, for a key.
    var isSecret = false

    var body: some View {
        let prompt = Text(prompt).foregroundStyle(theme.palette.textMuted)
        Group {
            if isSecret {
                SecureField(title, text: $text, prompt: prompt)
            } else {
                TextField(title, text: $text, prompt: prompt).autocorrectionDisabled()
            }
        }
        .textFieldStyle(.plain)
        .labelsHidden()
        .font(.rafu(12.5))
        .foregroundStyle(theme.palette.textPrimary)
        .focused($isFocused)
        .rafuField(isFocused: isFocused)
        .accessibilityLabel(title)
    }
}
