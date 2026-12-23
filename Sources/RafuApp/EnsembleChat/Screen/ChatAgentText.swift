import RafuCore

/// The words for one agent, the same in the rail, the header and VoiceOver.
nonisolated enum ChatAgentText {
    /// Nil when Rafu does not know the state.
    static func state(_ agent: ChatAgentEntry) -> String? {
        if let status = agent.status { return status.word }
        return agent.controllerID == nil ? "Not running" : nil
    }

    static func startedBy(_ origin: ChatAgentOrigin) -> String? {
        switch origin {
        case .user: "started by you"
        case .agent(let name): "started by \(name)"
        case .unknown: nil
        }
    }

    /// "Claude Code · started by you · 38% context used"
    static func subtitle(_ agent: ChatAgentEntry, usage: String?) -> String {
        [agent.cli.displayName, startedBy(agent.startedBy), usage]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// The tooltip and the VoiceOver value of a rail icon.
    static func summary(_ agent: ChatAgentEntry, unreadCount: Int) -> String {
        [
            state(agent), unreadCount > 0 ? "\(unreadCount) new" : nil, agent.cli.displayName,
            startedBy(agent.startedBy),
        ]
        .compactMap(\.self).joined(separator: ", ")
    }

    /// A number for each agent that has the same program as another one, so
    /// that two equal icons are not the same. From 1, in list order.
    static func programNumbers(_ agents: [ChatAgentEntry]) -> [CanvasCardID: Int] {
        var numbers: [CanvasCardID: Int] = [:]
        for (_, same) in Dictionary(grouping: agents, by: \.cli) where same.count > 1 {
            for (index, agent) in same.enumerated() { numbers[agent.id] = index + 1 }
        }
        return numbers
    }
}
