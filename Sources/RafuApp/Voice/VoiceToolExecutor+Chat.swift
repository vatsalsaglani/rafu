import Foundation
import RafuCore

/// What the chat tools use of the app. Tests set `override` for one task tree.
struct VoiceChatEffects {
    var services: @MainActor () -> EnsembleChatServices
    var model: @MainActor (CanvasBoardState) -> ChatScreenModel
    /// The sender of the field that shows: the same one as for Return.
    var sender: @MainActor (CanvasBoardState, ChatScreenModel) -> (any ChatMessageSending)?
    var isVisible: @MainActor (ChatScreenModel) -> Bool
    var sleep: @MainActor (Duration) async throws -> Void
    /// Nil when the node has no live terminal.
    var readiness:
        @MainActor (CanvasCardID, CanvasBoardState, WorkspaceSession) ->
            ChatTerminalReadiness.State?

    static let live = VoiceChatEffects(
        services: {
            EnsembleChatServices.shared.installOnce()
            return .shared
        },
        model: { EnsembleChatViewStates.shared.state(for: $0).screen },
        sender: { board, model in
            let services = EnsembleChatServices.shared
            guard EnsembleViewSwitching.mode(for: board.id, in: .ensemble) == .board else {
                return services.sender
            }
            return CanvasMessageFieldSender(
                state: CanvasMessageFieldStates.shared.state(for: board), model: model,
                services: services)
        },
        isVisible: { $0.isFieldVisible },
        sleep: { try await Task.sleep(for: $0) },
        readiness: { card, board, session in
            ChatSendQueue.controller(of: card, on: board, session: session)
                .map { ChatTerminalReadiness.shared.state(of: $0) }
        })

    @TaskLocal static var override: VoiceChatEffects?

    static var current: VoiceChatEffects { override ?? .live }
}

/// The voice session as the message field sees it. `VoiceToolHost` is closed, so
/// the runner asks through this protocol; a host that does not conform (a test
/// double) has no field of its own and can never send.
@MainActor
protocol VoiceComposeHost: AnyObject {
    /// The Ensemble whose field the user talks to.
    func composeTarget() -> VoiceTarget?
    /// Goes up with each turn of the user, also over more than one session.
    var composeTurn: Int { get }
    /// The draft with a send that waits. The session ends the wait when it closes.
    var heldDraft: ChatScreenModel? { get set }
}

/// When a line by voice may go to a terminal and not to the message field.
nonisolated enum VoiceTerminalSendGuard {
    /// The longest answer to a question that Rafu cannot see: "yes".
    static let answerLimit = 3

    /// - Parameters:
    ///   - state: Nil when the node of the agent has no live terminal.
    ///   - text: Nil for a command.
    static func needsField(
        status: AgentCardStatus?, state: ChatTerminalReadiness.State?, text: String?
    ) -> Bool {
        if status == .needsYou(.approval) { return false }
        switch state {
        case .approval: return false
        // A shell is in front: the line is not for the agent.
        case .noAgent: return false
        // At its start a program can ask about the folder, and Rafu cannot see
        // that. Only a short answer passes.
        case .starting, .question: return (text?.count ?? .max) > answerLimit
        case .ready: return true
        case .stopped, nil: return text != nil
        }
    }
}

