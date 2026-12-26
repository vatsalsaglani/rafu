import AppKit
import RafuCore
import SwiftUI

/// The node's "Agent Profile" choices: for each agent a section with Default
/// and each profile, a check mark on the current one, then Manage Profiles….
/// One view for the badge menu, the node's menu and the Ensemble menu.
struct CanvasAgentProfileMenuItems: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let model = CanvasAgentProfiles.current
        let place = CanvasAgentProfilePlace(board: board, card: card.id, session: session)
        ForEach(AgentProfileKind.allCases, id: \.self) { kind in
            Section(kind.displayName) {
                CanvasAgentProfileChoiceItems(
                    kind: kind, profiles: model.profiles(of: kind),
                    current: model.resolution(at: place, kind: kind).profileID
                ) { choice in
                    CanvasAgentProfileSwitch.request(
                        choice, kind: kind, card: card, board: board, session: session)
                }
                if model.assignments.nodeChoice(board: board.id, card: card.id, kind: kind) != nil,
                    model.assignments.boardChoice(board: board.id, kind: kind) != nil
                        || model.assignments.workspaceChoice(
                            workspace: session.canvas.workspace, kind: kind) != nil
                {
                    Button("Follow the Ensemble Default") {
                        CanvasAgentProfileSwitch.request(
                            nil, kind: kind, card: card, board: board, session: session)
                    }
                }
            }
        }
        Divider()
        CanvasAgentProfileManageButton()
    }
}

/// Default and each profile of one kind, with a check mark on `current`.
/// A current id that is not in the list shows as "Profile removed".
struct CanvasAgentProfileChoiceItems: View {
    let kind: AgentProfileKind
    let profiles: [AgentProfile]
    let current: UUID?
    let select: (AgentProfileAssignmentStore.Choice) -> Void

    var body: some View {
        Toggle(isOn: binding(current == nil) { select(.default) }) {
            Text("Default")
        }
        ForEach(profiles) { profile in
            Toggle(isOn: binding(current == profile.id) { select(.profile(profile.id)) }) {
                CanvasAgentProfileMenuLabel(profile: profile)
            }
        }
        if let current, !profiles.contains(where: { $0.id == current }) {
            Toggle(isOn: .constant(true)) {
                Label(CanvasAgentProfileBadge.removedText, systemImage: "exclamationmark.triangle")
            }
            .disabled(true)
        }
    }

    private func binding(_ isOn: Bool, _ action: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: { isOn }, set: { _ in if !isOn { action() } })
    }
}

/// A menu item's label for a profile: its SF Symbol, or its emoji before the
/// name. Never a vendor mark: a menu draws an image in one colour.
struct CanvasAgentProfileMenuLabel: View {
    let profile: AgentProfile
    /// A word after the name, for example "Signed out".
    var detail: String?

    var body: some View {
        let icon = profile.icon ?? AgentProfileIcon.fallback
        let name = detail.map { "\(profile.name) (\($0))" } ?? profile.name
        switch icon.kind {
        case .symbol:
            Label(name, systemImage: AgentProfileSymbolAvailability.resolved(icon.value))
        case .emoji:
            Text("\(icon.value) \(name)")
        }
    }
}

/// Shows the Agents pane, where the profiles are made and removed.
struct CanvasAgentProfileManageButton: View {
    var body: some View {
        Button("Manage Profiles…") {
            AgentsPaneRouter.showAgentsPane()
        }
    }
}

/// Ensemble ▸ Default Agent Profile: the board's or the workspace's default
/// for each agent.
struct CanvasAgentProfileDefaultMenuItems: View {
    enum Scope {
        case board
        case workspace
    }

    let scope: Scope
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let model = CanvasAgentProfiles.current
        ForEach(AgentProfileKind.allCases, id: \.self) { kind in
            Section(kind.displayName) {
                CanvasAgentProfileChoiceItems(
                    kind: kind, profiles: model.profiles(of: kind),
                    current: current(kind, model: model)
                ) { choice in
                    apply(choice, kind: kind, model: model)
                }
                if hasChoice(kind, model: model) {
                    Button(scope == .board ? "Follow the Workspace Default" : "Clear") {
                        apply(nil, kind: kind, model: model)
                    }
                }
            }
        }
    }

    private func current(_ kind: AgentProfileKind, model: CanvasAgentProfiles) -> UUID? {
        switch scope {
        case .board:
            let choice =
                model.assignments.boardChoice(board: board.id, kind: kind)
                ?? model.assignments.workspaceChoice(
                    workspace: session.canvas.workspace, kind: kind)
            return choice?.profileID
        case .workspace:
            return model.assignments.workspaceChoice(
                workspace: session.canvas.workspace, kind: kind)?.profileID
        }
    }

    private func hasChoice(_ kind: AgentProfileKind, model: CanvasAgentProfiles) -> Bool {
        switch scope {
        case .board: model.assignments.boardChoice(board: board.id, kind: kind) != nil
        case .workspace:
            model.assignments.workspaceChoice(workspace: session.canvas.workspace, kind: kind)
                != nil
        }
    }

    private func apply(
        _ choice: AgentProfileAssignmentStore.Choice?, kind: AgentProfileKind,
        model: CanvasAgentProfiles
    ) {
        switch scope {
        case .board:
            model.selectBoardDefault(choice, kind: kind, board: board, session: session)
        case .workspace:
            model.selectWorkspaceDefault(choice, kind: kind, session: session)
        }
    }
}

