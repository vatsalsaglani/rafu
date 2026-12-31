import Foundation
import RafuCore

/// One hook invocation: read bounded stdin, normalize, add the parent PID
/// chain, and write one spool file. Every failure is silent; the caller
/// exits 0 either way.
///
/// The answer mode (`rafu-agent-events claude <spool> --answer`) is a separate
/// hook entry for Claude Code's `PermissionRequest` only. While Rafu watches,
/// it writes every request with a bounded request summary, so Up next can
/// show it. It waits for Rafu's answer only for a class Up next can answer (a
/// command, a file change, a tool call, a question set) and prints the
/// decision JSON; for a plan or an unclassified request it exits at once. It
/// prints nothing, and so leaves Claude's own dialog in charge, when Rafu is
/// not watching, the request is only shown, Rafu sends `dismiss`, the answer
/// does not fit the request (`ClaudeAnswerModeRequest`), or the wait times
/// out. It never logs a command, a path, a question, or an answer.
///
/// Antigravity (`agy`) needs a JSON object from every hook. For it the
/// helper prints its object before it reads anything, so every path (also
/// the 1 s alarm) has printed, and the agent's behaviour never changes: `{}`
/// for the activity events, and `{"decision":"allow"}` for the answer mode
/// (`PreToolUse`), where `{}` would block the tool. The `agy` answer mode
/// then writes the `PreToolUse` event with its command, only while Rafu
/// holds the Antigravity watch lock, and exits; it never waits.
///
/// At the `Stop` of Claude Code, Codex and Grok Build the helper also looks for a
/// `rafu` view block that Rafu cannot draw, and asks the agent to write it again
/// (`ReplyViewCheck`). It asks one time for one turn, only in a terminal of its own
/// app, and only while the app has the switch on. It prints no text of the agent.
///
/// Antigravity's `Stop` entry has its own flag (`--message-note`). There the
/// helper reads the event first and then prints one object: the fixed
/// message note when Rafu's bridge left a marker for this terminal and this
/// run deleted it, else `{}` (`AntigravityMessageNote`). The alarm handler
/// prints `{}` until then.
///
/// Grok Build (`grok`) has its own hook file. Grok also runs Rafu's Claude
/// Code entries (its Claude compatibility); the helper called as `claude` in
/// a hook process that Grok started (`GROK_HOOK_EVENT` is set) writes nothing
/// and prints nothing, so a `grok` terminal never shows as Claude Code. An
/// unknown first argument (an old `cursor` entry) does the same. Grok's
/// `Stop` entry has the message note flag too; there the helper prints the
/// block note (`GrokMessageNote`) or nothing at all, because for Grok no
/// output means "no opinion". Its alarm is silent. Grok's opt-in answer entry
/// (`grok <spool> --answer`, `PreToolUse`) prints nothing and writes the
/// event with its request summary only while Rafu holds the Grok Build watch
/// lock; Rafu answers by one key press.
///
/// With `RAFU_AGENT_EVENTS_IGNORE=1` in the environment (Rafu's hidden usage
/// run) the helper writes no event.
enum AgentEventHelper {
    /// The command-line flag that selects the answer mode. The same constant
    /// that Rafu writes into the answer hook entry.
    static let answerFlag = AgentHookConfiguration.answerFlag

    /// Whether `arguments` select the answer mode (the flag comes last).
    static func isAnswerMode(_ arguments: [String]) -> Bool {
        arguments.count >= 2 && arguments.last == answerFlag
    }

    /// The flag of Antigravity's `Stop` entry.
    static let messageNoteFlag = AgentHookConfiguration.messageNoteFlag

    /// Whether `arguments` select the Antigravity message note mode:
    /// `agy <spool> --message-note`.
    static func isMessageNoteMode(_ arguments: [String]) -> Bool {
        arguments.count == 4 && arguments[1] == AgentHookProvider.agy.rawValue
            && arguments.last == messageNoteFlag
    }

