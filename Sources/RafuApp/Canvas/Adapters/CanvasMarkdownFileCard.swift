import AppKit
import MarkdownUI
import SwiftUI

extension WorkspaceSession {
    /// The open editor document that shows the workspace file at `path`, if any.
    /// A file card reads its buffer, even a dirty one, before the disk.
    func openDocument(forCanvasPath path: String) -> EditorDocument? {
        openDocuments.first { relativePath(for: $0.url) == path }
    }
}

/// A rendered Markdown view of a `.md` or `.markdown` file card: front matter,
/// headings, lists, tables, fenced code with the Tree-sitter highlighter, and
/// native Mermaid diagrams. Read-only, and never writes the file.
///
/// The text is read once per load (the open buffer, else the first 64 KiB of
/// the file), parsed off the main actor, and dropped; only the parsed rows stay
/// in state. Rows sit in a `LazyVStack`, one MarkdownUI view per top-level
/// block, so a long file builds only the blocks scrolled to. The card does not
/// watch the file: it reloads when the path or the matching open document's
/// revision (a save or an external reload) changes.
struct CanvasMarkdownFileCard: View {
    @Environment(\.rafuTheme) private var theme
    let card: CanvasCard
    let path: String
    let board: CanvasBoardState
    let session: WorkspaceSession
    var activate: () -> Void = {}
    @State private var items: [CanvasMarkdownCard.Item] = []
    @State private var notice: String?
    @State private var isTruncated = false
    @State private var hasLoaded = false

    private struct LoadKey: Hashable {
        let path: String
        let revision: Int?
    }

    private var loadKey: LoadKey {
        LoadKey(path: path, revision: session.openDocument(forCanvasPath: path)?.revision)
    }

    /// The file's own folder, so a relative image or link resolves as it does
    /// in the editor preview. `CanvasNoteLink` still confines it to the workspace.
    private var documentDirectory: URL? {
        CanvasNoteLink.baseURL(
            for: session.rootURL?.appending(path: path).deletingLastPathComponent())
    }

    var body: some View {
        let baseURL = documentDirectory
        ScrollView {
            CanvasMarkdownRows(
                items: items, notice: notice, isEmpty: hasLoaded && items.isEmpty,
                cutText: isTruncated ? "Preview shows the first 64 KB" : nil, baseURL: baseURL
            )
            .markdownImageProvider(CanvasNoteImageProvider(root: session.rootURL))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .textSelection(.enabled)
        }
        // Not `.scrollDisabled` until active: a hovered card scrolls with the
        // wheel or trackpad. The board's monitor (`CanvasScrollRouter`) passes
        // the event on only while this view can still scroll that way.
        .rafuDeckFill(theme.palette.editorBackground, .underlay)
        .environment(
            \.openURL,
            OpenURLAction { url in
                MainActor.assumeIsolated { open(url) }
                return .handled
            }
        )
        .contentShape(.rect)
        .simultaneousGesture(TapGesture().onEnded { activate() })
        .simultaneousGesture(TapGesture(count: 2).onEnded { session.openCanvasFile(path) })
        .help("Double-click to open \(path) in the editor")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(path), Markdown preview")
        .task(id: loadKey) { await load() }
        .canvasCardFill()
        .clipped()
    }

    private func open(_ url: URL) {
        switch CanvasNoteLink.classify(url, root: session.rootURL) {
        case .workspaceFile(let target): session.openCanvasFile(target)
        case .external(let target): NSWorkspace.shared.open(target)
        case .ignored: NSSound.beep()
        }
    }

    private func load() async {
        guard let root = session.rootURL else { return }
        let limit = CanvasLimits.markdownPreviewBytes
        let text: String
        if let snapshot = session.openDocument(forCanvasPath: path)?.textSnapshotProvider {
            text = String(decoding: snapshot().utf8.prefix(limit), as: UTF8.self)
        } else {
            do {
                text = try await CanvasPreviewLoader.text(path: path, root: root, limit: limit)
            } catch is CancellationError {
                return
            } catch {
                notice = error.localizedDescription
                hasLoaded = true
                return
            }
        }
        let cut = CanvasMarkdownCard.truncatedAtLastLine(text, limitBytes: limit)
        let parsed = await CanvasMarkdownCard.parsedItems(from: cut.text)
        guard !Task.isCancelled else { return }
        notice = nil
        isTruncated = cut.isTruncated
        items = parsed
        hasLoaded = true
    }
}

/// The rows of a rendered Markdown file, for the file card and for the side panel of
/// the chat. The host gives the scroll view and the provider of the pictures.
struct CanvasMarkdownRows: View {
    @Environment(\.rafuTheme) private var theme
    let items: [CanvasMarkdownCard.Item]
    var notice: String?
    var isEmpty = false
    /// Says that the rows are not all of the file.
    var cutText: String?
    /// The item that a link names, for a moment.
    var marked: Int?
    /// The links look like links. The file card shows them as text.
    var showsLinks = false
    let baseURL: URL?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let notice {
                Text(notice).font(.rafu(12)).foregroundStyle(
                    theme.palette.textSecondary)
            } else if isEmpty {
                Text("This file is empty.").font(.rafu(12)).foregroundStyle(
                    theme.palette.textMuted)
            }
            ForEach(items) { item in
                CanvasMarkdownItemView(item: item, baseURL: baseURL, showsLinks: showsLinks)
                    .background {
                        if marked == item.id {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(theme.palette.accent.opacity(0.2))
                                .padding(.horizontal, -6)
                                .transition(.opacity)
                        }
                    }
                    .padding(.top, item.gap)
            }
            if let cutText {
                Text(cutText)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textMuted)
                    .padding(.top, 12)
            }
        }
    }
}

/// One row: a top-level Markdown block through the shared MarkdownUI boundary,
/// a native Mermaid diagram, or the front-matter card. Task boxes get no
/// `canvasNoteTasks` context, so they stay inert: a file card never edits the
/// file.
private struct CanvasMarkdownItemView: View {
    let item: CanvasMarkdownCard.Item
    let baseURL: URL?
    let showsLinks: Bool
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        switch item.kind {
        case .block(let block):
            styled(block.text)
                .canvasNoteBlockSpace()
                .frame(maxWidth: .infinity, alignment: .leading)
        case .mermaid(let result):
            MermaidDiagramView(result: result)
        case .frontmatter(let result):
            MarkdownFrontmatterCard(result: result)
        }
    }

    @ViewBuilder
    private func styled(_ text: String) -> some View {
        if showsLinks {
            // Inside the note style, which has its own look for a link.
            markdown(text)
                .markdownTextStyle(\.link) {
                    ForegroundColor(theme.palette.info)
                    UnderlineStyle(.single)
                }
                .rafuNoteMarkdownStyling()
        } else {
            markdown(text).rafuNoteMarkdownStyling()
        }
    }

    @ViewBuilder
    private func markdown(_ text: String) -> some View {
        if let baseURL {
            Markdown(text, baseURL: baseURL, imageBaseURL: baseURL)
        } else {
            Markdown(text)
        }
    }
}
