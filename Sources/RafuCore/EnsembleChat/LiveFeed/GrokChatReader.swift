import Foundation

/// Grok Build transcript lines (checked on 2026-12-23 with `grok` 2.0.21).
///
/// Shapes beyond those of `GrokHistoryParser`: a tool can be the call
/// `CallDynamicTool` with the input `{"namespace","toolName","arguments"}`.
/// `TodoWrite` was seen only in this form, with the arguments
/// `{"merge":…,"todos":[{"id","content","status"}]}`. With `merge` true an item
/// can have no `content`; it then changes the item with the same id.
///
/// The file has no time and no result. Thinking is inside the reply text with
/// no mark. A received Ensemble message is not in the file: only the
/// `receive_messages` call is, and it shows as a step.
struct GrokChatReader: ChatLineReader {
    private struct Todo {
        let id: String
        var title: String
        var status: String?
    }

    private var todos: [Todo] = []

    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents) {
        let role = AgentHistoryJSON.string(entry["role"])
        guard role == "user" || role == "assistant",
            let message = AgentHistoryJSON.dictionary(entry["message"])
        else { return }
        var items = AgentHistoryJSON.array(message["content"]) ?? []
        if let text = AgentHistoryJSON.string(message["content"]) {
            items = [["type": "text", "text": text]]
        }
        for case let item as [String: Any] in items {
            switch AgentHistoryJSON.string(item["type"]) {
            case "text" where role == "user":
                guard let text = GrokHistoryParser.userText(item["text"]) else { continue }
                events.append(
                    .userMessage(text: ChatReaderText.message(text), attachments: []), at: nil)
            case "text":
                guard let text = AgentHistoryJSON.nonEmptyString(item["text"]) else { continue }
                events.append(.agentReply(text: ChatReaderText.message(text)), at: nil)
            case "tool_use" where role == "assistant":
                readCall(item, into: &events)
            default:
                continue
            }
        }
    }

    private mutating func readCall(_ item: [String: Any], into events: inout ChatLineEvents) {
        var name = AgentHistoryJSON.nonEmptyString(item["name"]) ?? "tool"
        var input = item["input"]
        if name == "CallDynamicTool", let call = AgentHistoryJSON.dictionary(input),
            let tool = AgentHistoryJSON.nonEmptyString(call["toolName"])
        {
            name = tool
            input = call["arguments"]
            if tool == "TodoWrite", let arguments = AgentHistoryJSON.dictionary(input),
                let items = AgentHistoryJSON.array(arguments["todos"])
            {
                update(items, isMerge: AgentHistoryJSON.bool(arguments["merge"]))
                events.append(
                    .taskList(
                        todos.map { ChatReaderText.task(title: $0.title, status: $0.status) }),
                    at: nil)
                return
            }
        }
        events.append(
            .step(
                ChatReaderText.step(
                    callID: AgentHistoryJSON.string(item["id"]), toolName: name,
                    summary: AgentHistoryEntryText.toolInputPreview(input), input: input)),
            at: nil)
    }

    private mutating func update(_ items: [Any], isMerge: Bool) {
        if !isMerge { todos = [] }
        for case let item as [String: Any] in items {
            guard let id = AgentHistoryJSON.string(item["id"]) else { continue }
            let title = AgentHistoryJSON.nonEmptyString(item["content"])
            let status = AgentHistoryJSON.string(item["status"])
            if let index = todos.firstIndex(where: { $0.id == id }) {
                if let title { todos[index].title = ChatReaderText.cut(title, bytes: 2_000).text }
                if let status { todos[index].status = status }
            } else if let title, todos.count < ChatReaderText.taskCount {
                todos.append(
                    Todo(
                        id: id, title: ChatReaderText.cut(title, bytes: 2_000).text,
                        status: status))
            }
        }
    }
}
