import AppKit
import CoreGraphics
import Foundation
import RafuCore
import UniformTypeIdentifiers

extension UTType {
    /// Private drag type for items that become Ensemble cards on drop: an
    /// Agent History row, a Terminals-panel Terminal Group row, or an
    /// Agents-pane agent or profile row. It is NOT
    /// the editor-tab type (`rafuEditorDrag`), so editor groups and text
    /// views never see it.
    ///
    /// `conformingTo: .item` is set here AND the identifier is declared in the
    /// app's Info.plist (`UTExportedTypeDeclarations`, see
    /// `script/build_and_run.sh`). An undeclared private type is silently
    /// dropped by the SwiftUI drag bridge. Like `rafuEditorDrag`, it conforms
    /// to `public.item`, not `public.data`, so SwiftUI does not write it as a
    /// file promise. See `docs/references/drag-and-drop-custom-uttype.md`.
    nonisolated static let rafuEnsembleDrag = UTType(
        exportedAs: "dev.vatsalsaglani.rafu.ensemble-drag-v2", conformingTo: .item)
}

/// The payload of a drag that ends on an Ensemble board. It carries
/// identifiers only: never a title, a path, or a transcript. It has no public
/// text or file representation, so a drop anywhere else pastes nothing.
nonisolated enum CanvasBoardDragPayload: Codable, Equatable, Sendable {
    case agentSession(provider: AgentHistoryProvider, sessionID: String)
    /// A Terminals-panel Terminal Group row, by id only. Unlike the editor's
    /// own Terminal Group tab drag (which carries an `EditorTabID` over
    /// `rafuEditorDrag`), a panel row can name a PARKED group that has no
    /// editor tab at all, so it needs the group id directly.
    case terminalGroup(id: TerminalGroupID)
    /// An Agents-pane agent or profile row: start `kind` with the profile of
    /// that id (`nil`: the Default account) in a new terminal node. Ids
    /// only: no name, folder or email. An unknown kind or a malformed id
    /// fails to decode.
    case agentStart(kind: AgentProfileKind, profile: UUID?)
    /// An Agents-pane row of an agent with no accounts (Antigravity,
    /// OpenCode, Cline and the others): start that agent in a new terminal
    /// node. JSON `{"rosterAgentStart":{"cli":"antigravity"}}`. A new case,
    /// so the `agentStart` JSON stays as it was; an unknown agent fails to
    /// decode, and an older build drops nothing.
    case rosterAgentStart(cli: ConductorCLIID)

    /// A drag item is tiny. Anything larger is not from Rafu.
    static let maximumEncodedBytes = 16 * 1_024

    enum DecodeError: Error, Equatable {
        case tooLarge
        case unsafeIdentifier
    }

    /// The history session this payload names, or `nil` for a
    /// `.terminalGroup` payload.
    var sessionKey: AgentHistorySessionKey? {
        switch self {
        case .agentSession(let provider, let sessionID):
            AgentHistorySessionKey(provider: provider, sessionID: sessionID)
        case .terminalGroup, .agentStart, .rosterAgentStart:
            nil
        }
    }

    /// The Terminal Group id this payload names, or `nil` for an
    /// `.agentSession` payload.
    var terminalGroupID: TerminalGroupID? {
        switch self {
        case .terminalGroup(let id): id
        case .agentSession, .agentStart, .rosterAgentStart: nil
        }
    }

    /// The agent start this payload names, or `nil`.
    var agentStart: (kind: AgentProfileKind, profile: UUID?)? {
        guard case .agentStart(let kind, let profile) = self else { return nil }
        return (kind, profile)
    }

    /// The roster agent this payload starts, or `nil`.
    var rosterAgentStart: ConductorCLIID? {
        guard case .rosterAgentStart(let cli) = self else { return nil }
        return cli
    }

    init(key: AgentHistorySessionKey) {
        self = .agentSession(provider: key.provider, sessionID: key.sessionID)
    }

    init(terminalGroupID: TerminalGroupID) {
        self = .terminalGroup(id: terminalGroupID)
    }

    func encodedData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// Decodes bounded data and, for an Agent History session, refuses an id
    /// Rafu would not type into a shell (`AgentHistoryResumeCommand.arguments`
    /// is `nil` for it). A `.terminalGroup` id is only ever a locally
    /// generated `UUID`, so it needs no such content check.
    init(data: Data) throws {
        guard data.count <= Self.maximumEncodedBytes else { throw DecodeError.tooLarge }
        let value = try JSONDecoder().decode(Self.self, from: data)
        if let sessionKey = value.sessionKey {
            guard AgentHistoryResumeCommand.arguments(for: sessionKey) != nil else {
                throw DecodeError.unsafeIdentifier
            }
        }
        self = value
    }

    /// `nil` for any data that is too large, malformed, or unsafe.
    static func decode(_ data: Data) -> CanvasBoardDragPayload? {
        try? CanvasBoardDragPayload(data: data)
    }

    /// Builds an `NSItemProvider` with the payload pre-encoded into `Data`.
    /// This is the same registration as `EditorDragPayload.makeItemProvider`
    /// (same API, `.all` visibility), because that pattern is known to cross
    /// the SwiftUI to AppKit drag bridge. The load handler captures only
    /// immutable `Data`.
    func makeItemProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        // Each board drag source calls this once per drag (`EnsembleDropLog`).
        guard let data = try? encodedData() else {
            EnsembleDropLog.logDragStart(payload: self, encoded: false)
            return provider
        }
        EnsembleDropLog.logDragStart(payload: self, encoded: true)
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.rafuEnsembleDrag.identifier,
            visibility: .all
        ) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

