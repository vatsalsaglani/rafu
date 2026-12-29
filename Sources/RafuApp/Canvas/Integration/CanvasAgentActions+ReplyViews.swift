import Foundation
import RafuCore

/// `reply_view`: makes or changes a rich view for a reply in Ensemble Chat.
///
/// The call changes nothing on the board, so it has no undo step and no notice
/// there. The place comes from the terminal that made the call, and the
/// conversation from the feed of the chat. No argument can name another one.
extension CanvasAgentActions {
    static let replyViewsOffMessage =
        "The user turned off views in replies in Rafu. Write text in your reply, and do not retry."

    static func replyView(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async throws
        -> CanvasBridgeResponse
    {
        // A voice call has no terminal and no reply.
        guard caller.provider != CanvasAgentCaller.voiceProvider else {
            throw CanvasAgentToolError.notAvailable
        }
        let views = caller.replyViews
        guard views.areOn() else { return .init(error: replyViewsOffMessage) }
        let place = ChatViewPlace(
            board: caller.board.id.rawValue, card: caller.card.id.rawValue)
        let session = views.sessionID(caller.board.id, caller.card.id)
        do {
            guard let word = call.viewName else {
                guard let title = call.title else {
                    throw CanvasAgentToolError.missingArgument("title")
                }
                guard let spec = call.viewSpec else {
                    throw CanvasAgentToolError.missingArgument("spec")
                }
                let made = try await views.create(
                    at: place, session: session, title: title, spec: spec)
                let count = made.checked.spec.elements.count
                return replyViewResult(
                    "View \(made.envelope.name.rawValue) is ready (\(count) \(count == 1 ? "element" : "elements")). In your reply write a rafu block with two lines: \"view: <title>\" and \"\(made.envelope.name.rawValue)\".",
                    made)
            }
            guard let name = ChatViewName(rawValue: word) else {
                throw CanvasAgentToolError.replyViewNotFound
            }
            let change: ChatRichViews.Change
            if let spec = call.viewSpec {
                change = .spec(spec)
            } else if let patches = call.viewPatches {
                change = .patches(patches)
            } else {
                throw CanvasAgentToolError.missingArgument("spec")
            }
            let made = try await views.update(
                at: place, name: name, session: session, change: change)
            return replyViewResult(
                "View \(name.rawValue) changed. Ensemble Chat shows the new state.", made)
        } catch let refusal as ChatRichCatalog.Refusal {
            throw CanvasAgentToolError.invalidArgumentReason(
                key: call.viewPatches == nil ? "spec" : "patches", reason: refusal.reason)
        } catch let error as ChatViewStoreError {
            return .init(error: error.message)
        }
    }

    private static func replyViewResult(_ text: String, _ made: ChatRichViews.Made)
        -> CanvasBridgeResponse
    {
        let warnings = CanvasAgentText.singleLine(
            made.checked.warnings.joined(separator: " "), limit: 300)
        var result = CanvasAgentToolResult(
            message: warnings.isEmpty ? text : "\(text) Note: \(warnings)")
        result.viewName = made.envelope.name.rawValue
        return .init(toolResult: result)
    }

    /// The activity log gets no name, title or text of a view.
    static func replyViewOutcome(_ call: CanvasAgentToolCall, _ response: CanvasBridgeResponse)
        -> String
    {
        if response.error != nil { return "Failed: Rafu refused the view" }
        return call.viewName == nil ? "View made" : "View changed"
    }
}
