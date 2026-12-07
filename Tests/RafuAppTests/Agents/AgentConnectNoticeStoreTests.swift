import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The notice store: the gate, the one read, the shown keys and the
/// actions. The reader and the cache are injected, so no test reads a real
/// agent file; each test has its own defaults suite.
@Suite("Agent connect notice store")
@MainActor
struct AgentConnectNoticeStoreTests {
    @MainActor
    private final class Fixture {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-connect-notice")
        var reads: [(ConductorCLIID, Bool)] = []
        var states: [AgentSetupPiece: AgentSetupPieceState] = [:]
        var cached: [AgentSetupPiece: AgentSetupPieceState] = [:]
        private(set) var store: AgentConnectNoticeStore!

        var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

        init() {
            makeStore()
        }

        /// A new store on the same defaults: what the next app launch sees.
        func makeStore() {
            store = AgentConnectNoticeStore(
                isActive: true,
                defaults: defaults,
                reader: { [unowned self] cli, includeTools in
                    reads.append((cli, includeTools))
                    return states
                },
                cache: { [unowned self] _, piece in cached[piece] })
        }

        func tearDown() { TestDefaultsSuite.remove(suite) }
    }

    @Test("The incident: agy on an Ensemble with nothing connected shows one strip, tools first")
    func incident() async throws {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.tools: .missing, .activity: .missing, .skills: .missing]
        let terminal = UUID()
        await fixture.store.checkNow(terminalID: terminal, cli: .antigravity, isEnsemble: true)
        let notice = try #require(fixture.store.notice(for: terminal))
        #expect(notice.needs == [.tools, .setup])
        #expect(fixture.reads.count == 1)
        #expect(fixture.reads.first?.1 == true)
    }

    @Test("A shown key gives no file read and no notice")
    func shownKeyNoRead() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.activity: .missing]
        let first = UUID()
        await fixture.store.checkNow(terminalID: first, cli: .grokBuild, isEnsemble: false)
        fixture.store.markSeen(terminalID: first)
        fixture.store.dismiss(terminalID: first)
        #expect(fixture.reads.count == 1)
        // Another terminal, and the next launch: no read, no notice.
        let second = UUID()
        await fixture.store.checkNow(terminalID: second, cli: .grokBuild, isEnsemble: false)
        fixture.makeStore()
        await fixture.store.checkNow(terminalID: second, cli: .grokBuild, isEnsemble: false)
        #expect(fixture.reads.count == 1)
        #expect(fixture.store.notice(for: second) == nil)
    }

    @Test("A notice that was never on screen is not lost")
    func unseenStays() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.activity: .missing]
        let hidden = UUID()
        await fixture.store.checkNow(terminalID: hidden, cli: .grokBuild, isEnsemble: false)
        // The agent ends before the strip was seen.
        fixture.store.agentEnded(terminalID: hidden)
        let next = UUID()
        await fixture.store.checkNow(terminalID: next, cli: .grokBuild, isEnsemble: false)
        #expect(fixture.store.notice(for: next) != nil)
    }

    @Test("The same key shows in one terminal only")
    func oneTerminalPerKey() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.activity: .missing]
        let first = UUID()
        let second = UUID()
        await fixture.store.checkNow(terminalID: first, cli: .grokBuild, isEnsemble: false)
        await fixture.store.checkNow(terminalID: second, cli: .grokBuild, isEnsemble: false)
        #expect(fixture.store.notice(for: first) != nil)
        #expect(fixture.store.notice(for: second) == nil)
    }

    @Test("The tools need shows only in an Ensemble terminal")
    func toolsOnlyOnEnsemble() async throws {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.tools: .missing, .activity: .inPlace, .skills: .inPlace]
        let plain = UUID()
        await fixture.store.checkNow(terminalID: plain, cli: .antigravity, isEnsemble: false)
        #expect(fixture.store.notice(for: plain) == nil)
        #expect(fixture.reads.last?.1 == false)
        let node = UUID()
        await fixture.store.checkNow(terminalID: node, cli: .antigravity, isEnsemble: true)
        #expect(try #require(fixture.store.notice(for: node)).needs == [.tools])
    }

    @Test("Cached in place gives no read")
    func cachedInPlaceNoRead() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.cached = [.activity: .inPlace, .skills: .inPlace]
        await fixture.store.checkNow(terminalID: UUID(), cli: .codex, isEnsemble: false)
        #expect(fixture.reads.isEmpty)
    }

    @Test("A key clears when its need connects, so a later removal shows one new notice")
    func keyClearsWhenConnected() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.activity: .missing]
        let first = UUID()
        await fixture.store.checkNow(terminalID: first, cli: .grokBuild, isEnsemble: false)
        fixture.store.dismiss(terminalID: first)
        #expect(fixture.store.shown == ["grokBuild.setup"])
        fixture.cached = [.activity: .inPlace]
        fixture.store.clearConnectedKeys()
        #expect(fixture.store.shown.isEmpty)
        // The entry is removed later.
        fixture.cached = [:]
        let next = UUID()
        await fixture.store.checkNow(terminalID: next, cli: .grokBuild, isEnsemble: false)
        #expect(fixture.store.notice(for: next) != nil)
    }

    @Test("Don't Show Again stops each agent and persists")
    func dontShowAgain() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.activity: .missing, .skills: .missing]
        let terminal = UUID()
        await fixture.store.checkNow(terminalID: terminal, cli: .claudeCode, isEnsemble: false)
        fixture.store.dontShowAgain(terminalID: terminal)
        #expect(fixture.store.notice(for: terminal) == nil)
        #expect(!fixture.store.enabled)
        fixture.makeStore()
        #expect(!fixture.store.enabled)
        await fixture.store.checkNow(terminalID: UUID(), cli: .codex, isEnsemble: false)
        #expect(fixture.reads.count == 1)
    }

    @Test("Show Setup Notices Again resets the shown keys")
    func reset() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.states = [.activity: .missing]
        let terminal = UUID()
        await fixture.store.checkNow(terminalID: terminal, cli: .grokBuild, isEnsemble: false)
        fixture.store.dismiss(terminalID: terminal)
        #expect(fixture.store.hasShownKeys)
        fixture.store.resetShown()
        #expect(!fixture.store.hasShownKeys)
        #expect(fixture.defaults.stringArray(forKey: AgentConnectNoticeStore.shownKey) == [])
    }

    @Test("An inactive store reads nothing")
    func inactive() async {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        var reads = 0
        let store = AgentConnectNoticeStore(
            defaults: fixture.defaults,
            reader: { _, _ in
                reads += 1
                return [.activity: .missing]
            }, cache: { _, _ in nil })
        store.agentChanged(
            terminalID: UUID(), to: .grokBuild, isEnsemble: false, hasProfile: false, owner: nil)
        await store.checkNow(terminalID: UUID(), cli: .grokBuild, isEnsemble: false)
        #expect(reads == 0)
    }

    @Test("The Agents pane of the asking window takes the Connect request once")
    func connectRequest() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        let session = WorkspaceSession()
        fixture.store.requestConnect(.antigravity, session: session)
        #expect(session.navigatorMode == .agents)
        #expect(fixture.store.takeConnectRequest(owner: ObjectIdentifier(NSObject())) == nil)
        #expect(fixture.store.takeConnectRequest(owner: ObjectIdentifier(session)) == .antigravity)
        #expect(fixture.store.takeConnectRequest(owner: ObjectIdentifier(session)) == nil)
    }
}