/// Which kind of `rafuEnsembleDrag` a same-window drag is, for the hover
/// preview label only. See `WorkspaceSession.activeEnsembleDragHint`.
nonisolated enum EnsembleDragHint: Sendable {
    case agentSession
    case terminalGroup
    case agentStart(kind: AgentProfileKind, profile: UUID?)
    case rosterAgentStart(cli: ConductorCLIID)
}

/// Pure geometry for a drop on the board.
nonisolated enum CanvasBoardDropGeometry {
    /// The board point under a view point. This is the same math as
    /// `WorkspaceSession.addCanvasDroppedFiles`.
    static func boardPoint(_ point: CGPoint, viewport: CanvasViewport) -> CGPoint {
        CGPoint(
            x: (point.x - viewport.x) / viewport.scale,
            y: (point.y - viewport.y) / viewport.scale)
    }

    /// The default card size for `content`: 640×420 for `.terminal`/`.web`,
    /// otherwise `CanvasRect`'s stored default (380×260). Shared by
    /// `CanvasBoardState.add` and the drop preview resolver so a hover ghost
    /// is always the exact size the card will be.
    static func defaultSize(for content: CanvasCardContent) -> CGSize {
        switch content {
        case .terminal, .web: CGSize(width: 640, height: 420)
        default: CGSize(width: CanvasRect().width, height: CanvasRect().height)
        }
    }

    /// The rect `CanvasBoardState.add(title:content:center:)` creates for
    /// `content` when centered at `center` (board units): `defaultSize(for:)`,
    /// centered on `center`, then rounded and clamped to ±50,000 — the same
    /// rule `add` applies.
    static func defaultRect(for content: CanvasCardContent, centeredAt center: CGPoint)
        -> CanvasRect
    {
        let size = defaultSize(for: content)
        var rect = CanvasRect(x: 40, y: 40, width: size.width, height: size.height)
        rect.x = min(50_000, max(-50_000, (Double(center.x) - rect.width / 2).rounded()))
        rect.y = min(50_000, max(-50_000, (Double(center.y) - rect.height / 2).rounded()))
        return rect
    }

    /// The clear space kept between a dropped card and its neighbours.
    static let placementGap = 16.0
    /// The search step, and the most rings the search walks. 24 rings of 40
    /// board units reach 960 units from the drop point and test at most
    /// 2,400 positions against at most `CanvasLimits.cards` rects.
    static let placementStep = 40.0
    static let placementMaxRings = 24

    /// The rects of the cards that take up room on the board. Frames hold
    /// other cards, and shapes and strokes are drawing marks, so a card may
    /// land on them.
    static func obstacles(in cards: [CanvasCard]) -> [CanvasRect] {
        var rects: [CanvasRect] = []
        rects.reserveCapacity(cards.count)
        for card in cards {
            switch card.content {
            case .frame, .shape, .stroke: continue
            default: rects.append(card.rect)
            }
        }
        return rects
    }

    /// Where a dropped card lands: `defaultRect` when it keeps `placementGap`
    /// clear of every obstacle, otherwise the nearest free position found by
    /// a bounded square-ring search around it. The ghost and the real drop
    /// both call this with the same inputs, so they always agree. When no
    /// free position is inside the search range, the card keeps the original
    /// position. Pure, with no allocation.
    static func freeRect(
        for content: CanvasCardContent, centeredAt center: CGPoint, avoiding obstacles: [CanvasRect]
    ) -> CanvasRect {
        let desired = defaultRect(for: content, centeredAt: center)
        guard !obstacles.isEmpty, collides(desired, with: obstacles) else { return desired }
        for ring in 1...placementMaxRings {
            var best: CanvasRect?
            var bestDistance = Double.infinity
            // Walk the square ring of Chebyshev radius `ring`; keep the
            // candidate nearest to the drop point (strictly nearer wins, so
            // the first one found breaks ties).
            for column in -ring...ring {
                let onEdge = abs(column) == ring
                for row in stride(from: -ring, through: ring, by: onEdge ? 1 : 2 * ring) {
                    var candidate = desired
                    let dx = Double(column) * placementStep
                    let dy = Double(row) * placementStep
                    candidate.x = min(50_000, max(-50_000, desired.x + dx))
                    candidate.y = min(50_000, max(-50_000, desired.y + dy))
                    let distance = dx * dx + dy * dy
                    guard distance < bestDistance, !collides(candidate, with: obstacles) else {
                        continue
                    }
                    best = candidate
                    bestDistance = distance
                }
            }
            if let best { return best }
        }
        return desired
    }

    /// The columns of a batch drop's grid.
    static let batchColumns = 3

    /// Where a batch of dropped cards lands (UX Round A, B5): a grid of
    /// `batchColumns` columns. The anchor (cell 0) is
    /// `freeRect(contents[0], center, obstacles)`, so a batch starts where a
    /// single drop would. Cell (c, r) is at anchor + (c × (w + gap),
    /// r × (h + gap)), with w × h the largest default size in the batch.
    /// Cells after the first do not search; they are a plain grid, so the
    /// cost is one `freeRect` plus O(N). Clamped to ±50,000. The hover ghosts
    /// and the drop both call this with the same inputs.
    static func batchRects(
        for contents: [CanvasCardContent], centeredAt center: CGPoint,
        avoiding obstacles: [CanvasRect]
    ) -> [CanvasRect] {
        guard let first = contents.first else { return [] }
        let anchor = freeRect(for: first, centeredAt: center, avoiding: obstacles)
        var cellWidth = 0.0
        var cellHeight = 0.0
        for content in contents {
            let size = defaultSize(for: content)
            cellWidth = max(cellWidth, Double(size.width))
            cellHeight = max(cellHeight, Double(size.height))
        }
        var rects: [CanvasRect] = []
        rects.reserveCapacity(contents.count)
        for (index, content) in contents.enumerated() {
            guard index > 0 else {
                rects.append(anchor)
                continue
            }
            let size = defaultSize(for: content)
            let column = Double(index % batchColumns)
            let row = Double(index / batchColumns)
            rects.append(
                CanvasRect(
                    x: min(50_000, max(-50_000, anchor.x + column * (cellWidth + placementGap))),
                    y: min(50_000, max(-50_000, anchor.y + row * (cellHeight + placementGap))),
                    width: Double(size.width), height: Double(size.height)))
        }
        return rects
    }

    private static func collides(_ rect: CanvasRect, with obstacles: [CanvasRect]) -> Bool {
        let gap = placementGap
        for other in obstacles {
            if rect.x < other.x + other.width + gap && other.x < rect.x + rect.width + gap
                && rect.y < other.y + other.height + gap && other.y < rect.y + rect.height + gap
            {
                return true
            }
        }
        return false
    }
}

