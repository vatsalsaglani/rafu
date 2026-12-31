import AppKit
import RafuCore
import SwiftUI

/// The files of one reply in the side panel: one file at a time, large, or two
/// pictures of the same size to compare.
struct ChatSharedViewer: View {
    let selection: ChatPanelSelection
    let session: WorkspaceSession

    @State private var loader = ChatSharedPictureLoader()
    @State private var keys = ChatFrameKeyFocus()
    @State private var hasKeys = false
    /// For a file that is no picture.
    @State private var preview = ChatFilePreviewModel()
    @State private var filePlaces = ChatFilePlaces()
    @State private var actions = ChatReplyActions()
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.chatAskAboutFile) private var ask

    private var view: ChatSharedStageState { selection.sharedStage }

    var body: some View {
        if let shared = selection.shared, let file = shared.file {
            content(shared, file)
        } else {
            ChatPanelNotice(symbol: "photo.on.rectangle", title: "No shared files")
        }
    }

    private func content(_ shared: ChatSharedSelection, _ file: ChatSharedFile) -> some View {
        let places = session.sharedFilePlaces(
            allowed: selection.sharedFolders.folders, conversation: shared.conversation)
        let pair = shared.shared.pair(at: shared.index).map {
            (first: shared.shared.files[$0.first], second: shared.shared.files[$0.second])
        }
        let pairRequests = pair.map {
            [request($0.first, places, shared), request($0.second, places, shared)]
        }
        let canCompare = pairRequests?.allSatisfy { $0.refusal == nil } ?? false
        let isComparing = view.isComparing && canCompare
        let current = request(file, places, shared)
        let shown = isComparing ? pairRequests ?? [current] : [current]
        let open = ChatOpenFile(
            shared: file, sessionID: shared.sessionID, conversation: shared.conversation)
        return VStack(spacing: 8) {
            header(
                shared, current, shown: shown, open: open, pair: pair, canCompare: canCompare,
                isComparing: isComparing)
            if !shared.isInConversation {
                note("This reply is not in the conversation now.", symbol: "info.circle")
            }
            if shown.contains(where: { picture($0)?.isChanged == true }) {
                note(
                    "This file changed after the agent shared it. You see the file as it is now.",
                    symbol: "exclamationmark.triangle")
            }
            if let caption = file.caption, !isComparing, ChatMediaKind(path: file.path) == nil {
                // Text of an agent: never as Markdown.
                Text(verbatim: caption)
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(2)
                    .help(caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            stage(shown, open: open, isComparing: isComparing)
            if shared.shared.files.count > 1, !isComparing {
                ChatSharedStrip(
                    files: shared.shared.files, index: shared.index,
                    request: { request($0, places, shared) }, choose: choose)
            }
        }
        .padding(.horizontal, 11)
        .padding(.bottom, 10)
        .canvasCardFill(alignment: .top)
        .overlay(alignment: .bottom) { ChatReplyNoticeView(actions: actions) }
        .task(id: LoadKey(requests: shown, count: selection.sharedKeysRequest)) {
            await loader.show(shown.filter { $0.file.kind == .image })
        }
        .task(id: selection.sharedKeysRequest) { keys.takeWhenReady() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shared files")
    }

    private struct LoadKey: Equatable {
        let requests: [ChatSharedFileRequest]
        /// A click on the same tile reads the file again.
        let count: Int
    }

    private func request(
        _ file: ChatSharedFile, _ places: ChatSharedFilePlaces, _ shared: ChatSharedSelection
    ) -> ChatSharedFileRequest {
        ChatSharedFileRequest(
            file: file, places: places,
            isGranted: selection.sharedGrants.contains(file.path, in: shared.sessionID))
    }

    private func picture(_ request: ChatSharedFileRequest) -> ChatSharedPictureLoader.Picture? {
        guard request.refusal == nil, case .success(let picture)? = loader.answers[request.file]
        else { return nil }
        return picture
    }

    // MARK: Header

    private func header(
        _ shared: ChatSharedSelection, _ request: ChatSharedFileRequest,
        shown: [ChatSharedFileRequest], open: ChatOpenFile,
        pair: (first: ChatSharedFile, second: ChatSharedFile)?, canCompare: Bool, isComparing: Bool
    ) -> some View {
        let count = shared.shared.files.count
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: isComparing ? "Two pictures" : request.file.name)
                    .font(
                        isComparing
                            ? .rafu(12.5, weight: .semibold)
                            : .rafu(12.5, weight: .semibold, design: .monospaced)
                    )
                    .foregroundStyle(theme.palette.textPrimary)
                    .truncationMode(.middle)
                Text(
                    verbatim: isComparing
                        ? pair.map { "\($0.first.name) · \($0.second.name)" } ?? ""
                        : ChatSharedFileText.line(
                            request, picture: picture(request),
                            content: isPicture(request) ? nil : preview.content(of: request.file),
                            media: ChatMediaInfo.known(request))
                )
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textSecondary)
                .truncationMode(.middle)
            }
            .lineLimit(1)
            .help(request.file.name)
            Spacer(minLength: 4)
            if count > 1, !isComparing {
                RafuIconButton(
                    "Previous File", icon: "chevron.left", tooltip: "Previous", shortcut: "←",
                    size: 24
                ) { step(-1) }
                .disabled(shared.index == 0)
                Text("\(shared.index + 1) of \(count)")
                    .font(.rafu(11).monospacedDigit())
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize()
                RafuIconButton(
                    "Next File", icon: "chevron.right", tooltip: "Next", shortcut: "→", size: 24
                ) { step(1) }
                .disabled(shared.index == count - 1)
            }
            if pair != nil {
                RafuIconButton(
                    "Compare the Two Pictures", icon: "square.split.2x1",
                    tooltip: canCompare
                        ? isComparing ? "Show one picture" : "Compare the two pictures"
                        : "Show both pictures first, then compare them",
                    isActive: isComparing, size: 24
                ) {
                    view.compare(!isComparing)
                    keys.take()
                }
                .disabled(!canCompare)
            }
            if !isPicture(request) {
                ChatFileButtons(
                    request: request, model: preview, places: filePlaces, id: open.id,
                    session: session, actions: actions)
            } else if let ask {
                let requests = isComparing ? shown : [request]
                let canAsk = requests.allSatisfy(canAsk)
                let words =
                    "Ask the open agent about \(isComparing ? "these pictures" : "this picture")"
                Button {
                    ask(.about(paths: requests.map(\.file.path)))
                } label: {
                    Image(systemName: "bubble.left.fill")
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.onAccent)
                        .rafuFrame(width: 24, height: 24)
                        .background(theme.palette.accent, in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(!canAsk)
                .opacity(canAsk ? 1 : 0.4)
                .help(words)
                .accessibilityLabel(words)
            }
            if !isComparing, isPicture(request) {
                Menu {
                    ChatSharedFileMenu(request: request, notify: actions.show)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(RafuIconButtonStyle(size: 24, iconSize: 12))
                .fixedSize()
                .help("More Actions")
                .accessibilityLabel("More Actions")
            }
        }
        .rafuFrame(minHeight: 38)
    }

    private func isPicture(_ request: ChatSharedFileRequest) -> Bool {
        request.file.kind == .image
    }

    /// Only a file that Rafu may read goes with a message.
    private func canAsk(_ request: ChatSharedFileRequest) -> Bool {
        guard request.refusal == nil else { return false }
        if case .failure? = loader.answers[request.file] { return false }
        return true
    }

    private func note(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(style.mark(.warning))
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Stage

    private func stage(
        _ requests: [ChatSharedFileRequest], open: ChatOpenFile, isComparing: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let pictures = requests.compactMap(picture)
        return ZStack {
            if let request = requests.first, !isPicture(request) {
                ChatFileFace(
                    open: open, request: request, model: preview, places: filePlaces,
                    session: session, keysRequest: selection.sharedKeysRequest,
                    hold: .init(
                        show: { show(request) }, askAgain: askAgain(request), notify: actions.show),
                    leave: selection.focusSharedTile, panel: selection)
            } else if pictures.count == requests.count, let first = pictures.first {
                // A line between two sizes compares nothing.
                let isSameSize = pictures.allSatisfy { $0.pixelSize == first.pixelSize }
                let form = isComparing ? (isSameSize ? view.form : .both) : nil
                let plan = ChatSharedStagePlan(pixels: first.pixelSize, form: form)
                ChatSharedStage(
                    items: zip(requests, pictures).enumerated().map {
                        .init(
                            id: $0.offset, name: $0.element.0.file.name, image: $0.element.1.image)
                    }, plan: plan, form: form, stage: view,
                    takeKeys: keys.take
                )
                // Another file opens in its full view, also with the same size.
                .id(requests.map(\.file))
                ChatZoomControls(state: view.surface, unit: plan.unit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                if isComparing, isSameSize { forms }
            } else if let (request, refusal) = refusal(requests) {
                ChatSharedHold(
                    request: request, refusal: refusal, show: { show(request) },
                    always: always, askAgain: askAgain(request), notify: actions.show)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background {
            ChatFrameKeys(
                focus: keys, label: "Shared file", canUndo: false, canRedo: false,
                hasKeys: { hasKeys = $0 }, perform: { perform($0, isComparing: isComparing) },
                play: requests.first.flatMap { request in
                    ChatMediaKind(path: request.file.path) == nil
                        ? nil : { selection.startMedia(request.file.path, canPause: true) }
                },
                copy: isComparing || pictures.isEmpty
                    ? nil
                    : {
                        ChatSharedFileActions.copyPicture(
                            requests[0], to: .general, notify: actions.show)
                    })
        }
        .background(theme.palette.appBackground)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                hasKeys ? theme.palette.accent.opacity(0.55) : theme.palette.borderSubtle
            )
            .allowsHitTesting(false)
        }
    }

    private var forms: some View {
        HStack(spacing: 0) {
            ForEach(ChatSharedCompareForm.allCases, id: \.self) { item in
                RafuIconButton(
                    item.title, icon: .system(item.symbol), tooltip: item.title,
                    isActive: view.form == item, size: 26
                ) { view.form = item }
            }
        }
        .padding(1)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(theme.palette.borderSubtle)
                .allowsHitTesting(false)
        }
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How to compare")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    /// The first request with no picture, and why. Nil while one is on its way.
    private func refusal(_ requests: [ChatSharedFileRequest]) -> (
        ChatSharedFileRequest, ChatSharedRefusal
    )? {
        for request in requests {
            if let refusal = request.refusal { return (request, refusal) }
            if case .failure(let refusal)? = loader.answers[request.file] {
                return (request, refusal)
            }
        }
        return nil
    }

    // MARK: Actions

    private func step(_ step: Int) {
        selection.stepShared(step)
        announce()
    }

    private func choose(_ index: Int) {
        selection.showShared(index)
        keys.take()
        announce()
    }

    private func announce() {
        guard let shared = selection.shared, let file = shared.file else { return }
        AccessibilityNotification.Announcement(
            "\(file.name), \(shared.index + 1) of \(shared.shared.files.count)"
        ).post()
    }

    private func show(_ request: ChatSharedFileRequest) {
        guard let session = selection.shared?.sessionID else { return }
        selection.sharedGrants.add(request.file.path, in: session)
        keys.take()
    }

    private func always(_ folder: String) {
        if let problem = selection.sharedFolders.allowByClick(folder) { actions.show(problem) }
        keys.take()
    }

    private func askAgain(_ request: ChatSharedFileRequest) -> (() -> Void)? {
        ask.map { ask in { ask(.makeAgain(name: request.file.name)) } }
    }

    private func perform(_ key: ChatFrameKey, isComparing: Bool) {
        switch key {
        case .fit: view.surface.fit()
        case .zoomIn: view.surface.zoom(by: ChatZoomControls.step)
        case .zoomOut: view.surface.zoom(by: 1 / ChatZoomControls.step)
        case .escape: selection.focusSharedTile()
        case .move(let dx, let dy):
            // With Shift the step is longer, and the keys move the picture.
            let isShift = abs(dx) + abs(dy) > 8
            if dx != 0, isComparing, view.form == .slider, !isShift {
                view.split += dx > 0 ? 0.05 : -0.05
            } else if dx != 0, !isComparing, !isShift {
                step(dx > 0 ? 1 : -1)
            } else {
                view.surface.pan(dx: -dx * 5, dy: -dy * 5)
            }
        case .undo, .redo, .tool, .icons, .delete, .selectAll, .boardOnly: break
        }
    }
}

/// The words below the name of a shared file.
nonisolated enum ChatSharedFileText {
    /// "900 × 900 · 156 KB · In the project"
    ///
    /// - Parameter content: What a preview read of the file.
    /// - Parameter media: Of a sound or a video.
    static func line(
        _ request: ChatSharedFileRequest, picture: ChatSharedPictureLoader.Picture? = nil,
        content: ChatFileContent? = nil, media: ChatMediaInfo? = nil, worktree: ChatWorktree? = nil
    ) -> String {
        let file = request.file
        let isVideo = ChatMediaKind(path: file.path) == .video
        let isPicture = file.kind == .image
        let size: (Int, Int)? =
            picture.map { (Int($0.pixelSize.width), Int($0.pixelSize.height)) }
            ?? media?.pixelSize.map { (Int($0.width), Int($0.height)) }
            ?? content?.pixels.map { (Int($0.width), Int($0.height)) }
            ?? file.width.flatMap { width in file.height.map { (width, $0) } }
        let byteCount =
            picture?.byteCount ?? content?.byteCount ?? media?.byteCount ?? file.byteCount
        return [
            isPicture || (isVideo && media != nil)
                ? size.map { "\($0.0.formatted()) × \($0.1.formatted())" }
                : isVideo ? "Video" : ChatSharedFileKind.name(file),
            media.map { ChatMediaTime.text($0.length) }, content?.detail,
            byteCount.map(ChatSharedRefusal.size),
            place(request, worktree: worktree),
        ].compactMap(\.self).joined(separator: " · ")
    }

    static func place(_ request: ChatSharedFileRequest, worktree: ChatWorktree? = nil) -> String {
        if let worktree {
            return worktree.isMain
                ? "In the main folder \(worktree.name)" : "In worktree \(worktree.name)"
        }
        return switch request.place {
        case .project: "In the project"
        case .worktree: "In a worktree"
        case .attachments: "In the attachments of Rafu"
        case .temporary: "In a temporary folder"
        case .conversation: "In the folder of this conversation"
        case .remote: "On the remote computer"
        case .allowed, .home, .disk, .hidden, .library, .other: "In \(folder(request.file))"
        }
    }

    /// The name of the folder of the file.
    static func folder(_ file: ChatSharedFile) -> String {
        file.path.split(separator: "/").dropLast().last.map(String.init) ?? "/"
    }

    /// macOS asks the user before an app reads one of these.
    static func canAskPermission(_ request: ChatSharedFileRequest) -> Bool {
        if request.place == .disk { return true }
        let home = request.places.home
        return ["Desktop", "Documents", "Downloads"].contains {
            request.file.path.hasPrefix("\(home)/\($0)/")
        }
    }
}

/// All files of the reply, small, below the open one.
private struct ChatSharedStrip: View {
    let files: [ChatSharedFile]
    let index: Int
    let request: (ChatSharedFile) -> ChatSharedFileRequest
    let choose: (Int) -> Void
    @RafuScaled(38) private var side

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(files.indices, id: \.self) { item in
                        ChatSharedStripTile(
                            request: request(files[item]), side: side, isOpen: item == index
                        ) { choose(item) }
                    }
                }
                .padding(2)
            }
            .scrollIndicators(.never)
            .frame(height: side + 4)
            .onChange(of: index, initial: true) { _, index in reader.scrollTo(index) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("All shared files")
    }
}