/// The one read at an agent start, on a temporary home folder: a file Rafu
/// cannot read gives no state, never "not connected".
@Suite("Agent connect notice read")
@MainActor
struct AgentConnectNoticeReadTests {
    @MainActor
    private final class Fixture {
        let home = FileManager.default.temporaryDirectory.appending(
            path: "rafu-connect-notice-\(UUID().uuidString)", directoryHint: .isDirectory)
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-connect-read")
        let activity: AgentActivityStore
        let store: AgentIntegrationStatusStore

        init() throws {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            activity = AgentActivityStore(
                paths: AgentTrackingPaths(root: home.appending(path: "AgentTracking")),
                defaults: UserDefaults(suiteName: suite) ?? .standard,
                agentRequests: AgentRequestStore(), terminals: { [] })
            store = AgentIntegrationStatusStore(
                activityStore: activity, home: home, environment: [:], bundledHelper: nil,
                cliURL: URL(
                    fileURLWithPath: "/Applications/Rafu.app/Contents/SharedSupport/bin/rafu"),
                identity: .release,
                catalogsProvider: { try ConductorBundledSkillCatalog.bundledSkills() })
        }

        func tearDown() {
            activity.stopAnswering()
            TestDefaultsSuite.remove(suite)
            try? FileManager.default.removeItem(at: home)
        }
    }

    @Test("Missing files read as missing; only the asked agent's files are read")
    func missingFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let states = await fixture.store.refresh(.antigravity, includeTools: true)
        #expect(states == [.activity: .missing, .tools: .missing, .skills: .missing])
        #expect(fixture.store.pieceState(.tools, for: .antigravity) == .missing)
        // Claude Code's file was not read.
        #expect(fixture.store.pieceState(.activity, for: .claudeCode) == .checking)
    }

    @Test("Without the tools need the tool file is not read")
    func noToolsRead() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let states = await fixture.store.refresh(.antigravity, includeTools: false)
        #expect(states[.tools] == nil)
        #expect(fixture.store.pieceState(.tools, for: .antigravity) == .checking)
    }

    @Test("A linked, invalid or too large file gives no state")
    func unreadableFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let claude = fixture.home.appending(path: ".claude", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let settings = claude.appending(path: "settings.json")

        try Data("{ not json".utf8).write(to: settings)
        #expect(await fixture.store.refresh(.claudeCode, includeTools: false)[.activity] == nil)

        try FileManager.default.removeItem(at: settings)
        try Data(
            repeating: 0x20, count: AgentHookConfiguration.maximumConfigurationBytes + 1
        ).write(to: settings)
        #expect(await fixture.store.refresh(.claudeCode, includeTools: false)[.activity] == nil)

        try FileManager.default.removeItem(at: settings)
        let target = fixture.home.appending(path: "elsewhere.json")
        try Data("{}".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: target)
        #expect(await fixture.store.refresh(.claudeCode, includeTools: false)[.activity] == nil)
        // The cache keeps "not read".
        #expect(fixture.store.pieceState(.activity, for: .claudeCode) == .checking)
    }
}
