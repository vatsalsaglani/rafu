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
    static let maxLines = 3

    /// `request` is the oldest one of this terminal. `asks`: the state of the
    /// agent is "needs approval", also when Rafu did not get the question.
    /// `columns`: how many characters one line of the strip has.
    static func resolve(
        request: CanvasAgentRequest?, decision: CanvasAgentRequestDecision?, asks: Bool,
        columns: Int
    ) -> CanvasApprovalStripContent? {
        guard let request else { return asks ? .terminal(asksText) : nil }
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
                        .frame(width: 400)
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
            text.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) { buttons }.fixedSize()
        }
        .padding(EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 6))
        .background {
            shape.fill(theme.palette.elevatedBackground)
            shape.fill(palette.attention.opacity(0.16))
        }
        .overlay(shape.strokeBorder(palette.attention.opacity(0.45)).allowsHitTesting(false))
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs approval")
    }

    @ViewBuilder private var text: some View {
        switch content {
        case .answer(let command, let folder, _):
            VStack(alignment: .leading, spacing: 2) {
                // Never cut: what the strip shows is what runs.
                Text(verbatim: command)
                    .font(.rafu(11, design: .monospaced))
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let folder {
                    Text(verbatim: "in \(folder)")
                        .font(.rafu(10.5))
                        .foregroundStyle(theme.palette.textSecondary)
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

    @ViewBuilder private var buttons: some View {
        switch content {
        case .answer(_, _, let actions):
            if let deny = actions.deny {
                Button("Deny") { choose(deny.decision) }
                    .buttonStyle(CanvasApprovalButtonStyle(isMain: false))
                    .help("Deny this request")
            }
            if let allow = actions.primary {
                Button("Allow") { choose(allow.decision) }
                    .buttonStyle(CanvasApprovalButtonStyle(isMain: true))
                    .help("Allow this command one time")
            }
        case .review:
            Button("Review") { isReviewing = true }
                .buttonStyle(CanvasApprovalButtonStyle(isMain: true))
                .help("Show the whole request, then answer it")
                .popover(isPresented: $isReviewing, arrowEdge: .top) { review }
        case .terminal:
            Button("Open terminal", action: openTerminal)
                .buttonStyle(CanvasApprovalButtonStyle(isMain: false))
                .help("Answer this in the terminal")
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

/// The two buttons of the strip: 24 pt high, 12 pt semibold.
private struct CanvasApprovalButtonStyle: ButtonStyle {
    let isMain: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isMain: isMain)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let isMain: Bool
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            let palette = theme.palette
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.rafu(12, weight: .semibold))
                .foregroundStyle(isMain ? palette.onAccent : palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background {
                    shape.fill(palette.elevatedBackground)
                    if isMain {
                        shape.fill(isHovering ? palette.accentHover : palette.accent)
                    } else if isHovering {
                        shape.fill(palette.hover)
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        isFocused
                            ? palette.focusRing : isMain ? .clear : palette.borderStrong,
                        lineWidth: isFocused ? 1.5 : 1)
                )
                .opacity(configuration.isPressed ? 0.8 : 1)
                .contentShape(shape)
                .onHover { isHovering = $0 }
        }
    }
}