private struct ChatSharedStripTile: View {
    let request: ChatSharedFileRequest
    let side: CGFloat
    let isOpen: Bool
    let choose: () -> Void
    @State private var loaded: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>?
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme

    private var tile: ChatAttachmentThumbnails.Tile? {
        guard request.refusal == nil else { return nil }
        if case .success(let tile)? = loaded { return tile }
        return loaded == nil ? ChatAttachmentThumbnails.shared.cachedTile(request) : nil
    }

    private var symbol: String {
        guard request.file.kind == .image else {
            return ChatSharedFileKind.symbol(request.file.name)
        }
        if let refusal = request.refusal { return refusal.symbol }
        if case .failure(let refusal)? = loaded { return refusal.symbol }
        return "photo"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let aspect =
            request.file.kind == .image && request.refusal == nil ? request.file.aspect ?? 1 : 1
        Button(action: choose) {
            ZStack {
                if let tile {
                    Image(decorative: tile.picture, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: symbol)
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textSecondary)
                }
            }
            .frame(width: side * min(2.6, max(0.6, aspect)), height: side)
            .background(theme.palette.hover)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(theme.palette.borderSubtle)
            }
            .opacity(isOpen || isHovering ? 1 : 0.6)
            .overlay {
                if isOpen {
                    shape.inset(by: -2).strokeBorder(theme.palette.accent, lineWidth: 2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(request.file.name)
        .accessibilityLabel(request.file.name)
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .task(id: request) {
            guard request.file.kind == .image, request.refusal == nil else { return }
            if let result = await ChatAttachmentThumbnails.shared.tile(request, side: 360),
                !Task.isCancelled
            {
                loaded = result
            }
        }
    }
}
