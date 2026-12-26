import AppKit
import Observation

/// Who changed the note, as the note names it.
nonisolated struct CanvasNoteAgent: Equatable, Sendable {
    let name: String
    /// Nil: no mark of a program.
    var cli: ConductorCLIID?
}

/// What the agents did in one note, and what waits for the user. Not saved.
@Observable
final class CanvasNoteAgentChanges {
    /// The last change of an agent. It stays until the user closes it.
    struct Mark: Equatable, Identifiable {
        let id = UUID()
        let agent: CanvasNoteAgent
        let diff: CanvasNoteDiff
        /// Undo takes back this change only while nothing came after it.
        var canUndo = true
    }

    /// A new text for the whole note. It came while the user typed, so it
    /// waits: nothing of the user's text goes away without a click.
    final class Proposal: Identifiable {
        let id = UUID()
        let agent: CanvasNoteAgent
        fileprivate let text: String
        /// Tells the agent. True: the text is in the note.
        fileprivate let answer: (Bool) -> Void

        init(agent: CanvasNoteAgent, text: String, answer: @escaping (Bool) -> Void) {
            self.agent = agent
            self.text = text
            self.answer = answer
        }
    }

    static let maximumWaiting = 4

    private(set) var mark: Mark?
    /// Lines of the source that show as new, until they fade.
    private(set) var freshLines = IndexSet()
    private(set) var waiting: [Proposal] = []
    /// What the first proposal changes in the text of now.
    private(set) var diff: CanvasNoteDiff?
    var showsDiff = false
    /// The changes of `mark`.
    var showsMarkDiff = false
    /// The new lines lose their colour now.
    private(set) var isFading = false
    /// Set by the note.
    @ObservationIgnored var motion = RafuMotionLevel.full
    @ObservationIgnored private var fade: Task<Void, Never>?

    @ObservationIgnored private unowned let buffer: CanvasNoteBuffer
    @ObservationIgnored private var markedRevision: UInt64 = 0

    init(buffer: CanvasNoteBuffer) { self.buffer = buffer }

    // MARK: An agent writes

    /// Puts the text of the agent in the note as one Undo step. The caret of
    /// the user stays at its words. False: the note would be too large.
    func write(_ new: String, by agent: CanvasNoteAgent) -> Bool {
        let diff = CanvasNoteDiff(from: buffer.markdown, to: new)
        guard !diff.isEmpty else { return true }
        let selection = caret(after: diff)
        guard
            buffer.asOneStep({
                buffer.replace(
                    diff.range, with: diff.replacement, selecting: selection,
                    actionName: "\(agent.name)’s Change")
            })
        else { return false }
        markedRevision = buffer.revision
        showsMarkDiff = false
        mark = Mark(agent: agent, diff: diff)
        freshLines = diff.freshLines
        if !buffer.model.isEditing { buffer.model.invalidateReadView() }
        startFade()
        return true
    }

    private func startFade() {
        fade?.cancel()
        isFading = false
        buffer.tools.showFresh()
        fade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.motion == .off ? 5 : 2.6))
            guard !Task.isCancelled, let self else { return }
            if motion != .off {
                isFading = true
                buffer.tools.fadeFresh()
                try? await Task.sleep(for: .seconds(1.4))
                guard !Task.isCancelled else { return }
            }
            clearFresh()
        }
    }

    /// Holds a new text for the whole note. False: too many wait.
    func hold(_ proposal: Proposal) -> Bool {
        guard waiting.count < Self.maximumWaiting else { return false }
        waiting.append(proposal)
        if waiting.count == 1 { showsDiff = false }
        refreshDiff()
        return true
    }

    private func caret(after diff: CanvasNoteDiff) -> NSRange {
        let old = buffer.textView.selectedRange()
        let end = NSMaxRange(diff.range)
        let growth = diff.replacement.utf16.count - diff.range.length
        func moved(_ offset: Int) -> Int {
            if offset < diff.range.location { return offset }
            if diff.range.length == 0, offset == diff.range.location {
                // The words of the user stay on the side where they are.
                let text = buffer.markdown as NSString
                let isAtEnd = offset == text.length || diff.replacement.first?.isNewline == true
                return isAtEnd ? offset : offset + growth
            }
            if offset >= end { return offset + growth }
            return min(offset, diff.range.location + diff.replacement.utf16.count)
        }
        let start = moved(old.location)
        return NSRange(location: start, length: max(0, moved(NSMaxRange(old)) - start))
    }

    // MARK: The user answers

    func apply() {
        guard let proposal = waiting.first, !buffer.textView.hasMarkedText() else {
            NSSound.beep()
            return
        }
        guard write(proposal.text, by: proposal.agent) else { return }
        finish(applied: true)
    }

    func keepMine() {
        guard !waiting.isEmpty else { return }
        finish(applied: false)
    }

    private func finish(applied: Bool) {
        let proposal = waiting.removeFirst()
        showsDiff = false
        refreshDiff()
        proposal.answer(applied)
    }

    /// Takes back the last change of an agent, only when nothing came after it.
    func undoMark() {
        guard mark?.canUndo == true, buffer.revision == markedRevision else { return }
        buffer.undo()
        clearMark()
        if !buffer.model.isEditing { buffer.model.invalidateReadView() }
    }

    func clearMark() {
        mark = nil
        showsMarkDiff = false
        clearFresh()
    }

    func clearFresh() {
        fade?.cancel()
        isFading = false
        if !freshLines.isEmpty { freshLines = [] }
        buffer.tools.hideFresh()
    }

    // MARK: Events

    func textChanged(isUndo: Bool) {
        if !waiting.isEmpty { refreshDiff() }
        guard mark?.canUndo == true, buffer.revision != markedRevision else { return }
        // The change of the agent itself sets the mark after this call.
        if isUndo { mark = nil } else { mark?.canUndo = false }
        clearFresh()
    }

    /// The text of now is on the left side of the diff.
    func refreshDiff() {
        let next = waiting.first.map { CanvasNoteDiff(from: buffer.markdown, to: $0.text) }
        if diff != next { diff = next }
    }

    /// The note goes away: each agent that waits gets its answer.
    func closeAll() {
        let left = waiting
        waiting = []
        for proposal in left { proposal.answer(false) }
    }
}
