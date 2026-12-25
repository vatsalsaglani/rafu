#if DEBUG
    import Foundation
    import RafuCore

    /// Invented agents and conversations. Together they have each kind of
    /// `ChatEvent`.
    @MainActor
    enum ChatFixtures {
        static let claude = agent(
            "Claude", cli: .claudeCode, program: .claudeCode, status: .working)
        static let codex = agent(
            "Codex", cli: .codex, program: .codex, status: .done, by: .user)
        static let neon = agent(
            "Neon", cli: .antigravity, program: .antigravity, status: .needsYou(.approval),
            by: .agent(name: "Claude"))
        static let grok = agent(
            "Grok", cli: .grokBuild, program: .grokBuild, status: .doneUnread,
            by: .agent(name: "Claude"))
        static let stopped = agent(
            "Codex", cli: .codex, program: .codex, status: nil, runState: .stopped)
        static let agents = [claude, codex, neon, grok]

        static func agent(
            _ name: String, cli: ConductorCLIID, program: ChatProgram?,
            status: AgentCardStatus? = .done, by origin: ChatAgentOrigin = .user,
            runState: ChatAgentRunState = .running
        ) -> ChatAgentEntry {
            ChatAgentEntry(
                cardID: CanvasCardID(), controllerID: runState == .running ? UUID() : nil,
                name: name,
                mention: "@" + name.lowercased().replacing(" ", with: "-"), cli: cli,
                program: program, status: status, startedBy: origin,
                runState: runState, startedProgram: cli, isAgentSeen: status != nil)
        }

        /// A time on one fixed day, in minutes after its start.
        nonisolated static func time(_ minutes: Int) -> Date {
            Date(timeIntervalSince1970: 1_798_020_000 + Double(minutes) * 60)
        }

        /// Events with rising lines and times.
        nonisolated static func events(
            _ kinds: [ChatEvent.Kind], session: String = "fixture", hasTimes: Bool = true
        ) -> [ChatEvent] {
            kinds.enumerated().map { index, kind in
                ChatEvent(
                    id: ChatEvent.ID(sessionID: session, line: UInt64(index)),
                    order: UInt64(index), timestamp: hasTimes ? time(index) : nil, kind: kind)
            }
        }

        static func conversations() -> [CanvasCardID: ChatFixtureConversation] {
            [
                claude.cardID: ChatFixtureConversation(
                    events: events(claudeKinds),
                    pending: [
                        ChatPendingMessage(
                            text: "Check the small sizes again.", sentAt: time(30))
                    ],
                    droppedCount: 12, capabilities: .verified(for: .claudeCode)),
                codex.cardID: ChatFixtureConversation(
                    events: events(codexKinds),
                    pending: [
                        ChatPendingMessage(
                            text: "Is the lint clean?", sentAt: time(3), state: .unconfirmed)
                    ],
                    capabilities: .verified(for: .codex), unreadCount: 3),
                neon.cardID: ChatFixtureConversation(
                    events: events(neonKinds), capabilities: .verified(for: .antigravity)),
                grok.cardID: ChatFixtureConversation(
                    events: events(grokKinds, hasTimes: false),
                    capabilities: .verified(for: .grokBuild), unreadCount: 1),
            ]
        }

        nonisolated static let claudeKinds: [ChatEvent.Kind] = [
            .sessionBoundary(.started),
            .userMessage(
                text: "Redesign the orb in the status bar. Three states. Keep it calm.",
                attachments: [
                    ChatAttachmentRef(path: "/tmp/orb sketch.png", kind: .image)
                ].compactMap(\.self)),
            .thinking(text: nil),
            .step(
                ChatStep(
                    callID: "read", toolName: "Read", summary: "OrbView.swift",
                    detail: "Sources/App/OrbView.swift", result: ChatStepResult(text: "142 lines"))),
            .step(
                ChatStep(
                    callID: "find", toolName: "Grep", summary: "each place that draws the orb",
                    result: ChatStepResult(text: "4 files", isTruncated: true),
                    subagentLabel: "Sonnet")),
            .step(
                ChatStep(
                    callID: "test", toolName: "Bash", summary: "swift test --filter Orb",
                    detail: "swift test --filter Orb",
                    result: ChatStepResult(text: "212 pass, 3 fail"), isError: true)),
            .step(ChatStep(callID: "edit", toolName: "Edit", summary: "OrbLayout.swift")),
            .agentReply(
                text: """
                    The three failures have **one cause**: the ring width is fixed at 1 pt.

                    - Below 13 pt the ring is not visible.
                    - The label moves when the state changes.

                    ```swift
                    let ringWidth = max(1.5, size / 9)
                    ```
                    """),
            .peerMessage(
                ChatPeerMessage(
                    direction: .sent, peerName: "Codex",
                    text: "When the tests end, send me the failures by suite.", state: .delivered,
                    form: .bridgeLog)),
            .peerMessage(
                ChatPeerMessage(
                    direction: .received, peerName: "Codex",
                    text: "212 pass, 3 fail. All 3 are in OrbLayoutTests.", state: .delivered,
                    form: .channelUserLine)),
            .peerMessage(
                ChatPeerMessage(
                    direction: .sent, peerName: "Neon",
                    text: "Use 1.5 pt as the minimum in the motion study.", state: .held,
                    form: .bridgeLog)),
            .compaction(summary: "The orb has three states. The ring width is the open question."),
            .usage(ChatUsage(tokens: 41_200)),
            .agentReply(text: "I change the width rule now."),
        ]

        nonisolated static let codexKinds: [ChatEvent.Kind] = [
            .userMessage(text: "Run the orb tests and tell me what fails.", attachments: []),
            .step(
                ChatStep(
                    callID: "1", toolName: "shell", summary: "swift test --filter Orb",
                    result: ChatStepResult(text: "212 pass, 3 fail"))),
            .agentReply(text: "3 tests fail. All are in `OrbLayoutTests`."),
            .notice("Codex changed to a different model for this turn."),
            .usage(ChatUsage(tokens: 62_000, contextWindow: 270_000, limitPercent: 22)),
        ]

        nonisolated static let neonKinds: [ChatEvent.Kind] = [
            .peerMessage(
                ChatPeerMessage(
                    direction: .received, peerName: "Claude",
                    text: "Make a motion study as one web page.", state: .delivered,
                    form: .receiveToolResult)),
            .thinking(text: "The page must work with no network. One file is enough."),
            .taskList([
                ChatTask(title: "Read the brief", state: .completed),
                ChatTask(title: "Make the page", state: .inProgress),
                ChatTask(title: "Check Reduce Motion", state: .pending),
            ]),
            .agentReply(text: "The page is ready. I ask for your approval to add it."),
        ]

        nonisolated static let grokKinds: [ChatEvent.Kind] = [
            .sessionBoundary(.cleared(previous: nil)),
            .step(ChatStep(callID: nil, toolName: "read_file", summary: "OrbView.swift")),
            .agentReply(text: "The contrast is sufficient in the three designs."),
        ]
    }
#endif
