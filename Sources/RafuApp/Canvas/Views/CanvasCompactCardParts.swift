import RafuCore
import SwiftUI

/// Selection, or the keyboard, on a zoomed-out card: a ring outside the card,
/// in screen points, so that the border keeps the state of the agent.
struct CanvasCompactRing: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    /// Card units.
    let radius: CGFloat
    let scale: Double

    var body: some View {
        let unit = 1 / max(scale, 0.05)
        RoundedRectangle(cornerRadius: radius + 3 * unit, style: .continuous)
            .strokeBorder(
                theme.palette.accent, lineWidth: (contrast == .increased ? 2.5 : 1.5) * unit
            )
            .padding(-3 * unit)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The words for the last conversation of a stopped agent.
nonisolated enum CanvasStoppedAgentText {
    static let none = "No conversation yet"

    static func lastActive(_ date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "Last active just now" }
        if minutes < 60 { return "Last active \(minutes) min ago" }
        let hours = minutes / 60
        return hours < 24
            ? "Last active \(hours) h ago" : "Last active \(hours / 24) d ago"
    }
}

/// "Last active 2 h ago" on a stopped agent card. A view of its own: the date
/// comes from the file of the conversation, after a read away from the main
/// thread, and only this line draws again then.
struct CanvasStoppedAgentLine: View {
    let board: CanvasID
    let card: CanvasCard

    var body: some View {
        let resumes = CanvasAgentResumes.current
        let program = program(resumes)
        Group {
            switch program.map({
                resumes.lastActivity(board: board, card: card.id, program: $0)
            }) {
            case .date(let date)?:
                Text(CanvasStoppedAgentText.lastActive(date, now: now))
            case .noConversation?: Text(CanvasStoppedAgentText.none)
            // One line high, so that nothing moves when the date arrives.
            case .unknown?, nil: Text(" ")
            }
        }
        .task(id: program) {
            guard let program else { return }
            await resumes.prepareLastActivity(board: board, card: card.id, program: program)
        }
    }

    /// The same program that the start button names.
    private func program(_ resumes: CanvasAgentResumes) -> ChatProgram? {
        if let cli = card.startedBy?.cli {
            return AgentHookProvider(cli: cli).map(ChatProgram.init)
        }
        return resumes.lastProgram(board: board, card: card.id)
    }

    /// The clock of the store ticks only while an agent runs, so it can be old.
    private var now: Date { max(AgentActivityStore.shared.now, Date()) }
}

/// The start buttons of a stopped agent on a medium-zoom card, at their usual
/// size on the screen. Not drawn when they do not fit in the card.
struct CanvasCompactStartButtons: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    /// The width of the card on the screen.
    let width: Double
    let scale: Double

    var body: some View {
        ViewThatFits(in: .horizontal) {
            CanvasAgentStartButtons(
                card: card, board: board, session: session,
                shellHelp: "Start a shell in this card. Nothing runs until you start it.",
                startShell: startShell
            )
            .fixedSize()
            Color.clear.frame(width: 1, height: 1)
        }
        .frame(
            width: max(1, width - 2 * CanvasCompactFaceMetrics.summaryPadding),
            alignment: .bottomLeading
        )
        .scaleEffect(1 / max(scale, 0.05), anchor: .bottomLeading)
    }

    /// The card shows no terminal at this zoom, so the shell starts in the
    /// background and the view stays where it is.
    private func startShell() {
        guard case .terminal(let groupID) = card.content else { return }
        guard let pane = session.terminal.terminalGroup(groupID)?.panes.first else {
            return session.startTerminalHere(card.id, on: board.id)
        }
        if pane.status == .exited {
            session.restartTerminalPaneInBackground(pane.id)
        } else {
            session.startCanvasTerminalCard(card.id, on: board.id)
        }
    }
}
