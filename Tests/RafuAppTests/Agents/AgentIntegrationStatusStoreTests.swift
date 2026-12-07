import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The combined agent setup (hooks, the Antigravity tool entry, skills).
/// Every file is in a temporary home folder; no test writes to the real
/// `~/.claude`, `~/.codex` or `~/.gemini`.
@Suite("Agent integration status store")
@MainActor
struct AgentIntegrationStatusStoreTests {
    @MainActor
    private final class Fixture {
        let home = FileManager.default.temporaryDirectory.appending(
            path: "rafu-agent-setup-\(UUID().uuidString)", directoryHint: .isDirectory)
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-setup")
        let activity: AgentActivityStore
        let store: AgentIntegrationStatusStore
        let owner = ObjectIdentifier(NSObject())

        init(catalogs: AgentIntegrationStatusStore.CatalogsProvider? = nil) throws {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let helper = home.appending(path: "fake-helper")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helper)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: helper.path)
            activity = AgentActivityStore(
                paths: AgentTrackingPaths(root: home.appending(path: "AgentTracking")),
                defaults: UserDefaults(suiteName: suite) ?? .standard,
                agentRequests: AgentRequestStore(), terminals: { [] })
            store = AgentIntegrationStatusStore(
                activityStore: activity, home: home, environment: [:], bundledHelper: helper,
                cliURL: URL(
                    fileURLWithPath: "/Applications/Rafu.app/Contents/SharedSupport/bin/rafu"),
                identity: .release,
                catalogsProvider: catalogs ?? { try ConductorBundledSkillCatalog.bundledSkills() })
        }

        func tearDown() {
            activity.stopAnswering()
            TestDefaultsSuite.remove(suite)
            try? FileManager.default.removeItem(at: home)
        }
    }

    @Test("Connected only when every piece is in place")
    func combine() {
        #expect(AgentSetupState.combine([.inPlace, .inPlace]) == .connected)
        #expect(AgentSetupState.combine([.inPlace, .inPlace], receiving: true) == .receiving)
        #expect(AgentSetupState.combine([.missing, .missing]) == .notConnected)
        #expect(AgentSetupState.combine([.inPlace, .missing]) == .needsUpdate)
        #expect(AgentSetupState.combine([.inPlace, .outdated]) == .needsUpdate)
        #expect(AgentSetupState.combine([.checking, .inPlace]) == .checking)
        #expect(AgentSetupState.needsUpdate.isOpenNeed)
        #expect(AgentSetupState.notConnected.isOpenNeed)
        #expect(!AgentSetupState.connected.isOpenNeed)
    }

    @Test("Each agent has the pieces Rafu can connect, and no guessed folder")
    func targets() {
        #expect(AgentSetupTarget.target(for: .claudeCode)?.pieceNames == ["Activity", "Skills"])
        #expect(AgentSetupTarget.target(for: .codex)?.pieceNames == ["Activity", "Skills"])
        #expect(AgentSetupTarget.target(for: .grokBuild)?.pieceNames == ["Activity", "Rafu tools"])
        #expect(
            AgentSetupTarget.target(for: .antigravity)?.pieceNames
                == ["Activity", "Rafu tools", "Skills"])
        for cli in [ConductorCLIID.openCode, .cline, .kimi, .geminiCLI] {
            #expect(AgentSetupTarget.target(for: cli) == nil)
        }
    }

    @Test("An empty home reads as not connected for each agent with setup")
    func emptyHome() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        #expect(store.state(for: .codex) == .checking)
        await store.refresh()
        #expect(store.state(for: .claudeCode) == .notConnected)
        #expect(store.state(for: .antigravity) == .notConnected)
        #expect(store.state(for: .kimi) == nil)
        #expect(store.openPieces(for: .antigravity) == [.activity, .tools, .skills])
        #expect(
            store.openNeeds(installed: [.claudeCode, .kimi, .grokBuild])
                == [.claudeCode, .grokBuild])
    }

    @Test("One Connect writes the hooks and the skills after one review")
    func connectWritesHooksAndSkills() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.refresh()
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        let change = try #require(store.pending)
        #expect(store.pendingOwner == fixture.owner)
        #expect(change.hooks?.provider == .codex)
        #expect(change.tools == nil)
        #expect(!change.skills.isEmpty)
        #expect(change.skills.allSatisfy { $0.folder.contains("/.codex/skills/") })
        #expect(change.skills.allSatisfy { $0.different.isEmpty && !$0.missing.isEmpty })
        // Nothing is written before the review is confirmed.
        #expect(
            !FileManager.default.fileExists(
                atPath: fixture.home.appending(path: ".codex/skills").path))

        await store.applyNow()
        #expect(store.pending == nil)
        #expect(store.pendingOwner == nil)
        #expect(store.state(for: .codex) == .connected)
        #expect(store.message(for: .codex)?.hasPrefix("Connected.") == true)
        #expect(
            FileManager.default.fileExists(
                atPath: fixture.home.appending(path: ".codex/skills/rafu-ensemble/SKILL.md").path))

        // A second Connect finds nothing to do and shows no review.
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        #expect(store.pending == nil)
        #expect(store.message(for: .codex)?.contains("already connected") == true)
    }

    @Test("A changed skill file reads as Needs update, and Update lists it to replace")
    func changedSkillNeedsUpdate() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.prepareNow(.claudeCode, removing: false, owner: fixture.owner)
        await store.applyNow()
        #expect(store.state(for: .claudeCode) == .connected)
        let skill = fixture.home.appending(path: ".claude/skills/rafu-ensemble/SKILL.md")
        try Data("changed by hand\n".utf8).write(to: skill)
        await store.refresh()
        #expect(store.state(for: .claudeCode) == .needsUpdate)
        #expect(store.openPieces(for: .claudeCode) == [.skills])
        await store.prepareNow(.claudeCode, removing: false, owner: fixture.owner)
        let change = try #require(store.pending)
        #expect(change.hooks == nil)
        #expect(change.skills.map(\.skill) == ["rafu-ensemble"])
        #expect(change.skills.first?.different == ["SKILL.md"])
        #expect(
            AgentSetupReviewText.skillLines(try #require(change.skills.first)) == [
                "Replaces SKILL.md"
            ])
        await store.applyNow()
        #expect(store.state(for: .claudeCode) == .connected)
    }

    @Test("A skill file changed after the review stops the write")
    func changedAfterReview() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        let folder = fixture.home.appending(path: ".codex/skills/rafu-ensemble")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("other\n".utf8).write(to: folder.appending(path: "SKILL.md"))
        await store.applyNow()
        #expect(store.message(for: .codex) == AgentIntegrationStatusStore.changedSinceReview)
        let text = try String(contentsOf: folder.appending(path: "SKILL.md"), encoding: .utf8)
        #expect(text == "other\n")
        #expect(store.state(for: .codex) == .needsUpdate)
    }

    @Test("Disconnect removes the entries and leaves the skill files")
    func disconnectKeepsSkills() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        await store.applyNow()
        await store.prepareNow(.codex, removing: true, owner: fixture.owner)
        let change = try #require(store.pending)
        #expect(change.removing)
        #expect(change.hooks?.removing == true)
        #expect(!change.skills.isEmpty)
        await store.applyNow()
        #expect(store.pieceState(.activity, for: .codex) == .missing)
        #expect(store.pieceState(.skills, for: .codex) == .inPlace)
        #expect(store.state(for: .codex) == .needsUpdate)
        #expect(store.message(for: .codex)?.contains("skill files stay") == true)
    }

    @Test("Grok Build Connect writes its own file and removes the old Cursor CLI entries")
    func grokConnectRemovesLegacyCursorEntries() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        let helper = fixture.activity.paths.helper
        let cursorFile = fixture.home.appending(path: ".cursor/hooks.json")
        try FileManager.default.createDirectory(
            at: cursorFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old: [String: Any] = [
            "command": AgentHookConfiguration.shellQuoted(helper.path) + " cursor "
                + AgentHookConfiguration.shellQuoted(fixture.activity.paths.spool.path),
            "timeout": 1,
        ]
        let before = try JSONSerialization.data(
            withJSONObject: [
                "version": 1,
                "hooks": ["stop": [old, ["command": "my-hook"]], "sessionStart": [old]],
            ])
        try before.write(to: cursorFile)

        await store.prepareNow(.grokBuild, removing: false, owner: fixture.owner)
        let change = try #require(store.pending)
        #expect(change.hooks?.provider == .grok)
        #expect(change.hooks?.destination.path.hasSuffix("/.grok/hooks/rafu.json") == true)
        let legacy = try #require(change.legacyCursor)
        #expect(legacy.changedEvents == ["sessionStart", "stop"])
        #expect(AgentSetupReviewText.subtitle(change).hasPrefix("Rafu changes 3 files."))
        // Nothing is written before the review is confirmed.
        #expect(try Data(contentsOf: cursorFile) == before)

        await store.applyNow()
        #expect(store.state(for: .grokBuild) == .connected)
        #expect(store.message(for: .grokBuild)?.contains("old Cursor CLI entries") == true)
        let after = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: cursorFile))
                as? [String: Any])
        #expect(after["version"] as? Int == 1)
        let hooks = try #require(after["hooks"] as? [String: Any])
        #expect(hooks["sessionStart"] == nil)
        #expect((hooks["stop"] as? [[String: Any]])?.count == 1)

        // Connect again: nothing to write, no review.
        await store.prepareNow(.grokBuild, removing: false, owner: fixture.owner)
        #expect(store.pending == nil)
    }

    @Test("Cancel drops the review and writes nothing")
    func cancel() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.prepareNow(.grokBuild, removing: false, owner: fixture.owner)
        #expect(store.pending?.skills.isEmpty == true)
        store.cancelReview()
        #expect(store.pending == nil)
        #expect(store.pendingOwner == nil)
        #expect(
            !FileManager.default.fileExists(atPath: fixture.home.appending(path: ".grok").path))
    }

    @Test("Unreadable bundled skills give words and block only Connect")
    func unreadableSkills() async throws {
        let fixture = try Fixture(catalogs: {
            throw ConductorBundledSkillError.resourcesUnavailable
        })
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.refresh()
        #expect(store.pieceState(.skills, for: .claudeCode) == .outdated)
        await store.prepareNow(.claudeCode, removing: false, owner: fixture.owner)
        #expect(store.pending == nil)
        #expect(store.message(for: .claudeCode)?.isEmpty == false)
    }

    @Test("The success words name no file content")
    func successWords() {
        let connect = AgentSetupChange(
            cli: .antigravity, removing: false, hooks: nil, tools: nil, skills: [])
        #expect(AgentIntegrationStatusStore.successMessage(connect) == "Connected.")
        #expect(AgentSetupReviewText.title(connect) == "Connect Antigravity")
        #expect(!AgentSetupReviewText.subtitle(connect).contains("Canvas"))
    }
}