    /// Whether `arguments` select the Grok Build message note mode:
    /// `grok <spool> --message-note`.
    static func isGrokMessageNoteMode(_ arguments: [String]) -> Bool {
        arguments.count == 4 && arguments[1] == AgentHookProvider.grok.rawValue
            && arguments.last == messageNoteFlag
    }

    static func run(arguments: [String]) {
        _ = startTime
        if isMessageNoteMode(arguments) {
            runMessageNote(spoolArgument: arguments[2])
            return
        }
        if isGrokMessageNoteMode(arguments) {
            runGrokMessageNote(spoolArgument: arguments[2])
            return
        }
        let answering = isAnswerMode(arguments)
        let arguments = answering ? Array(arguments.dropLast()) : arguments
        guard arguments.count >= 2, arguments.count <= 3,
            let provider = AgentHookHelperPolicy.eventProvider(
                argument: arguments[1], environment: ProcessInfo.processInfo.environment)
        else {
            // An unknown provider, or Grok running Rafu's Claude Code entry:
            // read stdin to its end, so the agent's write never meets a
            // closed pipe, then exit with no event and no output.
            _ = drainStandardInput(limit: AgentHookEvent.maximumPayloadBytes)
            return
        }
        let spool: URL
        if arguments.count == 3 {
            spool = URL(fileURLWithPath: arguments[2], isDirectory: true)
            guard AgentTrackingPaths.isSpoolDirectory(spool) else { return }
        } else {
            // The answer channel needs the spool it belongs to.
            guard !answering else { return }
            spool = AgentTrackingPaths(identity: .release).spool
        }
        if let output = AgentHookHelperPolicy.immediateOutput(
            provider: provider, answering: answering)
        {
            FileHandle.standardOutput.write(output)
        }
        if answering, provider == .agy {
            writeAntigravityAnswerEvent(spool: spool)
            return
        }
        if answering, provider == .grok {
            writeGrokAnswerEvent(spool: spool)
            return
        }
        guard
            !AgentHookHelperPolicy.ignoresEvents(environment: ProcessInfo.processInfo.environment)
        else { return }
        if answering { guard provider == .claude else { return } }
        let channel = AgentAnswerChannel(spool: spool)
        // Read all of stdin first, so Claude's write never meets a closed pipe.
        guard let payload = readStandardInput(limit: AgentHookEvent.maximumPayloadBytes),
            var event = try? AgentHookEvent(
                provider: provider, payload: payload, includesRequestSummary: answering)
        else { return }
        var request: ClaudeAnswerModeRequest?
        if answering {
            // Not watched means nobody can show or answer it.
            guard event.hookEventName == "PermissionRequest", channel.isWatched,
                let kept = ClaudeAnswerModeRequest(event: event, payload: payload)
            else { return }
            request = kept
        }
        if !answering, event.hookEventName == "Stop" {
            event.continuesTurn = printViewCheck(provider: provider, spool: spool, payload: payload)
        }
        event.ancestorProcessIDs = ProcessAncestry.parentChain(
            limit: AgentHookEvent.maximumAncestors)
        if provider == .agy || provider == .grok {
            event.agentProcessID = agentProcessID(of: provider)
        }
        do {
            try AgentHookSpool.write(event, to: spool)
        } catch {
            return
        }
        // A plan or an unclassified request is only shown: no wait.
        guard let request, request.waitsForAnswer else { return }
        if let output = request.output(for: channel.wait(eventID: event.id)) {
            FileHandle.standardOutput.write(output + Data("\n".utf8))
        }
    }