/// What a drag over the board carries, after decoding. The SwiftUI delegate
/// and the AppKit bridge both produce this value, so the board has one drop
/// policy (`CanvasFileDrop`).
nonisolated enum CanvasBoardDropContent: Equatable, Sendable {
    /// Files from Finder, or from the Files tree (`fromFilesTree`).
    case files([URL], fromFilesTree: Bool)
    /// An Agent History row.
    case agentSession(AgentHistorySessionKey)
    /// An editor tab, by its identifier string.
    case tab(String)
    /// A Terminals-panel Terminal Group row, by id.
    case terminalGroup(TerminalGroupID)
    /// An Agents-pane row: an agent kind and a profile id (`nil`: Default).
    case agentStart(kind: AgentProfileKind, profile: UUID?)
    /// An Agents-pane row of an agent with no accounts.
    case rosterAgentStart(ConductorCLIID)
}

/// What a tab dropped on a board becomes.
nonisolated enum CanvasBoardTabDrop {
    enum Decision: Equatable, Sendable {
        /// A one-pane Terminal Group tab dropped in the centre moves onto
        /// the board.
        case moveTerminalToBoard
        /// Everything else is the editor group's own tab drop: an edge band
        /// splits the group, so splitting still works under a visible board.
        case forwardToGroup(EditorSplitEdge?)
    }

    static func decide(edge: EditorSplitEdge?, isTerminalGroupTab: Bool) -> Decision {
        if edge == nil, isTerminalGroupTab { return .moveTerminalToBoard }
        return .forwardToGroup(edge)
    }
}
