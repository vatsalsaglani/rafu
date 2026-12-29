import Foundation
import JSONRenderCore
import RafuCore

/// The answer of a form in a rich view, after a press of the user.
nonisolated struct ChatRichDraft: Equatable, Sendable {
    let view: ChatRichReference
    /// The text for the message field, or why there is none.
    let text: Result<String, ChatAnswerDraftError>
}

/// What a rich view can do outside itself: open a file, open a link, and make a
/// draft. Each one comes from a press, and the row gives the closure. Without a
/// closure nothing occurs.
@MainActor
final class ChatRichViewHost: ActionHost {
    /// The closures of the row that shows the view now. They go with the row.
    struct Actions {
        var openFile: ((String) -> Void)?
        var openLink: ((URL) -> Void)?
        /// Must not send the text.
        var draft: ((ChatRichDraft) -> Void)?
        var title = ""
        var reference: ChatRichReference?
        /// False for an old form and for a form with an answer.
        var takesAnswer = false
    }

    var actions = Actions()

    /// Nobody examined the path: the closure applies the path rule of the chat.
    func openFile(_ path: String) { actions.openFile?(path) }

    func draftAnswer(_ fields: ChatRichValue?) {
        guard actions.takesAnswer, let draft = actions.draft, let reference = actions.reference
        else { return }
        draft(ChatRichDraft(view: reference, text: Self.text(title: actions.title, fields)))
    }

    nonisolated static func text(title: String, _ fields: ChatRichValue?) -> Result<
        String, ChatAnswerDraftError
    > {
        guard case .array(let items)? = fields else { return .failure(.badFields) }
        do {
            var list: [ChatAnswerDraft.Field] = []
            for item in items {
                guard let label = item["label"]?.stringValue else {
                    throw ChatAnswerDraftError.badLabel
                }
                list.append(.init(label: label, value: try value(item["value"])))
            }
            return .success(try ChatAnswerDraft.text(title: title, fields: list))
        } catch let error as ChatAnswerDraftError {
            return .failure(error)
        } catch {
            return .failure(.badValue)
        }
    }

    private nonisolated static func value(_ value: ChatRichValue?) throws(ChatAnswerDraftError)
        -> ChatAnswerDraft.Value?
    {
        switch value {
        case nil, .null?: return nil
        case .string(let text)?: return .text(text)
        case .number(let number)?: return .number(number)
        case .bool(let isYes)?: return .yesNo(isYes)
        case .array(let items)?:
            let words = items.compactMap(\.stringValue)
            guard words.count == items.count else { throw .badValue }
            return .text(words.joined(separator: ", "))
        case .object?: throw .badValue
        }
    }

    // MARK: ActionHost

    /// The rules refuse `confirm` and `navigate`, so nothing asks for them.
    nonisolated func confirm(_ confirm: ActionConfirm, action: String) async -> Bool { false }
    nonisolated func navigate(_ path: String) async {}

    nonisolated func openURL(_ url: URL) async -> Bool { await openLink(url) }

    func openLink(_ url: URL) -> Bool {
        guard Self.isPermitted(url), let open = actions.openLink else { return false }
        open(url)
        return true
    }

    nonisolated static func isPermitted(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host()?.isEmpty == false && url.user() == nil
    }
}
