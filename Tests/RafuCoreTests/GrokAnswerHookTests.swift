import Foundation
import RafuCore
import Testing

private let paths = AgentTrackingPaths(
    root: URL(fileURLWithPath: "/Users/me/Library/Application Support/Rafu/AgentTracking"))
private let destination = URL(fileURLWithPath: "/Users/me/.grok/hooks/rafu.json")

private func plan(_ existing: Data?, removing: Bool = false, scope: AgentHookScope)
    throws -> AgentHookChange
{
    try AgentHookConfiguration.plan(
        provider: .grok, destination: destination, existing: existing, helper: paths.helper,
        spool: paths.spool, removing: removing, scope: scope)
}

/// The handlers of `event` in a hook file.
private func handlers(_ data: Data, _ event: String) throws -> [[String: Any]] {
    let document = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let entries = (document["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    return entries.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
}

@Suite("Grok Build answer hook entry")
struct GrokAnswerHookTests {
    @Test("Connect adds one PreToolUse handler with the answer flag and a 1 s timeout")
    func connect() throws {
        let activity = try plan(nil, scope: .activity)
        let answers = try plan(activity.after, scope: .answers)
        #expect(answers.changedEvents == ["PreToolUse"])
        #expect(answers.command.hasSuffix(" --answer"))
        let pre = try handlers(answers.after, "PreToolUse")
        #expect(pre.count == 2)
        let answer = try #require(pre.first { ($0["args"] as? [String])?.last == "--answer" })
        #expect(answer["args"] as? [String] == ["grok", paths.spool.path, "--answer"])
        #expect((answer["timeout"] as? NSNumber)?.intValue == 1)
        #expect(answer["command"] as? String == paths.helper.path)
        #expect(
            AgentHookConfiguration.isAnswerConnected(
                provider: .grok, existing: answers.after, helper: paths.helper))
        #expect(
            !AgentHookConfiguration.isAnswerConnected(
                provider: .grok, existing: activity.after, helper: paths.helper))
        // Connect again changes nothing.
        #expect(try plan(answers.after, scope: .answers).isNoOp)
    }

    @Test("The answer entry is not an activity entry; the activity Connect keeps it")
    func activityKeepsAnswer() throws {
        let activity = try plan(nil, scope: .activity)
        let answers = try plan(activity.after, scope: .answers)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: answers.after, helper: paths.helper) == .connected)
        #expect(try plan(answers.after, scope: .activity).isNoOp)
        // Only the answer entry, with no activity entries: not connected.
        let answerOnly = try plan(nil, scope: .answers)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: answerOnly.after, helper: paths.helper)
                == .notConnected)
        // An activity Connect on that file keeps the answer entry.
        let both = try plan(answerOnly.after, scope: .activity)
        #expect(
            AgentHookConfiguration.isAnswerConnected(
                provider: .grok, existing: both.after, helper: paths.helper))
    }

    @Test("The answer Disconnect removes only the answer entry")
    func disconnectAnswers() throws {
        let activity = try plan(nil, scope: .activity)
        let answers = try plan(activity.after, scope: .answers)
        let removed = try plan(answers.after, removing: true, scope: .answers)
        #expect(removed.changedEvents == ["PreToolUse"])
        #expect(
            !AgentHookConfiguration.isAnswerConnected(
                provider: .grok, existing: removed.after, helper: paths.helper))
        #expect(
            AgentHookConfiguration.activityState(
                provider: .grok, existing: removed.after, helper: paths.helper) == .connected)
    }

    @Test("The activity Disconnect also removes the answer entry")
    func disconnectActivity() throws {
        let activity = try plan(nil, scope: .activity)
        let answers = try plan(activity.after, scope: .answers)
        let removed = try plan(answers.after, removing: true, scope: .activity)
        #expect(String(decoding: removed.after, as: UTF8.self) == "{}\n")
        #expect(removed.preview.contains("--answer"))
    }

    @Test("The answer folder is the spool's sibling and not Antigravity's")
    func answerFolder() {
        #expect(paths.grokAnswers.lastPathComponent == "answers-grok")
        #expect(paths.grokAnswers != paths.antigravityAnswers)
        #expect(paths.grokAnswers != paths.answers)
        #expect(AgentTrackingPaths.grokAnswersDirectory(forSpool: paths.spool) == paths.grokAnswers)
    }
}
