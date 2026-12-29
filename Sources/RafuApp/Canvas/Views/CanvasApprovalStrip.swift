import RafuCore
import SwiftUI

/// What the strip below a terminal shows. Pure.
nonisolated enum CanvasApprovalStripContent: Equatable, Sendable {
    /// The whole request, with Deny and Allow.
    case answer(command: String, folder: String?, actions: CompanionRequestActions)
    /// Rafu can answer it, but not in one strip: "Review" shows all of it.
    case review(String)
    /// Only the terminal can answer.
    case terminal(String)
    case sending

    static let asksText = "Asks in the terminal"
    static let linkText = "A second Claude Code session asks for the Ensemble link"
    static let maxLines = 3

    /// `request` is the oldest one of this terminal. `asks`: the state of the
    /// agent is "needs approval", also when Rafu did not get the question.
    /// `columns`: how many characters one line of the strip has.
    static func resolve(
        request: CanvasAgentRequest?, decision: CanvasAgentRequestDecision?, asks: Bool,
        columns: Int
    ) -> CanvasApprovalStripContent? {
        guard let request else { return asks ? .terminal(asksText) : nil }
        // Its answers are buttons of Rafu, not words in the terminal.
        if CanvasLinkQuestion.isLinkQuestion(request) { return .review(linkText) }
        let title = CompanionRequestPresentation.title(for: request)
        switch ApprovalPeekContent.resolve(request: request, decision: decision, oversize: false) {
        case .terminalOnly: return .terminal(title)
        case .sending: return .sending
        case .answer(let actions):
            guard request.kind == .command, let command = request.command,
                request.permissions.isEmpty, request.grantRoot == nil, actions.primary != nil,
                actions.deny != nil,
                lines(command, columns: columns) <= maxLines
            else { return .review(title) }
            return .answer(command: command, folder: request.cwd, actions: actions)
        case .needsExpand, .expanded, .choices, .questionsCollapsed, .questionSet:
            return .review(title)
        }
    }

    /// The columns beside the two buttons on a card of this width.
    static func columns(cardWidth: Double) -> Int { max(0, Int((cardWidth - 185) / 6.7)) }

    static func lines(_ text: String, columns: Int) -> Int {
        guard columns >= 16 else { return .max }
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) {
            $0 + max(1, (ApprovalPeekFit.columns($1) + columns - 1) / columns)
        }
    }
}

/// Allow and Deny on the card of an agent that needs approval. The answers go
/// through the same store as Up next and Chat, with the key of the request
/// that this strip shows, so a click cannot answer a newer question. A view of
/// its own: only it follows the requests.
struct CanvasApprovalStrip: View {
    let controllerID: UUID
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    var store: AgentRequestStore = .shared
    @State private var clickGuard = ApprovalClickGuard()
    @State private var problem: String?

    var body: some View {
        let request = store.current(for: controllerID).flatMap {
            // The header has a button for the messages that wait.
            AntigravityMessageNudge.isMessageNotice($0) ? nil : $0
        }
        let asks =
            CanvasCardCommands(card: card, board: board, session: session).agentCardStatus
            == .needsYou(.approval)
        let hasKeys = board.contentIsActive && board.focusedCardID == card.id
        let content = CanvasApprovalStripContent.resolve(
            request: request,
            decision: request.flatMap { store.decision(for: controllerID, key: $0.key) },
            asks: asks, columns: CanvasApprovalStripContent.columns(cardWidth: card.rect.width))
        VStack(spacing: 0) {
            if let problem {
                CanvasApprovalStripBar(content: .terminal(problem), openTerminal: openTerminal)
            } else if let content, !(hasKeys && content.isTerminal) {
                CanvasApprovalStripBar(
                    content: content, openTerminal: openTerminal,
                    choose: { decision in
                        if let request { choose(decision, request) }
                    }
                ) {
                    if let request {
                        ChatAgentRequestCard(
                            controllerID: controllerID, request: request, board: board,
                            session: session, openTerminal: openTerminal,
                            report: { problem = $0 }, allowsClick: { clickGuard.allowsClick }
                        )
                        .rafuFrame(width: 400)
                        .padding(8)
                        .rafuTypeScope()
                    }
                }
                .id(request?.key)
            }
        }
        .onChange(of: request?.key, initial: true) { _, key in
            clickGuard.noteRows([key].compactMap(\.self))
            problem = nil
        }
    }

    private func openTerminal() { board.focus(card.id) }

    private func choose(_ decision: CanvasAgentRequestDecision, _ request: CanvasAgentRequest) {
        guard clickGuard.allowsClick else { return }
        problem = Self.choose(decision, request, controllerID: controllerID, store: store)
    }

    /// Answers only the request that the user sees. The result is the text for
    /// an answer that did not go out.
    static func choose(
        _ decision: CanvasAgentRequestDecision, _ request: CanvasAgentRequest,
        controllerID: UUID, store: AgentRequestStore
    ) -> String? {
        CompanionRequestPresentation.message(
            for: store.choose(controllerID: controllerID, key: request.key, decision: decision))
    }
}

nonisolated extension CanvasApprovalStripContent {
    var isTerminal: Bool { if case .terminal = self { true } else { false } }
}

