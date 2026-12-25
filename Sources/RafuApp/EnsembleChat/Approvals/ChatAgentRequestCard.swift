import RafuCore
import SwiftUI

/// The request of the open agent, drawn by the same view as the Up next row,
/// so the chat has the same answers and the same limits. The answer goes to
/// the request key that this card shows; the store refuses a key that closed.
struct ChatAgentRequestCard: View {
    let controllerID: UUID
    let request: CanvasAgentRequest
    let board: CanvasBoardState
    let session: WorkspaceSession
    let openTerminal: () -> Void
    let report: (String) -> Void
    let allowsClick: () -> Bool

    @Environment(\.rafuTheme) private var theme

    /// The request views were made for the black notch: they draw light text
    /// in each theme. So in a light theme this card is dark.
    private var surface: RafuTheme { theme.isDark ? theme : RafuThemeCatalog.indigo }

    /// Why the last Deliver typed nothing. For Grok Build it can come some
    /// seconds after the click.
    private var deliverProblem: String? {
        guard AntigravityMessageNudge.isMessageNotice(request) else { return nil }
        return AntigravityMessageNudge.shared.deliverProblemText(for: controllerID)
    }

    var body: some View {
        ChatApprovalScroll {
            if let row = ChatAgentRequestRow.make(controllerID, board: board, session: session) {
                CompanionRequestView(
                    row: row, request: request, openTerminal: openTerminal,
                    // This card shows the reason of a Deliver itself.
                    report: { if deliverProblem == nil { report($0) } }, allowsClick: allowsClick)
                if let deliverProblem {
                    ChatDeliverProblemLine(text: deliverProblem)
                }
            } else {
                HStack(spacing: RafuMetrics.space2) {
                    Text("This agent waits for an answer in its terminal.")
                    Button("Open terminal", action: openTerminal)
                }
                .font(.system(size: 12))
                .padding(RafuMetrics.space2)
            }
        }
        .padding(RafuMetrics.space1)
        .foregroundStyle(surface.palette.textPrimary)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .fill(surface.palette.elevatedBackground)
        )
        .environment(\.colorScheme, .dark)
        .rafuTheme(surface)
        .chatApprovalBorder()
    }
}

/// The reason below the "Deliver" and "Open terminal" buttons of the request.
struct ChatDeliverProblemLine: View {
    let text: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label {
            Text("Not delivered. \(text)").fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(theme.palette.warning)
        }
        .font(.system(size: 12))
        .foregroundStyle(theme.palette.textPrimary)
        .padding(.horizontal, RafuMetrics.space2)
        .padding(.bottom, RafuMetrics.space2)
    }
}

@MainActor
enum ChatAgentRequestRow {
    /// Nil when Rafu does not know the program of the terminal.
    static func make(_ controllerID: UUID, board: CanvasBoardState, session: WorkspaceSession)
        -> NotchAgentRow?
    {
        guard
            let place = ChatApprovalPlace.find(controllerID, board: board, session: session),
            let controller = session.terminal.terminalController(for: place.paneID)
        else { return nil }
        return NotchAgentRow.rows(from: [
            NotchCompanionModel.terminalInput(
                for: controller, boardID: board.id.rawValue, cardID: place.card.id.rawValue,
                cardTitle: place.card.title)
        ]).first
    }
}

/// Shows its content at full height up to a limit, then scrolls, so that the
/// composer stays on the screen. It never cuts a request.
struct ChatApprovalScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat = 0

    private static var maximumHeight: CGFloat { 340 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    contentHeight = $0
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(contentHeight, Self.maximumHeight))
    }
}

extension View {
    /// The line around a card that waits for the user.
    func chatApprovalBorder() -> some View { modifier(ChatApprovalBorder()) }
}

private struct ChatApprovalBorder: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .strokeBorder(
                    style.line(style.mark(.warning), theme.palette.accent),
                    lineWidth: style.lineWidth
                )
                .allowsHitTesting(false)
        )
    }
}
