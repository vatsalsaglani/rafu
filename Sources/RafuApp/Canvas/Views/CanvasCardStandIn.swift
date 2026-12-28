import RafuCore
import SwiftUI

/// Values for a terminal card that has no terminal.
struct CanvasCardStandIn {
    /// Nil for a plain shell.
    let cli: ConductorCLIID?
    let status: AgentCardStatus?
    /// "2m". The header hides it on a narrow card, as for a live terminal.
    var elapsed: String?
    /// "Opus 5.6 · High". Nil draws none.
    var settings: String?
    /// The last line of the card at a medium zoom. Nil draws the usual line.
    var line: String?
    /// Draws the card as with the pointer on it.
    var isHovered = false
    let content: AnyView
}

/// The stand-ins of a board. Only the live preview on the Customize page puts
/// them in the environment. A class, so that the environment compares it by
/// identity.
@Observable
final class CanvasCardStandIns {
    private let cards: [CanvasCardID: CanvasCardStandIn]

    init(_ cards: [CanvasCardID: CanvasCardStandIn]) { self.cards = cards }

    subscript(id: CanvasCardID) -> CanvasCardStandIn? { cards[id] }
}