    /// Antigravity's `Stop` with the message note: read the event, print one
    /// object, then write the activity event as the plain mode does.
    ///
    /// The object is the fixed message note only when Rafu's bridge left a
    /// marker for this terminal and this run deleted it
    /// (`AntigravityMessageNote.stopOutput`); in every other case `{}`. An
    /// arm marker (the route has no message waiter) adds the fixed sentence
    /// that asks `agy` to start `rafu-wait-messages`, in the same one object.
    /// The alarm handler prints `{}` until the object is printed. Nothing of the
    /// event (prompt, transcript path, model) is printed or logged.
    private static func runMessageNote(spoolArgument: String) {
        let spool = URL(fileURLWithPath: spoolArgument, isDirectory: true)
        // Read first: `agy` writes the event before it reads the answer.
        let payload = drainStandardInput(limit: AgentHookEvent.maximumPayloadBytes)
        let environment = ProcessInfo.processInfo.environment
        let output: Data
        if AgentTrackingPaths.isSpoolDirectory(spool) {
            let entryName = AntigravityToolServerConfiguration.entryName(
                for: AgentTrackingPaths.identity(forSpool: spool))
            output = AntigravityMessageNote(spool: spool).stopOutput(
                payload: payload, environment: environment, entryName: entryName)
        } else {
            output = AntigravityMessageNote.emptyOutput
        }
        HelperAlarm.printOnce(Array(output))
        guard AgentTrackingPaths.isSpoolDirectory(spool), let payload,
            !AgentHookHelperPolicy.ignoresEvents(environment: environment),
            var event = try? AgentHookEvent(provider: .agy, payload: payload)
        else { return }
        event.ancestorProcessIDs = ProcessAncestry.parentChain(
            limit: AgentHookEvent.maximumAncestors)
        event.agentProcessID = ProcessAncestry.nearestAncestor(
            named: "agy", limit: AgentHookEvent.maximumAncestors)
        try? AgentHookSpool.write(event, to: spool)
    }

    /// Grok Build's `Stop` with the message note: read the event, print the
    /// block note or nothing, then write the activity event as the plain mode
    /// does. The note is printed only when Rafu's bridge left a marker for
    /// this terminal and this run deleted it (`GrokMessageNote.stopOutput`).
    /// Nothing of the event is printed or logged.
    private static func runGrokMessageNote(spoolArgument: String) {
        let spool = URL(fileURLWithPath: spoolArgument, isDirectory: true)
        let payload = drainStandardInput(limit: AgentHookEvent.maximumPayloadBytes)
        let environment = ProcessInfo.processInfo.environment
        guard AgentTrackingPaths.isSpoolDirectory(spool) else { return }
        let entryName = AntigravityToolServerConfiguration.entryName(
            for: AgentTrackingPaths.identity(forSpool: spool))
        let output = GrokMessageNote(spool: spool).stopOutput(
            payload: payload, environment: environment, entryName: entryName)
        var continuesTurn: Bool?
        if !output.isEmpty {
            HelperAlarm.printOnce(Array(output))
        } else {
            // A message goes first and alone. The reply after a note of both could
            // be more than the corrected view.
            continuesTurn = printViewCheck(provider: .grok, spool: spool, payload: payload)
        }
        guard let payload,
            !AgentHookHelperPolicy.ignoresEvents(environment: environment),
            var event = try? AgentHookEvent(provider: .grok, payload: payload)
        else { return }
        event.ancestorProcessIDs = ProcessAncestry.parentChain(
            limit: AgentHookEvent.maximumAncestors)
        event.agentProcessID = agentProcessID(of: .grok)
        event.continuesTurn = continuesTurn
        try? AgentHookSpool.write(event, to: spool)
    }

    /// Asks the agent to write a view again that Rafu cannot draw. Prints one
    /// object and returns true, or prints nothing and returns nil. It must not
    /// delay the end of the turn, so it gives up after `viewCheckLimit`.
    private static func printViewCheck(
        provider: AgentHookProvider, spool: URL, payload: Data?
    ) -> Bool? {
        let output = ReplyViewCheck(spool: spool).stopOutput(
            provider: provider, payload: payload,
            environment: ProcessInfo.processInfo.environment)
        guard !output.isEmpty, startTime.duration(to: .now) < viewCheckLimit else { return nil }
        HelperAlarm.printOnce(Array(output))
        return true
    }

    /// The alarm comes after 1 s, and the event must still go to the spool.
    private static let viewCheckLimit = Duration.milliseconds(600)
    private static let startTime = ContinuousClock.now

