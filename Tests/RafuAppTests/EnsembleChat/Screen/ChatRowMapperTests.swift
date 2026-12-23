import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Chat rows")
struct ChatRowMapperTests {
    private func rows(
        _ kinds: [ChatEvent.Kind], pending: [ChatPendingMessage] = [],
        program: ChatProgram? = .antigravity, closed: Set<ChatRow.ID> = [], hasTimes: Bool = true
    ) -> [ChatRow] {
        ChatRowMapper(
            events: ChatFixtures.events(kinds, hasTimes: hasTimes), pending: pending,
            capabilities: program.map(ChatCapabilities.verified(for:)), closedGroups: closed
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
        let table: [(ChatEvent.Kind, ChatRow.Content)] = [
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
            .thinking(text: nil), .taskList([ChatTask(title: "a", state: .pending)]),
            .compaction(summary: nil),
        ]
        #expect(rows(kinds, program: .claudeCode).count == 2)  // Thinking and compaction.
        #expect(rows(kinds, program: .codex).count == 1)  // Compaction.
        #expect(rows(kinds, program: .antigravity).count == 2)  // Thinking and tasks.
        #expect(rows(kinds, program: .grokBuild).count == 1)  // Tasks.
        #expect(rows(kinds, program: nil).isEmpty)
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
        let closed = rows(kinds, closed: [open[0].id])
        #expect(closed.map(\.content) == [.activity(stepCount: 3, isClosed: true)])
        // One step has no header.
        #expect(rows([step("1")]).count == 1)
    }

    @Test("Only the newest task list shows")
    func newestTaskList() {
        let old = [ChatTask(title: "a", state: .pending)]
        let new = [ChatTask(title: "a", state: .completed)]
        let contents = rows([.taskList(old), .taskList(new)]).map(\.content)
        #expect(contents == [.tasks(new, doneCount: 1)])
    }

    @Test("A waiting message is last, a late one is at its time, and a recorded one is gone")
    func pendingMessages() {
        let kinds: [ChatEvent.Kind] = [.agentReply(text: "A"), .agentReply(text: "B")]
        let recorded = ChatEvent.ID(sessionID: "fixture", line: 0)
        let late = ChatPendingMessage(
            text: "Late", sentAt: ChatFixtures.time(0) + 30, state: .unconfirmed)
        let pending = [
            ChatPendingMessage(
                text: "Old", sentAt: ChatFixtures.time(0), state: .recorded(recorded)),
            late, ChatPendingMessage(text: "New", sentAt: ChatFixtures.time(0) + 40),
        ]
        let expected: [ChatRow.Content] = [
            .reply(text: "A", isMarkdown: true), .pending(text: "Late", isConfirmationLate: true),
            .reply(text: "B", isMarkdown: true), .pending(text: "New", isConfirmationLate: false),
        ]
        let contents = rows(kinds, pending: pending).map(\.content)
        #expect(contents == expected)
        // With no times there is no place for it, so it is at the end.
        #expect(rows(kinds, pending: [late], hasTimes: false).last?.id == .pending(late.id))
        // An older message than each event is first.
        let first = ChatPendingMessage(
            text: "First", sentAt: ChatFixtures.time(-5), state: .unconfirmed)
        #expect(rows(kinds, pending: [first]).first?.id == .pending(first.id))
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

    @Test("The fixtures have each kind of event")
    func fixturesAreComplete() {
        let kinds =
            ChatFixtures.claudeKinds + ChatFixtures.codexKinds + ChatFixtures.neonKinds
            + ChatFixtures.grokKinds
        let names = Set(
            kinds.map { kind in
                switch kind {
                case .userMessage: "user"
                case .agentReply: "reply"
                case .thinking: "thinking"
                case .step: "step"
                case .taskList: "tasks"
                case .peerMessage: "peer"
                case .compaction: "compaction"
                case .sessionBoundary: "boundary"
                case .usage: "usage"
                case .notice: "notice"
                }
            })
        #expect(names.count == 10)
    }

    @Test("A row does not print the text of a message")
    func redaction() {
        let printed = rows([.agentReply(text: "secret")]).map { "\($0)" }.joined()
        #expect(!printed.contains("secret"))
    }
}
