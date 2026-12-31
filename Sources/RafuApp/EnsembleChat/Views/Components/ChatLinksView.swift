import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// Cards for web pages and files. A card shows where it goes below its title.
@JRComponent(
    "ChatLinks", description: "Link cards: items [{title, target, address, note?, isFile}].")
nonisolated struct ChatLinksView: View {
    @JRProp(description: "Rows of {title, target, address, note?, isFile}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatLinksContent(items: items)
    }
}

private struct ChatLinksContent: View {
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        VStack(alignment: .leading, spacing: 4 * view.scale) {
            ForEach(rows.indices, id: \.self) { ChatLinkCard(row: rows[$0]) }
        }
    }
}

private struct ChatLinkCard: View {
    let row: ChatViewRow
    @Environment(\.chatView) private var view

    var body: some View {
        let target = row.text("target", or: "")
        if let open = action(target) {
            Button(action: open) { label(isButton: true) }
                .buttonStyle(ChatViewRowButtonStyle())
                .help(
                    longTitle
                        + (row.isTrue("isFile")
                            ? "Open \(target)"
                            : "\(target)\nOpens in the side panel. Command-click opens the browser.")
                )
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.isLink)
        } else {
            label(isButton: false)
                .help(longTitle + target)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
    }

    /// The card can cut it.
    private var longTitle: String {
        let title = row.text("title", or: "")
        return title.utf8.count > ChatViewLimits.titleBytes ? title + "\n" : ""
    }

    private func action(_ target: String) -> (() -> Void)? {
        if row.isTrue("isFile") {
            return view.openFile.map { open in { open(target) } }
        }
        guard let open = view.openLink, let url = URL(string: target), url.scheme == "https",
            url.host?.isEmpty == false
        else { return nil }
        return { open(url) }
    }

    private func label(isButton: Bool) -> some View {
        let s = view.scale
        let ink = view.ink
        let shape = RoundedRectangle(cornerRadius: 7 * s, style: .continuous)
        return HStack(spacing: 9 * s) {
            Image(systemName: row.isTrue("isFile") ? "doc" : "globe")
                .font(.chatView(12.5))
                .foregroundStyle(ink.agent.color)
                .frame(width: 26 * s, height: 26 * s)
                .background(
                    shape.fill(ink.surface.mixed(with: ink.agent, ink.isFlat ? 0 : 0.14).color)
                )
                .overlay(
                    shape.strokeBorder(
                        ink.surface.mixed(with: ink.agent, ink.isFlat ? 1 : 0.34).color))
            VStack(alignment: .leading, spacing: 0) {
                Text(row.text("title", or: ""))
                    .chatViewText(weight: .semibold)
                    .foregroundStyle(ink.text.color)
                    .lineLimit(2)
                Text(row.text("address", or: ""))
                    .chatViewCode(11)
                    .foregroundStyle(ink.secondary.color)
                    .lineLimit(1)
                if let note = row.text("note") {
                    Text(note)
                        .chatViewText(11.5)
                        .foregroundStyle(ink.secondary.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isButton {
                Image(systemName: "sidebar.right")
                    .font(.chatView(11.5))
                    .foregroundStyle(ink.secondary.color)
            }
        }
        .padding(EdgeInsets(top: 5 * s, leading: 5 * s, bottom: 5 * s, trailing: 6 * s))
    }

    private var spoken: String {
        [
            row.text("title"), row.isTrue("isFile") ? "file" : nil, row.text("address"),
            row.text("note"),
        ].compactMap { $0 }.joined(separator: ", ")
    }
}
