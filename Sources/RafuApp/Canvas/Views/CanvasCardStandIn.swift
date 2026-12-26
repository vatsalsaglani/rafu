import RafuCore
import SwiftUI

/// Values for a terminal card that has no terminal.
struct CanvasCardStandIn {
    let cli: ConductorCLIID
    let status: AgentCardStatus
    /// "2m". The header hides it on a narrow card, as for a live terminal.
    var elapsed: String?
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
