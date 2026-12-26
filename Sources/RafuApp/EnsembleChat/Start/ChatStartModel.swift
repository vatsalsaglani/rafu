import Foundation
import Observation
import RafuCore

/// The state of one start form.
@Observable
@MainActor
final class ChatStartModel {
    var form = ChatStartForm() {
        didSet { if form != oldValue { problem = nil } }
    }
    /// Why the last start did not work.
    private(set) var problem: String?
    /// The node of the last start from this form.
    private(set) var startedCard: CanvasCardID?

    @ObservationIgnored private let loadPrograms: @MainActor () -> [ChatStartProgram]
    @ObservationIgnored private let refreshPrograms: @MainActor () async -> Void

    init(
        programs: @escaping @MainActor () -> [ChatStartProgram] = ChatStartProgram.live,
        refresh: @escaping @MainActor () async -> Void = {
            await AgentAvailabilityStore.shared.refreshIfStale()
        }
    ) {
        loadPrograms = programs
        refreshPrograms = refresh
    }

    var programs: [ChatStartProgram] { loadPrograms() }

    func refresh() async { await refreshPrograms() }

    /// True after a start, until the agent shows in the chat or its node goes.
    func isStarting(on board: CanvasBoardState) -> Bool {
        startedCard.map { id in board.cards.contains { $0.id == id } } ?? false
    }

    /// Lets the user use the form again after a start that did not work.
    func startAgain() { startedCard = nil }

    /// Starts the values of the form. The programs are read again now, so a
    /// program that is no longer ready does not start.
    @discardableResult
    func start(on board: CanvasBoardState, session: WorkspaceSession) -> Bool {
        guard !isStarting(on: board) else { return false }
        do throws(ChatStartForm.Refusal) {
            return start(try form.launch(in: programs), on: board, session: session)
        } catch {
            problem = error.message
            return false
        }
    }

    /// Starts the first program that is ready, with its own defaults.
    func startDefault(on board: CanvasBoardState, session: WorkspaceSession) async -> Bool {
        await refresh()
        guard !Task.isCancelled else { return true }
        let programs = programs
        guard let program = programs.first(where: \.isReady) else {
            problem = "No program is ready to start."
            return false
        }
        var plain = ChatStartForm()
        plain.select(program.cli)
        guard let launch = try? plain.launch(in: programs) else { return false }
        return start(launch, on: board, session: session)
    }

    private func start(
        _ launch: ChatStartLaunch, on board: CanvasBoardState, session: WorkspaceSession
    ) -> Bool {
        problem = nil
        let card = ChatAgentStarter.start(launch, on: board, session: session) { [weak self] in
            self?.problem = ChatAgentStarter.giveUpReason
            self?.startedCard = nil
        }
        guard let card else {
            problem = CanvasAgentProfiles.fullBoardNotice
            return false
        }
        startedCard = card
        return true
    }
}

@MainActor
enum ChatAgentStarter {
    static let giveUpReason =
        "The terminal did not take the command in time. Look at the terminal on the board."

    /// Adds a visible terminal node and starts the agent in it, through the
    /// same entry point as the board. Nil when the board is full.
    static func start(
        _ launch: ChatStartLaunch, on board: CanvasBoardState, session: WorkspaceSession,
        records: ChatStartRecords = .shared, onGiveUp: @escaping @MainActor () -> Void
    ) -> CanvasCardID? {
        guard
            let card = CanvasAgentProfiles.current.addAgentNode(
                launch.entry, board: board, session: session)
        else { return nil }
        records.begin(
            card, on: board.id, cli: launch.entry.cli, instruction: launch.instruction)
        // `addAgentNode` queued the plain start line. Nothing typed it yet: a
        // drain runs in a later turn of the main actor.
        if let plain = board.pendingTerminalLines[card]?.first {
            board.pendingTerminalLines[card] = [
                PendingTerminalLine(
                    text: launch.line, queuedAt: plain.queuedAt,
                    startsAntigravity: plain.startsAntigravity,
                    chatPrompt: launch.instruction.isEmpty
                        ? nil : ChatTypedPrompt(author: .user, text: launch.instruction))
            ]
        }
        // On the board, the card types the queued line. The chat shows no
        // cards, so it must do this itself. Only one drain runs for a node.
        if case .terminal(let groupID)? = board.cards.first(where: { $0.id == card })?.content {
            CanvasTerminalStarter.startDrain(card, groupID, board, session) {
                records.giveUp(card, reason: giveUpReason)
                onGiveUp()
            }
        }
        return card
    }

    /// Part of a start, so it makes no undo step of its own.
    static func setTitle(_ title: String, of card: CanvasCardID, on board: CanvasBoardState) {
        guard CanvasDocument.validTitle(title) else { return }
        board.refreshResources { document in
            guard let index = document.cards.firstIndex(where: { $0.id == card }) else { return }
            document.cards[index].title = title
        }
        board.requestSave?()
    }
}
