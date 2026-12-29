import Observation

/// The titles of the conversations that Rafu reads now, for a card on the board
/// that shows no conversation. In memory only.
@Observable
@MainActor
final class ChatConversationTitles {
    static let shared = ChatConversationTitles()

    private(set) var titles: [CanvasCardID: String] = [:]

    func set(_ title: String?, card: CanvasCardID) {
        if titles[card] != title { titles[card] = title }
    }
}
