import SwiftUI

/// One frame of the board in the side panel: the drawing tools, the frame and
/// a line of help. The same cards are on the board.
struct ChatFramePane: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatAskAboutFrame) private var askAboutFrame
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let panel: ChatPanelSelection
    let state: ChatFrameSurfaceState
    /// Opens an item in its own tab of the panel.
    let open: (CanvasCard) -> Void
    @State private var keys = ChatFrameKeyFocus()
    @State private var hasKeys = false
    @State private var isHovering = false
    @FocusState private var nameFocused: Bool
    @State private var name = ""

    private var actions: ChatFrameActions {
        ChatFrameActions(board: board, session: session, state: state, frame: card.id)
    }

    var body: some View {
        let scene = actions.scene
        VStack(alignment: .leading, spacing: 8) {
            ChatFrameBar(
                board: board, state: state, actions: actions, keys: keys, panel: panel,
                ask: askAboutFrame.map { ask in { ask(card.id) } })
            ZStack(alignment: .topLeading) {
                ChatFrameSurface(
                    board: board, session: session, state: state, actions: actions, keys: keys,
                    title: card.title, open: open, hasKeys: $hasKeys)
                if scene?.items.isEmpty == true { empty }
                nameField
                ChatZoomControls(state: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .rafuFrame(minHeight: 220)
            .background(theme.palette.appBackground)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        hasKeys || nameFocused
                            ? theme.palette.accent.opacity(0.55) : theme.palette.borderSubtle
                    )
                    .allowsHitTesting(false)
            }
            footer
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .canvasCardFill(alignment: .top)
        .onAppear {
            name = card.title
            if let scene { state.open(frame: scene.bounds, content: scene.content) }
            if state.wantsName {
                state.wantsName = false
                nameFocused = true
            }
        }
        .onDisappear { CanvasDiagramPanels.endPlacing() }
        .onChange(of: scene?.bounds) { _, _ in
            if let scene { state.follow(frame: scene.bounds, content: scene.content) }
        }
        .onChange(of: scene?.items.map(\.id)) { _, ids in
            state.select(state.selection.intersection(ids ?? []))
        }
        .onChange(of: card.title) { _, title in if !nameFocused { name = title } }
        .task(id: board.notice?.id) {
            // The board shows a notice for the same time.
            guard board.notice != nil else { return }
            try? await Task.sleep(for: CanvasBoardNotice.lifetime)
            if !Task.isCancelled { board.dismissNotice() }
        }
    }

    // MARK: Name

    private var nameField: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let isLit = nameFocused || isHovering
        return TextField("Frame name", text: $name)
            .textFieldStyle(.plain)
            .font(.rafu(12, weight: .semibold))
            .foregroundStyle(isLit ? theme.palette.textPrimary : theme.palette.textSecondary)
            .focused($nameFocused)
            .focusEffectDisabled()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(isLit ? theme.palette.editorBackground : .clear, in: shape)
            .overlay {
                shape.strokeBorder(isLit ? ChatFrameColors.line(theme.palette) : .clear)
            }
            .onHover { isHovering = $0 }
            .containerRelativeFrame(.horizontal) { width, _ in width * 0.46 }
            .padding(.leading, 10)
            .padding(.top, 8)
            .onSubmit {
                commitName()
                keys.take()
            }
            .onExitCommand {
                name = card.title
                keys.take()
            }
            .onChange(of: nameFocused) { _, isFocused in if !isFocused { commitName() } }
            .help("Frame name")
            .accessibilityLabel("Frame name")
    }

    private func commitName() {
        actions.rename(name)
        // An empty name keeps the old one.
        if let title = board.cards.first(where: { $0.id == card.id })?.title { name = title }
    }

    // MARK: Empty

    private var empty: some View {
        VStack(spacing: 6) {
            Group {
                Text("Empty frame")
                    .font(.rafu(19, design: .serif))
                    .foregroundStyle(theme.palette.textPrimary)
                Text("Draw with the tools, or ask an agent to make a diagram here.")
                    .font(.rafu(12.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .allowsHitTesting(false)
            if let askAboutFrame {
                Button("Ask the agent to fill it") { askAboutFrame(card.id) }
                    .buttonStyle(RafuProminentButtonStyle())
                    .padding(.top, 8)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        let isFull = board.cards.count >= CanvasLimits.cards
        let message =
            board.notice?.message
            ?? (isFull ? CanvasFrameEditError.boardFull.localizedDescription : nil)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            if message != nil {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(theme.palette.warning)
                    .accessibilityHidden(true)
            }
            Text(
                message
                    ?? "The same frame as on the board. The single-letter keys work while the frame has focus."
            )
            .foregroundStyle(
                message == nil ? theme.palette.textMuted : theme.palette.textPrimary)
        }
        .font(.rafu(11.5))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The board tools as icon buttons, the size of the panel, and a question to
/// the agent. It goes to a second row in a narrow panel.
private struct ChatFrameBar: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let state: ChatFrameSurfaceState
    let actions: ChatFrameActions
    let keys: ChatFrameKeyFocus
    let panel: ChatPanelSelection
    let ask: (() -> Void)?

    var body: some View {
        let tool = state.tool
        ChatFrameBarLayout(spacing: 2) {
            ForEach(CanvasWhiteboardToolKind.allCases) { kind in
                ChatFrameToolButton(
                    title: kind.title, symbol: kind.symbol, key: kind.key,
                    isOn: tool.kind == kind
                ) {
                    actions.choose(kind)
                    keys.take()
                }
            }
            Rectangle()
                .fill(ChatFrameColors.line(theme.palette))
                .rafuFrame(width: 1, height: 16)
                .padding(.horizontal, 4)
                .accessibilityHidden(true)
            Menu {
                CanvasWhiteboardStyleItems(board: board, tool: tool, selection: state.selection)
            } label: {
                Image(systemName: "circle.righthalf.filled")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ChatFrameToolStyle(isOn: false, key: nil))
            .fixedSize()
            .help("Style")
            .accessibilityLabel("Style")
            .accessibilityValue(tool.ink.title)
            ChatFrameToolButton(
                title: "Icon Library…", symbol: "square.grid.3x3",
                key: CanvasBoardKeyMap.serviceIconKey, isOn: false
            ) { actions.showIconLibrary() }
            HStack(spacing: 4) {
                sizes
                if let ask {
                    Button(action: ask) { Image(systemName: "bubble.left") }
                        .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 13))
                        .help("Ask the open agent about this frame")
                        .accessibilityLabel("Ask the open agent about this frame")
                }
            }
            .layoutValue(key: ChatFrameBarTrailing.self, value: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drawing Tools")
    }

    private var sizes: some View {
        HStack(spacing: 0) {
            sizeButton("Side panel", symbol: "sidebar.right", isFullSize: false)
            sizeButton("Full size", symbol: "viewfinder", isFullSize: true)
        }
        .padding(1)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(theme.palette.borderSubtle)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel size")
    }

    private func sizeButton(_ title: String, symbol: String, isFullSize: Bool) -> some View {
        let isOn = panel.isFullSize == isFullSize
        return Button {
            panel.isFullSize = isFullSize
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(ChatFrameToolStyle(isOn: isOn, key: nil, height: 22))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ChatFrameToolButton: View {
    let title: String
    let symbol: String
    let key: Character?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(ChatFrameToolStyle(isOn: isOn, key: key))
            .help(CanvasBoardKeyMap.helpText(title, key: key))
            .accessibilityLabel(title)
            .accessibilityHint(key.map { "Shortcut \(CanvasBoardKeyMap.display($0))" } ?? "")
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ChatFrameToolStyle: ButtonStyle {
    let isOn: Bool
    let key: Character?
    var height: CGFloat = 26

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(isOn: isOn, key: key, height: height, configuration: configuration)
    }

    private struct StyleBody: View {
        let isOn: Bool
        let key: Character?
        let height: CGFloat
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            ChatFrameToolLook(
                key: key, isFilled: isOn || configuration.isPressed, isOutlined: isOn,
                isHovering: isHovering, height: height
            ) { configuration.label }
            .contentShape(.rect)
            .onHover { isHovering = $0 }
        }
    }
}

/// The look of one tool: the symbol, and its key as a small letter after it.
struct ChatFrameToolLook<Symbol: View>: View {
    @Environment(\.rafuTheme) private var theme
    let key: Character?
    var isFilled = false
    var isOutlined = false
    var isHovering = false
    var height: CGFloat = 26
    @ViewBuilder let symbol: () -> Symbol

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(alignment: .bottom, spacing: 0) {
            symbol()
                .font(.rafu(13))
                .rafuFrame(width: 18, height: 16)
            if let key {
                Text(CanvasBoardKeyMap.display(key))
                    .font(.rafu(8, design: .monospaced))
                    .foregroundStyle(theme.palette.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .rafuFrame(width: key == nil ? 26 : 27, height: height)
        .foregroundStyle(
            isFilled || isHovering ? theme.palette.textPrimary : theme.palette.textSecondary
        )
        .background(
            isFilled ? theme.palette.selection : isHovering ? theme.palette.hover : .clear,
            in: shape
        )
        .overlay { if isOutlined { shape.strokeBorder(theme.palette.textMuted) } }
    }
}

private nonisolated struct ChatFrameBarTrailing: LayoutValueKey {
    static let defaultValue = false
}

/// Rows of controls, as CSS `flex-wrap`. The trailing group goes to the right
/// edge of the first row while there is space, else to the start of a row.
private struct ChatFrameBarLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = frames(width: width, subviews: subviews)
        let used = frames.map(\.maxX).max() ?? 0
        return CGSize(
            width: width.isFinite ? width : used, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var rowStart = 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        func endRow() {
            let height = frames[rowStart...].map(\.height).max() ?? 0
            for index in rowStart..<frames.count {
                frames[index].origin.y = y + (height - frames[index].height) / 2
            }
            y += height + spacing
            x = 0
            rowStart = frames.count
        }
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { endRow() }
            let isTrailing = view[ChatFrameBarTrailing.self] && x > 0 && width.isFinite
            frames.append(
                CGRect(origin: CGPoint(x: isTrailing ? width - size.width : x, y: 0), size: size))
            x += size.width + spacing
        }
        if rowStart < frames.count { endRow() }
        return frames
    }
}
