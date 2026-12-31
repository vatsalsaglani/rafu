import AppKit
import RafuCore
import SwiftUI

extension WorkspaceSession {
    /// The open editor document of the file at this absolute path.
    func openDocument(atPath path: String) -> EditorDocument? {
        let path = URL(filePath: path).standardizedFileURL.path
        return openDocuments.first { $0.url.standardizedFileURL.path == path }
    }
}

/// One file in its own form, for the tab of opened files and for the tab "Shared
/// Files". It reads the file while it shows, and follows it.
struct ChatFileFace: View {
    /// What the user can do when Rafu does not show the file.
    struct Hold {
        let show: () -> Void
        let askAgain: (() -> Void)?
        let notify: (String) -> Void
    }

    let open: ChatOpenFile
    let request: ChatSharedFileRequest
    let model: ChatFilePreviewModel
    let places: ChatFilePlaces
    let session: WorkspaceSession
    /// Goes up when the file must take the keyboard.
    let keysRequest: Int
    let hold: Hold
    /// Escape.
    let leave: () -> Void
    /// For a sound or a video: the window that plays it. Nil shows its still picture.
    var panel: ChatPanelSelection?

    @State private var keys = ChatFileKeys()
    @State private var pictureKeys = ChatFrameKeyFocus()
    @State private var stage = ChatSharedStageState()
    /// The changes in the open editor of this file.
    @State private var edits = 0
    @Environment(\.rafuTheme) private var theme

    private struct Follow: Equatable {
        let request: ChatSharedFileRequest
        let file: ChatOpenFile.ID
        let document: UUID?
        let revision: Int?
        let isDirty: Bool?
        let edits: Int
    }

    var body: some View {
        if let kind = ChatMediaKind(path: request.file.path) {
            // Rafu reads no such file into memory: it plays from the disk.
            ChatMediaFace(
                kind: kind, request: request, sessionID: open.sessionID, panel: panel,
                keysRequest: keysRequest, hold: hold, leave: leave
            )
            .id(request.file.path)
        } else {
            readFile
        }
    }

    private var readFile: some View {
        let document = session.openDocument(atPath: request.file.path)
        return VStack(spacing: 0) {
            face
                // Another file never shows for a moment with the place of the last one.
                .id(request.file.path)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            if let text = cutText { cutLine(text) }
        }
        .task(
            id: Follow(
                request: request, file: open.id, document: document?.id,
                revision: document?.revision, isDirty: document?.isDirty,
                edits: edits)
        ) {
            await model.follow(
                request, isSource: places[open.id]?.isSource ?? false,
                isEdited: document?.isDirty == true
            ) {
                guard let document = session.openDocument(atPath: request.file.path),
                    document.isDirty
                else { return nil }
                return document.pendingDirtyText ?? document.textSnapshotProvider?()
            }
        }
        .task(id: document?.id) {
            guard let document = session.openDocument(atPath: request.file.path) else { return }
            for await _ in document.editDeltas() { edits += 1 }
        }
        .onChange(of: keysRequest) {
            keys.take()
            pictureKeys.takeWhenReady()
        }
    }

    private var cutText: String? {
        model.content(of: request.file)?.cutText(isSource: model.isSource)
    }

    @ViewBuilder private var face: some View {
        switch model.state(of: request.file) {
        case .empty: Color.clear
        case .refused(let refusal): holdView(refusal)
        case .shown(let revision):
            if let content = model.content {
                switch content.drawing {
                case .markdown(let items, let lines, _) where !model.isSource:
                    ChatFileMarkdownView(
                        items: items, lines: lines, request: request,
                        jump: ChatFileJump(open, place: places[open.id]), model: model,
                        places: places, keysRequest: keysRequest, leave: leave)
                case .picture(let image, let pixels): picture(image, pixels: pixels)
                case .table(let table) where !model.isSource:
                    ChatFileTableView(
                        table: table, name: request.file.name,
                        jump: ChatFileJump(open, place: places[open.id]), model: model,
                        places: places, keysRequest: keysRequest, leave: leave)
                case .pdf(let data, _):
                    ChatFilePDFView(
                        data: data, revision: revision, name: request.file.name, id: open.id,
                        places: places, keys: keys, background: theme.palette.appBackground,
                        leave: leave
                    )
                    // The page is a place of one opened file.
                    .id(open.id)
                case .none: holdView(nil, byteCount: content.byteCount)
                case .markdown, .table, .source:
                    if let source = content.source { text(source, revision: revision) }
                }
            }
        }
    }

    private func text(_ source: ChatFileWords, revision: Int) -> some View {
        ChatFileTextView(
            source: source, revision: revision, name: request.file.name,
            jump: ChatFileJump(open, place: places[open.id]), model: model, places: places,
            keys: keys, theme: theme, leave: leave)
    }

    private func holdView(_ refusal: ChatSharedRefusal?, byteCount: Int64? = nil) -> some View {
        ChatSharedHold(
            request: request, refusal: refusal, byteCount: byteCount, show: hold.show,
            askAgain: hold.askAgain,
            notify: hold.notify)
    }

    private func picture(_ image: CGImage, pixels: CGSize) -> some View {
        let plan = ChatSharedStagePlan(pixels: pixels, form: nil)
        return ZStack {
            ChatSharedStage(
                items: [.init(id: 0, name: request.file.name, image: image)], plan: plan,
                form: nil, stage: stage, takeKeys: pictureKeys.take)
            ChatZoomControls(state: stage.surface, unit: plan.unit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .background {
            ChatFrameKeys(
                focus: pictureKeys, label: request.file.name, canUndo: false, canRedo: false,
                hasKeys: { _ in }, perform: perform,
                copy: {
                    ChatSharedFileActions.copyPicture(request, to: .general, notify: hold.notify)
                })
        }
    }

    private func perform(_ key: ChatFrameKey) {
        switch key {
        case .fit: stage.surface.fit()
        case .zoomIn: stage.surface.zoom(by: ChatZoomControls.step)
        case .zoomOut: stage.surface.zoom(by: 1 / ChatZoomControls.step)
        case .move(let dx, let dy): stage.surface.pan(dx: -dx * 5, dy: -dy * 5)
        case .escape: leave()
        case .undo, .redo, .tool, .icons, .delete, .selectAll, .boardOnly: break
        }
    }

    private func cutLine(_ text: String) -> some View {
        Label(text, systemImage: "scissors")
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textSecondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(theme.palette.elevatedBackground)
            .overlay(alignment: .top) {
                Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
            }
    }
}
