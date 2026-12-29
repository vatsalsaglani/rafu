import RafuCore
import SwiftUI

/// The floating message field of the board: the composer of the chat, with the
/// choice of the agent on its first line. It does not read the viewport, so a
/// pan or a zoom does not run it.
struct CanvasMessageField: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let state: CanvasMessageFieldState
    var services: EnsembleChatServices = .shared
    /// The live preview keeps its own.
    var keptModel: ChatScreenModel?
    /// Nil when the replies do not show on the board.
    var replies: CanvasReplyStore?

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    /// Set only in the live preview, which has sample agents.
    @Environment(CanvasCardStandIns.self) private var standIns: CanvasCardStandIns?
    @State private var menuIsFromKeys = false

    nonisolated static let width: CGFloat = 600
    static let margin: CGFloat = 20
    static let bottomInset: CGFloat = 14
    /// The space that other parts at the bottom of the board leave free.
    static let reserve: CGFloat = 104

    /// What decides which conversations the field needs.
    private struct Sources: Equatable {
        let terminals: [CanvasCardID: UUID?]
        let hasProvider: Bool
    }

    var body: some View {
        let model = keptModel ?? EnsembleChatViewStates.shared.state(for: board).screen
        let onBoard = model.titled(
            standIns.map { CanvasMessageFieldAgents.samples(on: board, $0) }
                ?? services.directory?.agents(on: board, session: session) ?? [])
        let agents = CanvasMessageFieldAgents(
            onBoard: onBoard, state: state, model: model,
            standardProgram: standIns == nil
                ? CanvasMessageFieldAgents.standardProgram() : .claudeCode)
        let route = model.route(in: agents.all)
        let target = route.target ?? agents.open
        let suggestions = model.suggestions(in: agents.all).count
        // The live preview never talks.
        let voice = standIns == nil ? services.voice : nil
        let isAmbiguous = if case .ambiguous = route { true } else { false }
        CanvasMessageFieldLayout {
            ChatComposer(
                agents: agents.all, model: model, board: board, session: session,
                sender: standIns == nil
                    ? CanvasMessageFieldSender(state: state, model: model, services: services)
                    : nil,
                voice: voice, hasOrb: isAmbiguous, hasFrame: false
            )
            // Else the composer asks which agent the name means.
            if !isAmbiguous {
                CanvasMessageFieldTarget(
                    agent: target,
                    name: target.flatMap { ChatAgentText.shortNames(agents.all)[$0.id] } ?? "",
                    isDirect: target?.id != agents.open?.id,
                    isMenuOpen: state.isMenuOpen,
                    voice: voice.map {
                        ChatVoice(session: $0, model: model, board: board, workspace: session)
                    },
                    openMenu: { isFromKeys in
                        menuIsFromKeys = isFromKeys
                        if state.isMenuOpen { closeMenu() } else { state.isMenuOpen = true }
                    },
                    hide: { CanvasMessageFieldState.toggle(on: board) }
                )
                .layoutValue(key: CanvasMessageFieldPart.self, value: .target)
            }
            if let hint = Self.hint(target, hasReplies: replies != nil) {
                Text(hint)
                    .font(.rafu(10.5))
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .layoutValue(key: CanvasMessageFieldPart.self, value: .hint)
            }
            if let replies {
                CanvasReplyTray(store: replies)
                    .layoutValue(key: CanvasMessageFieldPart.self, value: .tray)
            }
        }
        .chatStyled()
        .background { surface(target?.cli) }
        .overlay { border(target?.cli) }
        .overlay {
            if let voice {
                ChatVoiceThread(
                    voice: ChatVoice(
                        session: voice, model: model, board: board, workspace: session),
                    cli: target?.cli
                )
                .chatStyled()
            }
        }
        .background {
            CanvasMessageFieldKeys(
                state: state, wantsKeys: state.wantsKeys,
                escapeIsUsed: suggestions > 0 || state.isMenuOpen || model.voice.hold != nil,
                dismissReply: { replies?.dismissFront() ?? false },
                tookKeys: { tookKeys(agents) })
        }
        .overlay(alignment: .top) {
            // A line at the top edge, and the list stands on it.
            Color.clear.frame(height: 0).overlay(alignment: .bottomLeading) {
                if state.isMenuOpen {
                    CanvasMessageFieldMenu(
                        agents: onBoard, chosen: target?.id, isFromKeys: menuIsFromKeys,
                        readsPrograms: standIns == nil,
                        choose: { choose($0, model: model) },
                        chooseNew: { chooseNew($0, model: model) },
                        close: { closeMenu() },
                        lostKeys: { state.isMenuOpen = false }
                    )
                    .fixedSize()
                    .padding(.bottom, 6)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message field")
        .previewPart(.messageField)
        .onAppear { if standIns == nil { services.installOnce() } }
        .task {
            // Only the app looks for programs, not a test with parts of its own.
            guard standIns == nil, services === EnsembleChatServices.shared else { return }
            await AgentAvailabilityStore.shared.refreshIfStale()
        }
        // As in the chat: the model of an agent that does not run is in its
        // last conversation.
        .task(id: agents.open?.id) {
            guard standIns == nil, let agent = agents.open, !agent.isNew else { return }
            services.conversations?.loadHistory(board: board.id, card: agent.id)
            await ChatAgentActions.prepareStart(agent, on: board)
        }
        .onChange(
            of: Sources(
                terminals: Dictionary(
                    onBoard.map { ($0.id, $0.controllerID) }, uniquingKeysWith: { old, _ in old }),
                hasProvider: services.conversations != nil),
            initial: true
        ) {
            model.updateConversations(
                agents: onBoard, board: board.id, provider: services.conversations)
        }
    }

    /// Why nothing happens at once, or what the first message does.
    static func hint(_ agent: ChatAgentEntry?, hasReplies: Bool = false) -> String? {
        guard let agent else { return nil }
        if agent.isNew { return "The agent starts in a terminal that you can see" }
        if agent.status == .needsYou(.approval) {
            // The question above the field has the buttons.
            return hasReplies ? "Answer the request first" : "Answer the request on the card first"
        }
        return ChatAgentActions.offersStart(agent) ? "It starts when you send" : nil
    }

    // MARK: Choices

    private func choose(_ card: CanvasCardID, model: ChatScreenModel) {
        model.open(card)
        model.address(nil)
        state.address(card)
        board.showAboveMessageField(card)
        closeMenu()
    }

    private func chooseNew(_ program: ConductorCLIID, model: ChatScreenModel) {
        state.chooseNew(program)
        model.open(state.newCard)
        model.address(nil)
        closeMenu()
    }

    private func closeMenu() {
        state.isMenuOpen = false
        state.requestKeys()
    }

    /// The card that worked before gives the keyboard up, and the agent of the
    /// field gets the focus look.
    private func tookKeys(_ agents: CanvasMessageFieldAgents) {
        if board.contentIsActive { board.contentIsActive = false }
        if board.focusedCardID != nil { board.focusedCardID = nil }
        if let open = agents.open, !open.isNew { state.address(open.id, isMessage: false) }
    }

    // MARK: Surface

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
    }

    private func surface(_ cli: ConductorCLIID?) -> some View {
        let tint = CanvasCardPalette.of(theme).agent(cli)
        return ZStack {
            shape.fill(theme.palette.elevatedBackground)
                .padding(10)
                .shadow(color: tint.opacity(0.55), radius: 15, y: 10)
            shape.fill(theme.palette.elevatedBackground)
                .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.16), radius: 9, y: 6)
        }
        .accessibilityHidden(true)
    }

    private func border(_ cli: ConductorCLIID?) -> some View {
        let palette = theme.palette
        let tint = CanvasCardPalette.of(theme).agent(cli)
        let line: AnyShapeStyle =
            contrast == .increased
            ? AnyShapeStyle(palette.borderStrong)
            : AnyShapeStyle(
                LinearGradient(
                    stops: [
                        .init(color: palette.borderSubtle.mix(with: tint, by: 0.75), location: 0),
                        .init(color: palette.borderSubtle, location: 0.38),
                        .init(color: palette.borderSubtle, location: 0.62),
                        .init(
                            color: palette.borderSubtle.mix(with: palette.accent, by: 0.7),
                            location: 1),
                    ], startPoint: UnitPoint(x: 0, y: 0.3), endPoint: UnitPoint(x: 1, y: 0.7)))
        return shape.strokeBorder(line, lineWidth: contrast == .increased ? 2 : 1.25)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The small button that brings a hidden field back.
struct CanvasMessageFieldButton: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    /// Nil when the replies do not show on the board.
    var replies: CanvasReplyStore?

    var body: some View {
        RafuIconButton(
            "Show message field", icon: "text.bubble", tooltip: "Show the message field",
            shortcut: "⌃⌘K", size: 30, iconSize: 14
        ) {
            CanvasMessageFieldState.toggle(on: board)
        }
        .background(Circle().fill(theme.palette.elevatedBackground))
        .overlay(Circle().strokeBorder(theme.palette.borderSubtle).allowsHitTesting(false))
        .clipShape(Circle())
        .overlay(alignment: .topTrailing) {
            if let replies { CanvasReplyCountBadge(store: replies) }
        }
    }
}

