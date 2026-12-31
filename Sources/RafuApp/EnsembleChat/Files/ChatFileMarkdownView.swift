import MarkdownUI
import RafuCore
import SwiftUI

/// A Markdown file in the side panel, drawn by the rows of the file card.
struct ChatFileMarkdownView: View {
    let items: [CanvasMarkdownCard.Item]
    /// The first line of each item, starting at 1.
    let lines: [Int]
    let request: ChatSharedFileRequest
    let jump: ChatFileJump
    let model: ChatFilePreviewModel
    let places: ChatFilePlaces
    /// Goes up when the text must take the keyboard.
    let keysRequest: Int
    /// Escape.
    let leave: () -> Void

    @State private var position = ScrollPosition(idType: Int.self)
    @State private var marked: Int?
    @FocusState private var hasKeys: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.rafuMotionAllowed) private var isMotionAllowed

    private var folder: URL {
        URL(filePath: request.file.path).deletingLastPathComponent()
    }

    var body: some View {
        let folder = folder
        ScrollView {
            CanvasMarkdownRows(
                items: items, isEmpty: items.isEmpty, marked: marked, showsLinks: true,
                baseURL: folder
            )
            // Text of an agent: nothing from the web, and no picture that a link could
            // hide.
            .markdownImageProvider(ChatFilePictureProvider(places: request.places))
            .markdownInlineImageProvider(MeetingNoInlineImageProvider())
            .scrollTargetLayout()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .textSelection(.enabled)
        }
        .scrollPosition($position)
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.01) { ids in
            guard let top = ids.min(), lines.indices.contains(top) else { return }
            let line = lines[top]
            places.setLine(line, for: jump.id)
            model.visibleLines = { .init(top: line, best: line) }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($hasKeys)
        .onKeyPress(.escape) {
            leave()
            return .handled
        }
        .onChange(of: keysRequest) { hasKeys = true }
        .environment(
            \.openURL,
            OpenURLAction { url in
                MainActor.assumeIsolated {
                    // "#part" names a place in this file.
                    if url.isFileURL, url.fragment() != nil,
                        url.standardizedFileURL.path == folder.standardizedFileURL.path
                    {
                        return .handled
                    }
                    openURL(url)
                    return .handled
                }
            }
        )
        .task(id: jump.id) { await go() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(request.file.name), Markdown preview")
    }

    private func go() async {
        marked = nil
        guard let line = jump.line, let item = lines.lastIndex(where: { $0 <= line }) else {
            return
        }
        // The rows have no place before the first layout.
        await Task.yield()
        position.scrollTo(id: item, anchor: .top)
        guard jump.isMarked else { return }
        marked = item
        try? await Task.sleep(for: .milliseconds(1_800))
        guard !Task.isCancelled else { return }
        withAnimation(isMotionAllowed ? .easeOut(duration: 0.35) : nil) { marked = nil }
    }
}

/// The pictures of a Markdown file that an agent named. A picture on this Mac follows
/// the rule for the places of shared files, and a web address loads nothing.
struct ChatFilePictureProvider: ImageProvider {
    let places: ChatSharedFilePlaces

    func makeImage(url: URL?) -> some View {
        if let url { ChatFilePicture(url: url, request: request(url)) }
    }

    /// Nil for each picture that Rafu may not read at once.
    func request(_ url: URL) -> ChatSharedFileRequest? {
        guard url.isFileURL, ["", "localhost"].contains(url.host() ?? ""),
            let file = ChatSharedFile(
                path: url.standardizedFileURL.path(percentEncoded: false),
                kind: ChatAttachmentRef.kind(ofPath: url.path(percentEncoded: false))),
            file.kind == .image
        else { return nil }
        let request = ChatSharedFileRequest(file: file, places: places, isGranted: false)
        return request.refusal == nil ? request : nil
    }
}

private struct ChatFilePicture: View {
    let url: URL
    let request: ChatSharedFileRequest?
    @State private var loaded: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>?

    var body: some View {
        Group {
            if case .success(let tile)? = loaded {
                Image(decorative: tile.picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: min(720, tile.pixelSize.width))
                    .accessibilityElement()
                    .accessibilityLabel(url.lastPathComponent)
                    .accessibilityAddTraits(.isImage)
            } else if request == nil || loaded != nil {
                AgentPictureLinkProvider().makeImage(url: url)
            } else {
                Color.clear.frame(height: 40)
            }
        }
        .task(id: request) {
            guard let request else { return }
            loaded = await ChatAttachmentThumbnails.shared.tile(request, side: 1_400)
        }
    }
}
