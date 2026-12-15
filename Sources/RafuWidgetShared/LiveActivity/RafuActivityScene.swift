import Foundation

/// The states Rafu's one Live Activity can show. Foundation only, so the app,
/// the WidgetKit extension and the tests share it, also in a build without
/// ActivityKit.
public enum RafuActivityScene {
    /// What the activity shows now. The app decides it
    /// (`RafuActivitySceneResolver`); the view never chooses.
    ///
    /// `request`, `meeting`, `agents` and `usage` are the four states the
    /// user turns on and off and puts in order. `idle` is not a user state:
    /// it is the quiet face (mascot only) that keeps the activity alive while
    /// at least one state is on and none has content, because macOS refuses
    /// `Activity.request` while Rafu is not the front app.
    public enum Kind: String, Codable, Hashable, Sendable {
        case request
        case meeting
        case agents
        case usage
        case idle

        /// The four states the user chooses, in the default order.
        public static let choosable: [Kind] = [.request, .meeting, .agents, .usage]

        /// `false` for `idle`.
        public var isChoosable: Bool { self != .idle }
    }
}

/// Which of the four states are on, and their order. Stored as JSON in
/// `UserDefaults` under `storageKey`. Holds no credential.
///
/// Decoding is tolerant: an unknown or repeated kind is dropped, a missing
/// kind is added at its default position, and data that does not decode
/// reads as `default`. So a value written by a later version with a fifth
/// state still reads.
public struct RafuActivitySceneSettings: Codable, Equatable, Hashable, Sendable {
    /// The `UserDefaults` key of the JSON value.
    public static let storageKey = "liveActivity.scenes"

    /// Request, meeting, agents, usage; nothing off.
    public static let `default` = RafuActivitySceneSettings(
        order: RafuActivityScene.Kind.choosable, off: [])

    /// The four states, each once, in the user's order (after `normalized()`).
    public var order: [RafuActivityScene.Kind]
    /// The states the user turned off.
    public var off: Set<RafuActivityScene.Kind>

    public init(order: [RafuActivityScene.Kind], off: Set<RafuActivityScene.Kind>) {
        self.order = order
        self.off = off
    }

    // MARK: Normalising

    /// Each of the four states exactly once: `idle` and repeated values are
    /// removed (the first one stays), a missing state is added at its
    /// default position (or at the end, when the list is shorter), and `off`
    /// keeps only the four states.
    public func normalized() -> RafuActivitySceneSettings {
        var seen = Set<RafuActivityScene.Kind>()
        var result: [RafuActivityScene.Kind] = []
        for kind in order where kind.isChoosable && !seen.contains(kind) {
            seen.insert(kind)
            result.append(kind)
        }
        for (index, kind) in RafuActivityScene.Kind.choosable.enumerated()
        where !seen.contains(kind) {
            result.insert(kind, at: min(index, result.count))
            seen.insert(kind)
        }
        return RafuActivitySceneSettings(order: result, off: off.filter(\.isChoosable))
    }

    // MARK: Queries

    /// `true` when `kind` is one of the four states and is not off.
    public func isOn(_ kind: RafuActivityScene.Kind) -> Bool {
        kind.isChoosable && !off.contains(kind)
    }

    /// The states that are on, in the user's order.
    public var enabledOrder: [RafuActivityScene.Kind] {
        normalized().order.filter { isOn($0) }
    }

    /// `true` when all four states are off.
    public var allOff: Bool { enabledOrder.isEmpty }

    /// The 0-based position of `kind` in the normalised order.
    public func position(of kind: RafuActivityScene.Kind) -> Int? {
        normalized().order.firstIndex(of: kind)
    }

    public func canMoveUp(_ kind: RafuActivityScene.Kind) -> Bool {
        (position(of: kind) ?? 0) > 0
    }

    public func canMoveDown(_ kind: RafuActivityScene.Kind) -> Bool {
        guard let position = position(of: kind) else { return false }
        return position < normalized().order.count - 1
    }

    // MARK: Changes (each leaves the value normalised)

    public mutating func setOn(_ isOn: Bool, for kind: RafuActivityScene.Kind) {
        guard kind.isChoosable else { return }
        self = normalized()
        if isOn { off.remove(kind) } else { off.insert(kind) }
    }

    public mutating func toggle(_ kind: RafuActivityScene.Kind) {
        setOn(!isOn(kind), for: kind)
    }

    /// Moves `kind` one place up. Does nothing at the top.
    public mutating func moveUp(_ kind: RafuActivityScene.Kind) {
        self = normalized()
        guard let index = order.firstIndex(of: kind), index > 0 else { return }
        order.swapAt(index, index - 1)
    }

    /// Moves `kind` one place down. Does nothing at the bottom.
    public mutating func moveDown(_ kind: RafuActivityScene.Kind) {
        self = normalized()
        guard let index = order.firstIndex(of: kind), index < order.count - 1 else { return }
        order.swapAt(index, index + 1)
    }

    /// The `List.onMove` contract: moves the rows at `source` so that they
    /// sit before the row that was at `destination` (an index in the list
    /// before the move; `order.count` means the end). Out-of-range indices
    /// are ignored.
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        self = normalized()
        let valid = source.filter { order.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let target = min(max(destination, 0), order.count)
        let moving = valid.map { order[$0] }
        let before = valid.filter { $0 < target }.count
        var remaining = order
        for index in valid.sorted(by: >) { remaining.remove(at: index) }
        remaining.insert(contentsOf: moving, at: target - before)
        order = remaining
    }

    // MARK: Storage

    /// The stored value, normalised; `default` for `nil` or data that does
    /// not decode.
    public static func decode(_ data: Data?) -> RafuActivitySceneSettings {
        guard let data,
            let value = try? JSONDecoder().decode(RafuActivitySceneSettings.self, from: data)
        else { return .default }
        return value.normalized()
    }

    /// The JSON to store. Deterministic: sorted keys, and `off` in the
    /// default order.
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Encoding two arrays of strings cannot fail.
        return (try? encoder.encode(normalized())) ?? Data()
    }

    private enum CodingKeys: String, CodingKey {
        case order
        case off
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        let off = try container.decodeIfPresent([String].self, forKey: .off) ?? []
        self.init(
            order: order.compactMap(RafuActivityScene.Kind.init(rawValue:)),
            off: Set(off.compactMap(RafuActivityScene.Kind.init(rawValue:))))
        self = normalized()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(order.map(\.rawValue), forKey: .order)
        try container.encode(
            RafuActivityScene.Kind.choosable.filter { off.contains($0) }.map(\.rawValue),
            forKey: .off)
    }
}