// MARK: - The first line

/// The agent that gets the message, in place of the "To" line of the composer.
private struct CanvasMessageFieldTarget: View {
    @Environment(\.rafuTheme) private var theme
    let agent: ChatAgentEntry?
    let name: String
    /// The text names this agent; the choice stays.
    let isDirect: Bool
    let isMenuOpen: Bool
    let voice: ChatVoice?
    let openMenu: (_ isFromKeys: Bool) -> Void
    let hide: () -> Void

    var body: some View {
        let cards = CanvasCardPalette.of(theme)
        let tint = cards.agent(agent?.cli)
        HStack(spacing: 8) {
            Button {
                openMenu(NSApp?.currentEvent?.type == .keyDown)
            } label: {
                HStack(spacing: 6) {
                    if let agent {
                        AgentIconView(cli: agent.cli, size: 13, tint: tint)
                    } else {
                        Image(systemName: "sparkle").font(.rafu(12)).foregroundStyle(tint)
                    }
                    Text(agent == nil ? "Choose an agent" : name)
                        .font(.rafu(12, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                    if let status = agent?.status {
                        AgentActivityGlyph(status: status, size: 10, tint: cards.state(status))
                    } else if agent?.isNew == true {
                        Image(systemName: "sparkle").font(.rafu(9, weight: .semibold))
                            .foregroundStyle(theme.palette.textSecondary)
                    }
                    Image(systemName: "chevron.down").font(.rafu(8, weight: .bold))
                        .foregroundStyle(theme.palette.textMuted)
                }
                .padding(.leading, 7)
                .padding(.trailing, 6)
                .rafuFrame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.14))
                )
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.palette.hover)
                )
                .contentShape(.rect(cornerRadius: 8))
                .rafuFrame(maxWidth: 210, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
            .help(isMenuOpen ? "" : "Choose the agent that gets this message")
            .accessibilityLabel("Agent for this message")
            .accessibilityValue(value)
            .accessibilityAddTraits(isMenuOpen ? .isSelected : [])
            if isDirect, agent != nil {
                ViewThatFits(in: .horizontal) {
                    Text("Only \(name) gets this message.")
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textMuted)
                        .lineLimit(1)
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(1)
            }
            if let voice { ChatVoiceLead(voice: voice) } else { Spacer(minLength: 0) }
            RafuIconButton(
                "Hide message field", icon: "chevron.down", tooltip: "Hide the message field",
                shortcut: "⌃⌘K", size: 22, iconSize: 10, action: hide)
        }
        .frame(maxWidth: .infinity)
        // Over the "To" line of the composer.
        .background(theme.palette.elevatedBackground)
    }

    private var value: String {
        guard let agent else { return "None" }
        return [ChatAgentText.spokenName(agent), ChatAgentText.state(agent)].compactMap(\.self)
            .joined(separator: ", ")
    }
}

