import Foundation
import Observation
import RafuCore

/// The text in a line that Rafu types to start or to tell an agent, and who
/// wrote it. The session file has the text but not its author.
nonisolated struct ChatTypedPrompt: Equatable, Sendable {
    let author: ChatPendingMessage.Author
    let text: String
}

extension ChatTypedPrompt: ChatRedactedDescription {
    var redactedSummary: String { "ChatTypedPrompt(\(text.utf8.count) bytes)" }
}

/// The prompts that Rafu typed, for each agent card. It keeps them also while no
/// chat is open, so that a chat which opens later knows the author. In memory
/// only, with hard limits: never saved and never logged.
@Observable
@MainActor
final class ChatTypedPrompts {
    static let shared = ChatTypedPrompts()
    static let cardLimit = 32
    static let promptLimit = 8

    private var prompts: [CanvasCardID: [ChatPendingMessage]] = [:]

    /// Call it when the line is in the terminal, not when it is queued.
    func record(_ prompt: ChatTypedPrompt, for card: CanvasCardID, now: Date = Date()) {
        let message = ChatPendingMessage(text: prompt.text, author: prompt.author, sentAt: now)
        prompts[card] = ((prompts[card] ?? []) + [message]).suffix(Self.promptLimit)
        while prompts.count > Self.cardLimit,
            let oldest = prompts.min(by: { Self.newest($0.value) < Self.newest($1.value) })
        {
            prompts[oldest.key] = nil
        }
    }

    func messages(for card: CanvasCardID) -> [ChatPendingMessage] { prompts[card] ?? [] }

    private static func newest(_ messages: [ChatPendingMessage]) -> Date {
        messages.last?.sentAt ?? .distantPast
    }
}
