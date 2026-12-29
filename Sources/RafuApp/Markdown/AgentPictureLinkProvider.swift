import MarkdownUI
import SwiftUI

/// The pictures in the text of an agent. Rafu loads none: an address can carry
/// text from the conversation to a server. The user sees where the picture is
/// and can open it.
struct AgentPictureLinkProvider: ImageProvider {
    var isPressable = true

    func makeImage(url: URL?) -> some View {
        if let url { AgentPictureLink(url: url, isPressable: isPressable) }
    }

    /// The server, or the name of a local file.
    nonisolated static func place(of url: URL) -> String {
        if isWeb(url), let host = url.host(), !host.isEmpty { return host }
        let name = url.lastPathComponent
        return name.isEmpty ? "unknown address" : name
    }

    nonisolated static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }
}

private struct AgentPictureLink: View {
    let url: URL
    let isPressable: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if isPressable, AgentPictureLinkProvider.isWeb(url) {
            Button {
                openURL(url)
            } label: {
                label.foregroundStyle(theme.palette.info).underline()
            }
            .buttonStyle(.plain)
            .help("Open \(url.absoluteString)")
            .accessibilityHint("Opens the picture. Rafu did not load it.")
        } else {
            label.foregroundStyle(theme.palette.textMuted)
        }
    }

    private var label: some View {
        Label("Picture: \(AgentPictureLinkProvider.place(of: url))", systemImage: "photo")
            .font(.rafu(.callout))
            .lineLimit(1)
            .truncationMode(.middle)
    }
}
