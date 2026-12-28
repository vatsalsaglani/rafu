import Foundation
import RafuCore

/// `agent_read`: the last reply of another agent of the same Ensemble, from the
/// conversation file that its program writes. The text goes only to the caller:
/// never to a log, and never to the voice service.
extension CanvasAgentActions {
    static let ownReplyMessage = "That is your own node. You know your own last reply."

    static func agentRead(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async throws
        -> CanvasBridgeResponse
    {
        let (board, session) = (caller.board, caller.session)
        guard caller.provider != CanvasAgentCaller.voiceProvider else {
            throw CanvasAgentRefusal(message: "Voice cannot read the reply of an agent.")
        }
        let card = try findCard(call.nodeID, in: board)
        guard card.id != caller.card.id else { throw CanvasAgentRefusal(message: ownReplyMessage) }
        guard let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session) else {
            throw CanvasAgentRefusal(message: noAgentReason)
        }
        let title = CanvasAgentText.singleLine(card.title, limit: 40)
        let id = card.id.rawValue.uuidString
        switch await CanvasAgentResumes.current.sessionFile(of: card, on: board, session: session) {
        case .none:
            throw CanvasAgentRefusal(
                message: "Rafu knows no conversation of \"\(title)\", so there is no reply to read."
            )
        case .unknown:
            throw CanvasAgentRefusal(
                message:
                    "Rafu cannot find the conversation of \"\(title)\" now. Ask it with send_message (destination \(id))."
            )
        case .found(let file):
            guard case .found(let reply) = await ChatLastReply.read(file) else {
                throw CanvasAgentRefusal(
                    message:
                        "The conversation of \"\(title)\" has no reply that Rafu can read. Ask it with send_message (destination \(id))."
                )
            }
            let text = CanvasAgentReply.bounded(VoiceOutputScrubber.redactSecrets(reply.text))
            var result = CanvasAgentToolResult(
                message: CanvasAgentReply.introduction(
                    title: title, program: file.program.hookProvider.cli.displayName,
                    written: reply.timestamp, isRunning: agent.runState == .running,
                    isCut: text.isCut))
            result.nodeID = id
            result.text = text.text
            result.truncated = text.isCut ? true : nil
            return .init(toolResult: result.bounded(maximumBytes: resultBytes))
        }
    }
}
