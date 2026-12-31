import AppKit
import RafuCore
import SwiftUI

/// The tab for the files that the user opened from the chat: one file at a time, in
/// its own form, with back and forward. It is no card of the board.
struct ChatFileViewer: View {
    let selection: ChatPanelSelection
    let session: WorkspaceSession
    /// Escape: the keyboard goes back to the tabs.
    let leave: () -> Void

    @State private var model = ChatFilePreviewModel()
    @State private var actions = ChatReplyActions()
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatAskAboutFile) private var ask
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let open = selection.files.current {
            content(open)
        } else {
            ChatPanelNotice(symbol: "doc", title: "No open file")
        }
    }

    private func content(_ open: ChatOpenFile) -> some View {
        let request = ChatSharedFileRequest(
            file: open.file,
            places: session.sharedFilePlaces(
                allowed: selection.sharedFolders.folders, conversation: open.conversation,
                worktree: open.worktree),
            isGranted: selection.sharedGrants.contains(open.file.path, in: open.sessionID))
        return VStack(spacing: 0) {
            header(open, request)
            Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
                .accessibilityHidden(true)
            ChatFileFace(
                open: open, request: request, model: model, places: selection.filePlaces,
                session: session, keysRequest: selection.fileKeysRequest,
                hold: .init(
                    show: { selection.sharedGrants.add(open.file.path, in: open.sessionID) },
                    askAgain: ask.map { ask in { ask(.makeAgain(name: open.file.name)) } },
                    notify: actions.show), leave: leave, panel: selection)
        }
        .canvasCardFill(alignment: .top)
        .environment(
            \.openURL,
            OpenURLAction { url in
                MainActor.assumeIsolated { follow(url, from: open) }
                return .handled
            }
        )
        .overlay(alignment: .bottom) { ChatReplyNoticeView(actions: actions) }
        .onChange(of: open.id, initial: true) {
            let line = open.line.map { ", line \($0)" } ?? ""
            AccessibilityNotification.Announcement("\(open.file.name)\(line), beside the chat")
                .post()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File \(open.file.name)")
    }

    /// A link in the shown file. Another file takes its place, and "Back" returns.
    private func follow(_ url: URL, from open: ChatOpenFile) {
        guard let link = ChatFileLink(url) else { return openURL(url) }
        actions.previewFile(
            link.below(URL(filePath: open.file.path).deletingLastPathComponent()), in: session,
            panel: selection, sessionID: open.sessionID,
            conversation: open.conversation)
    }

    private func header(_ open: ChatOpenFile, _ request: ChatSharedFileRequest) -> some View {
        // The size and the lines come with the content.
        let content = model.content(of: open.file)
        return HStack(spacing: 2) {
            if selection.files.files.count > 1 {
                step(-1, name: "Back", icon: "chevron.left")
                step(1, name: "Forward", icon: "chevron.right")
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: open.file.name)
                    .font(.rafu(12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.palette.textPrimary)
                Text(
                    verbatim: ChatSharedFileText.line(
                        request, content: content, media: ChatMediaInfo.known(request),
                        worktree: open.worktree)
                )
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textSecondary)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .help(open.file.path)
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(-1)
            .padding(.leading, 4)
            ChatFileButtons(
                request: request, model: model, places: selection.filePlaces, id: open.id,
                session: session, actions: actions, isInWorktree: open.worktree != nil)
        }
        .padding(.horizontal, 8)
        .rafuFrame(minHeight: 40)
    }

    private func step(_ step: Int, name: String, icon: String) -> some View {
        let file = selection.files.neighbour(step)
        return RafuIconButton(
            name, icon: .system(icon), tooltip: file.map { "\(name) to \($0.file.name)" } ?? name,
            size: 24
        ) {
            selection.stepFile(step)
        }
        .disabled(file == nil)
    }
}

/// The icons for one file. In a narrow panel the last ones are in a menu.
struct ChatFileButtons: View {
    let request: ChatSharedFileRequest
    let model: ChatFilePreviewModel
    let places: ChatFilePlaces
    let id: ChatOpenFile.ID
    let session: WorkspaceSession
    let actions: ChatReplyActions
    /// Of a checkout that is not the open folder itself.
    var isInWorktree = false
    @Environment(\.chatAskAboutFile) private var ask
    @Environment(\.rafuTheme) private var theme

