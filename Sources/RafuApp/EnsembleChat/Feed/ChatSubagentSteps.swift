import Foundation
import Observation
import RafuCore

/// One subagent in one conversation.
nonisolated struct ChatSubagentKey: Hashable, Sendable {
    let sessionID: String
    let callID: String
}

/// What the file of a subagent says, for its row.
nonisolated struct ChatSubagentActivity: Equatable, Sendable {
    /// The newest steps, the oldest first.
    var steps: [ChatStep] = []
    /// How many steps came before `steps`.
    var earlierCount = 0
    /// The last reply. Only for a program that records no result in the session
    /// of the agent.
    var reply: ChatStepResult?

    var lastStep: ChatStep? { steps.last }
}

/// Collects the steps of one subagent, with a hard limit for the memory.
nonisolated struct ChatSubagentStepBuilder: Sendable {
    static let stepLimit = 40
    static let textBytes = 2 << 10

    private static let home = NSHomeDirectory() + "/"

    /// Grok Build has the result only as the last reply of the subagent.
    let keepsReply: Bool
    private(set) var activity = ChatSubagentActivity()
    /// The subagent says that it is done.
    private(set) var hasEnded = false

    init(program: ChatProgram) { keepsReply = program == .grokBuild }

    mutating func add(_ update: ChatSourceUpdate) {
        switch update {
        case .appended(let events): for event in events { add(event.kind) }
        case .reset:
            activity = ChatSubagentActivity()
            hasEnded = false
        // A file that cannot be read gives no steps, and no notice.
        case .sessionChanged, .problem: break
        }
    }

    private mutating func add(_ kind: ChatEvent.Kind) {
        switch kind {
        case .step(let step): add(Self.shortened(step))
        case .subagent(let subagent):
            if subagent.isOwnReport { hasEnded = true } else { add(Self.step(of: subagent)) }
        case .agentReply(let text) where keepsReply:
            activity.reply = Self.shortened(ChatStepResult(text: text), bytes: 16 << 10)
        default: break
        }
    }

    private mutating func add(_ step: ChatStep) {
        if let callID = step.callID {
            if let index = activity.steps.lastIndex(where: { $0.callID == callID }) {
                let result = step.result ?? activity.steps[index].result
                activity.steps[index] = step.with(result: result)
                return
            }
            // The result of a step that is no longer in the list.
            if step.result != nil, step.subagentLabel == nil, activity.earlierCount > 0 { return }
        }
        activity.steps.append(step)
        let excess = activity.steps.count - Self.stepLimit
        guard excess > 0 else { return }
        activity.steps.removeFirst(excess)
        activity.earlierCount += excess
    }

    /// A subagent of the subagent is one step. Its own steps do not show.
    private static func step(of subagent: ChatSubagent) -> ChatStep {
        ChatStep(
            callID: subagent.callID, toolName: "Subagent", summary: subagent.state.word,
            result: subagent.result.map { shortened($0, bytes: textBytes) },
            isError: subagent.state == .failed, subagentLabel: subagent.name)
    }

    private static func shortened(_ step: ChatStep) -> ChatStep {
        ChatStep(
            callID: step.callID, toolName: ChatToolName.shown(step.toolName),
            summary: step.summary.replacing(home, with: "~/"),
            detail: step.detail.map { shortened(ChatStepResult(text: $0), bytes: textBytes).text },
            result: step.result.map { shortened($0, bytes: textBytes) }, isError: step.isError,
            subagentLabel: step.subagentLabel)
    }

    private static func shortened(_ result: ChatStepResult, bytes: Int) -> ChatStepResult {
        guard result.text.utf8.count > bytes else { return result }
        // A cut inside a character gives one replacement character.
        let text = String(decoding: result.text.utf8.prefix(bytes), as: UTF8.self)
        return ChatStepResult(text: text, isTruncated: true)
    }
}

/// Reads the files of the subagents that the user looks at: the open rows, and
/// the few that work in the open conversation. Nothing else is read, and no file
/// stays open for a subagent that ended.
@Observable
@MainActor
final class ChatSubagentSteps {
    typealias Source = @Sendable (ChatSubagentRequest) async -> (any ChatSource)?

    private struct Feed {
        let id: UUID
        let request: ChatSubagentRequest
        let task: Task<Void, Never>
    }

    /// How often it looks for a file that is not there yet.
    nonisolated static let attemptLimit = 10

    private(set) var activities: [ChatSubagentKey: ChatSubagentActivity] = [:]

    /// The file says that the subagent is done.
    @ObservationIgnored var onEnd: (@MainActor (ChatSubagentKey) -> Void)?
    @ObservationIgnored private var feeds: [ChatSubagentKey: Feed] = [:]
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let retryDelay: @Sendable (Int) -> Duration

    init(source: @escaping Source, retryDelay: @escaping @Sendable (Int) -> Duration) {
        self.source = source
        self.retryDelay = retryDelay
    }

    var feedCount: Int { feeds.count }

    /// Takes the full list each time. What is not in it stops.
    func update(_ wanted: [ChatSubagentKey: ChatSubagentRequest]) {
        for (key, feed) in feeds where wanted[key] == nil {
            feed.task.cancel()
            feeds[key] = nil
            activities[key] = nil
        }
        for (key, request) in wanted {
            if let feed = feeds[key] {
                guard
                    feed.request.follows != request.follows
                        || feed.request.subagent.agentID != request.subagent.agentID
                else { continue }
                feed.task.cancel()
            }
            start(key, request)
        }
    }

    func stop() { update([:]) }

    private func start(_ key: ChatSubagentKey, _ request: ChatSubagentRequest) {
        let id = UUID()
        // The last lines can come after the end was reported, so an ended one is
        // read again. The steps it has stay until then.
        let isSecondRead = activities[key] != nil
        let publish: @MainActor @Sendable (ChatSubagentStepBuilder) -> Void = { [weak self] in
            self?.receive($0, for: key, feed: id)
        }
        let task = Task { [source, retryDelay] in
            var attempt = 0
            while !Task.isCancelled {
                if let source = await source(request) {
                    await Self.read(
                        source, program: request.parent.program, onlyAtEnd: isSecondRead,
                        publish: publish)
                    return
                }
                guard request.follows, attempt < Self.attemptLimit else { return }
                try? await Task.sleep(for: retryDelay(attempt))
                attempt += 1
            }
        }
        feeds[key] = Feed(id: id, request: request, task: task)
    }

    @concurrent
    private nonisolated static func read(
        _ source: any ChatSource, program: ChatProgram, onlyAtEnd: Bool,
        publish: @MainActor @Sendable (ChatSubagentStepBuilder) -> Void
    ) async {
        var builder = ChatSubagentStepBuilder(program: program)
        for await update in source.updates() {
            guard !Task.isCancelled else { return }
            builder.add(update)
            // The steps stay until the new file is read.
            if !onlyAtEnd, update != .reset { await publish(builder) }
        }
        if onlyAtEnd, !Task.isCancelled { await publish(builder) }
    }

    private func receive(_ builder: ChatSubagentStepBuilder, for key: ChatSubagentKey, feed: UUID) {
        guard feeds[key]?.id == feed else { return }
        if activities[key] != builder.activity { activities[key] = builder.activity }
        if builder.hasEnded { onEnd?(key) }
    }
}

nonisolated extension ChatStep {
    fileprivate func with(result: ChatStepResult?) -> ChatStep {
        ChatStep(
            callID: callID, toolName: toolName, summary: summary, detail: detail, result: result,
            isError: isError, subagentLabel: subagentLabel)
    }
}
