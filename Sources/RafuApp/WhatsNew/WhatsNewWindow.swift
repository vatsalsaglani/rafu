import RafuCore
import SwiftUI

/// The content of the What's New window scene: the theme and the chrome of the
/// window around `WhatsNewView`.
struct WhatsNewWindow: View {
    static let id = "whats-new"
    static let size = CGSize(width: 880, height: 620)
    static let minimumSize = CGSize(width: 720, height: 560)

    @AppStorage("themeChoice") private var themeChoice = RafuThemeChoice.system.rawValue
    @AppStorage("themeRevision") private var themeRevision = 0
    @Environment(\.colorScheme) private var systemScheme
    @State private var isFullScreen = false
    private let store = WhatsNewStore.shared

    var body: some View {
        let theme = theme
        Group {
            if let release = store.release {
                WhatsNewView(
                    release: release, isAfterUpdate: store.isAfterUpdate, assets: store.assets,
                    isFullScreen: isFullScreen)
            } else {
                // Only when the files are not in the app.
                Text("There is nothing to show for this version.")
                    .font(.rafu(13))
                    .foregroundStyle(theme.palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .rafuFrameSurface(.app)
            }
        }
        .frame(
            minWidth: Self.minimumSize.width, maxWidth: .infinity,
            minHeight: Self.minimumSize.height, maxHeight: .infinity
        )
        .background(
            FlatWindowChrome(
                titleBarColor: NSColor(theme.palette.appBackground),
                onFullScreenChange: { isFullScreen = $0 })
        )
        .rafuTheme(theme)
        .preferredColorScheme(
            RafuThemeChoice(rawValue: themeChoice) == .system ? nil : theme.colorScheme
        )
        .onAppear { store.windowAppeared() }
        .onDisappear { store.windowDisappeared() }
    }

    private var theme: RafuTheme {
        _ = themeRevision
        return RafuThemeCatalog.resolved(identifier: themeChoice, systemScheme: systemScheme)
    }
}
