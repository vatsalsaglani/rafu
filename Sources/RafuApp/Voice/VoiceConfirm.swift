import AppKit
import RafuCore
import SwiftUI

/// The user's answer to a voice Confirm card.
enum VoiceConfirmAnswer: Equatable {
    /// "Allow Once", the card's default button, or `voice_confirm`.
    case allowOnce
    /// "Allow for This Session", or `voice_confirm` with `always`. Kept in
    /// memory until the session closes; never offered for a removal.
    case allowForSession
    /// Cancel, Escape, `voice_cancel`, or the session closed.
    case cancel
    /// Nobody answered within `VoiceConfirmGate.timeout`.
    case timedOut
    /// Another card was already waiting.
    case busy
    /// No workspace window could hold the card; nothing runs.
    case noWindow
}

/// How a spoken `voice_confirm` / `voice_cancel` landed.
enum VoiceConfirmResolution: Equatable {
    case resolved
    case nothingPending
    /// A confirmation from the same backend turn that asked: the user has
    /// not spoken since the card appeared.
    case notHeard
}

/// What one Confirm card shows. Built from the parsed call, so it carries
/// the bounded approval summary and never a note body or a message text
/// beyond 240 characters. An app action (no board) builds it with
/// `init(appTool:...)`; `tool`, `boardID` and `ensemble` are then empty.
struct VoiceConfirmRequest: Equatable {
    /// The board tool; `nil` for an app action. `toolName` is always there.
    let tool: CanvasAgentTool?
    let toolName: String
    let boardID: CanvasID?
    let ensemble: String
    let title: String
    let summary: [String]
    /// `agent_configure` with strategy resume: the agent quits and resumes.
    let restartsAgent: Bool
    /// The call gives Codex full access: no session grant ever covers it.
    let grantsFullAccess: Bool
    /// The call starts an agent on another account than the caller's. The
    /// card names the profile, and no session grant ever covers it.
    let crossesAccounts: Bool
    /// The call opens an address outside this Mac. The card shows it whole, and
    /// the user answers for each one.
    let opensOutsideAddress: Bool
    /// An app action only: the stored answer of its package.
    private let appDestructive: Bool
    private let appOffersSessionGrant: Bool
    /// An app action only: the button text, when it is not "Allow Once".
    private let appActionTitle: String?
    /// The user must read the whole card before answering. The inline card
    /// and the menu then give no one-click approval, and Return does not
    /// approve: Cancel is the default button.
    let requiresFullCard: Bool

    static let appTitleLimit = 120
    static let appSummaryLines = 8
    static let appSummaryLimit = 240

    /// Removals and agent restarts are destructive (ADR 0033): Return never
    /// runs them, and they never get a session grant.
    var isDestructive: Bool {
        guard let tool else { return appDestructive }
        return tool == .nodeRemove || tool == .edgeRemove || tool == .agentsStop || restartsAgent
    }
    /// A board request: as before. An app action: only when its package asked
    /// for it and the action is not destructive. The default is no grant.
    var offersSessionGrant: Bool {
        tool == nil
            ? appOffersSessionGrant && !appDestructive
            : !isDestructive && !grantsFullAccess && !asksEachTime
    }
    /// No session grant covers it.
    var asksEachTime: Bool { crossesAccounts || opensOutsideAddress }
    var actionTitle: String {
        if let appActionTitle { return appActionTitle }
        if restartsAgent { return "Restart" }
        if tool == .agentsStop { return "Stop" }
        return isDestructive ? "Remove" : "Allow Once"
    }
    /// The button that Return runs, or `nil` when Cancel is the default. A
    /// destructive action and a card that needs a full read have no default
    /// action.
    var defaultActionID: String? {
        isDestructive || requiresFullCard ? nil : actionTitle
    }
    /// A one-click approval (the inline ✓, the menu item) is allowed only for
    /// a card the user does not have to read whole.
    var allowsQuickApproval: Bool { !requiresFullCard }

    var message: String {
        guard tool != nil else {
            return (["Rafu (voice) wants to do this."] + summary).joined(separator: "\n")
        }
        let lines = ["Rafu (voice) wants to do this on \(ensemble)."] + summary
        return lines.joined(separator: "\n")
    }

    init(call: CanvasAgentToolCall, board: CanvasBoardState) {
        tool = call.tool
        toolName = call.tool.rawValue
        boardID = board.id
        ensemble = CanvasAgentText.singleLine(board.title, limit: 80)
        grantsFullAccess = call.grantsFullAccess
        crossesAccounts = call.profileLines != nil
        opensOutsideAddress = call.outsideAddress != nil
        appDestructive = false
        appOffersSessionGrant = false
        appActionTitle = nil
        // The short card shows one line, and the user must read the address.
        requiresFullCard = call.outsideAddress != nil
        restartsAgent =
            call.tool == .agentConfigure
            && call.strategy == CanvasAgentConfigureStrategy.resume.rawValue
        if restartsAgent {
            let agent =
                call.agent.flatMap(CanvasAgentConfigureAgent.init(agent:))?.displayName
                ?? "the agent"
            let node = call.title.map { " in “\(CanvasAgentText.singleLine($0, limit: 40))”" } ?? ""
            title = "Restart \(agent)\(node) with the same conversation?"
        } else {
            title = "\(call.actionTitle)?"
        }
        summary = Array(call.approvalSummary.prefix(8))
    }