    private var content: ChatFileContent? { model.content(of: request.file) }

    /// Only a file that Rafu may read goes with a message.
    private var canAsk: Bool { content != nil || ChatMediaInfo.known(request) != nil }

    var body: some View {
        HStack(spacing: 2) {
            if ChatFileFormat(name: request.file.name).hasSource, content?.source != nil {
                let name = model.isSource ? "Show Preview" : "Show Source"
                RafuIconButton(
                    name,
                    icon: .system(
                        model.isSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"),
                    tooltip: name, size: 24, action: toggle)
            }
            if isPage, let content {
                RafuIconButton(
                    "Open in Browser", icon: "globe",
                    tooltip: "Open in Browser. The page can run its scripts there.", size: 24
                ) { ChatFileActions.openInBrowser(request, notify: actions.show) }
                .disabled(content.source == nil)
            }
            if canEdit || isInOtherWorktree {
                RafuIconButton(
                    "Edit", icon: "pencil",
                    tooltip: canEdit
                        ? "Edit in the editor"
                        : "This worktree is not open in Rafu. Open its folder to edit the file.",
                    size: 24
                ) {
                    actions.edit(request.file, line: model.visibleLines?()?.best, in: session)
                }
                .disabled(!canEdit)
            }
            if let ask {
                RafuIconButton(
                    "Ask about This File", icon: "bubble.left",
                    tooltip: "Ask the open agent about this file", size: 24
                ) { ask(.about(paths: [request.file.path])) }
                .disabled(!canAsk)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) {
                    RafuIconButton(
                        "Show in Finder", icon: "folder", tooltip: "Show in Finder", size: 24,
                        action: showInFinder)
                    RafuIconButton(
                        "Copy Path", icon: "link", tooltip: "Copy Path", size: 24,
                        action: copyPath)
                }
                Menu {
                    Button("Show in Finder", systemImage: "folder", action: showInFinder)
                    Button("Copy Path", systemImage: "link", action: copyPath)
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
    }

    private var isPage: Bool { ChatFileFormat(name: request.file.name) == .html }

    /// The editor opens files of the project only.
    private var canEdit: Bool {
        request.place == .project && content?.source != nil
    }

    private var isInOtherWorktree: Bool {
        isInWorktree && content?.source != nil
    }

    /// The same line stays at the top.
    private func toggle() {
        let isSource = !model.isSource
        places[id] = .init(
            line: model.visibleLines?()?.top ?? places[id]?.line, isSource: isSource)
        model.showSource(isSource)
    }

    private func showInFinder() {
        ChatSharedFileActions.showInFinder(request, notify: actions.show)
    }

    private func copyPath() { ChatSharedFileActions.copyPath(request.file, to: .general) }
}

/// What leaves Rafu, only for a press of the user.
@MainActor
enum ChatFileActions {
    /// Gives a page to the default browser and to no other program. Rafu examines the
    /// file again first: the agent chose its path.
    @discardableResult
    static func openInBrowser(
        _ request: ChatSharedFileRequest, notify: @escaping (String) -> Void,
        open: @escaping @MainActor (URL) -> Bool = openInDefaultBrowser
    ) -> Task<Void, Never> {
        Task {
            guard ChatFileFormat(name: request.file.name) == .html else { return }
            if let refusal = await problem(request) {
                return notify(ChatSharedFileActions.message(refusal))
            }
            if !open(URL(filePath: request.file.path, directoryHint: .notDirectory)) {
                notify("Rafu did not find a browser on this Mac.")
            }
        }
    }

    private static func openInDefaultBrowser(_ url: URL) -> Bool {
        guard let web = URL(string: "https://example.com"),
            let browser = NSWorkspace.shared.urlForApplication(toOpen: web)
        else { return false }
        NSWorkspace.shared.open(
            [url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    @concurrent private nonisolated static func problem(_ request: ChatSharedFileRequest) async
        -> ChatSharedRefusal?
    {
        do {
            _ = try ChatSharedFileAccess.open(request)
            return nil
        } catch {
            return error
        }
    }
}
