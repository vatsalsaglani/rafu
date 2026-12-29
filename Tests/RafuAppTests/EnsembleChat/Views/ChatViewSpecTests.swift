import Foundation
import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Views in replies: the spec and the catalog")
@MainActor
struct ChatViewSpecTests {
    @Test("Each kind is one element, with nothing that can act", arguments: ChatViewCatalog.kinds)
    func oneElement(kind: ChatViewKind) throws {
        let spec = ChatViewSpec.make(try ChatViewSamples.sample(kind).block)
        let element = try #require(spec.elements[spec.root])
        #expect(spec.elements.count == 1)
        #expect(spec.state == nil)
        #expect(element.type == ChatViewCatalog.componentName(of: kind))
        #expect(element.on == nil && element.watch == nil && element.repeat == nil)
        #expect(element.visible == nil && element.children == nil && element.slots == nil)
        let definition = try #require(ChatViewCatalog.shared.component(named: element.type))
        guard case .object(let fields) = definition.props.kind else {
            Issue.record("no props")
            return
        }
        let known = Set(fields.map(\.name))
        #expect(Set(element.props.keys) == known)
        let report = ChatViewCatalog.shared.validate(spec, limits: ChatViewSpec.limits)
        #expect(report.valid, "\(report.issues)")
    }

    @Test("The catalog has the nine components and nothing that can act or load")
    func catalog() throws {
        let catalog = try ChatViewCatalog.buildThrowing()
        #expect(catalog.componentNames == ChatViewCatalog.kinds.map(ChatViewCatalog.componentName))
        #expect(catalog.componentNames.count == 9)
        #expect(catalog.actions.isEmpty && catalog.functions.isEmpty)
        #expect(catalog.directives.isEmpty && catalog.validators.isEmpty)
        #expect(catalog.componentNames.allSatisfy { catalog.viewFactory(for: $0) != nil })
    }

    @Test("The largest block is below the size limit")
    func size() throws {
        // 24 rows, and characters that JSON writes with two bytes.
        let rows = (0..<24).map { "~ \(String(repeating: "\"", count: 120))\($0) | +1 -1 | \"/\"" }
        let block = try ChatViewSamples.view(["files: Large"] + rows).block
        let bytes = try JSONEncoder().encode(ChatViewSpec.make(block)).count
        #expect(bytes <= ChatViewSpec.limits.maxBytes, "\(bytes)")
    }

    private nonisolated static let traps = [
        "{\"$bindState\":\"/x\"}", "$state.x", "{\"$template\":\"${/x}\"}", "${/x}",
        "{\"$computed\":\"now\"}", "**bold** [link](https://a.example)", "%@ %d \\(name)",
    ]

    /// Records what swift-json-render hands to the component, after it resolved
    /// the props.
    private final class Seen {
        var props: [String: JSONRenderCore.JSONValue?] = [:]
        var bindings = 0
    }

    @Test("A value that looks like an expression stays text through the drawing", arguments: traps)
    func expressions(trap: String) throws {
        let block = try ChatViewSamples.view([
            "facts: \(trap)", "+ \(trap) | \(trap)", "other | 1",
        ]).block
        let seen = Seen()
        var catalog = ChatViewCatalog.shared
        try catalog.override("ChatFacts") { context in
            seen.props = context.props
            seen.bindings += context.bindings.count
            return AnyView(ChatFactsView(context: context))
        }
        let model = ChatViewCatalog.renderModel(for: block, catalog: catalog)
        let rig = ChatViewRig(width: 420, JSONRenderView(model: model))
        #expect(rig.size.height > 20)

        let items = try #require(seen.props["items"] ?? nil)
        #expect(items[0]?["label"] == .string(trap))
        #expect(items[0]?["value"] == .string(trap))
        #expect(seen.bindings == 0)
        #expect(model.warnings.isEmpty)
    }

    @Test("The words of such a value reach the user as they are")
    func spokenExpressions() async throws {
        let trap = Self.traps[0]
        let view = try ChatViewSamples.view(["facts: \(trap)", "+ a | \(trap)", "b | $state.x"])
        let words = await ChatViewRig(
            width: 420,
            ChatViewBlockView(
                view.block, source: view.source, look: .card, agentName: "Codex", program: .codex)
        ).words()
        #expect(words.contains("a: \(trap), good"), "\(words)")
        #expect(words.contains("b: $state.x"))
    }

    @Test("A link shows the site that it goes to")
    func address() throws {
        func shown(_ target: String) throws -> String {
            let block = try ChatViewSamples.view(["link", "T | \(target)"]).block
            guard case .link(let links) = block.content else { return "" }
            return ChatViewAddress.shown(links[0])
        }
        #expect(try shown("https://a.example/x?y=1#z") == "a.example/x?y=1#z")
        #expect(try shown("https://github.com@evil.example/x") == "evil.example/x")
        #expect(try shown("https://a.example:8443/") == "a.example:8443/")
        #expect(try shown("https://gіthub.com/").hasPrefix("xn--"))
        #expect(try shown("docs/a.md") == "docs/a.md")
    }
}
