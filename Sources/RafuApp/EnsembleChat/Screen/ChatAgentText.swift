import Foundation
import RafuCore

/// The words for one agent, the same in the rail, the header and VoiceOver.
nonisolated enum ChatAgentText {
    /// The name of an agent. Each new terminal node has the title "Terminal",
    /// which tells the user nothing, so the program gives the name then.
    static func displayName(title: String, cli: ConductorCLIID) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title == "Terminal" ? cli.displayName : title
    }

    /// Nil when Rafu does not know the state.
    static func state(_ agent: ChatAgentEntry) -> String? {
        if let status = agent.status { return status.label }
        if agent.isStarting { return "Starting" }
        return agent.runState == .running ? nil : "Not running"
    }

    /// The name to show for another agent. `raw` can be a `@mention` or a title.
    /// "Terminal" is the title of a node with no name: it names nobody.
    static func peerName(_ raw: String, peer: ChatAgentEntry?) -> String {
        if let peer { return peer.name }
        let name = raw.drop { $0 == "@" }.lowercased()
        return name == "terminal" || UUID(uuidString: raw) != nil ? "another agent" : raw
    }

    static func startedBy(_ origin: ChatAgentOrigin) -> String? {
        switch origin {
        case .user: "started by you"
        case .agent(let name): "started by \(name)"
        case .unknown: nil
        }
    }

    /// "Claude Code · Opus 5.6 · High · started by you"
    static func subtitle(_ agent: ChatAgentEntry, settings: String? = nil) -> String {
        [agent.cli.displayName, settings, startedBy(agent.startedBy)]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// The words before and after the speed tag, which is beside the model.
    static func subtitleParts(_ agent: ChatAgentEntry, settings: String?) -> (String, String?) {
        (
            [agent.cli.displayName, settings].compactMap(\.self).joined(separator: " · "),
            startedBy(agent.startedBy)
        )
    }

    /// The tooltip and the VoiceOver value of a rail icon.
    static func summary(
        _ agent: ChatAgentEntry, unreadCount: Int, work: AgentBackgroundWork = AgentBackgroundWork()
    ) -> String {
        [
            state(agent), unreadCount > 0 ? "\(unreadCount) new" : nil,
            running(work),
            agent.cli.displayName, startedBy(agent.startedBy),
        ]
        .compactMap(\.self).joined(separator: ", ")
    }

    /// "1 subagent, 2 commands running". Nil when nothing runs.
    static func running(_ work: AgentBackgroundWork) -> String? {
        work.words.map { $0 + " running" }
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
