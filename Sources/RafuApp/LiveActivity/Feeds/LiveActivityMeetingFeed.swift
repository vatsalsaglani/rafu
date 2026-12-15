import Foundation
import Observation
import RafuCore
import RafuWidgetShared

/// The app's Meetings session, given to the Live Activity by the Meetings
/// status registration (`MeetingsCompanionRegistration.swift`), so the
/// activity never makes the Meetings feature itself. Empty in a test
/// process and on macOS 15.
@MainActor
@Observable
final class LiveActivityMeetingLink {
    static let shared = LiveActivityMeetingLink()

    private(set) var session: MeetingsSessionModel?

    func attach(_ session: MeetingsSessionModel) {
        guard self.session !== session else { return }
        self.session = session
    }
}

/// The meeting state: the recorder's status and timer, and a "Summary
/// ready" flag for 60 seconds after a summary was written. No meeting title,
/// no speaker name, no transcript text.
///
/// The island's Pause, Resume and Stop run `MeetingsStatusActions.perform`
/// on the app's session, the same path as the menu bar item. No island
/// button starts a recording.
@MainActor
final class LiveActivityMeetingFeed: RafuActivityFeeding {
    let kind: RafuActivityScene.Kind = .meeting

    /// What the feed reads from the session. The elapsed time is read only
    /// when the recorder state changes, so the timer's ticks cause no update.
    struct Reading: Equatable {
        var recorder: MeetingRecorderState
        var summaries: [MeetingID: MeetingSummaryState]
    }

    private let link: LiveActivityMeetingLink
    private let clock: any RafuActivityClock
    private var onChange: (@MainActor (RafuActivityAlert?) -> Void)?
    private var observation: LiveActivityObservation<Reading?>?

    private var recorder: MeetingRecorderState = .idle
    private var started: Date?
    private var paused = false
    private var pausedElapsed = 0
    private var knownSummaries: [MeetingID: MeetingSummaryState] = [:]
    private var summaryReadyUntil: Date?
    private var summaryTimer: RafuActivityTimer?

    init(link: LiveActivityMeetingLink = .shared, clock: any RafuActivityClock) {
        self.link = link
        self.clock = clock
    }

    // MARK: RafuActivityFeeding

    func hasContent(now: Date) -> Bool {
        part(now: now)?.hasContent ?? false
    }

    func contribute(to state: inout RafuActivityState, now: Date) {
        state.meeting = part(now: now)
    }

    func start(onChange: @escaping @MainActor (RafuActivityAlert?) -> Void) {
        self.onChange = onChange
        let observation = LiveActivityObservation(
            read: { [weak self] in self?.read() },
            apply: { [weak self] reading in self?.apply(reading) })
        self.observation = observation
        observation.start()
    }

    func stop() {
        observation?.stop()
        observation = nil
        onChange = nil
        summaryTimer?.cancel()
        summaryTimer = nil
    }

    /// Reads the session again now, without waiting for the observation.
    func refresh() {
        apply(read())
    }

    private func read() -> Reading? {
        guard let session = link.session else { return nil }
        return Reading(recorder: session.recorderState, summaries: session.summaryStates)
    }

    private func part(now: Date) -> RafuActivityState.MeetingPart? {
        let ready = summaryReadyUntil.map { now < $0 } ?? false
        guard started != nil || ready else { return nil }
        return RafuActivityState.MeetingPart(
            started: started, paused: paused, pausedElapsed: pausedElapsed, summaryReady: ready)
    }

    private func apply(_ reading: Reading?) {
        let now = clock.now
        let before = part(now: now)
        var alert: RafuActivityAlert?
        let recorderState = reading?.recorder ?? .idle
        let elapsed = link.session?.liveElapsed ?? 0
        if recorderState != recorder {
            switch recorderState {
            case .recording:
                // The timer counts from the recorded time: a resume keeps it.
                started = now.addingTimeInterval(-max(elapsed, 0))
                paused = false
                pausedElapsed = 0
            case .paused:
                if started == nil { started = now.addingTimeInterval(-max(elapsed, 0)) }
                paused = true
                pausedElapsed = Int(max(elapsed, 0))
            case .idle, .starting, .stopping, .problem:
                started = nil
                paused = false
                pausedElapsed = 0
            }
            recorder = recorderState
        }
        let summaries = reading?.summaries ?? [:]
        for (meeting, summary) in summaries
        where summary == .ready && knownSummaries[meeting] == .generating {
            summaryReadyUntil = now.addingTimeInterval(RafuActivityPolicy.flagDuration)
            alert = RafuActivityPresentation.summaryReadyAlert
            scheduleSummaryEnd()
        }
        knownSummaries = summaries
        guard part(now: now) != before else { return }
        onChange?(alert)
    }

    private func scheduleSummaryEnd() {
        summaryTimer?.cancel()
        summaryTimer = clock.schedule(after: RafuActivityPolicy.flagDuration) { [weak self] in
            guard let self else { return }
            self.summaryTimer = nil
            self.summaryReadyUntil = nil
            self.onChange?(nil)
        }
    }

    // MARK: Island buttons

    /// Runs Pause, Resume or Stop on the app's session, only in the matching
    /// recorder state: Pause while recording, Resume while paused, Stop
    /// while recording or paused. Any other action does nothing.
    func perform(_ action: RafuActivityIntentAction) -> Bool {
        guard let session = link.session else { return false }
        let statusAction: MeetingsStatusAction
        switch (action, session.recorderState) {
        case (.pauseMeeting, .recording): statusAction = .pause
        case (.resumeMeeting, .paused): statusAction = .resume
        case (.stopMeeting, .recording), (.stopMeeting, .paused): statusAction = .stop
        default: return false
        }
        MeetingsStatusActions.perform(statusAction, session: session)
        return true
    }
}
