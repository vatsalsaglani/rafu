import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// Changed files with the lines added and removed. The name of a file always
/// stays in view: a long path loses its start.
@JRComponent(
    "ChatFiles", description: "Changed files: items [{mark, path, added?, removed?, note?}].")
nonisolated struct ChatFilesView: View {
    @JRProp(description: "Rows of {mark, path, added?, removed?, note?}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatFilesContent(items: items)
    }
}

private struct ChatFilesContent: View {
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        VStack(alignment: .leading, spacing: 1 * view.scale) {
            ForEach(rows.indices, id: \.self) { ChatFilesRow(row: rows[$0], index: $0) }
        }
    }
}

private struct ChatFilesRow: View {
    let row: ChatViewRow
    let index: Int
    @Environment(\.chatView) private var view

    var body: some View {
        let path = row.text("path", or: "")
        HStack(spacing: 2 * view.scale) {
            if let openFile = view.openFile {
                Button {
                    openFile(path)
                } label: {
                    label(path)
                }
                .buttonStyle(ChatFileButtonStyle())
                .help("Open \(path)")
                .accessibilityLabel(spoken(path))
            } else {
                label(path)
                    .help(path)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(path))
            }
            ChatViewRowQuoteButton(index: index)
        }
        .chatViewQuoteRow()
    }

    private func label(_ path: String) -> some View {
        let s = view.scale
        let added = Int(row.number("added") ?? 0)
        let removed = Int(row.number("removed") ?? 0)
        return HStack(alignment: .top, spacing: 7 * s) {
            ChatViewMarkSign(mark: row.mark, kind: .files, isTight: true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7 * s) {
                    Text(styled(path))
                        .chatViewCode()
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6 * s) {
                        ChatViewLineCounts(added: added, removed: removed)
                        ChatFileSquares(added: added, removed: removed)
                    }
                    .fixedSize()
                }
                if let note = row.text("note") {
                    Text(note)
                        .chatViewText(11.5)
                        .foregroundStyle(view.ink.secondary.color)
                }
            }
        }
        .padding(.vertical, 2 * s)
    }

    private func styled(_ path: String) -> AttributedString {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        var folder = AttributedString(String(path.dropLast(name.count)))
        folder.foregroundColor = view.ink.secondary.color
        var file = AttributedString(name)
        file.foregroundColor = view.ink.text.color
        file.inlinePresentationIntent = .stronglyEmphasized
        return folder + file
    }

    private func spoken(_ path: String) -> String {
        var parts = [path, row.mark?.word(in: .files) ?? ""]
        if let added = row.number("added") { parts.append("\(Int(added)) lines added") }
        if let removed = row.number("removed") { parts.append("\(Int(removed)) lines removed") }
        if let note = row.text("note") { parts.append(note) }
        return parts.joined(separator: ", ")
    }
}

/// The fill of the pointer goes a little out of the row, so that the rows stay
/// in line with the title.
private struct ChatFileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChatViewRowButtonStyle.Surface(
            style: .init(radius: 5), isPressed: configuration.isPressed
        ) { configuration.label.padding(.horizontal, 5) }
        .padding(.horizontal, -5)
    }
}

/// Five squares: how much of the change is added and how much is removed.
private struct ChatFileSquares: View {
    let added: Int
    let removed: Int
    @Environment(\.chatView) private var view

    var body: some View {
        let green = Int((Double(added) / Double(max(added + removed, 1)) * 5).rounded())
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(
                        added + removed == 0
                            ? view.ink.track.color
                            : index < green ? view.ink.good.color : view.ink.bad.color
                    )
                    .frame(width: 5 * view.scale, height: 5 * view.scale)
            }
        }
        .accessibilityHidden(true)
    }
}
