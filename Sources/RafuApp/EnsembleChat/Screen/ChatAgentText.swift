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

    /// The user or an agent chose this name: it is not the name of a program,
    /// which each new node gets.
    static func isOwnName(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !TerminalNaming.isAutomaticGroupName(name)
            && !ConductorCLIID.allCases.contains { $0.displayName == name }
    }

    /// The name to show: the own name of the card, else the title of the
    /// conversation, else the name of the program.
    static func shownName(_ agent: ChatAgentEntry) -> String {
        isOwnName(agent.name) ? agent.name : agent.conversationTitle ?? agent.name
    }

    /// The title of the conversation, when `shownName` is another one.
    static func secondTitle(_ agent: ChatAgentEntry) -> String? {
        agent.conversationTitle.flatMap { $0 == shownName(agent) ? nil : $0 }
    }

    /// `shownName` for a small place: a title is cut to 24 characters.
    static func shortName(_ agent: ChatAgentEntry) -> String {
        isOwnName(agent.name) || agent.conversationTitle == nil
            ? shownName(agent) : AgentHistoryText.singleLine(shownName(agent), limit: 24)
    }

    /// `shortName` of each agent. Two of one program with the same title also get
    /// the number that they have in the rail.
    static func shortNames(_ agents: [ChatAgentEntry]) -> [CanvasCardID: String] {
        let numbers = programNumbers(agents)
        var names: [CanvasCardID: String] = [:]
        for agent in agents {
            let name = shortName(agent)
            let isShared =
                agent.conversationTitle != nil
                && agents.contains {
                    $0.id != agent.id && $0.cli == agent.cli && shortName($0) == name
                }
            names[agent.id] = isShared ? numbers[agent.id].map { "\(name) (\($0))" } ?? name : name
        }
        return names
    }

    /// "Release work, Claude Code". For VoiceOver and the tooltip in the rail.
    static func spokenName(_ agent: ChatAgentEntry) -> String {
        [shownName(agent), secondTitle(agent), agent.cli.displayName].compactMap(\.self)
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .joined(separator: ", ")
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
        [program(agent), settings, startedBy(agent.startedBy)]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// The words before and after the speed tag, which is beside the model.
    static func subtitleParts(_ agent: ChatAgentEntry, settings: String?) -> (String, String?) {
        (
            [program(agent), settings].compactMap(\.self).joined(separator: " · "),
            startedBy(agent.startedBy)
        )
    }

    /// "Claude Code", and the title when the card has a name of its own. The title
    /// is short, so that the model stays in view.
    private static func program(_ agent: ChatAgentEntry) -> String {
        [
            agent.cli.displayName,
            secondTitle(agent).map { AgentHistoryText.singleLine($0, limit: 40) },
        ]
        .compactMap(\.self).joined(separator: " · ")
    }

    /// The tooltip and the VoiceOver value of a rail icon.
    ///
    /// - Parameter namesProgram: False beside `spokenName`, which has it.
    static func summary(
        _ agent: ChatAgentEntry, unreadCount: Int,
        work: AgentBackgroundWork = AgentBackgroundWork(), namesProgram: Bool = true
    ) -> String {
        [
            state(agent), unreadCount > 0 ? "\(unreadCount) new" : nil,
            running(work),
            namesProgram ? agent.cli.displayName : nil, startedBy(agent.startedBy),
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
