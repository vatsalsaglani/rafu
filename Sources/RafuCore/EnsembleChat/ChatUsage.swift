import Foundation

/// The token figures a program recorded.
public struct ChatUsage: Hashable, Sendable {
    public let tokens: Int
    /// The size of the context window. Nil when the program does not record it;
    /// Rafu then shows no percentage.
    public let contextWindow: Int?
    /// How much of the account limit is used, from 0 to 100.
    public let limitPercent: Double?

    public init(tokens: Int, contextWindow: Int? = nil, limitPercent: Double? = nil) {
        self.tokens = tokens
        self.contextWindow = contextWindow
        self.limitPercent = limitPercent
    }
}