    /// An app action with no board, for example "start recording". The text is
    /// bounded: a one-line title of at most 120 characters, at most 8 summary
    /// lines of at most 240 characters. It never restarts an agent and never
    /// grants full access. It offers a session grant only when asked and not
    /// destructive; the default is to ask each time. `actionTitle` replaces
    /// the button text. `requiresFullCard` makes Cancel the default button and
    /// removes the one-click approvals.
    init(
        appTool name: String, title: String, summary: [String], isDestructive: Bool = false,
        offersSessionGrant: Bool = false, actionTitle: String? = nil,
        requiresFullCard: Bool = false
    ) {
        tool = nil
        toolName = name
        boardID = nil
        ensemble = ""
        self.title = CanvasAgentText.singleLine(title, limit: Self.appTitleLimit)
        self.summary = summary.prefix(Self.appSummaryLines).map {
            CanvasAgentText.singleLine($0, limit: Self.appSummaryLimit)
        }
        restartsAgent = false
        grantsFullAccess = false
        crossesAccounts = false
        opensOutsideAddress = false
        appDestructive = isDestructive
        appOffersSessionGrant = offersSessionGrant
        appActionTitle = actionTitle
        self.requiresFullCard = requiresFullCard
    }

    /// A grant key: one tool on one Ensemble. A restart has its own key, so a
    /// session grant for an in-place change never covers it. An app action
    /// has no Ensemble: its key is `app|<tool name>`.
    var grantKey: String {
        guard tool != nil, let boardID else { return "app|\(toolName)" }
        return
            "\(toolName)\(restartsAgent ? "+restart" : "")\(grantsFullAccess ? "+full" : "")\(crossesAccounts ? "+account" : "")\(opensOutsideAddress ? "+address" : "")|\(boardID.rawValue.uuidString)"
    }
}

/// Shows a card and reports one answer. Returns a closure that removes the
/// card, or nil when no window could hold it; the call is then refused at
/// once (`noWindow`) instead of waiting unseen.
typealias VoiceConfirmPresenter =
    @MainActor (
        _ request: VoiceConfirmRequest, _ answer: @escaping @MainActor (VoiceConfirmAnswer) -> Void
    )
    -> (@MainActor () -> Void)?

/// At most one waiting Confirm card per voice session. A click, Escape, a
/// spoken `voice_confirm` / `voice_cancel`, the timeout, or the session
/// closing resolves the same continuation, once.
@MainActor
final class VoiceConfirmGate {
    static let timeout: Duration = .seconds(60)

    private var waiter: CheckedContinuation<VoiceConfirmAnswer, Never>?
    private var pending: VoiceConfirmRequest?
    private var dismiss: (@MainActor () -> Void)?
    private var timer: Task<Void, Never>?

    var isPending: Bool { waiter != nil }

    func ask(
        _ request: VoiceConfirmRequest, timeout: Duration = VoiceConfirmGate.timeout,
        present: VoiceConfirmPresenter
    ) async -> VoiceConfirmAnswer {
        guard waiter == nil else { return .busy }
        return await withCheckedContinuation { continuation in
            waiter = continuation
            pending = request
            let dismissal = present(request) { [weak self] answer in self?.resolve(answer) }
            // A presenter that answered at once already resumed the waiter.
            guard waiter != nil else {
                dismissal?()
                return
            }
            guard let dismissal else {
                resolve(.noWindow)
                return
            }
            dismiss = dismissal
            timer = Task { [weak self] in
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                self?.resolve(.timedOut)
            }
        }
    }

    /// Resolves the waiting card. Returns false when nothing waits. A
    /// session grant asked for a removal counts as once.
    @discardableResult
    func resolve(_ answer: VoiceConfirmAnswer) -> Bool {
        guard let waiter else { return false }
        var answer = answer
        if answer == .allowForSession, pending?.offersSessionGrant != true { answer = .allowOnce }
        self.waiter = nil
        pending = nil
        timer?.cancel()
        timer = nil
        let dismiss = dismiss
        self.dismiss = nil
        dismiss?()
        waiter.resume(returning: answer)
        return true
    }
}

/// The live presenter: a Rafu popup sheet on the workspace window
/// (`RafuPopupPresenter`, ADR 0033).
@MainActor
enum VoiceConfirmCard {
    static func present(
        _ request: VoiceConfirmRequest, answer: @escaping @MainActor (VoiceConfirmAnswer) -> Void
    ) -> (@MainActor () -> Void)? {
        guard RafuPopupPresenter.parentWindow() != nil else { return nil }
        let handle = VoiceSheetHandle()
        // A request card must show the whole request (up to 14 wrapped
        // lines), so it gets a taller sheet than the short app-action card.
        let height: CGFloat = request.requiresFullCard ? 460 : 240
        RafuPopupPresenter.presentSheet(size: NSSize(width: 420, height: height)) { dismiss in
            handle.dismiss = dismiss
            return RafuConfirmPopup(
                symbol: request.restartsAgent
                    ? "arrow.clockwise"
                    : (request.tool == .agentsStop
                        ? "stop.circle" : (request.isDestructive ? "trash" : "waveform")),
                title: request.title, message: request.message,
                actions: actions(for: request, answer: answer),
                defaultActionID: request.defaultActionID
            ) {
                answer(.cancel)
            }
        }
        return { handle.close() }
    }

    static func actions(
        for request: VoiceConfirmRequest,
        answer: @escaping @MainActor (VoiceConfirmAnswer) -> Void
    ) -> [RafuConfirmPopup.Action] {
        var actions: [RafuConfirmPopup.Action] = []
        if request.offersSessionGrant {
            actions.append(.init("Allow for This Session") { answer(.allowForSession) })
        }
        actions.append(
            .init(request.actionTitle, isDestructive: request.isDestructive) {
                answer(.allowOnce)
            })
        return actions
    }
}

/// Holds the sheet's dismiss closure, so a spoken answer or the timeout can
/// close the card the user did not click.
@MainActor
private final class VoiceSheetHandle {
    var dismiss: (() -> Void)?

    func close() {
        let dismiss = dismiss
        self.dismiss = nil
        dismiss?()
    }
}
