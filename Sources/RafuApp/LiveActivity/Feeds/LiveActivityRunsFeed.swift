import Foundation
import RafuWidgetShared

/// The agent activity state: at most four agents in Rafu terminals, each
/// with its terminal title, a fixed state word (Working, In background, Waiting, Done) and
/// the time since that state started. No folder, no file name, no agent
/// message. Agents outside Rafu terminals are not shown.
///
/// The time: the tracking ledger keeps no start time for a phase (only the
/// session's start and its last event), so the feed records the time it
/// saw each phase change. An agent that is already in a phase when the feed
/// starts uses its last hook event (`updatedAt`), or the start of the feed.
///
/// "Finished": an agent goes from working, or from work in the background, to
/// reply ready. The feed sets
/// `finished` for 60 seconds and asks for the "<agent> finished" alert.
@MainActor
final class LiveActivityRunsFeed: RafuActivityFeeding {
    let kind: RafuActivityScene.Kind = .agents

    /// One agent as the feed reads it.
    struct Reading: Equatable {
        var id: UUID
        var agentID: String
        var title: String
        var phase: NotchAgentPhase
        var updatedAt: Date?
    }

    private struct Tracked {
        var reading: Reading
        var since: Date
    }

    private let rows: @MainActor () -> [NotchAgentRow]
    private let clock: any RafuActivityClock
    private var onChange: (@MainActor (RafuActivityAlert?) -> Void)?
    private var observation: LiveActivityObservation<[Reading]>?

    /// In the input order.
    private var tracked: [Tracked] = []
    private var finished: (agentID: String, until: Date)?
    private var finishedTimer: RafuActivityTimer?

    init(
        rows: @escaping @MainActor () -> [NotchAgentRow] = {
            NotchCompanionModel.shared.allAgentRows
        },
        clock: any RafuActivityClock
    ) {
        self.rows = rows
        self.clock = clock
    }

    // MARK: RafuActivityFeeding

    func hasContent(now: Date) -> Bool {
        part(now: now).hasContent
    }

    func contribute(to state: inout RafuActivityState, now: Date) {
        let part = part(now: now)
        state.runs = part.rows.isEmpty && part.finished == nil ? nil : part
    }

    func start(onChange: @escaping @MainActor (RafuActivityAlert?) -> Void) {
        self.onChange = onChange
        let observation = LiveActivityObservation(
            read: { [weak self] in self?.read() ?? [] },
            apply: { [weak self] readings in self?.apply(readings) })
        self.observation = observation
        observation.start()
    }

    func stop() {
        observation?.stop()
        observation = nil
        onChange = nil
        finishedTimer?.cancel()
        finishedTimer = nil
    }

    /// Reads the rows again now, without waiting for the observation.
    func refresh() {
        apply(read())
    }

    private func read() -> [Reading] {
        rows().compactMap { row in
            guard row.phase != .stopped else { return nil }
            return Reading(
                id: row.id, agentID: row.cli.rawValue, title: row.shownTitle, phase: row.phase,
                updatedAt: row.updatedAt)
        }
    }

    /// The fixed word of a phase: working; in the background; waiting (needs you, or idle);
    /// done (reply ready).
    static func phase(_ phase: NotchAgentPhase) -> RafuActivityState.RunsPart.Phase? {
        switch phase {
        case .working: .working
        case .background: .background
        case .needsYou, .idle: .waiting
        case .replyReady: .done
        case .stopped: nil
        }
    }

    func part(now: Date) -> RafuActivityState.RunsPart {
        let ordered = tracked.compactMap { item -> RafuActivityState.RunsPart.Row? in
            guard let phase = Self.phase(item.reading.phase) else { return nil }
            return RafuActivityState.RunsPart.Row(
                agentID: item.reading.agentID,
                terminalTitle: RafuActivityPresentation.oneLine(
                    item.reading.title, limit: RafuActivityPresentation.titleLimit
                ).text,
                phase: phase, since: item.since)
        }
        // Working first, then in the background, waiting and done; the input
        // order inside.
        let rank: [RafuActivityState.RunsPart.Phase: Int] = [
            .working: 0, .background: 1, .waiting: 2, .done: 3,
        ]
        let rows = ordered.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.phase] ?? 4
            let right = rank[rhs.element.phase] ?? 4
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
        let finishedID = finished.flatMap { now < $0.until ? $0.agentID : nil }
        return RafuActivityState.RunsPart(rows: rows, finished: finishedID)
    }

    private func apply(_ readings: [Reading]) {
        let now = clock.now
        let before = part(now: now)
        var alert: RafuActivityAlert?
        let old = Dictionary(tracked.map { ($0.reading.id, $0) }, uniquingKeysWith: { a, _ in a })
        tracked = readings.map { reading in
            guard let previous = old[reading.id] else {
                return Tracked(reading: reading, since: reading.updatedAt ?? now)
            }
            guard previous.reading.phase != reading.phase else {
                return Tracked(reading: reading, since: previous.since)
            }
            // The number of what still runs is not a new state.
            if previous.reading.phase.backgroundCount > 0, reading.phase.backgroundCount > 0 {
                return Tracked(reading: reading, since: previous.since)
            }
            let wasBusy = [.working, .background].contains(Self.phase(previous.reading.phase))
            if wasBusy, reading.phase == .replyReady {
                finished = (
                    reading.agentID, now.addingTimeInterval(RafuActivityPolicy.flagDuration)
                )
                alert = RafuActivityPresentation.finishedAlert(
                    agentID: reading.agentID, terminalTitle: reading.title)
                scheduleFinishedEnd()
            }
            return Tracked(reading: reading, since: now)
        }
        guard part(now: now) != before else { return }
        onChange?(alert)
    }

    private func scheduleFinishedEnd() {
        finishedTimer?.cancel()
        finishedTimer = clock.schedule(after: RafuActivityPolicy.flagDuration) { [weak self] in
            guard let self else { return }
            self.finishedTimer = nil
            self.finished = nil
            self.onChange?(nil)
        }
    }
}
