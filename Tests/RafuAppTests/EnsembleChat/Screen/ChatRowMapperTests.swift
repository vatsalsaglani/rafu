import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Chat rows")
struct ChatRowMapperTests {
    private func rows(
        _ kinds: [ChatEvent.Kind], pending: [ChatPendingMessage] = [],
        program: ChatProgram? = .antigravity, choices: [ChatRow.ID: Bool] = [:],
        hasTimes: Bool = true
    ) -> [ChatRow] {
        ChatRowMapper(
            events: ChatFixtures.events(kinds, hasTimes: hasTimes), pending: pending,
            capabilities: program.map(ChatCapabilities.verified(for:)), groupChoices: choices,
            home: "/Users/me"
        ).content().rows
    }

    private func step(
        _ callID: String?, result: String? = nil, subagent: String? = nil
    ) -> ChatEvent.Kind {
        .step(
            ChatStep(
                callID: callID, toolName: "Read", summary: "a.swift",
                result: result.map { ChatStepResult(text: $0) }, subagentLabel: subagent))
    }

    @Test("Each kind has its row")
    func eachKind() {
        let tasks = [
            ChatTask(title: "a", state: .completed), ChatTask(title: "b", state: .pending),
        ]
        let peer = ChatPeerMessage(
            direction: .received, peerName: "Codex", text: "Hi", state: .held, form: .bridgeLog)
        let subagent = ChatSubagent(callID: "a", name: "Fix the rail", state: .working)
        let table: [(ChatEvent.Kind, ChatRow.Content)] = [
            (.subagent(subagent), .subagent(subagent)),
            (.userMessage(text: "Go", attachments: []), .user(text: "Go", attachments: [])),
            (.agentReply(text: "Done"), .reply(text: "Done", isMarkdown: true)),
            (.thinking(text: "Hm"), .thinking(text: "Hm")),
            (.taskList(tasks), .tasks(tasks, doneCount: 1)),
            (.peerMessage(peer), .peer(peer)),
            (
                .sessionBoundary(.cleared(previous: nil)),
                .separator(title: "Cleared. A new session started.", detail: nil)
            ),
            (.notice("Note"), .notice("Note")),
        ]
        for (kind, content) in table {
            let contents = rows([kind]).map(\.content)
            #expect(contents == [content])
        }
        let compaction = rows([.compaction(summary: "Short")], program: .codex).map(\.content)
        #expect(
            compaction == [.separator(title: "The agent made its context shorter", detail: "Short")]
        )
        let usageRows = rows([.usage(ChatUsage(tokens: 1))])
        #expect(usageRows.isEmpty)
        #expect(rows([.settings(ChatAgentSettings(program: .codex, model: "a"))]).isEmpty)
    }

    @Test("A very long reply is plain text")
    func longReply() {
        let limit = ChatRowMapper.markdownByteLimit
        let contents = rows([
            .agentReply(text: String(repeating: "a", count: limit)),
            .agentReply(text: String(repeating: "a", count: limit + 1)),
        ]).map(\.content)
        #expect(contents.count == 2)
        guard case .reply(_, true) = contents[0], case .reply(_, false) = contents[1] else {
            Issue.record("Only the reply over the limit must be plain")
            return
        }
    }

    @Test("A thing that the program is not known to record gives no row")
    func capabilityHiding() {
        let kinds: [ChatEvent.Kind] = [
            .thinking(text: "Hm"), .taskList([ChatTask(title: "a", state: .pending)]),
            .compaction(summary: nil),
        ]
        #expect(rows(kinds, program: .claudeCode).count == 2)  // Thinking and compaction.
        #expect(rows(kinds, program: .codex).count == 1)  // Compaction.
        #expect(rows(kinds, program: .antigravity).count == 2)  // Thinking and tasks.
        #expect(rows(kinds, program: .grokBuild).count == 1)  // Tasks.
        #expect(rows(kinds, program: nil).isEmpty)
        // An empty block has nothing to show.
        #expect(rows([.thinking(text: nil), .thinking(text: "")], program: .claudeCode).isEmpty)
    }

    @Test("A missing result shows only for a program that records results")
    func missingResult() {
        func result(_ program: ChatProgram) -> ChatStepResultDisplay? {
            guard case .step(_, let result) = rows([step("1")], program: program).first?.content
            else { return nil }
            return result
        }
        #expect(result(.codex) == .notRecorded)
        #expect(result(.grokBuild) == .hidden)
    }

    @Test("A long result is cut, and the row says so")
    func longResult() {
        let text = String(repeating: "a", count: ChatRowMapper.stepTextLimit + 1)
        guard
            case .step(_, .text(let shown, let isShortened)) = rows([step("1", result: text)])
                .first?.content
        else {
            Issue.record("No result")
            return
        }
        #expect(shown.count == ChatRowMapper.stepTextLimit)
        #expect(isShortened)
    }

    @Test("The result of a call replaces the call in its place")
    func mergedStep() {
        let merged = rows([step("1"), .agentReply(text: "Next"), step("1", result: "ok")])
        #expect(merged.count == 2)
        #expect(merged[0].id == .event(ChatEvent.ID(sessionID: "fixture", line: 0)))
        guard case .step(_, .text("ok", false)) = merged[0].content else {
            Issue.record("The step must have the result")
            return
        }
        // With no call id there is nothing to join.
        #expect(rows([step(nil), .agentReply(text: "Next"), step(nil)]).count == 3)
    }

    @Test("Steps in sequence are one group that closes")
    func group() {
        let kinds = [step("1"), .thinking(text: "Hm"), step("2", subagent: "Sonnet"), step("3")]
        let open = rows(kinds)
        #expect(open.first?.content == .activity(stepCount: 3, isClosed: false))
        #expect(open.count == 5)
        #expect(open.map(\.isInGroup) == [false, true, true, true, true])
        let closed = rows(kinds, choices: [open[0].id: false])
        #expect(closed.map(\.content) == [.activity(stepCount: 3, isClosed: true)])
        // One step has no header.
        #expect(rows([step("1")]).count == 1)
    }

    private func subagent(_ callID: String, _ state: ChatSubagent.State = .done) -> ChatEvent.Kind {
        .subagent(ChatSubagent(callID: callID, name: callID, state: state))
    }

    @Test("Subagents that follow each other have one header, and thinking does not split them")
    func subagentGroup() {
        let kinds = [
            step("1"), subagent("a", .working), .thinking(text: "Hm"), subagent("b"), step("2"),
            subagent("c"), .agentReply(text: "Done"),
        ]
        let open = rows(kinds)
        #expect(open.count == 8)
        let header = open[1]
        #expect(
            header.content
                == .subagentGroup(ChatSubagentCounts([.working, .done]), isClosed: false))
        #expect(
            open.map(\.isInGroup) == [false, false, true, true, true, false, false, false])
        // It closes only when the user closes it.
        let closed = rows(kinds, choices: [header.id: false])
        #expect(closed.count == 5)
        #expect(
            closed[1].content
                == .subagentGroup(ChatSubagentCounts([.working, .done]), isClosed: true))
    }

    @Test("The reports of one subagent are one row at the place of the first")
    func subagentReports() {
        let shown = rows([subagent("a", .working), .agentReply(text: "Next"), subagent("a")])
        #expect(shown.count == 2)
        #expect(
            shown[0].content
                == .subagent(ChatSubagent(callID: "a", name: "a", state: .done)))
        #expect(shown[0].subagentKey == ChatSubagentKey(sessionID: "fixture", callID: "a"))
        #expect(shown[1].subagentKey == nil)
    }

    @Test("A background command takes the row of its step, with a short home folder")
    func backgroundTask() {
        let task = ChatBackgroundTask(
            callID: "a", taskID: "t", kind: .command, name: "Read /Users/me/a",
            command: "cat /Users/me/a")
        var shown = task
        (shown.name, shown.command) = ("Read ~/a", "cat ~/a")
        let contents = rows([step("a"), .agentReply(text: "Next"), .backgroundTask(task)])
            .map(\.content)
        #expect(contents == [.backgroundTask(shown), .reply(text: "Next", isMarkdown: true)])
    }

    @Test("The title of a group has each state in words")
    func subagentTitles() {
        let table: [([ChatSubagent.State], String)] = [
            ([.working, .working], "2 subagents working"),
            ([.working, .done, .failed], "1 of 3 subagents working"),
            ([.done, .failed, .done], "3 subagents: 2 done, 1 failed"),
            ([.done, .done, .done], "3 subagents done"), ([.stopped], "1 subagent stopped"),
        ]
        for (states, title) in table { #expect(ChatSubagentCounts(states).title == title) }
    }

    @Test("Only the newest task list shows")
    func newestTaskList() {
        let old = [ChatTask(title: "a", state: .pending)]
        let new = [ChatTask(title: "a", state: .completed)]
        let contents = rows([.taskList(old), .taskList(new)]).map(\.content)
        #expect(contents == [.tasks(new, doneCount: 1)])
    }

    @Test("Each message that the file does not have is at the time of its send")
    func pendingMessages() {
        let kinds: [ChatEvent.Kind] = [.agentReply(text: "A"), .agentReply(text: "B")]
        let recorded = ChatEvent.ID(sessionID: "fixture", line: 0)
        func message(_ text: String, at date: Date, _ state: ChatPendingMessage.State)
            -> ChatPendingMessage
        {
            ChatPendingMessage(text: text, sentAt: date, state: state)
        }
        let start = ChatFixtures.time(0)
        let pending = [
            message("Old", at: start, .recorded(recorded)),
            message("Late", at: start + 20, .unconfirmed),
            message("Held", at: start + 30, .held(.approval)),
            message("Lost", at: start + 40, .notSent("Why.")),
            message("New", at: ChatFixtures.time(2), .waiting),
        ]
        let expected: [ChatRow.Content] = [
            .reply(text: "A", isMarkdown: true), .pending(text: "Late", delivery: .notConfirmed),
            .pending(text: "Held", delivery: .held(.approval)),
            .pending(text: "Lost", delivery: .notSent("Why.")),
            .reply(text: "B", isMarkdown: true), .pending(text: "New", delivery: .waiting),
        ]
        #expect(rows(kinds, pending: pending).map(\.content) == expected)
        // With no times there is no place for them, so they are at the end.
        #expect(
            rows(kinds, pending: [pending[1]], hasTimes: false).last?.id
                == .pending(pending[1].id))
        // An older message than each event is first.
        let first = message("First", at: ChatFixtures.time(-5), .waiting)
        #expect(rows(kinds, pending: [first]).first?.id == .pending(first.id))
    }

    @Test("A recorded line shows its author and the line breaks that the user wrote")
    func typedLine() {
        let author = ChatPendingMessage.Author.agent(cardID: UUID(), name: "Claude Code")
        let pending = [
            ChatPendingMessage(
                text: "a b", displayText: "a\nb", author: author, sentAt: ChatFixtures.time(0),
                state: .recorded(ChatEvent.ID(sessionID: "fixture", line: 0)))
        ]
        let contents = rows(
            [.userMessage(text: "a b", attachments: []), .userMessage(text: "c", attachments: [])],
            pending: pending
        ).map(\.content)
        #expect(
            contents == [
                .user(text: "a\nb", attachments: [], author: author),
                .user(text: "c", attachments: []),
            ])
    }

    @Test("A group of steps closes when a reply follows, and the user's choice wins")
    func groupCloses() {
        let working = [step("1"), step("2")]
        let done = working + [.agentReply(text: "Done")]
        #expect(rows(working).first?.content == .activity(stepCount: 2, isClosed: false))
        let closed = rows(done)
        #expect(closed.count == 2)
        #expect(closed[0].content == .activity(stepCount: 2, isClosed: true))
        #expect(rows(done, choices: [closed[0].id: true]).count == 4)
        // The steps after the reply are still open.
        #expect(rows(done + [step("3"), step("4")]).count == 5)
    }

    @Test("A step shows ~ for the home folder and Rafu for Rafu's own tools")
    func stepWords() throws {
        func shown(_ tool: String, _ summary: String) throws -> ChatStep {
            let content = rows([
                .step(ChatStep(callID: "1", toolName: tool, summary: summary))
            ]).first?.content
            guard case .step(let step, _) = content else { throw CancellationError() }
            return step
        }
        #expect(try shown("Read", "/Users/me/a.swift").summary == "~/a.swift")
        #expect(try shown("Read", "/Users/meg/a.swift").summary == "/Users/meg/a.swift")
        #expect(try shown("mcp__rafu__terminal_create", "").toolName == "Rafu · terminal_create")
        #expect(try shown("mcp__other__x", "").toolName == "mcp__other__x")
    }

    @Test("A send_message step hides only when the card of the same message shows")
    func sentMessage() {
        // The names of the arguments are from a Claude Code 2.1.357 session file.
        func send(_ text: String, isError: Bool = false) -> ChatEvent.Kind {
            .step(
                ChatStep(
                    callID: text, toolName: "mcp__rafu__send_message", summary: "{}",
                    detail: #"{"destination":"@codex","text":"\#(text)"}"#, isError: isError))
        }
        let card = ChatEvent.Kind.peerMessage(
            ChatPeerMessage(
                direction: .sent, peerName: "@codex", text: "Check  it", state: .delivered,
                form: .bridgeLog))
        #expect(rows([send("Check it"), card]).count == 1)
        #expect(rows([send("Check it")]).count == 1)
        #expect(rows([send("Another text"), card]).count == 2)
        #expect(rows([send("Check it", isError: true), card]).count == 2)
    }

    @Test("Only new live rows at the end come in with motion")
    func arrivals() {
        let old = rows([.agentReply(text: "A")])
        let new = rows([.agentReply(text: "A"), .agentReply(text: "B")])
        let now = ChatFixtures.time(1) + 5
        #expect(ChatArrivals.ids(from: old, to: new, now: now) == [new[1].id])
        #expect(ChatArrivals.ids(from: nil, to: new, now: now).isEmpty)
        #expect(ChatArrivals.ids(from: old, to: new, now: now + 600).isEmpty)
        #expect(ChatArrivals.ids(from: new, to: new, now: now).isEmpty)
        let sent = rows(
            [.agentReply(text: "A")], pending: [ChatPendingMessage(text: "Go", sentAt: now)])
        #expect(ChatArrivals.ids(from: old, to: sent, now: now).isEmpty)
        let many = rows((0..<9).map { .agentReply(text: "\($0)") })
        #expect(ChatArrivals.ids(from: old, to: many, now: now).isEmpty)
    }

    @Test("The usage figure gives a percentage only when the window size is known")
    func usage() {
        let usage = ChatUsage(tokens: 50, contextWindow: 200, limitPercent: 21.6)
        #expect(
            ChatRowMapper.usageText(usage, window: .tokensAndWindow)
                == "25% context used · 22% of the limit used")
        #expect(
            ChatRowMapper.usageText(ChatUsage(tokens: 50), window: .tokensAndWindow) == "50 tokens")
        #expect(
            ChatRowMapper.usageText(ChatUsage(tokens: 50, contextWindow: 200), window: .tokensOnly)
                == "50 tokens")
        #expect(ChatRowMapper.usageText(usage, window: .notRecorded) == nil)
    }

    @Test("The tokens show as input, output and cache, and the help text has the full figures")
    func usageParts() {
        let locale = Locale(identifier: "en_US")
        let usage = ChatUsage(
            tokens: 134_221, contextWindow: 268_442, input: 12_034, cacheRead: 120_100,
            cacheWrite: 1_000, output: 1_087)
        #expect(
            ChatRowMapper.usageText(usage, window: .tokensOnly, locale: locale)
                == "12K in · 1.1K out · 121K cache")
        #expect(
            ChatRowMapper.usageText(usage, window: .tokensAndWindow, locale: locale)
                == "50% context used · 12K in · 1.1K out · 121K cache")
        #expect(
            ChatRowMapper.usageHelp(usage, locale: locale)
                == "Last model call: 134,221 tokens. 12,034 new input, 120,100 read from cache, 1,000 written to cache, 1,087 output. Not a total for the conversation."
        )
        let turn = ChatUsage(tokens: 1_500, output: 1_500, scope: .lastTurn)
        #expect(ChatRowMapper.usageText(turn, window: .tokensOnly, locale: locale) == "1.5K out")
        #expect(
            ChatRowMapper.usageHelp(turn, locale: locale)
                == "Last turn: 1,500 tokens. 1,500 output. Not a total for the conversation.")
        // Grok Build has no event with tokens.
        let content = ChatRowMapper(
            capabilities: .verified(for: .grokBuild), sessionUsage: turn
        ).content()
        #expect(content.usage != nil && content.usageHelp != nil)
    }

    @Test("The files of a sent line show on its row, before and after the file has it")
    func attachmentsOfSentLines() throws {
        let file = try #require(ChatAttachmentRef(path: "/tmp/a.png", kind: .image))
        let waiting = ChatPendingMessage(
            text: "Look at /tmp/a.png", displayText: "Look", attachments: [file],
            sentAt: ChatFixtures.time(1))
        #expect(
            rows([], pending: [waiting]).map(\.content)
                == [.pending(text: "Look", attachments: [file], delivery: .waiting)])
        let recorded = ChatPendingMessage(
            text: "Look at /tmp/a.png", displayText: "Look", attachments: [file],
            sentAt: ChatFixtures.time(0),
            state: .recorded(ChatEvent.ID(sessionID: "fixture", line: 0)))
        #expect(
            rows(
                [.userMessage(text: "Look at /tmp/a.png", attachments: [])], pending: [recorded]
            ).map(\.content) == [.user(text: "Look", attachments: [file])])
    }

    @Test("The fixtures have each kind of event")
    func fixturesAreComplete() {
        let kinds =
            ChatFixtures.claudeKinds + ChatFixtures.codexKinds + ChatFixtures.neonKinds
            + ChatFixtures.grokKinds + ChatFixtures.subagentKinds
        let names = Set(
            kinds.map { kind in
                switch kind {
                case .userMessage: "user"
                case .agentReply: "reply"
                case .thinking: "thinking"
                case .step: "step"
                case .subagent: "subagent"
                case .backgroundTask: "background"
                case .sharedFiles: "sharedFiles"
                case .taskList: "tasks"
                case .peerMessage: "peer"
                case .boardChange: "diagram"
                case .compaction: "compaction"
                case .sessionBoundary: "boundary"
                case .usage: "usage"
                // It is never in a list of events.
                case .settings: "settings"
                case .title: "title"
                case .viewCheck: "viewCheck"
                case .notice: "notice"
                }
            })
        #expect(names.count == 13)
    }

    @Test("A row does not print the text of a message")
    func redaction() {
        let printed = rows([.agentReply(text: "secret")]).map { "\($0)" }.joined()
        #expect(!printed.contains("secret"))
    }

    @Test("The chat hides the directive lines of Codex, and only those")
    func codexDirectives() {
        func reply(_ text: String, program: ChatProgram = .codex) -> [ChatRow.Content] {
            ChatRowMapper(
                events: ChatFixtures.events([.agentReply(text: text)]), program: program
            ).content().rows.map(\.content)
        }
        func shown(_ text: String) -> [ChatRow.Content] { [.reply(text: text, isMarkdown: true)] }
        let line = #"::browser-complete{title="Opened local Mahjong file"}"#

        #expect(reply("Done.\n\n\(line)") == shown("Done."))
        #expect(reply("A\n\(line)\nB") == shown("A\nB"))
        // A reply with nothing else has no row.
        #expect(reply(line).isEmpty)
        // Another program, a part of a line, and a code block stay as they are.
        #expect(reply(line, program: .claudeCode) == shown(line))
        for text in [
            "See \(line)", "\(line) now", "::name", "std::vector{1}", "    \(line)",
            "```\n\(line)\n```", "~~~~\n```\n\(line)\n~~~~", "```\n\(line)",
        ] {
            #expect(reply(text) == shown(text))
        }
        #expect(reply("```\na\n```\n\(line)") == shown("```\na\n```"))

        // A cited file shows its name; code and a citation with no path stay.
        let cited = #":codex-file-citation{path="/work/chat test.pdf" purpose="source"}"#
        #expect(
            reply("The word in \(cited) is **X**.")
                == shown("The word in `chat test.pdf` is **X**."))
        #expect(reply("- \(cited), \(cited)") == shown("- `chat test.pdf`, `chat test.pdf`"))
        #expect(reply("`a` 10:30 \(cited)") == shown("`a` 10:30 `chat test.pdf`"))
        #expect(reply("A ` and \(cited)") == shown("A ` and `chat test.pdf`"))
        for text in [
            "`\(cited)`", "``a ` \(cited)``", "```\n\(cited)\n```", "    \(cited)",
            #"A :codex-file-citation{purpose="source"}"#, #"A :codex-file-citation{path="/a"#,
        ] {
            #expect(reply(text) == shown(text))
        }
        #expect(reply(cited, program: .grokBuild) == shown(cited))
    }
}
