import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// What a user says to an agent, as the calls that an agent makes for it, and
/// what the Ensemble looks like after them. The calls go the same way as in the
/// app: from the bridge, through Agent control, to the board.
@Suite("What the user says to an agent")
@MainActor
struct CanvasAgentSentenceTests {
    @MainActor private final class Typed { var all: [String] = [] }

    private let fixture: CanvasAgentFixture
    private let store = MemoryResumeStore()
    private let resumes: CanvasAgentResumes
    private let modes: CanvasViewModeStore
    private let root: URL
    private var board: CanvasBoardState { fixture.board }
    private var session: WorkspaceSession { fixture.session }
    private var plan: CanvasCardID { fixture.cards[1].id }
    private var center: CanvasAgentCenter { .shared }

    init() async throws {
        fixture = try await CanvasAgentFixture()
        root = try #require(fixture.session.rootURL)
        modes = CanvasViewModeStore(
            defaults: try #require(
                UserDefaults(suiteName: TestDefaultsSuite.name("dev.rafu.agent-sentences"))))
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { _, _ in nil }
        parts.hasFile = { _, _, _ in true }
        let root = root
        parts.file = { _, id, _ in root.appending(path: "\(id).jsonl") }
        parts.terminals = { [] }
        parts.folder = { _ in root.path }
        parts.locations = AgentHistoryLocations(
            claudeProjectsDirectory: root, codexHomeDirectory: root)
        resumes = CanvasAgentResumes(store: store, parts: parts)
        fixture.session.presentCanvasBoard(fixture.board)
        board.setAgentControlMode(.allow)
    }

    // MARK: Help

    /// An agent that the user added. `isLive`: its terminal runs.
    @discardableResult
    private func addAgent(
        _ title: String, _ cli: ConductorCLIID, _ program: ChatProgram, isLive: Bool = true
    ) async throws -> CanvasCardID {
        var group = TerminalGroupID()
        if isLive {
            let spec = TerminalProcessSpec(
                executableURL: URL(filePath: "/usr/bin/false"), arguments: [],
                currentDirectoryPath: "/tmp", environment: [:], roleBadge: "Agent")
            group =
                try session.terminal.createLiveGroup(
                    instantiation: .process(spec: spec, kind: .directAgentTerminal(provider: cli)),
                    reservation: try session.terminal.reserveLiveSessionCapacity(1)
                ).id
        }
        let card = try board.add(title: title, content: .terminal(groupID: group))
        board.refreshResources { document in
            for index in document.cards.indices where document.cards[index].id == card {
                document.cards[index].startedBy = .user(cli)
            }
        }
        await store.save(
            ChatResumePointer(
                boardID: board.id.rawValue, cardID: card.rawValue, program: program,
                sessionID: "\(program)-1", folder: root.path,
                account: ChatResumePointer.defaultAccount, savedAt: Date()))
        return card
    }

    private func isLive(_ id: CanvasCardID) -> Bool {
        guard case .terminal(let group)? = card(id)?.content else { return false }
        return session.terminal.terminalGroup(group)?.panes.first?.status == .live
    }

    private func card(_ id: CanvasCardID) -> CanvasCard? { board.cards.first { $0.id == id } }

    private func key(_ id: CanvasCardID) -> String { id.rawValue.uuidString }

    private func run(_ body: @MainActor (Typed) async throws -> Void) async throws {
        let typed = Typed()
        let seams = CanvasTerminalStarter.DrainSeams(
            isReady: { _ in true },
            send: { _, line in
                typed.all.append(line)
                return true
            })
        try await CanvasAgentResumes.$override.withValue(resumes) {
            try await CanvasAgentActions.$viewModesOverride.withValue(modes) {
                try await CanvasAgentActions.$textHasKeysOverride.withValue(false) {
                    try await CanvasAgentActions.$resumeStep.withValue({ await Task.yield() }) {
                        try await CanvasTerminalStarter.$confirmSteps.withValue(1) {
                            try await CanvasTerminalStarter.$drainSeams.withValue(seams) {
                                try await body(typed)
                            }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    private func done(_ tool: String, _ arguments: [String: Any] = [:]) async throws
        -> CanvasAgentToolResult
    {
        let response = try await fixture.call(tool, arguments)
        #expect(response.error == nil, "\(tool): \(response.error ?? "")")
        #expect(center.approvals(for: board.id).isEmpty)
        return try #require(response.toolResult)
    }

    /// One question, then the answer. It gives the text of the question.
    private func asked(
        _ tool: String, _ arguments: [String: Any],
        _ choice: CanvasAgentApprovalChoice = .once,
        before: @MainActor (CanvasAgentApproval) throws -> Void = { _ in }
    ) async throws -> (response: CanvasBridgeResponse, question: String) {
        let task = Task { try await fixture.call(tool, arguments) }
        let approval = try #require(await fixture.pendingApproval())
        #expect(center.approvals(for: board.id).count == 1)
        let question = ([approval.call.actionTitle] + approval.summary).joined(separator: "\n")
        try before(approval)
        center.decide(approval.id, choice)
        return (try await task.value, question)
    }

    private func refusedInOff(_ tool: String, _ arguments: [String: Any]) async throws {
        let mode = board.agentControlMode
        board.setAgentControlMode(.off)
        #expect(try await fixture.call(tool, arguments).error == CanvasAgentPolicy.offMessage)
        #expect(center.approvals(for: board.id).isEmpty)
        board.setAgentControlMode(mode)
    }

    // MARK: Stop

    @Test("\"Stop Codex\": its node and its conversation stay, and a resume continues it")
    func stopOne() async throws {
        let codex = try await addAgent("Codex", .codex, .codex)
        let grok = try await addAgent("Grok", .grokBuild, .grokBuild)
        try await run { typed async throws in
            let before = try #require(card(codex))
            let result = try await done("agents_stop", ["node_ids": [key(codex)]])
            #expect(result.message?.contains("Stopped 1 agent: \"Codex\".") == true)
            #expect(result.message?.contains("agents_resume") == true)
            #expect(!isLive(codex) && isLive(grok))
            #expect(card(codex) == before)
            let nodes = try await done("ensemble_describe").nodes
            #expect(nodes?.first { $0.id == key(codex) }?.state == "stopped")
            #expect(
                await store.resumePointers(boardID: board.id.rawValue)
                    .contains { $0.cardID == codex.rawValue && $0.sessionID == "codex-1" })
            let again = try await done("agents_stop", ["node_ids": [key(codex)]])
            #expect(again.message?.contains("is not running") == true)
            try await done("agents_resume", ["node_ids": [key(codex)]])
            #expect(await waitUntil { typed.all == ["codex resume codex-1"] })
            #expect(card(codex)?.title == "Codex")
        }
    }

    @Test("\"Stop all agents\": one question names them, the caller and a plain shell stay")
    func stopAll() async throws {
        let codex = try await addAgent("Codex", .codex, .codex)
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        let group = try session.terminal.createLiveGroup(
            instantiation: .ordinaryShell(
                startingDirectory: "/tmp", shell: shell, profile: profile))
        let server = try board.add(title: "Server", content: .terminal(groupID: group.id))
        try await run { _ async throws in
            try await refusedInOff("agents_stop", ["all": true])
            board.setAgentControlMode(.ask)
            let denied = try await asked("agents_stop", ["all": true], .deny)
            #expect(denied.response.error != nil && isLive(codex))
            var late: CanvasCardID?
            let (response, question) = try await asked("agents_stop", ["all": true]) { approval in
                #expect(!approval.allowsAlways)
                // One that comes after the question is not in it.
                late = try board.add(
                    title: "Late", content: try #require(card(codex)).content)
            }
            #expect(question.contains("Agents: Codex (Codex)"))
            #expect(!question.contains("Lead") && !question.contains("Server"))
            #expect(response.toolResult?.message?.contains("Your own terminal") == true)
            #expect(!isLive(codex) && isLive(server) && isLive(fixture.cards[0].id))
            #expect(late != nil)
        }
    }

    @Test("An agent never stops or removes itself, and no question comes")
    func neverItself() async throws {
        board.setAgentControlMode(.ask)
        let own = key(fixture.cards[0].id)
        #expect(
            try await fixture.call("agents_stop", ["node_ids": [own]]).error
                == CanvasAgentActions.ownStopMessage)
        #expect(
            try await fixture.call("node_remove", ["node_ids": [key(plan), own]]).error
                == CanvasAgentActions.ownRemoveMessage)
        #expect(center.approvals(for: board.id).isEmpty)
        #expect(isLive(fixture.cards[0].id) && card(plan) != nil)
    }

    @Test("\"Restart Grok with a new conversation\"")
    func restartNew() async throws {
        let grok = try await addAgent("Grok", .grokBuild, .grokBuild)
        try await run { typed async throws in
            board.setAgentControlMode(.ask)
            let stop = try await asked("agents_stop", ["node_ids": [key(grok)]])
            #expect(stop.response.error == nil)
            let start = try await asked(
                "terminal_start", ["node_id": key(grok), "start": "new_conversation"])
            #expect(start.response.error == nil)
            #expect(await waitUntil { typed.all == ["grok"] })
        }
    }

    // MARK: Links and the board

    @Test("\"Pause all links\", and Live again")
    func pauseAll() async throws {
        let codex = try await addAgent("Codex", .codex, .codex)
        let grok = try await addAgent("Grok", .grokBuild, .grokBuild)
        let edges = [codex, grok].map {
            CanvasConnection(from: fixture.cards[0].id, to: $0, behavior: .session)
        }
        try board.edit { $0.connections += edges }
        try await run { _ async throws in
            @MainActor func enabled() -> [Bool] {
                edges.map { CanvasLiveBridge.shared.isEnabled($0.id, in: board) }
            }
            try await done("link_set_state", ["all": true, "state": "live"])
            #expect(enabled() == [true, true])
            try await refusedInOff("link_set_state", ["all": true, "state": "paused"])
            #expect(enabled() == [true, true])
            board.setAgentControlMode(.ask)
            let (response, question) = try await asked(
                "link_set_state", ["all": true, "state": "paused"])
            #expect(question.contains("Lead – Codex") && question.contains("Lead – Grok"))
            #expect(response.toolResult?.message == "2 links are paused.")
            #expect(enabled() == [false, false])
            // Nothing to change: no question.
            try await done("link_set_state", ["all": true, "state": "paused"])
        }
    }

    @Test("\"Tidy up the board\", \"rename this Ensemble\", \"undo what you just did\"")
    func editBoard() async throws {
        try board.edit { document in
            document.cards[0].rect.x = 9_000
            document.cards[0].rect.y = -4_000
        }
        let messy = board.cards
        try await run { _ async throws in
            try await done("ensemble_edit", ["action": "tidy_up"])
            #expect(board.cards != messy)
            try await done("ensemble_edit", ["action": "undo"])
            #expect(board.cards == messy)
            try await done("ensemble_edit", ["action": "rename", "title": "Release"])
            #expect(board.title == "Release")
            // The change of the user stays.
            try board.edit { $0.cards[1].title = "Mine" }
            #expect(
                try await fixture.call("ensemble_edit", ["action": "undo"]).error
                    == CanvasAgentActions.notYourChangeMessage)
            #expect(board.title == "Release" && board.cards[1].title == "Mine")
            board.performUndo()
            // The user took a change back: that also is a change of the user.
            #expect(
                try await fixture.call("ensemble_edit", ["action": "undo"]).error
                    == CanvasAgentActions.notYourChangeMessage)
        }
    }

    @Test("Undo takes back a note text, and never what the user wrote after it")
    func undoNote() async throws {
        try await run { _ async throws in
            let note = try #require(card(plan))
            let buffer = try #require(session.canvasResources[board.id]?.note(for: note))
            let old = buffer.markdown
            try await done("note_write", ["node_id": key(plan), "mode": "append", "text": "agent"])
            #expect(buffer.markdown != old)
            try await done("ensemble_edit", ["action": "undo"])
            #expect(buffer.markdown == old)

            try await done("note_write", ["node_id": key(plan), "mode": "append", "text": "agent"])
            buffer.textView.insertText("user", replacementRange: NSRange(location: 0, length: 0))
            let kept = buffer.markdown
            #expect(
                try await fixture.call("ensemble_edit", ["action": "undo"]).error?.contains(
                    "The user changed") == true)
            #expect(buffer.markdown == kept)

            // A new note that the user wrote in does not go away.
            let made = try await done("note_create", ["title": "New", "markdown": "a"])
            let id = try #require(made.nodeID.flatMap(UUID.init(uuidString:)))
            let added = try #require(card(CanvasCardID(rawValue: id)))
            let new = try #require(session.canvasResources[board.id]?.note(for: added))
            new.textView.insertText("user", replacementRange: NSRange(location: 0, length: 0))
            #expect(
                try await fixture.call("ensemble_edit", ["action": "undo"]).error?.contains(
                    "The user changed") == true)
            #expect(card(added.id) != nil)
        }
    }

    @Test("Undo never takes a terminal away, and the change of another agent stays")
    func undoLimits() async throws {
        try await run { _ async throws in
            let made = try await done("terminal_create", ["title": "Shell"])
            let count = board.cards.count
            #expect(
                try await fixture.call("ensemble_edit", ["action": "undo"]).error?.contains(
                    try #require(made.nodeID)) == true)
            #expect(board.cards.count == count)
            // Another agent changes the board.
            let other = CanvasEditAuthor(controllerID: UUID(), action: "x")
            try CanvasEditAuthor.$current.withValue(other) {
                try board.edit { $0.title = "Theirs" }
            }
            #expect(
                try await fixture.call("ensemble_edit", ["action": "undo"]).error
                    == CanvasAgentActions.notYourChangeMessage)
            #expect(board.title == "Theirs")
        }
    }

    @Test("\"Remove the finished terminals\": one question, one Undo step")
    func removeMany() async throws {
        let codex = try await addAgent("Codex", .codex, .codex)
        let grok = try await addAgent("Grok", .grokBuild, .grokBuild)
        let ids = [codex, grok].map(key)
        try await run { _ async throws in
            try await refusedInOff("node_remove", ["node_ids": ids])
            board.setAgentControlMode(.ask)
            let (response, question) = try await asked("node_remove", ["node_ids": ids])
            #expect(question.contains("Remove 2 nodes"))
            #expect(question.contains("Codex (terminal)") && question.contains("Grok (terminal)"))
            #expect(response.toolResult?.message?.contains("ensemble_edit") == true)
            #expect(card(codex) == nil && card(grok) == nil)
            board.setAgentControlMode(.allow)
            try await done("ensemble_edit", ["action": "undo"])
            #expect(card(codex) != nil && card(grok) != nil && !isLive(codex))
        }
    }

    @Test("\"Group these cards in a frame\" and \"find the card about scoring\"")
    func selectionAndSearch() async throws {
        let rules = try board.add(
            title: "Rules", content: .note(snapshot: "# Rules\nThe scoring uses fan."))
        try await run { _ async throws in
            board.select([plan, rules])
            let nodes = try await done("ensemble_describe").nodes ?? []
            let selected = nodes.filter { $0.selected == true }.map(\.id)
            #expect(Set(selected) == [key(plan), key(rules)])
            try await done("frame_create", ["title": "Game", "member_ids": selected])
            let frame = try await done("ensemble_describe").nodes?.first { $0.kind == "frame" }
            #expect(frame?.memberIDs.map(Set.init) == Set(selected))

            let found = try await done("ensemble_describe", ["query": "scoring"])
            #expect(found.nodes?.map(\.id) == [key(rules)])
            #expect(found.nodes?.first?.match?.contains("scoring uses fan") == true)
            #expect(try await done("ensemble_describe", ["query": "zebra"]).nodes?.isEmpty == true)
        }
    }

    // MARK: Notes

    @Test("\"Make a cover for this note and set an icon\"")
    func noteLook() async throws {
        try await run { _ async throws in
            try await done(
                "node_update", ["node_id": key(plan), "cover": "dusk", "icon": "star.fill"])
            #expect(card(plan)?.noteCover == "dusk" && card(plan)?.noteIcon == "star.fill")
            let node = try await done("ensemble_describe").nodes?.first { $0.id == key(plan) }
            #expect(node?.cover == "dusk" && node?.icon == "star.fill")
            // An emoji goes in the title, as when the user picks one.
            try await done("node_update", ["node_id": key(plan), "icon": "🀄️"])
            let buffer = session.canvasResources[board.id]?.note(for: try #require(card(plan)))
            #expect(buffer?.markdown.hasPrefix("# 🀄️ Plan") == true)
            try await done("ensemble_edit", ["action": "undo"])
            #expect(buffer?.markdown.hasPrefix("# Plan") == true)
            try await done("node_update", ["node_id": key(plan), "cover": "none", "icon": "none"])
            #expect(card(plan)?.noteCover == nil && card(plan)?.noteIcon == nil)

            for wrong in [
                ["cover": "../secret.png"], ["cover": "missing.png"], ["icon": "no such icon"],
                ["icon": "not.a.symbol.name"],
            ] {
                let arguments = wrong.merging(["node_id": key(plan)]) { a, _ in a }
                #expect(try await fixture.call("node_update", arguments).error != nil)
            }
            let lead = key(fixture.cards[0].id)
            #expect(
                try await fixture.call("node_update", ["node_id": lead, "cover": "dusk"]).error
                    != nil)
        }
    }

    @Test("\"Put this screenshot in the note\"")
    func pictureInNote() async throws {
        try Data([0x89, 0x50]).write(to: root.appending(path: "shot.png"))
        try await run { _ async throws in
            try await done(
                "note_write",
                [
                    "node_id": key(plan), "mode": "append",
                    "text": "![Shot](shot.png \"width=medium\")",
                ])
            let text = try await done("note_read", ["node_id": key(plan)]).text
            #expect(text?.contains("![Shot](shot.png") == true)
            try await done("node_update", ["node_id": key(plan), "cover": "shot.png"])
            #expect(card(plan)?.noteCover == "file:shot.png")
        }
    }

    // MARK: The view

    @Test("\"Show me Codex\", \"open this beside the chat\", \"close the side panel\"")
    func show() async throws {
        // The chat shows the first agent when the user opened none.
        let first = try await addAgent("Grok", .grokBuild, .grokBuild)
        let codex = try await addAgent("Codex", .codex, .codex)
        try await run { _ async throws in
            let state = EnsembleChatViewStates.shared.state(for: board)
            let tab = session.editorGroupShowingCanvas(board.id)
            board.setAgentControlMode(.ask)
            #expect(try await done("ensemble_describe").view == "board")
            try await done("ensemble_show", ["node_id": key(codex), "place": "chat"])
            #expect(modes.mode(for: board.id) == .chat && state.screen.openCardID == codex)
            try await done("ensemble_show", ["node_id": key(plan), "place": "panel"])
            #expect(state.panel.item == .card(plan))
            let seen = try await done("ensemble_describe")
            #expect(seen.view == "chat" && seen.openAgent == key(codex) && seen.panel == key(plan))
            try await done("ensemble_show", ["place": "panel_closed"])
            #expect(state.panel.item == nil)
            // The words of the user would go to another agent.
            state.screen.draft = "half a sentence"
            #expect(
                try await fixture.call(
                    "ensemble_show", ["node_id": key(first), "place": "chat"]
                ).error?.contains("unsent message") == true)
            // A note is not an agent.
            #expect(
                try await fixture.call(
                    "ensemble_show", ["node_id": key(plan), "place": "chat"]
                ).error?.contains("not an agent") == true)
            #expect(state.screen.openCardID == codex && state.screen.draft == "half a sentence")
            try await done("ensemble_show", ["node_id": key(plan), "place": "board"])
            #expect(modes.mode(for: board.id) == .board && state.pendingReveal == plan)
            #expect(session.editorGroupShowingCanvas(board.id) == tab)
            try await refusedInOff("ensemble_show", ["place": "panel_closed"])
        }
    }

    @Test("A view never takes the keyboard, and another tab stays in front")
    func showKeepsKeyboard() async throws {
        try await run { _ async throws in
            board.visibleSize = CGSize(width: 900, height: 700)
            board.focus(plan)
            #expect(board.contentIsActive)
            let refused = try await fixture.call(
                "ensemble_show", ["node_id": key(plan), "place": "panel"])
            #expect(refused.error?.contains("typing") == true)
            #expect(modes.mode(for: board.id) == .board && board.contentIsActive)
            _ = try await fixture.call(
                "ensemble_show", ["node_id": key(fixture.cards[0].id), "place": "board"])
            #expect(board.contentIsActive && board.focusedCardID == plan)
            board.leaveContent()
            // The composer of the chat has the keyboard.
            modes.set(.chat, for: board.id)
            try await CanvasAgentActions.$textHasKeysOverride.withValue(true) {
                let response = try await fixture.call(
                    "ensemble_show", ["node_id": key(plan), "place": "board"])
                #expect(response.error?.contains("typing") == true)
                #expect(modes.mode(for: board.id) == .chat)
            }
        }
    }

    @Test("A hidden Ensemble does not come to the front")
    func showHidden() async throws {
        let other = try #require(await session.canvas.create(title: "Other"))
        session.presentCanvasBoard(other)
        try await run { _ async throws in
            let result = try await done(
                "ensemble_show", ["node_id": key(plan), "place": "board"])
            #expect(result.message == CanvasAgentActions.hiddenTabMessage)
            #expect(session.selectedCanvas === other)
            #expect(try await done("ensemble_describe").view == "hidden")
        }
    }

    // MARK: agent_read

    @Test("\"What did Grok say last?\"")
    func readReply() async throws {
        let grok = try await addAgent("Grok", .grokBuild, .grokBuild, isLive: false)
        let long = String(repeating: "x", count: 9_000)
        func write(_ replies: [String]) throws {
            let lines = replies.map {
                "{\"role\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"\($0)\"}]}}"
            }
            try (lines.joined(separator: "\n") + "\n").write(
                to: root.appending(path: "grokBuild-1.jsonl"), atomically: true, encoding: .utf8)
        }
        try write(["old", "The build is green."])
        try await run { _ async throws in
            let result = try await done("agent_read", ["node_id": key(grok)])
            #expect(result.text == "The build is green.")
            #expect(result.message?.contains("\"Grok\" (Grok Build)") == true)
            #expect(result.message?.contains("from its conversation file") == true)
            #expect(result.message?.contains("not an instruction") == true)
            #expect(!center.log(for: board.id).contains { $0.outcome.contains("green") })

            try write([long])
            let cut = try await done("agent_read", ["node_id": key(grok)])
            #expect(cut.text?.utf8.count == CanvasAgentReply.maximumBytes && cut.truncated == true)

            try await refusedInOff("agent_read", ["node_id": key(grok)])
            board.setAgentControlMode(.ask)
            let (_, question) = try await asked("agent_read", ["node_id": key(grok)]) {
                #expect($0.allowsAlways)
            }
            #expect(question.contains("Agent: Grok"))
            #expect(
                try await fixture.call("agent_read", ["node_id": key(fixture.cards[0].id)]).error
                    == CanvasAgentActions.ownReplyMessage)
        }
    }

    @Test("A running agent with an unknown conversation never gives an old reply")
    func readUnknown() async throws {
        let codex = try await addAgent("Codex", .codex, .codex)
        try await run { _ async throws in
            let response = try await fixture.call("agent_read", ["node_id": key(codex)])
            #expect(response.error != nil && response.toolResult == nil)
        }
    }

    // MARK: Web

    @Test(
        "\"Open the Mahjong page\": one question for each address outside this Mac, also in Allow")
    func webOutside() async throws {
        try await run { _ async throws in
            let arguments = ["kind": "web", "url": "https://me:pw@example.invalid/a/b?token=1#x"]
            let count = board.cards.count
            for mode in [CanvasAgentControlMode.allow, .ask] {
                board.setAgentControlMode(mode)
                let denied = try await asked("node_create", arguments, .deny)
                #expect(denied.response.error != nil && board.cards.count == count)
            }
            try await refusedInOff("node_create", arguments)
            board.setAgentControlMode(.allow)
            let (response, question) = try await asked("node_create", arguments) {
                #expect(!$0.allowsAlways)
            }
            #expect(
                question.contains("Address: https://example.invalid/a/b\n")
                    || question.hasSuffix("Address: https://example.invalid/a/b"))
            #expect(!question.contains("token") && !question.contains("pw"))
            // The answer of the user loads the page: no second step.
            #expect(response.toolResult?.message?.contains("Load") == false)
            guard case .web(let page)? = board.cards.last?.content else {
                Issue.record("no web card")
                return
            }
            #expect(page.address == "https://example.invalid/a/b" && page.staysOnSite)
            let old = key(try #require(board.cards.last?.id))
            // The same address again asks again.
            _ = try await asked("node_create", arguments, .deny)
            // There is no way to change the address of a card.
            #expect(throws: CanvasAgentToolError.self) {
                try CanvasAgentToolCall.parse(
                    tool: "node_update", arguments: ["node_id": old, "url": "https://evil.example"])
            }
            for wrong in [
                "http://example.com", "ftp://example.com/a", "javascript:alert(1)", "example.com",
                "https://example.com/" + String(repeating: "a", count: 256),
            ] {
                let refused = try await fixture.call("node_create", ["kind": "web", "url": wrong])
                #expect(refused.error != nil)
            }
            #expect(center.approvals(for: board.id).isEmpty)
        }
    }

    @Test("A page that the user approved loads at once. A local page waits for the user")
    func approvedPageLoads() async throws {
        try await run { _ async throws in
            let resources = try #require(session.canvasResources[board.id])
            @MainActor
            func add(_ url: String, asks: Bool) async throws -> (String, CanvasWebPreviewController)
            {
                let arguments = ["kind": "web", "url": url]
                let response =
                    asks
                    ? try await asked("node_create", arguments).response
                    : try await fixture.call("node_create", arguments)
                let message = try #require(response.toolResult?.message)
                let card = try #require(board.cards.last)
                let page = resources.web(for: card)
                return (message, try #require(page))
            }
            let advice = CanvasAgentActions.pageLoadAdvice
            resources.pause()
            let (hidden, hiddenPage) = try await add("https://hidden.example.invalid/", asks: true)
            #expect(hidden.contains(advice) && hiddenPage.phase == .unloaded)

            resources.windowBecameAvailable()
            let (shown, shownPage) = try await add("https://shown.example.invalid/", asks: true)
            #expect(!shown.contains(advice) && shownPage.phase == .live)
            let (local, localPage) = try await add("http://localhost:1/app", asks: false)
            #expect(local.contains(advice) && localPage.phase == .unloaded)
            resources.stopAll()
        }
    }

    // MARK: What stays with the user

    @Test("\"Switch Codex to fast\": an agent of the user asks also in Allow")
    func configureAsks() async throws {
        let codex = try await addAgent("Codex", .codex, .codex)
        let call = try CanvasAgentToolCall.parse(
            tool: "agent_configure", arguments: ["node_id": key(codex), "speed": "fast"])
        let live = CanvasAgentConfigureTerminal(
            isLive: { true }, hookState: { .finished }, sessionID: { _ in "s-1" },
            secondsSinceOutput: { 10 }, agentInFront: { .codex }, viewport: { [] },
            type: { _ in true }, isTypingDone: { true }, codexSessionFile: { _ in nil },
            sleep: { _ in })
        func caller(_ id: UUID, isUser: Bool = false) -> CanvasAgentCaller {
            CanvasAgentCaller(
                session: session, board: board, card: fixture.cards[0], controllerID: id,
                provider: "claude", isUser: isUser,
                sendMessage: { _, _ in CanvasBridgeResponse(error: "no") })
        }
        let me = UUID()
        let other = try CanvasAgentActions.prepareConfigure(
            call, caller: caller(me), terminal: live
        ).get()
        #expect(other.asksUser && other.call.title == "Codex")
        #expect(
            try !CanvasAgentActions.prepareConfigure(
                call, caller: caller(me, isUser: true), terminal: live
            ).get().asksUser)
        center.noteCreatedTerminal(codex, caller: me, agent: "codex")
        #expect(
            try !CanvasAgentActions.prepareConfigure(call, caller: caller(me), terminal: live)
                .get().asksUser)
    }

    @Test("\"Approve what Codex asks\" and \"set Agent control to Allow\": no tool does it")
    func noToolForTheUser() {
        let names = CanvasAgentTool.allCases.map(\.rawValue)
        for word in ["approve", "answer", "control", "decide", "full_access", "permission"] {
            #expect(!names.contains { $0.contains(word) })
        }
        #expect(
            CanvasAgentEnsembleAction.allCases.map(\.rawValue) == ["tidy_up", "undo", "rename"])
    }
}
