import Foundation
import Testing

@testable import RafuCore

@Suite("The tool for views in replies")
struct CanvasAgentReplyViewToolTests {
    private static let name = "k7m2q-9xdp4"
    private static let patch = #"{"op":"add","path":"/state/a","value":1}"#

    private static func spec(elements: Int = 1, text: String = "Hello") -> [String: Any] {
        var all: [String: Any] = [:]
        for index in 0..<elements {
            all["e\(index)"] = ["type": "Text", "props": ["text": text]]
        }
        return ["root": "e0", "elements": all]
    }

    /// The rules of the tool, as if it was on.
    private static func parse(_ arguments: [String: Any]) throws(CanvasAgentToolError)
        -> CanvasAgentToolCall
    {
        try CanvasAgentToolCall.parse(
            tool: "reply_view", arguments: arguments, offered: CanvasAgentTool.allCases)
    }

    private static func error(_ arguments: [String: Any]) -> CanvasAgentToolError? {
        do {
            _ = try parse(arguments)
            return nil
        } catch { return error }
    }

    @Test(
        "No list and no permission rule names the tool while it is off, and a call is refused",
        .enabled(if: !CanvasAgentTool.offersReplyView))
    func off() throws {
        #expect(CanvasAgentTool.offered == CanvasAgentTool.allCases.filter { $0 != .replyView })
        #expect(
            !CanvasAgentToolCatalog.definitions.contains { $0["name"] as? String == "reply_view" })
        #expect(
            !AntigravityToolServerConfiguration.permissionRules(entryName: "rafu")
                .contains("mcp(rafu/reply_view)"))
        #expect(
            !GrokToolServerConfiguration.allowRules(entryName: "rafu")
                .contains("MCPTool(rafu__reply_view)"))
        // Good and bad arguments get the same answer.
        for arguments in [["title": "A", "spec": Self.spec()], ["x": 1]] as [[String: Any]] {
            #expect(throws: CanvasAgentToolError.notAvailable) {
                try CanvasAgentToolCall.parse(tool: "reply_view", arguments: arguments)
            }
        }
        // The app examines a call that did not come through `parse`.
        var call = CanvasAgentToolCall(tool: .replyView)
        call.title = "A"
        call.viewSpec = #"{"elements":{},"root":"r"}"#
        #expect(throws: CanvasAgentToolError.notAvailable) { try call.validate() }
    }

    @Test(
        "The lists and the permission rules name the tool while it is on",
        .enabled(if: CanvasAgentTool.offersReplyView))
    func on() throws {
        #expect(CanvasAgentTool.offered == CanvasAgentTool.allCases)
        #expect(
            CanvasAgentToolCatalog.definitions.contains { $0["name"] as? String == "reply_view" })
        #expect(
            AntigravityToolServerConfiguration.permissionRules(entryName: "rafu")
                .contains("mcp(rafu/reply_view)"))
        #expect(
            GrokToolServerConfiguration.allowRules(entryName: "rafu")
                .contains("MCPTool(rafu__reply_view)"))
        _ = try CanvasAgentToolCall.parse(
            tool: "reply_view", arguments: ["title": "A", "spec": Self.spec()])
    }

    @Test(
        "The instructions name views in replies only while they are on, below 4,000 bytes",
        arguments: ["claude", "codex", "agy", "grok"], [true, false])
    func instructions(provider: String, isOn: Bool) {
        let text = CanvasBridgeMCPServer.instructions(for: provider, offersReplyViews: isOn)
        #expect(text.utf8.count < 4_000, "\(text.utf8.count)")
        #expect(text.contains("reply_view") == isOn)
        #expect(text.contains("rafu block") == isOn)
        #expect(text.contains("view_render") && text.contains("view_update patches it"))
        #expect(text.contains("rafu-view skill"))
        let sentence = CanvasBridgeMCPServer.viewGuidance(offersReplyViews: isOn)
        #expect(sentence.utf8.count == (isOn ? 162 : 116))
    }

    @Test("Voice never sees the tool")
    func voice() {
        let tools = VoiceToolSchema.ensembleTools(
            from: CanvasAgentToolCatalog.definitions(of: CanvasAgentTool.allCases))
        #expect(!tools.contains { $0.name == "reply_view" })
    }

    @Test("A title and a spec make a view, with no question to the user")
    func create() throws {
        let call = try Self.parse(["title": "Release state", "spec": Self.spec()])
        #expect(call.viewSpec?.hasPrefix(#"{"elements":{"e0":"#) == true)
        #expect(call.viewName == nil)
        #expect(call.risk == .view)
        #expect(CanvasAgentPolicy.decide(mode: .ask, risk: call.risk) == .allow)
        #expect(
            CanvasAgentPolicy.decide(mode: .off, risk: call.risk)
                == .deny(CanvasAgentPolicy.offMessage))
        let decoded = try JSONDecoder().decode(
            CanvasAgentToolCall.self, from: JSONEncoder().encode(call))
        #expect(decoded == call)
    }

    @Test("A name with a spec or patches changes a view")
    func change() throws {
        #expect(try Self.parse(["name": Self.name, "spec": Self.spec()]).viewName == Self.name)
        #expect(try Self.parse(["name": Self.name, "patches": Self.patch]).viewPatches != nil)
    }

    @Test("Wrong groups of arguments are refused")
    func groups() {
        let spec = Self.spec()
        #expect(Self.error([:]) == .missingArgument("title"))
        #expect(Self.error(["spec": spec]) == .missingArgument("title"))
        #expect(Self.error(["title": "A"]) == .missingArgument("spec"))
        #expect(Self.error(["patches": Self.patch]) == .missingArgument("name"))
        #expect(Self.error(["name": Self.name]) == .missingArgument("spec"))
        #expect(
            Self.error(["name": Self.name, "spec": spec, "patches": Self.patch])
                == .invalidArgumentReason(key: "patches", reason: "give spec or patches, not both"))
        #expect(
            Self.error(["name": Self.name, "title": "A", "spec": spec])
                == .invalidArgumentReason(key: "title", reason: "give it only for a new view"))
        for key in ["node_id", "near", "reset", "board", "card", "session"] {
            #expect(
                Self.error(["title": "A", "spec": spec, key: "x"]) == .unexpectedArgument(key))
        }
    }

    @Test(
        "A name that Rafu cannot make gets the answer of an unknown view",
        arguments: ["", "../../a/b", "K7M2Q-9XDP4", "k7m2q9xdp4a", "__proto__", "k7m2q-9xdp4 "])
    func badName(_ name: String) {
        let error = Self.error(["name": name, "spec": Self.spec()])
        #expect(error == .replyViewNotFound)
        #expect(error?.message == ChatViewStoreError.notFound.message)
    }

    @Test("A title is one short line with no agent in it")
    func title() {
        #expect(
            Self.error(["title": String(repeating: "x", count: 80), "spec": Self.spec()]) == nil)
        for title in [
            String(repeating: "x", count: 81), String(repeating: "é", count: 41), " ", "a\nb",
            "a\u{202E}b", "For @codex",
        ] {
            #expect(Self.error(["title": title, "spec": Self.spec()]) != nil)
        }
    }

    @Test("A spec has at most 32 KiB and 80 elements")
    func limits() {
        #expect(Self.error(["title": "A", "spec": Self.spec(elements: 80)]) == nil)
        #expect(
            Self.error(["title": "A", "spec": Self.spec(elements: 81)])
                == .invalidArgumentReason(
                    key: "spec", reason: "spec has 81 elements; at most 80"))
        let large = Self.spec(text: String(repeating: "x", count: 33 * 1_024))
        #expect(
            Self.error(["title": "A", "spec": large])?.message
                .contains("at most 32 KiB for a view in a reply") == true)
        let patch = #"{"value":""# + String(repeating: "x", count: 33 * 1_024) + #""}"#
        #expect(
            Self.error(["name": Self.name, "patches": patch])?.message.contains("32 KiB") == true)
    }

    @Test("The definition names the limits and the parts that a reply cannot have")
    func definition() throws {
        let definition = try #require(
            CanvasAgentToolCatalog.definitions(of: [.replyView]).first)
        let text = try #require(definition["description"] as? String)
        #expect(definition["annotations"] == nil)
        #expect(text.contains("```rafu\nview: <title>\n<name>\n```"))
        #expect(text.contains("draft_answer") && text.contains("32 KiB") && text.contains("Dialog"))
        // It does not repeat the vocabulary of `view_render`.
        #expect(text.utf8.count < 1_500)
        let schema = try #require(definition["inputSchema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(Set(properties.keys) == ["title", "spec", "name", "patches"])
    }

    @Test("The result gives the name to the agent")
    func result() throws {
        var result = CanvasAgentToolResult()
        result.viewName = Self.name
        let text = String(decoding: try #require(result.agentJSON()), as: UTF8.self)
        #expect(text.contains(#""view_name":"k7m2q-9xdp4""#))
    }
}
