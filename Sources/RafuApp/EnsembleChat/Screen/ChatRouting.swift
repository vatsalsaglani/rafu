import Foundation
import RafuCore

/// Where the text in the composer goes.
nonisolated enum ChatRoute: Equatable, Sendable {
    /// There is no agent.
    case none
    /// To the open agent, which can ask other agents to help.
    case openAgent(ChatAgentEntry)
    /// To the one agent that the text names.
    case direct(ChatAgentEntry)
    /// The text has a name that more than one agent has. The user must choose.
    case ambiguous([ChatAgentEntry])

    /// Nil when nothing can be sent.
    var target: ChatAgentEntry? {
        switch self {
        case .none, .ambiguous: nil
        case .openAgent(let agent), .direct(let agent): agent
        }
    }
}

/// Finds the agent that a message is for. It uses `ChatAgentEntry.mention`
/// only: a name that is almost correct is not a name.
nonisolated enum ChatRouting {
    /// The names in the text, each one time and with no `@`.
    static func names(in text: String) -> [String] {
        var names: [String] = []
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            // "me@codex" is an address and not a name.
            guard character == "@", !(previous.map(isNameCharacter) ?? false) else {
                previous = character
                continue
            }
            let end = text[index...].firstIndex { !isNameCharacter($0) } ?? text.endIndex
            let name = key(String(text[index..<end]))
            if !name.isEmpty, !names.contains(name) { names.append(name) }
            previous = end > index ? text[text.index(before: end)] : character
            index = end
        }
        return names
    }

    /// - Parameter chosen: The answer of the user to an ambiguous name.
    static func route(
        names: [String], agents: [ChatAgentEntry], open: ChatAgentEntry?, chosen: CanvasCardID?
    ) -> ChatRoute {
        let matches = names.map { name in agents.filter { key($0.mention) == name } }
            .filter { !$0.isEmpty }
        guard matches.count == 1, let named = matches.first else {
            return open.map(ChatRoute.openAgent) ?? .none
        }
        if named.count == 1 { return .direct(named[0]) }
        if let agent = named.first(where: { $0.id == chosen }) { return .direct(agent) }
        return .ambiguous(named)
    }

    /// The name that the user types now: the text after an `@` at the end.
    static func partialName(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        let name = text[text.index(after: at)...]
        guard name.allSatisfy(isNameCharacter) else { return nil }
        if at > text.startIndex, isNameCharacter(text[text.index(before: at)]) { return nil }
        return folded(String(name))
    }

    /// The agents for the `@` list. Empty when the name is complete.
    static func suggestions(for partialName: String?, agents: [ChatAgentEntry])
        -> [ChatAgentEntry]
    {
        guard let partialName, !agents.contains(where: { key($0.mention) == partialName }) else {
            return []
        }
        return agents.filter {
            key($0.mention).hasPrefix(partialName) || key($0.name).hasPrefix(partialName)
                || key(ChatAgentText.shownName($0)).hasPrefix(partialName)
        }
    }

    /// The text with the name at its end replaced by the full name.
    static func completing(_ text: String, with agent: ChatAgentEntry) -> String {
        guard let at = text.lastIndex(of: "@") else { return text }
        return text[..<at] + "@" + agent.mention.drop { $0 == "@" } + " "
    }

    /// The one agent with this name or mention. Nil when there is none, or
    /// more than one.
    static func agent(named name: String, in agents: [ChatAgentEntry]) -> ChatAgentEntry? {
        let wanted = key(name)
        let matches = agents.filter { key($0.name) == wanted || key($0.mention) == wanted }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The other agent of a message: by its card, then by its name. Nil when
    /// more than one agent has the name.
    static func peer(of message: ChatPeerMessage, in agents: [ChatAgentEntry]) -> ChatAgentEntry? {
        let card = message.peerCardID ?? UUID(uuidString: message.peerName)
        return agents.first { $0.id.rawValue == card } ?? agent(named: message.peerName, in: agents)
    }

    /// The parts of the text that name one of the agents, with the `@`.
    static func mentions(in text: String, agents: [ChatAgentEntry]) -> [Range<String.Index>] {
        let known = Set(agents.map { key($0.mention) })
        var ranges: [Range<String.Index>] = []
        var index = text.startIndex
        while let at = text[index...].firstIndex(of: "@") {
            let start = text.index(after: at)
            let end = text[start...].firstIndex { !isNameCharacter($0) } ?? text.endIndex
            let isWord = at == text.startIndex || !isNameCharacter(text[text.index(before: at)])
            if isWord, known.contains(key(String(text[start..<end]))) { ranges.append(at..<end) }
            index = end
        }
        return ranges
    }

    /// A mention holds letters, digits and hyphens only.
    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-"
    }

    private static func key(_ name: String) -> String {
        folded(name).trimmingCharacters(in: CharacterSet(charactersIn: "@-"))
    }

    private static func folded(_ name: String) -> String {
        name.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .lowercased()
    }
}
