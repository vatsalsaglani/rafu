import Foundation
import SwiftUI

/// The width of the chat's right panel, in points.
nonisolated enum ChatPanelWidth {
    static let defaultsKey = "ensembleChat.panelWidth"
    static let minimum = 300.0
    static let standard = 420.0
    static let maximum = 960.0
    /// One arrow key press on the resize handle.
    static let keyStep = 24.0

    static func clamped(_ width: Double) -> Double {
        guard width.isFinite else { return standard }
        return min(maximum, max(minimum, width.rounded()))
    }

    /// The width after a drag of the left edge: to the left is wider.
    static func dragged(from start: Double, translation: Double) -> Double {
        clamped(start - translation)
    }

    static func stored(in defaults: UserDefaults) -> Double {
        (defaults.object(forKey: defaultsKey) as? Double).map(clamped) ?? standard
    }

    static func store(_ width: Double, in defaults: UserDefaults) {
        defaults.set(clamped(width), forKey: defaultsKey)
    }
}

/// What the panel draws for a `ChatPanelItem`.
nonisolated enum ChatPanelFace: Equatable, Sendable {
    case note
    case file(path: String)
    case image(path: String)
    case web
    case mermaid
    case generatedView(CanvasGeneratedView)
    case terminal
    case links
    case shared
    /// The file that the user opened. `file(path:)` is a card.
    case openFile
    case frame
    /// Shown on the board only: the loose items (shapes, strokes, text, icons).
    case boardOnly
    /// The card is no longer on the board.
    case missing

    static func resolve(_ item: ChatPanelItem, card: CanvasCard?) -> ChatPanelFace {
        if item == .links { return .links }
        if item == .shared { return .shared }
        if item == .file { return .openFile }
        guard let card else { return .missing }
        switch card.content {
        case .note: return .note
        case .file(let path): return .file(path: path)
        case .image(let path): return .image(path: path)
        case .web: return .web
        case .mermaid: return .mermaid
        case .generatedView(let view): return .generatedView(view)
        case .terminal: return .terminal
        case .frame: return .frame
        case .shape, .stroke, .text, .serviceIcon: return .boardOnly
        }
    }
}

nonisolated extension ChatPanelItem {
    var cardID: CanvasCardID? {
        switch self {
        case .card(let id), .terminal(let id), .frame(let id): id
        case .links, .shared, .file: nil
        }
    }
}

/// The tabs of the panel: the message links, the shared files, the opened file, the terminal
/// the user opened last, then the cards of the board in board order.
nonisolated enum ChatPanelTabs {
    static func items(
        cards: [CanvasCard], terminal: CanvasCardID?, closed: Set<CanvasCardID> = [],
        hasShared: Bool = false, hasFile: Bool = false
    ) -> [ChatPanelItem] {
        var items: [ChatPanelItem] = hasShared ? [.links, .shared] : [.links]
        if hasFile { items.append(.file) }
        if let terminal, cards.contains(where: { $0.id == terminal }) {
            items.append(.terminal(terminal))
        }
        for card in cards {
            switch card.content {
            case .note, .file, .image, .web, .mermaid, .generatedView: items.append(.card(card.id))
            case .frame: items.append(.frame(card.id))
            // Agents have the chat's own rail; loose drawings stay on the board.
            case .terminal, .shape, .stroke, .text, .serviceIcon: break
            }
        }
        return items.filter { $0.cardID.map { !closed.contains($0) } ?? true }
    }

    /// The tab to open when `open` closes: the next one that stays, or else
    /// the one before it.
    static func afterClosing(
        _ tabs: Set<ChatPanelItem>, open: ChatPanelItem, in items: [ChatPanelItem]
    ) -> ChatPanelItem {
        guard let index = items.firstIndex(of: open) else { return .links }
        return items[index...].first { !tabs.contains($0) }
            ?? items[..<index].last { !tabs.contains($0) } ?? .links
    }

    /// `item` as the tab that shows it: a terminal or a frame can also arrive
    /// as `.card`.
    static func normalized(_ item: ChatPanelItem, cards: [CanvasCard]) -> ChatPanelItem {
        guard case .card(let id) = item, let card = cards.first(where: { $0.id == id }) else {
            return item
        }
        switch card.content {
        case .terminal: return .terminal(id)
        case .frame: return .frame(id)
        default: return item
        }
    }

    /// The tab beside `item`, for the arrow keys. It stops at the ends.
    static func neighbour(of item: ChatPanelItem, in items: [ChatPanelItem], forward: Bool)
        -> ChatPanelItem?
    {
        guard let index = items.firstIndex(of: item) else { return items.first }
        let next = index + (forward ? 1 : -1)
        return items.indices.contains(next) ? items[next] : nil
    }
}

/// The closed tabs of each board, by the IDs of the cards only.
nonisolated enum ChatPanelClosedTabs {
    static let defaultsKey = "ensembleChat.closedTabs"

    static func stored(for board: CanvasID, in defaults: UserDefaults) -> Set<CanvasCardID> {
        let boards = defaults.dictionary(forKey: defaultsKey) as? [String: [String]] ?? [:]
        return Set(
            (boards[board.rawValue.uuidString] ?? [])
                .compactMap { UUID(uuidString: $0).map(CanvasCardID.init(rawValue:)) })
    }

    static func store(
        _ closed: Set<CanvasCardID>, for board: CanvasID, in defaults: UserDefaults
    ) {
        var boards = defaults.dictionary(forKey: defaultsKey) as? [String: [String]] ?? [:]
        boards[board.rawValue.uuidString] =
            closed.isEmpty ? nil : closed.map(\.rawValue.uuidString).sorted()
        defaults.set(boards, forKey: defaultsKey)
    }
}

nonisolated enum ChatPanelText {
    /// "View · made by Claude". Only a generated view stores its creator in
    /// the board; for the other kinds the panel names the kind and no maker.
    static func byline(for card: CanvasCard) -> String {
        guard case .generatedView(let view) = card.content else { return card.content.kindName }
        let maker = view.provenance.provider == "user" ? "you" : view.provenance.creator
        return "\(card.content.kindName) · made by \(maker)"
    }

    static func linkSummary(total: Int, paused: Int) -> String {
        "\(total) message \(total == 1 ? "link" : "links"), \(paused) paused"
    }

    static func held(_ count: Int) -> String? {
        count > 0 ? "\(count) waiting" : nil
    }
}

/// What the panel does about the board's one presentation.
nonisolated enum ChatPanelHandOver: Equatable, Sendable {
    /// Nobody presents the board: take it now.
    case take
    case show
    /// Another view presents it: say so and let the user take it over.
    case notice(CanvasPresenter)

    static func decide(_ standing: CanvasPresenterStanding) -> ChatPanelHandOver {
        switch standing {
        case .free: .take
        case .mine: .show
        case .other(let presenter): .notice(presenter)
        }
    }

    static func message(_ presenter: CanvasPresenter) -> String {
        switch presenter {
        case .board: "Shown on the board"
        case .chatPanel: "Shown in another chat"
        }
    }
}

private struct ChatShowOnBoardKey: EnvironmentKey {
    static let defaultValue: (@MainActor (CanvasCardID) -> Void)? = nil
}

extension EnvironmentValues {
    /// Shows the Ensemble's board with this card in view. The host of the
    /// Board and Chat switch sets it; while it is nil, the panel has no
    /// "Show on the board" button.
    var chatShowOnBoard: (@MainActor (CanvasCardID) -> Void)? {
        get { self[ChatShowOnBoardKey.self] }
        set { self[ChatShowOnBoardKey.self] = newValue }
    }
}
