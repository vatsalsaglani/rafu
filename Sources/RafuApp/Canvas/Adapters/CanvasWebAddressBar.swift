import AppKit
import SwiftUI

/// The bar at the top of a web card: back, forward, reload, the address, and
/// the way out to the browser. It always shows, so the user always sees which
/// site the page comes from.
struct CanvasWebAddressBar: View {
    static let height: CGFloat = 34

    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.chatShowOnBoard) private var showOnBoard
    let controller: CanvasWebPreviewController
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    @State private var text = ""
    @State private var problem: String?
    @State private var isNarrow = false
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                button("Back", symbol: "chevron.left", action: controller.goBack)
                    .disabled(!controller.canGoBack)
                if !isNarrow || controller.canGoForward {
                    button("Forward", symbol: "chevron.right", action: controller.goForward)
                        .disabled(!controller.canGoForward)
                }
                if controller.isLoading {
                    button("Stop", symbol: "xmark", action: controller.stopLoading)
                } else {
                    button("Reload", symbol: "arrow.clockwise", action: reload)
                        .disabled(controller.destination.isBlank)
                }
                field.padding(.horizontal, 4)
                button("Open in Browser", symbol: "safari") {
                    if let url = controller.location { NSWorkspace.shared.open(url) }
                }
                .disabled(controller.location == nil)
                if let showOnBoard {
                    button("Show on the Board", symbol: "square.on.square.dashed") {
                        showOnBoard(card.id)
                    }
                }
            }
            .padding(.horizontal, 6)
            .frame(height: Self.height)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(style.text(.error))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
        .background(theme.palette.elevatedBackground)
        .overlay(alignment: .bottom) { line }
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 380
        } action: {
            isNarrow = $0
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Address bar")
    }

    // MARK: Field

    private var field: some View {
        HStack(spacing: 6) {
            if let connection = controller.connection, !isEditing {
                CanvasWebConnectionTag(connection: connection)
            }
            TextField("Enter an address", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isEditing)
                .focusEffectDisabled()
                // The words below stand in for the address while nobody edits.
                .foregroundStyle(showsWords ? Color.clear : theme.palette.textPrimary)
                .overlay(alignment: .leading) { if showsWords { words } }
                .onSubmit(submit)
                .onExitCommand(perform: cancel)
                .accessibilityLabel("Address")
                .accessibilityHint("Return loads the page")
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .fill(theme.palette.fieldBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .strokeBorder(
                    isEditing ? theme.palette.focusRing : theme.palette.borderSubtle,
                    lineWidth: isEditing ? 2 : style.lineWidth)
        )
        .onChange(of: controller.location, initial: true) { _, _ in
            if !isEditing { text = address }
        }
        .onChange(of: isEditing) { _, isEditing in
            if isEditing {
                controller.touch()
                if board.focusedCardID != card.id || !board.contentIsActive {
                    board.focus(card.id)
                }
                selectAddress()
            } else {
                text = address
                problem = nil
            }
        }
        // The bar of a new card takes the keyboard after it is in the window.
        .task(id: controller.wantsAddressFocus) {
            guard controller.wantsAddressFocus else { return }
            controller.wantsAddressFocus = false
            isEditing = true
        }
    }

    private var address: String { controller.location?.absoluteString ?? "" }
    private var showsWords: Bool { !isEditing && controller.location != nil }

    /// The site, then the rest in a quiet colour. A long site loses its start,
    /// never its end: the end says who owns it.
    private var words: some View {
        let site = controller.location.flatMap(CanvasWebDestination.siteLabel) ?? ""
        let path = controller.location.map(Self.path) ?? ""
        return HStack(spacing: 0) {
            Text(site)
                .foregroundStyle(theme.palette.textPrimary)
                .truncationMode(.head)
                .layoutPriority(1)
            Text(path).foregroundStyle(theme.palette.textSecondary)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// "/watch?v=1", or nothing for the first page of a site.
    static func path(_ url: URL) -> String {
        let query = url.query(percentEncoded: true).map { "?" + $0 } ?? ""
        let path = url.path(percentEncoded: true) + query
        return path == "/" ? "" : path
    }

    /// A click puts the insertion point in the address; a browser selects it.
    private func selectAddress() {
        Task {
            guard isEditing, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                editor.isFieldEditor
            else { return }
            editor.selectAll(nil)
        }
    }

    // MARK: Actions

    private func submit() {
        // Return on the address that shows is Load or Reload, so a card that an
        // agent made keeps its limit to this Mac.
        guard text != address || controller.destination.isBlank else {
            reload()
            finish()
            return
        }
        do {
            try session.openCanvasWeb(card.id, board: board.id, typed: text)
            finish()
        } catch {
            problem = error.localizedDescription
            NSAccessibility.post(
                element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: error.localizedDescription])
        }
    }

    private func finish() {
        problem = nil
        isEditing = false
        // The page is in the window one step later.
        Task { controller.focusPage() }
    }

    private func cancel() {
        text = address
        finish()
    }

    private func reload() {
        if controller.phase == .live {
            controller.reload()
        } else {
            board.focus(card.id)
            session.connectCanvasWeb(card.id, board: board.id)
        }
    }

    // MARK: Parts

    private var line: some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(
                    style.line(
                        style.isFlat
                            ? theme.palette.borderStrong : theme.palette.accent.opacity(0.5),
                        theme.palette.borderSubtle)
                )
                .frame(height: style.lineWidth)
            if controller.isLoading {
                Rectangle()
                    .fill(theme.palette.accent)
                    .frame(height: 2)
                    .scaleEffect(x: max(0.04, controller.progress), anchor: .leading)
                    .chatFade(on: controller.progress)
            }
        }
        .accessibilityHidden(true)
    }

    private func button(_ title: String, symbol: String, action: @escaping () -> Void)
        -> some View
    {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(RafuIconButtonStyle(size: 24, iconSize: 12))
            .help(title)
            .accessibilityLabel(title)
    }
}

/// "Local", "Secure" or "Not secure", always with its glyph.
private struct CanvasWebConnectionTag: View {
    let connection: CanvasWebConnection
    @Environment(\.chatStyle) private var style

    var body: some View {
        let tone: ChatStyle.Tone = connection == .notSecure ? .warning : .muted
        HStack(spacing: 4) {
            Image(systemName: connection.symbol)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(style.mark(tone))
            Text(connection.word)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(style.text(tone))
        }
        .lineLimit(1)
        .fixedSize()
        .help(connection.help)
        .accessibilityElement(children: .combine)
    }
}
