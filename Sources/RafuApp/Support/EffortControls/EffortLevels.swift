import CoreGraphics

/// The levels that an effort control shows. It holds no rule about models:
/// `ModelPickerValues` decides which levels there are and which one shows. Pure.
nonisolated struct EffortLevels: Equatable, Sendable {
    /// Empty: the highlighted model has no effort to set.
    var steps: [String]
    var chosen: String?
    /// The effort now, when it is not one of the steps.
    var unlisted: String?

    /// `auto` is no amount, so it has a button and no stop.
    var stops: [String] { steps.filter { $0 != "auto" } }
    var index: Int? { chosen.flatMap(stops.firstIndex(of:)) }
    var hasAuto: Bool { steps.contains("auto") }
    var isAuto: Bool { chosen == "auto" }
    var isEnabled: Bool { !steps.isEmpty }

    /// The stops with the one level of a model that has no choice. A control
    /// that is off still shows it.
    var drawnStops: [String] {
        isEnabled ? stops : chosen.map { $0 == "auto" ? [] : [$0] } ?? []
    }
    var drawnIndex: Int? { chosen.flatMap(drawnStops.firstIndex(of:)) }

    var word: String {
        if let chosen {
            let name = ChatStartForm.effortName(chosen)
            return isEnabled ? name : "\(name) only"
        }
        if !isEnabled { return "Fixed for this model" }
        return unlisted.map(ChatStartForm.effortName) ?? "Not set"
    }

    /// The word for a column that has no space for a sentence.
    var shortWord: String { chosen == nil && !isEnabled ? "Fixed" : word }

    /// The word is dim when no level of the model is chosen.
    var isWordDim: Bool { index == nil && !isAuto }

    /// The stop above or below the one that shows, for VoiceOver.
    func stop(movedBy offset: Int) -> String? {
        guard !stops.isEmpty else { return nil }
        return stops[index.map { min(max($0 + offset, 0), stops.count - 1) } ?? 0]
    }

    /// "Extra high effort"
    static func spokenName(_ effort: String) -> String {
        ChatStartForm.effortName(effort) + " effort"
    }

    /// The word on the small gates of the gear lever.
    static func gateName(_ effort: String) -> String {
        switch effort {
        case "medium": "Med"
        case "xhigh": "XHigh"
        default: ChatStartForm.effortName(effort)
        }
    }
}

/// Says when a drag enters another stop, for one haptic tick. The press itself
/// gives none: the trackpad already clicks.
nonisolated struct EffortDetent: Equatable, Sendable {
    private var last: Int?
    private var isPressed = false

    mutating func enter(_ stop: Int?) -> Bool {
        defer {
            last = stop
            isPressed = true
        }
        return isPressed && stop != nil && stop != last
    }

    mutating func reset() { self = EffortDetent() }
}

/// The sizes of the column beside the model list.
nonisolated struct EffortColumnMetrics: Equatable, Sendable {
    static let railWidth: CGFloat = 62
    static let ladderWidth: CGFloat = 76

    var listHeight: CGFloat
    /// The most stops that a model of the list has, so the height of the picker
    /// does not change while the highlight moves.
    var maximumStops: Int
    var hasAuto: Bool
    /// The interface text size. The other lengths are at that size.
    var scale: CGFloat = 1

    /// Rows of 25 pt, 1 pt between them and 6 pt below.
    static func listHeight(rows: Int, scale: CGFloat = 1) -> CGFloat {
        CGFloat(rows) * (CGFloat(25).rafuScaled(scale) + 1) + 5
    }

    /// As long as the list permits. A short list gives a rail that is longer
    /// than the list, else the stops would be too near to each other.
    var railLength: CGFloat {
        let free = listHeight - CGFloat(hasAuto ? 79 : 58).rafuScaled(scale)
        return min(max(free, max(72, CGFloat(maximumStops) * 18)), max(168, 168 * scale))
    }

    var ladderHeight: CGFloat {
        CGFloat(max(maximumStops, 1)) * EffortLadder.rowHeight.rafuScaled(scale)
    }
}