/// The runner of the chat tools. No reply, summary or message holds a text of
/// the field.
extension VoiceToolExecutor {
    static let useFieldMessage =
        "A message for an agent goes to the message field. Call chat_draft_write. terminal_send is only for the answer to a question that a dialog of the agent asks."
    static let userEditedMessage =
        "The user changed the message in the field. Rafu does not replace it. Ask the user. With mode append, your new message waits above the field."
    static let waitingFullMessage =
        "Three messages wait already. Ask the user to send or remove one."
    static let noAgentMessage =
        "No agent with that name is in this Ensemble. Say so, or start one with terminal_create."
    static let userTextMessage =
        "The field has text that the user typed. Rafu does not remove or send it. The user presses Return to send it."
    static let sendNotHeardMessage =
        "The user did not speak after the message was in the field. Say that it waits, and wait for the user."
    static let sendChangedMessage =
        "The message or its agent changed after you wrote it, so Rafu does not send it by voice. The user presses Return to send it."
    static let fieldHiddenMessage =
        "The message field does not show, so the user cannot read the message. Ask the user to show the Ensemble and its message field (Control-Command-K), then ask again."
    static let nothingToSendMessage = "No message of Rafu is in the field."
    static let sendStoppedMessage =
        "The user stopped the send. The message waits. Do not send it again unless asked."

    /// The guard in code for "messages go through the field": nil when the call
    /// may go on.
    static func messageFieldRefusal(
        _ call: CanvasAgentToolCall, on board: CanvasBoardState, session: WorkspaceSession
    ) -> VoiceToolOutcome? {
        guard call.tool == .terminalSend,
            let card = board.cards.first(where: { $0.id.rawValue.uuidString == call.nodeID })
        else { return nil }
        let effects = VoiceChatEffects.current
        guard
            let agent = effects.services().directory?.agents(on: board, session: session)
                .first(where: { $0.id == card.id }),
            VoiceTerminalSendGuard.needsField(
                status: agent.status, state: effects.readiness(card.id, board, session),
                text: call.text)
        else { return nil }
        return failure("use_message_field", useFieldMessage)
    }

    static func runChatTool(
        _ name: String, arguments: [String: Any], host: any VoiceToolHost
    ) async -> VoiceToolOutcome {
        guard VoiceChatTools.area.declares(name) else {
            return failure("unknown_tool", unknownToolMessage)
        }
        let compose = host as? any VoiceComposeHost
        guard let target = compose?.composeTarget() ?? host.voiceTarget(), let board = target.board
        else { return failure("no_ensemble", noBoardMessage) }
        guard board.agentControlMode != .off else {
            return failure("agent_control_off", VoicePolicy.offMessage)
        }
        if let refused = admitAppAction(host: host) { return refused }
        let field = ChatVoiceField(
            board: board, session: target.session, effects: .current, compose: compose)
        switch name {
        case VoiceChatTools.writeName: return field.write(arguments)
        case VoiceChatTools.clearName: return field.clear()
        default: return await field.send(all: arguments["all"] as? Bool ?? false)
        }
    }
}

/// The message field of one Ensemble, for one call.
@MainActor
private struct ChatVoiceField {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let effects: VoiceChatEffects
    let model: ChatScreenModel
    let compose: (any VoiceComposeHost)?

    init(
        board: CanvasBoardState, session: WorkspaceSession, effects: VoiceChatEffects,
        compose: (any VoiceComposeHost)?
    ) {
        self.board = board
        self.session = session
        self.effects = effects
        self.compose = compose
        model = effects.model(board)
        model.voiceTurn = { [weak compose] in compose?.composeTurn ?? .max }
    }

    private typealias Executor = VoiceToolExecutor

    /// The agents of the board. Not the new agent that the board field offers:
    /// only the user starts that one.
    private var agents: [ChatAgentEntry] {
        model.titled(effects.services().directory?.agents(on: board, session: session) ?? [])
    }

    private var turn: Int { compose?.composeTurn ?? .max }

    private func reply(_ object: [String: VoiceJSON], summary: String) -> VoiceToolOutcome {
        VoiceToolOutcome(output: VoiceJSON.object(object).jsonString(), summary: summary)
    }

    private func name(_ agent: ChatAgentEntry) -> VoiceJSON {
        .string(CanvasAgentText.singleLine(ChatAgentText.shortName(agent), limit: 60))
    }

    // MARK: Write

