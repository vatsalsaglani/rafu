import Foundation
import RafuCore

/// The agents that the message field can write to.
@MainActor
struct CanvasMessageFieldAgents {
    /// The agents on the board.
    let onBoard: [ChatAgentEntry]
    /// `onBoard`, and the agent that the next message starts when the user
    /// chose one or the board has none.
    let all: [ChatAgentEntry]
    /// The agent that gets the message when the text names no other one.
    let open: ChatAgentEntry?

    init(
        onBoard: [ChatAgentEntry], state: CanvasMessageFieldState, model: ChatScreenModel,
        standardProgram: @autoclosure () -> ConductorCLIID
    ) {
        self.onBoard = onBoard
        let isNewChosen = state.newProgram != nil && model.openCardID == state.newCard
        if onBoard.isEmpty || isNewChosen {
            all =
                onBoard + [
                    Self.newAgent(state.newProgram ?? standardProgram(), id: state.newCard)
                ]
        } else {
            all = onBoard
        }
        open = model.openAgent(in: all)
    }

    /// It looks like a stopped agent to the composer, so the model menu keeps
    /// the choice for the start.
    static func newAgent(_ cli: ConductorCLIID, id: CanvasCardID) -> ChatAgentEntry {
        ChatAgentEntry(
            cardID: id, controllerID: nil, name: "New \(cli.displayName)",
            mention: "new-\(cli.rawValue)", cli: cli,
            program: AgentHookProvider(cli: cli).map(ChatProgram.init), status: nil,
            startedBy: .user, runState: .stopped, startedProgram: cli, isAgentSeen: false,
            isNew: true)
    }

    /// The sample agents of the live preview.
    static func samples(on board: CanvasBoardState, _ standIns: CanvasCardStandIns)
        -> [ChatAgentEntry]
    {
        board.cards.compactMap { card in
            guard let standIn = standIns[card.id], let cli = standIn.cli else { return nil }
            return ChatAgentEntry(
                cardID: card.id, controllerID: nil, name: card.title,
                mention: CanvasBridgePeer.mention(for: card.title), cli: cli,
                program: AgentHookProvider(cli: cli).map(ChatProgram.init),
                status: standIn.status, startedBy: .user,
                runState: standIn.status == .stopped ? .stopped : .running,
                startedProgram: cli, isAgentSeen: true)
        }
    }

    /// The first program that can start now.
    static func standardProgram() -> ConductorCLIID {
        ChatStartProgram.live().first(where: \.isReady)?.cli ?? .claudeCode
    }
}

/// Sends for the message field. It has no way of its own to a terminal: each
/// message goes through the sender of the chat. It only gives a new agent its
/// card first, and moves the board to the agent that got the message.
@MainActor
struct CanvasMessageFieldSender: ChatMessageSending {
    enum Start: Equatable {
        case started(CanvasCardID)
        case refused(String)
    }

    let state: CanvasMessageFieldState
    let model: ChatScreenModel
    let services: EnsembleChatServices
    var settings: ChatAgentSettingsStore = .shared
    var start:
        @MainActor (
            ConductorCLIID, CanvasAgentConfigureRequest?, CanvasBoardState, WorkspaceSession
        )
            -> Start = { CanvasMessageFieldSender.startAgent($0, request: $1, on: $2, session: $3) }

    func send(
        _ text: String, attachments: [ChatAttachmentRef], quotes: [ChatQuote],
        frame: CanvasCardID?, to card: CanvasCardID, on board: CanvasBoardState,
        session: WorkspaceSession
    ) -> ChatSendResult {
        guard let sender = services.sender else {
            return .refused("Rafu cannot send messages at this time.")
        }
        guard card == state.newCard else {
            let result = sender.send(
                text, attachments: attachments, quotes: quotes, frame: frame, to: card,
                on: board, session: session)
            if !result.isRefused {
                state.address(card)
                board.showAboveMessageField(card)
            }
            return result
        }

        // A message that the sender would refuse must not start an agent.
        guard attachments.count <= ChatAttachmentLimits.countPerMessage else {
            return .refused(ChatMessageSender.countReason)
        }
        let names = services.directory?.agents(on: board, session: session).map(\.mention) ?? []
        let words = ChatMessageSender.typedLine(
            text, quotes: quotes, frame: frame, target: "", agents: Set(names))
        let program = state.newProgram ?? CanvasMessageFieldAgents.standardProgram()
        if let reason = ChatMessageSender.refusal(
            for: words, attachments: attachments, quoteCount: quotes.count, cli: program)
        {
            return .refused(reason)
        }
        let started: CanvasCardID
        switch start(program, settings.nextStart(for: card, cli: program), board, session) {
        case .refused(let reason): return .refused(reason)
        case .started(let id): started = id
        }
        settings.clearNextStart(for: card)
        let result = sender.send(
            text, attachments: attachments, quotes: quotes, frame: frame, to: started,
            on: board, session: session)
        // The composer knows the new agent by its first id only.
        switch result {
        case .sent(let message), .held(let message):
            services.conversations?.conversation(board: board.id, card: started)
                .addPending(message)
        case .refused(let reason): board.showNotice(reason)
        }
        state.didStart()
        model.open(started)
        state.address(started)
        board.showAboveMessageField(started)
        // The start gave the keyboard to the new terminal. The user writes here.
        board.contentIsActive = false
        board.focusedCardID = nil
        state.requestKeys()
        return result
    }

    /// Adds a visible terminal card and starts the program in it, as the start
    /// form of the chat does.
    private static func startAgent(
        _ cli: ConductorCLIID, request: CanvasAgentConfigureRequest?, on board: CanvasBoardState,
        session: WorkspaceSession
    ) -> Start {
        var form = ChatStartForm()
        form.select(cli)
        let request = ChatAgentSettingsActions.startable(request ?? .init(), for: cli)
        form.model = request.model
        form.effort = request.effort
        form.speed = request.speed
        let launch: ChatStartLaunch
        do throws(ChatStartForm.Refusal) {
            launch = try form.launch(in: ChatStartProgram.live())
        } catch {
            return .refused(error.message)
        }
        guard
            let card = ChatAgentStarter.start(
                launch, on: board, session: session,
                onGiveUp: { [weak board] in board?.showNotice(ChatAgentStarter.giveUpReason) })
        else { return .refused(CanvasAgentProfiles.fullBoardNotice) }
        holdStart(card, on: board, session: session)
        return .started(card)
    }

    /// Until the shell runs, the message waits and does not count as failed, and
    /// no second start happens. It ends when the start line had its time.
    private static func holdStart(
        _ card: CanvasCardID, on board: CanvasBoardState, session: WorkspaceSession
    ) {
        let records = ChatStartRecords.shared
        records.setStarting(card, true)
        Task(name: "Wait for the terminal of a new agent") {
            defer { records.setStarting(card, false) }
            for _ in 0..<CanvasTerminalStarter.drainSteps {
                guard board.cards.contains(where: { $0.id == card }),
                    ChatSendQueue.controller(of: card, on: board, session: session)?
                        .hasLiveProcess != true
                else { return }
                try? await Task.sleep(for: CanvasTerminalStarter.step)
            }
        }
    }
}

nonisolated extension ChatSendResult {
    fileprivate var isRefused: Bool {
        if case .refused = self { true } else { false }
    }
}
