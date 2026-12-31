import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat panel rules")
@MainActor
struct ChatPanelModelTests {
    private static let generated = CanvasGeneratedView(
        specJSON: "{}", catalogVersion: "1",
        provenance: CanvasGeneratedViewProvenance(
            creator: "Claude", provider: "claude", createdAt: Date(timeIntervalSince1970: 0),
            admission: "allow", journal: []))

    @Test("The width stays between the limits; a drag to the left makes the panel wider")
    func widthLimits() {
        #expect(ChatPanelWidth.clamped(10) == ChatPanelWidth.minimum)
        #expect(ChatPanelWidth.clamped(5_000) == ChatPanelWidth.maximum)
        #expect(ChatPanelWidth.clamped(.nan) == ChatPanelWidth.standard)
        #expect(ChatPanelWidth.dragged(from: 420, translation: -80) == 500)
        #expect(ChatPanelWidth.dragged(from: 420, translation: 80) == 340)
        #expect(ChatPanelWidth.dragged(from: 420, translation: 900) == ChatPanelWidth.minimum)
    }

    @Test("The stored width comes back clamped; no value gives the standard width")
    func widthStorage() throws {
        let defaults = try #require(
            UserDefaults(suiteName: TestDefaultsSuite.name("dev.rafu.chat-panel-width")))
        #expect(ChatPanelWidth.stored(in: defaults) == ChatPanelWidth.standard)
        ChatPanelWidth.store(512, in: defaults)
        #expect(ChatPanelWidth.stored(in: defaults) == 512)
        defaults.set(9_999.0, forKey: ChatPanelWidth.defaultsKey)
        #expect(ChatPanelWidth.stored(in: defaults) == ChatPanelWidth.maximum)
    }

    @Test("Each card kind has its face; loose items are on the board only; a lost card is missing")
    func faces() throws {
        func face(_ content: CanvasCardContent) -> ChatPanelFace {
            let card = CanvasCard(title: "Card", content: content)
            return ChatPanelFace.resolve(.card(card.id), card: card)
        }
        #expect(face(.note(snapshot: "")) == .note)
        #expect(face(.file(path: "a.md")) == .file(path: "a.md"))
        #expect(face(.image(path: "a.png")) == .image(path: "a.png"))
        #expect(face(.web(destination: try CanvasWebDestination("http://localhost:3000"))) == .web)
        #expect(face(.mermaid(source: "graph TD")) == .mermaid)
        #expect(face(.generatedView(Self.generated)) == .generatedView(Self.generated))
        #expect(face(.terminal(groupID: TerminalGroupID())) == .terminal)
        #expect(face(.frame(CanvasFrame(title: "F"))) == .frame)
        #expect(face(.shape(CanvasShape(kind: .ellipse))) == .boardOnly)
        #expect(ChatPanelFace.resolve(.links, card: nil) == .links)
        #expect(ChatPanelFace.resolve(.card(CanvasCardID()), card: nil) == .missing)
    }

    @Test("Tabs: links, the open terminal, then cards and frames; no other terminal")
    func tabs() {
        let note = CanvasCard(title: "Note", content: .note(snapshot: ""))
        let first = CanvasCard(title: "A", content: .terminal(groupID: TerminalGroupID()))
        let second = CanvasCard(title: "B", content: .terminal(groupID: TerminalGroupID()))
        let frame = CanvasCard(title: "F", content: .frame(CanvasFrame(title: "F")))
        let cards = [first, note, second, frame]
        let items = ChatPanelTabs.items(cards: cards, terminal: second.id)
        #expect(items == [.links, .terminal(second.id), .card(note.id), .frame(frame.id)])
        // A terminal that left the board has no tab.
        #expect(
            ChatPanelTabs.items(cards: [note], terminal: second.id) == [.links, .card(note.id)])

        #expect(ChatPanelTabs.normalized(.card(first.id), cards: cards) == .terminal(first.id))
        #expect(ChatPanelTabs.normalized(.card(frame.id), cards: cards) == .frame(frame.id))
        #expect(ChatPanelTabs.normalized(.card(note.id), cards: cards) == .card(note.id))

        #expect(
            ChatPanelTabs.neighbour(of: .links, in: items, forward: true) == .terminal(second.id))
        #expect(ChatPanelTabs.neighbour(of: .links, in: items, forward: false) == nil)
        #expect(ChatPanelTabs.neighbour(of: .frame(frame.id), in: items, forward: true) == nil)
    }

    @Test("A closed tab goes, its card stays, and a neighbour opens; the links never close")
    func closeTabs() {
        let cards = ["A", "B", "C"].map { CanvasCard(title: $0, content: .note(snapshot: "")) }
        let tabs = cards.map { ChatPanelItem.card($0.id) }
        let selection = ChatPanelSelection(item: tabs[1])
        func items() -> [ChatPanelItem] {
            ChatPanelTabs.items(cards: cards, terminal: nil, closed: selection.closed)
        }
        selection.closeTabs([tabs[1]], in: items())
        #expect(items() == [.links, tabs[0], tabs[2]])
        #expect(selection.item == tabs[2])
        // The last tab gives its place to the one before it.
        selection.closeTabs([tabs[2]], in: items())
        #expect(selection.item == tabs[0])
        // Another tab closes and the open one stays.
        selection.item = tabs[1]
        #expect(items() == [.links, tabs[0], tabs[1]], "To open a card brings its tab back")
        selection.closeTabs([tabs[0]], in: items())
        #expect(selection.item == tabs[1])
        selection.closeTabs([tabs[1]], in: items())
        #expect(selection.item == .links)
        selection.closeTabs([.links], in: items())
        #expect(items() == [.links])
    }

    @Test("Each board keeps its closed tabs, and an empty list leaves nothing behind")
    func closedTabsStorage() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.chat-panel-closed")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let (first, second) = (CanvasID(), CanvasID())
        let card = CanvasCardID()
        ChatPanelClosedTabs.store([card], for: first, in: defaults)
        #expect(ChatPanelClosedTabs.stored(for: first, in: defaults) == [card])
        #expect(ChatPanelClosedTabs.stored(for: second, in: defaults).isEmpty)
        ChatPanelClosedTabs.store([], for: first, in: defaults)
        #expect(defaults.dictionary(forKey: ChatPanelClosedTabs.defaultsKey)?.isEmpty == true)
    }

    @Test("A web tab names its site and its state; a note tab has its title")
    func webTabLabel() throws {
        let local = try CanvasWebDestination("http://127.0.0.1:8777")
        let page = CanvasWebPreviewController(destination: local)
        let tab = ChatPanelTabLabel.web(cardTitle: "Mahjong", destination: local, page: page)
        #expect(tab.title == "Mahjong")
        #expect(tab.site == .port("8777"))
        #expect(tab.spoken == "Mahjong, 127.0.0.1:8777")
        let site = try CanvasWebDestination(typed: "example.com/a")
        let plain = ChatPanelTabLabel.web(
            cardTitle: site.siteLabel, destination: site, page: nil)
        #expect(plain.spoken == "example.com")
        #expect(plain.site == .letter("E"))
        var asleep = plain
        asleep.isAsleep = true
        #expect(asleep.spoken == "example.com, Sleeping")
        #expect(!ChatPanelTabLabel(title: "Plan", symbol: "note.text").hasSiteMark)
    }

    @Test("The byline names a maker only when the board stores one")
    func byline() {
        #expect(
            ChatPanelText.byline(for: CanvasCard(title: "N", content: .note(snapshot: "")))
                == "Note")
        #expect(
            ChatPanelText.byline(
                for: CanvasCard(title: "V", content: .generatedView(Self.generated)))
                == "View · made by Claude")
        var mine = Self.generated
        mine.provenance.provider = "user"
        #expect(
            ChatPanelText.byline(for: CanvasCard(title: "V", content: .generatedView(mine)))
                == "View · made by you")
    }

    @Test("Each kind of the + list has its key, and a plain digit chooses it in an empty field")
    func addKeys() {
        #expect(ChatPanelAddChoice.all.map(\.key) == (1...6).map { "⌃⌘\($0)" })
        #expect(ChatPanelAddChoice.typed("1", after: "") == .card(.note))
        #expect(ChatPanelAddChoice.typed("6", after: "") == .diagram)
        for (query, old) in [("7", ""), ("0", ""), ("12", ""), ("1", "12"), ("n", "")] {
            #expect(ChatPanelAddChoice.typed(query, after: old) == nil)
        }
    }

    @Test("Held messages count for one pair only")
    func heldCount() {
        let peer = CanvasCardID()
        func entry(_ card: CanvasCardID, _ state: ChatPeerMessage.State) -> ChatPeerLogEntry {
            ChatPeerLogEntry(
                id: UUID(), date: Date(timeIntervalSince1970: 0), peerCardID: card,
                message: ChatPeerMessage(
                    direction: .sent, peerName: "Codex", text: "x", state: state, form: .bridgeLog))
        }
        let entries = [entry(peer, .held), entry(peer, .delivered), entry(CanvasCardID(), .held)]
        #expect(ChatPanelLinksView.heldCount(in: entries, with: peer) == 1)
        #expect(ChatPanelText.held(0) == nil)
        #expect(ChatPanelText.held(2) == "2 waiting")
        #expect(ChatPanelText.linkSummary(total: 1, paused: 1) == "1 message link, 1 paused")
    }

    @Test("Only a responder beside the panel means that the keyboard left it")
    func focusLeft() {
        let panel = CGRect(x: 600, y: 0, width: 400, height: 700)
        let composer = CGRect(x: 100, y: 10, width: 400, height: 40)
        let inside = CGRect(x: 610, y: 10, width: 380, height: 600)
        let window = CGRect(x: 0, y: 0, width: 1_000, height: 700)
        #expect(ChatPanelFocusWatcher.isOutside(responder: composer, panel: panel))
        #expect(!ChatPanelFocusWatcher.isOutside(responder: inside, panel: panel))
        #expect(!ChatPanelFocusWatcher.isOutside(responder: window, panel: panel))
        #expect(!ChatPanelFocusWatcher.isOutside(responder: .zero, panel: panel))
    }
}
