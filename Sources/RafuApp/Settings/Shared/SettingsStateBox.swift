import SwiftUI

/// A page or a section that is not ready: what is missing, and the next step.
/// Put it above a `SettingsSection`, not in it: it has a surface of its own.
///
///     SettingsStateBox(.needsKey, text: "Voice uses OpenAI.",
///         button: .init("Add a Key") { SettingsPaneRouter.shared.request(.providers) })
struct SettingsStateBox: View {
    nonisolated enum Kind: CaseIterable, Sendable {
        case notAvailable, needsDownload, needsKey, appliesAfterRestart

        var title: String {
            switch self {
            case .notAvailable: "Not available on this Mac"
            case .needsDownload: "Needs a download"
            case .needsKey: "Needs a key"
            case .appliesAfterRestart: "Applies after restart"
            }
        }

        var icon: String {
            switch self {
            case .notAvailable: "lock"
            case .needsDownload: "arrow.down.circle"
            case .needsKey: "key"
            case .appliesAfterRestart: "arrow.clockwise"
            }
        }

        /// The user must do something before the feature works.
        var needsUser: Bool { self == .needsKey || self == .appliesAfterRestart }
    }

    struct Action {
        let title: String
        let perform: () -> Void

        init(_ title: String, perform: @escaping () -> Void) {
            self.title = title
            self.perform = perform
        }
    }

    @Environment(\.rafuTheme) private var theme
    private let icon: String
    private let title: String
    private let text: String
    private let needsUser: Bool
    private let button: Action?

    init(_ kind: Kind, text: String, button: Action? = nil) {
        self.init(
            icon: kind.icon, title: kind.title, text: text, needsUser: kind.needsUser,
            button: button)
    }

    init(
        icon: String, title: String, text: String, needsUser: Bool = false, button: Action? = nil
    ) {
        self.icon = icon
        self.title = title
        self.text = text
        self.needsUser = needsUser
        self.button = button
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon)
                    .font(.rafu(13))
                    .foregroundStyle(needsUser ? theme.palette.warning : theme.palette.textMuted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.rafu(13, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                    Text(text).font(.rafu(12))
                        .foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if let button {
                Button(button.title, action: button.perform)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .fixedSize()
            }
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
    }
}
