import Foundation

/// The turn-end note that tells Grok Build (`grok`) that Ensemble messages
/// wait for it.
///
/// Grok has no channel push. Its `Stop` hook accepts Claude Code's
/// `{"decision":"block","reason":"…"}`: Grok then continues the turn and
/// reads the reason as a user message (checked live with `grok` 2.0.13; a
/// second `Stop` has `stop_hook_active: true`). With no output the turn ends.
///
/// The marker is the one of `AntigravityMessageNote`: the same folder, the
/// same name (the SHA-256 hex of the terminal's `RAFU_CANVAS_TOKEN`), and its
/// `consume` is the loop guard. One marker gives at most one continue; only
/// a new message writes a new marker. Grok also stops a forced loop after 8
/// continues of one turn.
///
/// Rafu's bridge writes the marker when a message waits for the `grok` agent
/// of an Ensemble terminal on a live link (`CanvasLiveBridge`), as it does for
/// `agy`.
public nonisolated struct GrokMessageNote: Equatable, Sendable {
    /// The marker store shared with Antigravity.
    public let markers: AntigravityMessageNote

    public init(markers: AntigravityMessageNote) {
        self.markers = markers
    }

    /// The marker folder that belongs to `spool`.
    public init(spool: URL) {
        markers = AntigravityMessageNote(spool: spool)
    }

    /// The reason text of the block output. Fixed: no peer text, no path,
    /// no token. Grok names a tool server tool `<server>__<tool>`.
    public static func noteText(entryName: String) -> String {
        "Rafu Ensemble messages wait for you. Call the \(entryName)__receive_messages tool now, one message for each call until none waits, and do what the messages ask."
    }

    /// The one line Rafu types at an idle `grok` prompt (the "Deliver"
    /// action). One line, no control characters, no peer text.
    public static func typedLine(entryName: String) -> String {
        "Rafu: Ensemble messages wait. Call the \(entryName)__receive_messages tool, one message for each call until none waits."
    }

    /// `{"decision":"block","reason":"<note>"}` and a newline.
    public static func blockOutput(entryName: String) -> Data {
        let object: [String: String] = [
            "decision": "block", "reason": noteText(entryName: entryName),
        ]
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return Data() }
        return data + Data("\n".utf8)
    }

    /// The bridge token whose marker the `Stop` hook may delete, or `nil`.
    /// All must hold:
    ///
    /// - the payload is a JSON object whose `hook_event_name` is `Stop`;
    /// - `reason` is `end_turn` (the `Stop` after `SessionEnd` has
    ///   `shutdown`);
    /// - there is no `subagentType` (a sub-agent's own session);
    /// - `RAFU_CANVAS_TOKEN` is set and not empty;
    /// - `RAFU_AGENT_EVENTS_IGNORE` is not `1`.
    ///
    /// Nothing of the payload is kept.
    public static func token(payload: Data, environment: [String: String]) -> String? {
        guard !AgentHookHelperPolicy.ignoresEvents(environment: environment),
            let token = environment[AgentHookAntigravityInput.canvasTokenKey], !token.isEmpty,
            let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
            object["hook_event_name"] as? String == "Stop",
            object["reason"] as? String == AgentHookGrokInput.turnEndReason,
            object["subagentType"] == nil
        else { return nil }
        return token
    }

    /// What the `Stop` hook helper prints for one `payload`: the block
    /// output only when every rule of `token(payload:environment:)` holds
    /// and this call deleted the marker; else nothing (an empty `Data`).
    /// For Grok, no output means "no opinion".
    public func stopOutput(payload: Data?, environment: [String: String], entryName: String)
        -> Data
    {
        guard let payload,
            let token = Self.token(payload: payload, environment: environment),
            markers.consume(token: token)
        else { return Data() }
        return Self.blockOutput(entryName: entryName)
    }
}