    /// The PID of the nearest ancestor that is `provider`'s agent process
    /// (`AgentHookHelperPolicy.isAgentProcessName`).
    private static func agentProcessID(of provider: AgentHookProvider) -> Int32? {
        ProcessAncestry.nearestAncestor(limit: AgentHookEvent.maximumAncestors) {
            AgentHookHelperPolicy.isAgentProcessName($0, provider: provider)
        }
    }

    /// Antigravity's answer mode, after the pass-through was printed: writes
    /// the `PreToolUse` event with its request summary, only while Rafu holds
    /// the Antigravity watch lock (so no command reaches the spool while Rafu
    /// cannot answer). It never waits and never reads an answer: Rafu answers
    /// an `agy` dialog by one key press in the terminal.
    private static func writeAntigravityAnswerEvent(spool: URL) {
        // Read all of stdin first, on every path (also when Rafu does not
        // watch, and past the size bound), so `agy`'s write of a large
        // `write_file` payload never meets a closed pipe.
        let payload = drainStandardInput(limit: AgentHookEvent.maximumPayloadBytes)
        // The hidden usage run sets the ignore key: no event.
        guard
            !AgentHookHelperPolicy.ignoresEvents(environment: ProcessInfo.processInfo.environment)
        else { return }
        let watch = AgentAnswerChannel(
            directory: AgentTrackingPaths.antigravityAnswersDirectory(forSpool: spool))
        guard watch.isWatched, let payload,
            var event = try? AgentHookEvent(
                provider: .agy, payload: payload, includesRequestSummary: true),
            event.hookEventName == AgentHookAntigravityInput.answerEventName
        else { return }
        event.ancestorProcessIDs = ProcessAncestry.parentChain(
            limit: AgentHookEvent.maximumAncestors)
        event.agentProcessID = ProcessAncestry.nearestAncestor(
            named: "agy", limit: AgentHookEvent.maximumAncestors)
        try? AgentHookSpool.write(event, to: spool)
    }

    /// Grok Build's answer mode (`grok <spool> --answer`, a `PreToolUse`
    /// entry): writes the event with its request summary, only while Rafu
    /// holds the Grok Build watch lock, and exits. It prints nothing on every
    /// path (for Grok no output is "no opinion"; a hook cannot approve a
    /// call), never waits and never reads an answer: Rafu answers a `grok`
    /// dialog by one key press in the terminal.
    private static func writeGrokAnswerEvent(spool: URL) {
        // Read all of stdin first, on every path, so `grok`'s write of a
        // large `write` payload never meets a closed pipe.
        let payload = drainStandardInput(limit: AgentHookEvent.maximumPayloadBytes)
        let watch = AgentAnswerChannel(
            directory: AgentTrackingPaths.grokAnswersDirectory(forSpool: spool))
        guard
            var event = AgentHookGrokInput.answerEvent(
                payload: payload, watched: watch.isWatched,
                environment: ProcessInfo.processInfo.environment)
        else { return }
        event.ancestorProcessIDs = ProcessAncestry.parentChain(
            limit: AgentHookEvent.maximumAncestors)
        event.agentProcessID = agentProcessID(of: .grok)
        try? AgentHookSpool.write(event, to: spool)
    }

    /// Reads stdin to its end. Returns it, or `nil` when it passed `limit`
    /// bytes; past the bound the rest is read and dropped, never kept. The
    /// 1 s alarm still ends the process.
    static func drainStandardInput(limit: Int) -> Data? {
        var input = Data()
        var tooLarge = false
        while let chunk = try? FileHandle.standardInput.read(upToCount: 16_384), !chunk.isEmpty {
            guard !tooLarge else { continue }
            input.append(chunk)
            if input.count > limit {
                tooLarge = true
                input = Data()
            }
        }
        return tooLarge ? nil : input
    }

    /// All of stdin, or `nil` once it passes `limit` bytes.
    static func readStandardInput(limit: Int) -> Data? {
        var input = Data()
        while let chunk = try? FileHandle.standardInput.read(upToCount: 16_384), !chunk.isEmpty {
            input.append(chunk)
            if input.count > limit { return nil }
        }
        return input
    }
}
