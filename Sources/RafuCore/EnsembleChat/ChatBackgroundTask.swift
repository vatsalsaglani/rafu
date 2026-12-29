import Foundation

/// A shell command that an agent runs in the background, or a monitor.
///
/// A source appends one `backgroundTask` event for each report, all with the
/// same `callID` as the step that started it. The newest report counts.
public struct ChatBackgroundTask: Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case command
        /// A command that gives an event for each line it writes.
        case monitor
    }

    public typealias State = ChatSubagent.State

    /// The most events that a monitor keeps.
    public static let eventLimit = 12

    /// The id of the call that started it.
    public var callID: String
    /// The id that the program gave it.
    public var taskID: String
    public var kind: Kind
    /// What it is for, in one line.
    public var name: String
    public var command: String?
    public var state: State
    /// Nil when the program does not record it.
    public var exitCode: Int?
    /// Nil while it runs, and when the start is not known.
    public var durationMs: Int?
    /// Nil for a command, and for a monitor with no limit.
    public var timeLimitMs: Int?
    /// No program records the end of a monitor at its limit, so this is the
    /// clock of Rafu.
    public var endedAtLimit: Bool
    /// False when Rafu knows it only from a later line.
    public var isStartKnown: Bool
    /// The newest events of a monitor, the oldest first.
    public var events: [String]
    public var eventCount: Int
    /// The file with its output. Checked: see `ChatTaskOutputFile`.
    public var output: URL?
    /// The session ended before its end was recorded.
    public var isCutOff: Bool

    public init(
        callID: String, taskID: String, kind: Kind, name: String, command: String? = nil,
        state: State = .working, exitCode: Int? = nil, durationMs: Int? = nil,
        timeLimitMs: Int? = nil, endedAtLimit: Bool = false, isStartKnown: Bool = true,
        events: [String] = [], eventCount: Int = 0, output: URL? = nil, isCutOff: Bool = false
    ) {
        self.callID = callID
        self.taskID = taskID
        self.kind = kind
        self.name = name
        self.command = command
        self.state = state
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.timeLimitMs = timeLimitMs
        self.endedAtLimit = endedAtLimit
        self.isStartKnown = isStartKnown
        self.events = events
        self.eventCount = eventCount
        self.output = output
        self.isCutOff = isCutOff
    }

    /// Nobody reports its end any more.
    public func cutOff() -> ChatBackgroundTask {
        guard state == .working else { return self }
        var ended = self
        ended.state = .stopped
        ended.isCutOff = true
        return ended
    }

    /// The end of a monitor that ran as long as it may.
    public func atLimit() -> ChatBackgroundTask {
        guard state == .working, let timeLimitMs else { return self }
        var ended = self
        ended.state = .done
        ended.endedAtLimit = true
        ended.durationMs = timeLimitMs
        return ended
    }

    var textByteCount: Int {
        name.utf8.count + (command?.utf8.count ?? 0)
            + events.reduce(0) { $0 + $1.utf8.count }
    }
}

extension ChatBackgroundTask: ChatRedactedDescription {
    public var redactedSummary: String { "ChatBackgroundTask(\(textByteCount) bytes)" }
}

/// The background tasks that one session started, so that a later report is
/// complete.
struct ChatBackgroundTaskCalls: Sendable {
    static let limit = 256
    static let commandBytes = 2 << 10
    static let eventBytes = 512

    private var tasks: [String: (task: ChatBackgroundTask, start: Date?)] = [:]
    /// The task ids, the oldest first.
    private var order: [String] = []

    func contains(_ taskID: String?) -> Bool { taskID.map { tasks[$0] != nil } ?? false }

    mutating func open(_ task: ChatBackgroundTask, at start: Date?) {
        if tasks[task.taskID] == nil { order.append(task.taskID) }
        tasks[task.taskID] = (task, start)
        if order.count > Self.limit { tasks[order.removeFirst()] = nil }
    }

    /// The new report. Nil when the task is not known.
    mutating func update(_ taskID: String?, _ change: (inout ChatBackgroundTask) -> Void)
        -> ChatBackgroundTask?
    {
        guard let taskID, var entry = tasks[taskID] else { return nil }
        change(&entry.task)
        tasks[taskID] = entry
        return entry.task
    }

    /// The report of an end at `date`.
    mutating func end(
        _ taskID: String?, _ state: ChatBackgroundTask.State, exitCode: Int? = nil, at date: Date?
    ) -> ChatBackgroundTask? {
        let start = taskID.flatMap { tasks[$0]?.start }
        return update(taskID) { task in
            task.state = state
            task.exitCode = exitCode
            if task.isStartKnown, let start, let date, date >= start {
                task.durationMs = Int((date.timeIntervalSince(start) * 1_000).rounded())
            }
        }
    }

    static func command(_ value: Any?) -> String? {
        AgentHistoryJSON.nonEmptyString(value).map {
            let cut = ChatReaderText.cut($0, bytes: commandBytes)
            return cut.isTruncated ? cut.text + "…" : cut.text
        }
    }
}