    func write(_ arguments: [String: Any]) -> VoiceToolOutcome {
        let request: VoiceChatDraftRequest
        do { request = try VoiceChatDraftRequest(arguments: arguments) } catch {
            return Executor.failure(error.code, error.message)
        }
        let agents = agents
        let resolved = request.to.map {
            ChatVoiceTarget.resolve(named: $0, in: agents, board: board)
        }
        let matches = resolved?.matches ?? shownAgent(agents)
        guard !matches.isEmpty else {
            return Executor.failure("no_agent", Executor.noAgentMessage)
        }
        // A guessed name with one candidate only: ask before Rafu writes to
        // that agent. Nothing goes into the field.
        if resolved?.isExact == false, matches.count == 1 {
            return ambiguous(matches, isInField: false, isGuess: true)
        }
        let isVisible = effects.isVisible(model)
        let place = model.write(
            .init(
                text: ChatVoiceDraft.plain(request.text, agents: agents), mode: request.mode,
                position: request.position, card: matches.count == 1 ? matches[0].id : nil,
                choices: matches.count == 1 ? [] : matches.map(\.id), turn: turn,
                isVisible: isVisible))
        if matches.count > 1, place != .full {
            return ambiguous(matches, isInField: place == .field)
        }
        let placed: String
        switch place {
        case .edited: return Executor.failure("user_edited", Executor.userEditedMessage)
        case .full: return Executor.failure("waiting_full", Executor.waitingFullMessage)
        case .field: placed = "field"
        case .held: placed = "waiting"
        case .next: placed = "next"
        }
        var object: [String: VoiceJSON] = [
            "status": "ok", "to": name(matches[0]), "position": .integer(request.position),
            "placed": .string(placed),
        ]
        if !isVisible { object["message"] = .string(Executor.fieldHiddenMessage) }
        return reply(object, summary: "placed: \(placed)")
    }

    /// The agent that the "To" line shows.
    private func shownAgent(_ agents: [ChatAgentEntry]) -> [ChatAgentEntry] {
        if let shown = model.route(in: agents).target { return [shown] }
        return model.openAgent(in: agents).map { [$0] } ?? []
    }

    private func ambiguous(
        _ matches: [ChatAgentEntry], isInField: Bool, isGuess: Bool = false
    ) -> VoiceToolOutcome {
        let candidates = matches.prefix(8).map { agent -> VoiceJSON in
            .object([
                "name": .string(ChatVoiceTarget.spokenName(agent, in: agents)),
                "node_id": .string(agent.id.rawValue.uuidString),
            ])
        }
        let message =
            isGuess
            ? "The heard name is not one of these agents word for word. Ask the user for a yes first, then write the message again with its node_id."
            : "More than one agent has this name. Ask which one, then write the message again with its node_id."
        return VoiceToolOutcome(
            output: VoiceJSON.object([
                "error": "ambiguous", "candidates": .array(candidates), "message": .string(message),
                "placed": .string(isInField ? "field" : "none"),
            ]).jsonString(), summary: "ambiguous")
    }

    // MARK: Clear

    func clear() -> VoiceToolOutcome {
        guard let removed = model.clearVoice() else {
            return Executor.failure("user_text", Executor.userTextMessage)
        }
        return reply(["status": "ok", "removed": .integer(removed)], summary: "removed \(removed)")
    }

    // MARK: Send

    func send(all: Bool) async -> VoiceToolOutcome {
        let turn = turn
        // Only the messages that were in view before the user said "send all".
        let others = model.voice.waiting.filter { $0.kind != .held }
            .prefix { $0.shownAt.map { $0 < turn } ?? false }.count
        var sent: [VoiceJSON] = []
        var waits: String?
        for index in 0...(all ? others : 0) {
            // Rafu moved the next one into the field in this call. It gets its own
            // time to stop, so the user can read all of it.
            if let refused = await sendOne(
                turn: index == 0 ? turn : .max, sent: &sent, waits: &waits)
            {
                guard !sent.isEmpty else { return refused }
                break
            }
            if effects.isVisible(model), model.voice.written?.shownAt == nil {
                model.voice.written?.shownAt = turn
            }
        }
        var fields: [String: VoiceJSON] = [
            "status": waits == nil ? "sent" : "held", "to": sent[0], "sent": .array(sent),
            "left": .integer(model.voice.waiting.count + (model.isVoiceDraft ? 1 : 0)),
        ]
        // The words of the row in the chat.
        if let waits { fields["reason"] = .string(waits) }
        return reply(fields, summary: waits == nil ? "sent" : "held")
    }