/// The badge in a terminal node's header. A menu button: it is in the key
/// view loop, and Space or Return opens the same choices as the node menu.
struct CanvasAgentProfileBadgeButton: View {
    @Environment(\.rafuTheme) private var theme
    let badge: CanvasAgentProfileBadge
    let fit: CanvasAgentProfileBadge.Fit
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        Menu {
            CanvasAgentProfileMenuItems(card: card, board: board, session: session)
        } label: {
            HStack(spacing: 3) {
                switch badge.mark {
                case .icon(let icon): AgentProfileIconView(icon, size: 12)
                case .warning:
                    Image(systemName: CanvasAgentProfileBadge.warningSymbol)
                        .font(.rafu(9))
                        .accessibilityHidden(true)
                }
                if fit == .full {
                    Text(badge.text).lineLimit(1)
                }
            }
            .font(.rafu(11, weight: .medium))
            .foregroundStyle(theme.palette.textSecondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(theme.palette.chipBackground))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(badge.help)
        .accessibilityLabel(badge.accessibilityLabel)
        .accessibilityHint("Opens the agent profile choices for this node.")
    }
}

/// The terminal node that the Ensemble menu's Agent Profile items act on.
@MainActor
enum CanvasAgentProfileCommandTarget {
    /// The one selected card, else the focused card, when it is a terminal.
    static func terminal(in board: CanvasBoardState) -> CanvasCard? {
        let card =
            board.selection.count == 1
            ? board.cards.first { board.selection.contains($0.id) } : board.focusedCard
        guard let card, case .terminal = card.content else { return nil }
        return card
    }
}

/// A selection while an agent runs in the node asks first: a conversation
/// belongs to its account folder and cannot move.
nonisolated struct CanvasAgentProfilePendingSwitch: Identifiable, Equatable, Sendable {
    let id = UUID()
    let board: CanvasID
    let card: CanvasCardID
    let kind: AgentProfileKind
    let choice: AgentProfileAssignmentStore.Choice?
    let title: String
    let message: String
}

@MainActor
enum CanvasAgentProfileSwitch {
    /// Applies the choice now, or, when an agent of that kind runs in the
    /// node and the account would change, asks first.
    static func request(
        _ choice: AgentProfileAssignmentStore.Choice?, kind: AgentProfileKind, card: CanvasCard,
        board: CanvasBoardState, session: WorkspaceSession, bridge: CanvasLiveBridge = .shared
    ) {
        let model = CanvasAgentProfiles.current
        let place = CanvasAgentProfilePlace(board: board, card: card.id, session: session)
        let before = model.account(at: place, kind: kind)
        let after = model.account(
            after: choice, at: place, kind: kind)
        guard !before.isSame(as: after),
            model.agentRuns(kind, in: card, session: session, bridge: bridge)
        else {
            model.selectNode(choice, kind: kind, card: card.id, board: board, session: session)
            return
        }
        let running =
            model.profileInUse(at: place, kind: kind).map { id in
                id.flatMap(model.profile(id:)).map { "the profile \($0.name)" }
                    ?? "the default account"
            } ?? model.accountWords(before)
        let pending = CanvasAgentProfilePendingSwitch(
            board: board.id, card: card.id, kind: kind, choice: choice,
            title: switchTitle(after, model: model),
            message:
                "\(kind.displayName) runs in this node with \(running). A conversation cannot move to another account."
        )
        model.pendingSwitch = pending
        // A Rafu popup on the workspace window (the dialog policy allows no
        // system alert). With no window the choice simply waits unanswered.
        var answered = false
        RafuPopupPresenter.presentSheet(size: NSSize(width: 420, height: 200)) { dismiss in
            RafuConfirmPopup(
                symbol: "person.crop.circle", title: pending.title, message: pending.message,
                actions: [
                    .init("At Next Start") {
                        guard !answered else { return }
                        answered = true
                        dismiss()
                        confirm(pending, session: session)
                    }
                ],
                defaultActionID: "At Next Start",
                cancel: {
                    guard !answered else { return }
                    answered = true
                    dismiss()
                    cancel(pending)
                })
        }
    }

    static func switchTitle(_ account: CanvasAgentAccount, model: CanvasAgentProfiles) -> String {
        switch account {
        case .default: "Use the default account in this node?"
        case .profile(let id), .missing(let id):
            "Use the profile \(model.profile(id: id)?.name ?? "that was removed") in this node?"
        }
    }

    /// "At Next Start": the running agent keeps its account; the badge shows
    /// the change that waits.
    static func confirm(_ pending: CanvasAgentProfilePendingSwitch, session: WorkspaceSession) {
        let model = CanvasAgentProfiles.current
        if model.pendingSwitch?.id == pending.id { model.pendingSwitch = nil }
        guard let board = session.canvas.boards[pending.board] else { return }
        model.selectNode(
            pending.choice, kind: pending.kind, card: pending.card, board: board, session: session)
    }

    static func cancel(_ pending: CanvasAgentProfilePendingSwitch) {
        let model = CanvasAgentProfiles.current
        if model.pendingSwitch?.id == pending.id { model.pendingSwitch = nil }
    }
}
