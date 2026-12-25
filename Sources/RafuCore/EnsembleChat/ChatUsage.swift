import Foundation

/// The token figures a program recorded.
public struct ChatUsage: Hashable, Sendable {
    /// What the figures are about. No program gives a total for the conversation.
    public enum Scope: Hashable, Sendable {
        case lastCall
        case lastTurn
    }

    public let tokens: Int
    /// The size of the context window. Nil when the program does not record it;
    /// Rafu then shows no percentage.
    public let contextWindow: Int?
    /// How much of the account limit is used, from 0 to 100.
    public let limitPercent: Double?

    // The parts do not overlap. A part is nil when the program does not record it.

    /// The input that did not come from the cache.
    public let input: Int?
    public let cacheRead: Int?
    public let cacheWrite: Int?
    /// With the reasoning, when the program counts that.
    public let output: Int?
    public let scope: Scope

    public init(
        tokens: Int, contextWindow: Int? = nil, limitPercent: Double? = nil, input: Int? = nil,
        cacheRead: Int? = nil, cacheWrite: Int? = nil, output: Int? = nil, scope: Scope = .lastCall
    ) {
        self.tokens = tokens
        self.contextWindow = contextWindow
        self.limitPercent = limitPercent
        self.input = input
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.output = output
        self.scope = scope
    }

    /// For a program whose input includes the cached input. Nil when a figure is
    /// missing, or when the two do not fit together.
    static func newInput(_ input: Int?, cached: Int?) -> Int? {
        guard let input, let cached, cached <= input else { return nil }
        return input - cached
    }
}