    /// Nil when the message is on its way.
    private func sendOne(turn: Int, sent: inout [VoiceJSON], waits: inout String?) async
        -> VoiceToolOutcome?
    {
        if let refused = refusal(turn: turn) { return refused }
        let revision = model.draftRevision
        compose?.heldDraft = model
        let end = await model.holdVoiceSend(sleep: effects.sleep)
        if compose?.heldDraft === model { compose?.heldDraft = nil }
        switch end {
        case .done: break
        case .changed: return Executor.failure("changed", Executor.sendChangedMessage)
        case .stopped, .ended:
            return Executor.failure("cancelled", Executor.sendStoppedMessage)
        case .sentByHand:
            return Executor.failure("already_sent", "The user sent the message.")
        }
        // All of it again: the board and the agents can be others now.
        guard board.agentControlMode != .off else {
            return Executor.failure("agent_control_off", VoicePolicy.offMessage)
        }
        guard compose?.composeTarget()?.board === board, model.draftRevision == revision else {
            return Executor.failure("changed", Executor.sendChangedMessage)
        }
        if let refused = refusal(turn: turn) { return refused }
        let agents = agents
        guard let target = model.route(in: agents).target, model.canSend(in: agents) else {
            return Executor.failure("changed", Executor.sendChangedMessage)
        }
        switch model.send(
            agents: agents, board: board, session: session, sender: effects.sender(board, model))
        {
        case .sent: sent.append(name(target))
        case .held(let message):
            sent.append(name(target))
            waits = ChatDelivery(message.state)?.words(program: target.cli.displayName)
        case .refused(let reason): return Executor.failure("refused", reason)
        case nil: return Executor.failure("nothing_to_send", Executor.nothingToSendMessage)
        }
        return nil
    }

    /// The first two guards: a later turn of the user, and the same text for the
    /// same agent, in a field that shows.
    private func refusal(turn: Int) -> VoiceToolOutcome? {
        switch model.voiceSendGuard(
            turn: turn, isVisible: effects.isVisible(model), agents: agents)
        {
        case .ready: nil
        case .nothing:
            model.isDraftEmpty
                ? Executor.failure("nothing_to_send", Executor.nothingToSendMessage)
                : Executor.failure("user_text", Executor.userTextMessage)
        case .notHeard: Executor.failure("not_heard", Executor.sendNotHeardMessage)
        case .changed: Executor.failure("changed", Executor.sendChangedMessage)
        case .notShown: Executor.failure("not_shown", Executor.fieldHiddenMessage)
        }
    }
}

/// Finds the agents that a spoken name can mean. More than one: the user says
/// which one. Pure.
@MainActor
enum ChatVoiceTarget {
    /// `matches` plus whether the name matched word for word: an id, a
    /// pointing word, an exact title, name, mention or hint string, or (with
    /// one candidate only) a program alias or name, or a prefix that ends at
    /// a word boundary. False only for a prefix cut inside a word ("cla",
    /// "rel") with one candidate, or for more than one candidate: the caller
    /// must ask before it acts.
    struct NameMatch {
        let matches: [ChatAgentEntry]
        let isExact: Bool
    }

