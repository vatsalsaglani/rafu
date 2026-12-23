import Foundation

// Ensemble Chat contract. These value types are shared by the live reader, the
// message bridge and the chat interface. Message text stays in memory, bounded:
// no type here that holds text is `Codable`, and none prints its text.

/// The agent programs a chat can show.
public enum ChatProgram: String, CaseIterable, Hashable, Sendable {
    case claudeCode
    case codex
    case antigravity
    case grokBuild

    public var historyProvider: AgentHistoryProvider {
        switch self {
        case .claudeCode: .claudeCode
        case .codex: .codex
        case .antigravity: .antigravity
        case .grokBuild: .grokBuild
        }
    }

    public var hookProvider: AgentHookProvider {
        switch self {
        case .claudeCode: .claude
        case .codex: .codex
        case .antigravity: .agy
        case .grokBuild: .grok
        }
    }

    public init(_ provider: AgentHistoryProvider) {
        switch provider {
        case .claudeCode: self = .claudeCode
        case .codex: self = .codex
        case .antigravity: self = .antigravity
        case .grokBuild: self = .grokBuild
        }
    }

    public init(_ provider: AgentHookProvider) {
        switch provider {
        case .claude: self = .claudeCode
        case .codex: self = .codex
        case .agy: self = .antigravity
        case .grok: self = .grokBuild
        }
    }

    public var displayName: String { historyProvider.displayName }
}