/// The colours of the strip that must be readable in each theme. A colour of
/// the theme that is readable stays as it is.
nonisolated struct CanvasApprovalInk: Equatable, Sendable {
    /// The minimum contrast of text (WCAG 1.4.3).
    static let textContrast = 4.5
    static let tint = 0.16

    let fill: ChatTone
    let command: ChatTone
    let folder: ChatTone
    let allowText: ChatTone
    let allowFill: ChatTone
    let allowHover: ChatTone

    init(ui: RafuTheme.UIColors, attention: ChatTone) {
        fill = ChatTone(hex: ui.elevatedBackground).mixed(with: attention, Self.tint)
        command = ChatTone(hex: ui.textPrimary)
        folder = ChatTone(hex: ui.textSecondary)
            .readable(on: fill, text: command, minimum: Self.textContrast)
        let onAccent = ChatTone(hex: ui.onAccent ?? ui.appBackground)
        let black = ChatTone(red: 0, green: 0, blue: 0)
        let white = ChatTone(red: 1, green: 1, blue: 1)
        // The fill moves away from the word on it, not the word.
        let away = onAccent.contrast(with: black) > onAccent.contrast(with: white) ? black : white
        func readableFill(_ hex: String) -> ChatTone {
            ChatTone(hex: hex).readable(on: onAccent, text: away, minimum: Self.textContrast)
        }
        allowText = onAccent
        allowFill = readableFill(ui.accent)
        allowHover = readableFill(ui.accentHover ?? ui.accent)
    }
}

/// The strip itself, with no store.
struct CanvasApprovalStripBar<Review: View>: View {
    @Environment(\.rafuTheme) private var theme
    let content: CanvasApprovalStripContent
    let openTerminal: () -> Void
    var choose: (CanvasAgentRequestDecision) -> Void = { _ in }
    @ViewBuilder var review: Review
    @State private var isReviewing = false

    var body: some View {
        let palette = CanvasCardPalette.of(theme)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.rafu(12, weight: .semibold))
                .foregroundStyle(palette.attention)
                .accessibilityHidden(true)
            CanvasApprovalStripText(content: content, folder: palette.strip.folder.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) { buttons }.fixedSize()
        }
        .padding(EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 6))
        .background {
            shape.fill(theme.palette.elevatedBackground)
            shape.fill(palette.attention.opacity(CanvasApprovalInk.tint))
        }
        .overlay(shape.strokeBorder(palette.attention.opacity(0.45)).allowsHitTesting(false))
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs approval")
    }

    @ViewBuilder private var buttons: some View {
        switch content {
        case .answer(_, _, let actions):
            CanvasApprovalAnswerButtons(actions: actions, choose: choose)
        case .review:
            CanvasApprovalButton(
                "Review", isMain: true, help: "Show the whole request, then answer it"
            ) { isReviewing = true }
            .popover(isPresented: $isReviewing, arrowEdge: .top) { review }
        case .terminal:
            CanvasApprovalButton(
                "Open terminal", isMain: false, help: "Answer this in the terminal",
                action: openTerminal)
        case .sending: EmptyView()
        }
    }
}

extension CanvasApprovalStripBar where Review == EmptyView {
    init(
        content: CanvasApprovalStripContent, openTerminal: @escaping () -> Void,
        choose: @escaping (CanvasAgentRequestDecision) -> Void = { _ in }
    ) {
        self.init(content: content, openTerminal: openTerminal, choose: choose) { EmptyView() }
    }
}

/// The words of the strip. The replies on the board show the same.
struct CanvasApprovalStripText: View {
    @Environment(\.rafuTheme) private var theme
    let content: CanvasApprovalStripContent
    let folder: Color

    var body: some View {
        switch content {
        case .answer(let command, let cwd, _):
            VStack(alignment: .leading, spacing: 2) {
                // Never cut: what the strip shows is what runs.
                Text(verbatim: command)
                    .font(.rafu(11, design: .monospaced))
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let cwd {
                    Text(verbatim: "in \(cwd)")
                        .font(.rafu(10.5))
                        .foregroundStyle(folder)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .review(let title), .terminal(let title): line(title)
        case .sending: line("Sending the answer…")
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.rafu(11.5)).foregroundStyle(theme.palette.textPrimary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Deny and Allow of a request that the strip shows whole.
struct CanvasApprovalAnswerButtons: View {
    let actions: CompanionRequestActions
    let choose: (CanvasAgentRequestDecision) -> Void

    var body: some View {
        if let deny = actions.deny {
            CanvasApprovalButton("Deny", isMain: false, help: "Deny this request") {
                choose(deny.decision)
            }
        }
        if let allow = actions.primary {
            CanvasApprovalButton("Allow", isMain: true, help: "Allow this command one time") {
                choose(allow.decision)
            }
        }
    }
}

/// A button of the strip: 24 pt high, 12 pt semibold.
struct CanvasApprovalButton: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    let isMain: Bool
    let help: String
    let action: () -> Void
    @State private var isHovering = false
    /// Of this button alone: `\.isFocused` is true in each button of a board
    /// that has the keyboard.
    @FocusState private var hasKeys: Bool

    init(_ title: String, isMain: Bool, help: String, action: @escaping () -> Void) {
        self.title = title
        self.isMain = isMain
        self.help = help
        self.action = action
    }

    var body: some View {
        let palette = theme.palette
        let ink = CanvasCardPalette.of(theme).strip
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(.rafu(12, weight: .semibold))
                .foregroundStyle(isMain ? ink.allowText.color : palette.textPrimary)
                .padding(.horizontal, 10)
                .rafuFrame(height: 24)
                .background {
                    shape.fill(palette.elevatedBackground)
                    if isMain {
                        shape.fill((isHovering ? ink.allowHover : ink.allowFill).color)
                    } else if isHovering {
                        shape.fill(palette.hover)
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        hasKeys ? palette.focusRing : isMain ? .clear : palette.borderStrong,
                        lineWidth: hasKeys ? 2 : 1)
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($hasKeys)
        .onHover { isHovering = $0 }
        .help(help)
    }
}