    static func resolve(
        named name: String, in agents: [ChatAgentEntry], board: CanvasBoardState
    ) -> NameMatch {
        let key = name.trimmingCharacters(in: CharacterSet(charactersIn: " @")).lowercased()
        guard !key.isEmpty else { return NameMatch(matches: [], isExact: true) }
        if let id = UUID(uuidString: key) {
            return NameMatch(matches: agents.filter { $0.id.rawValue == id }, isExact: true)
        }
        if VoiceTargetResolver.deictic.contains(key) {
            let chosen =
                board.selection.isEmpty
                ? Set([board.focusedCardID].compactMap(\.self))
                : board.selection
            return NameMatch(matches: agents.filter { chosen.contains($0.id) }, isExact: true)
        }
        // Each hint of `hintNames` must find its own agent word for word:
        // the model is told these strings, and can answer with one of them.
        let hints = Dictionary(uniqueKeysWithValues: zip(agents.map(\.id), hintNames(agents)))
        func names(_ agent: ChatAgentEntry) -> [String] {
            [ChatAgentText.shownName(agent), agent.name, agent.mention, hints[agent.id] ?? ""].map {
                $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            }
        }
        let exact = agents.filter { names($0).contains(key) }
        if !exact.isEmpty { return NameMatch(matches: exact, isExact: true) }
        // "Claude" is the program, also when the node has a name of its own.
        let program = VoiceToolExecutor.agentAliases[key] ?? key
        let fuzzy = agents.filter { agent in
            names(agent).contains { $0.hasPrefix(key) }
                || agent.cli.displayName.lowercased() == key || agent.cli.rawValue == program
        }
        guard fuzzy.count == 1 else { return NameMatch(matches: fuzzy, isExact: false) }
        let agent = fuzzy[0]
        let isProgramMatch =
            agent.cli.displayName.lowercased() == key || agent.cli.rawValue == program
        // A prefix that ends where a word ends ("Claude" of "Claude Code", or
        // "Book chapter notes" of "Book chapter notes for May") is as good
        // as the whole name, with one candidate. A prefix cut inside a word
        // ("cla", "rel") is a guess: the caller must ask.
        let isWordBoundary = names(agent).contains { candidate in
            guard candidate.hasPrefix(key) else { return false }
            let rest = candidate.dropFirst(key.count)
            return rest.isEmpty || rest.first == " "
        }
        return NameMatch(matches: fuzzy, isExact: isProgramMatch || isWordBoundary)
    }

    /// A name that only this agent has: "Claude Code 2".
    static func spokenName(_ agent: ChatAgentEntry, in agents: [ChatAgentEntry]) -> String {
        let name = CanvasAgentText.singleLine(ChatAgentText.shortName(agent), limit: 60)
        let isShared = agents.contains {
            $0.id != agent.id && ChatAgentText.shortName($0) == ChatAgentText.shortName(agent)
        }
        guard isShared, let number = ChatAgentText.programNumbers(agents)[agent.id] else {
            return name
        }
        return "\(name) \(number)"
    }

    /// The hint list for speech recognition: the visible title of each
    /// agent, with its card or program name in brackets when that differs
    /// from the title ("Release notes (Claude Code 2)"), or that name alone
    /// when it is the title ("Codex", "Claude Code 1"). A number goes inside
    /// the brackets, or beside the plain name, when two agents share a
    /// title. Pure.
    static func hintNames(_ agents: [ChatAgentEntry]) -> [String] {
        let numbers = ChatAgentText.programNumbers(agents)
        return agents.map { agent in
            let shown = ChatAgentText.shownName(agent)
            let isShared = agents.contains {
                $0.id != agent.id && ChatAgentText.shownName($0) == shown
            }
            let number = isShared ? numbers[agent.id] : nil
            if agent.name == shown {
                return number.map { "\(shown) \($0)" } ?? shown
            }
            let card = number.map { "\(agent.name) \($0)" } ?? agent.name
            return "\(shown) (\(card))"
        }
    }
}