// MARK: - Layout

private nonisolated enum CanvasMessageFieldPart: LayoutValueKey {
    enum Part: Equatable, Sendable { case target, hint, tray }
    static let defaultValue: Part? = nil
}

/// Puts the choice of the agent on the first line of the composer, the hint
/// and the replies beside its send button, and its two lines of text below its box. The
/// composer is a row of views, and it does not change for the board.
private struct CanvasMessageFieldLayout: Layout {
    private static let inset: CGFloat = 12

    private func sizes(_ width: CGFloat, _ subviews: Subviews) -> (box: CGFloat, lines: [CGFloat]) {
        let main = subviews.filter { $0[CanvasMessageFieldPart.self] == nil }
        guard let box = main.first else { return (0, []) }
        let height = box.sizeThatFits(.init(width: width, height: nil)).height
        let lines = main.dropFirst().map {
            $0.sizeThatFits(.init(width: width - 2 * Self.inset, height: nil)).height
        }
        return (height, lines)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? CanvasMessageField.width
        let (box, lines) = sizes(width, subviews)
        let shown = lines.filter { $0 > 0 }
        let extra = shown.isEmpty ? 0 : shown.reduce(0) { $0 + $1 + 6 } + 8
        return CGSize(width: width, height: box + extra)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let (box, lines) = sizes(bounds.width, subviews)
        var y = bounds.minY + box
        var index = 0
        let firstLine =
            subviews.first { $0[CanvasMessageFieldPart.self] == nil }?
            .dimensions(in: .init(width: bounds.width, height: box))[.chatFirstLine] ?? 20
        let hasTray = subviews.contains { $0[CanvasMessageFieldPart.self] == .tray }
        for view in subviews {
            switch view[CanvasMessageFieldPart.self] {
            case .target:
                view.place(
                    at: CGPoint(
                        x: bounds.minX + 8, y: bounds.minY + (firstLine - 13).rounded(.down)),
                    proposal: .init(width: bounds.width - 16, height: 26))
            case .hint:
                // The box ends with 10 pt and a row of 26 pt.
                let tray: CGFloat = hasTray ? 28 : 0
                let room = bounds.width - 270 - tray
                view.place(
                    at: CGPoint(x: bounds.maxX - 48 - tray, y: bounds.minY + box - 23),
                    anchor: .trailing, proposal: .init(width: max(room, 0), height: nil))
            case .tray:
                view.place(
                    at: CGPoint(x: bounds.maxX - 40, y: bounds.minY + box - 23),
                    anchor: .trailing, proposal: .unspecified)
            case nil:
                defer { index += 1 }
                guard index > 0 else {
                    view.place(
                        at: bounds.origin, proposal: .init(width: bounds.width, height: box))
                    continue
                }
                let height = lines[index - 1]
                if height > 0 { y += 6 }
                view.place(
                    at: CGPoint(x: bounds.minX + Self.inset, y: y),
                    proposal: .init(width: bounds.width - 2 * Self.inset, height: height))
                y += height
            }
        }
    }
}
