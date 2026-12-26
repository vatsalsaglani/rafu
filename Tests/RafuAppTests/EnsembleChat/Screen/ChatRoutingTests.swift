import Testing

@testable import RafuApp

@Suite("Chat message routing")
@MainActor
struct ChatRoutingTests {
    private static let claude = ChatFixtures.agent(
        "Claude", cli: .claudeCode, program: .claudeCode)
    private static let codex = ChatFixtures.agent("Codex", cli: .codex, program: .codex)
    private static let tests = ChatFixtures.agent("Orb tests", cli: .codex, program: .codex)
    private static let twin = ChatFixtures.agent("Codex", cli: .codex, program: .codex)

    private func route(
        _ text: String, agents: [ChatAgentEntry] = [claude, codex, tests],
        chosen: CanvasCardID? = nil
    ) -> ChatRoute {
        ChatRouting.route(
            names: ChatRouting.names(in: text), agents: agents, open: agents.first, chosen: chosen)
    }

    @Test(
        "A message that names one agent goes to it",
        arguments: [
            "@codex run the tests", "Please ask @Codex.", "(@codex)", "@codex, and @codex again",
            "@codex and @README.md",
        ])
    func direct(text: String) {
        #expect(route(text) == .direct(Self.codex))
    }

    @Test("A name of more than one word uses its mention")
    func hyphenatedMention() {
        #expect(route("@orb-tests go") == .direct(Self.tests))
    }

    @Test(
        "Other messages go to the open agent",
        arguments: [
            "Run the tests", "codex, run", "me@codex", "@codexx", "@cod", "@", "@codex and @claude",
        ])
    func open(text: String) {
        #expect(route(text) == .openAgent(Self.claude))
    }

    @Test("An ambiguous name needs a choice, and the choice must be one of the matches")
    func ambiguous() {
        let agents = [Self.claude, Self.codex, Self.twin]
        #expect(route("@codex go", agents: agents) == .ambiguous([Self.codex, Self.twin]))
        #expect(route("@codex go", agents: agents).target == nil)
        #expect(route("@codex go", agents: agents, chosen: Self.twin.id) == .direct(Self.twin))
        #expect(
            route("@codex go", agents: agents, chosen: Self.claude.id)
                == .ambiguous([Self.codex, Self.twin]))
    }

    @Test("No agent gives no route")
    func none() {
        #expect(route("@codex go", agents: []) == .none)
    }

    @Test("The list after @ shows the matches until the name is complete")
    func suggestions() {
        let agents = [Self.claude, Self.codex, Self.tests]
        func suggested(_ text: String) -> [ChatAgentEntry] {
            ChatRouting.suggestions(for: ChatRouting.partialName(in: text), agents: agents)
        }
        #expect(suggested("Ask @") == agents)
        #expect(suggested("Ask @C") == [Self.claude, Self.codex])
        #expect(suggested("Ask @orb-") == [Self.tests])
        #expect(suggested("Ask @codex").isEmpty)
        #expect(suggested("Ask @co now").isEmpty)
        #expect(suggested("me@co").isEmpty)
        #expect(ChatRouting.completing("Ask @orb", with: Self.tests) == "Ask @orb-tests ")
    }

    @Test("The sender of a message opens only when its name is of one agent")
    func peerLookup() {
        #expect(ChatRouting.agent(named: "Orb tests", in: [Self.codex, Self.tests]) == Self.tests)
        #expect(ChatRouting.agent(named: "@codex", in: [Self.codex, Self.tests]) == Self.codex)
        #expect(ChatRouting.agent(named: "Codex", in: [Self.codex, Self.twin]) == nil)
    }
}
