import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The notice after an app update: the pure rules, the "was connected"
/// list, the one check (with the real file reads in a temporary home), and
/// "Review All…". No test reads or writes the real `~/.claude`, `~/.codex`
/// or `~/.gemini`, and none shows an alert.
@Suite("Agent setup update check")
@MainActor
struct AgentSetupUpdateCheckTests {
    @MainActor
    private final class Fixture {
        let home = FileManager.default.temporaryDirectory.appending(
            path: "rafu-agent-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-update")
        let activity: AgentActivityStore
        let store: AgentIntegrationStatusStore
        let memory: AgentSetupMemory
        let owner = ObjectIdentifier(NSObject())
        /// The helper of the other app copy (Rafu Lightning).
        let lightning: AgentTrackingPaths
        var bin: URL { home.appending(path: "bin", directoryHint: .isDirectory) }
        var presented: [(String, [AgentSetupUpdateNeed])] = []
        var resetKeys: [Set<ConductorCLIID>] = []
        var reads = 0

        var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

        init() throws {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: home.appending(path: "bin", directoryHint: .isDirectory),
                withIntermediateDirectories: true)
            let helper = home.appending(path: "fake-helper")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helper)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: helper.path)
            lightning = AgentTrackingPaths(
                root: home.appending(path: "Rafu Lightning/AgentTracking"))
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            memory = AgentSetupMemory(defaults: defaults)
            activity = AgentActivityStore(
                paths: AgentTrackingPaths(root: home.appending(path: "Rafu/AgentTracking")),
                defaults: defaults, agentRequests: AgentRequestStore(), terminals: { [] })
            store = AgentIntegrationStatusStore(
                activityStore: activity, home: home, environment: [:], bundledHelper: helper,
                cliURL: URL(
                    fileURLWithPath: "/Applications/Rafu.app/Contents/SharedSupport/bin/rafu"),
                identity: .release, memory: memory)
        }

        /// An executable file named like the agent's command.
        func install(_ name: String) throws {
            let file = bin.appending(path: name)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: file.path)
        }

        /// The Antigravity hook file of the incident: only Rafu Lightning's
        /// hook name, with its own helper.
        func writeLightningAntigravityHooks() throws {
            let destination = store.hooks.destination(for: .agy)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let change = try AgentHookConfiguration.plan(
                provider: .agy, destination: destination, existing: nil,
                helper: lightning.helper, spool: lightning.spool, removing: false,
                identity: .lightning)
            try change.after.write(to: destination)
        }

        func makeCheck(connected: Set<AgentHookProvider> = []) -> AgentSetupUpdateCheck {
            let store = store
            let home = home
            let bin = bin
            let helper = lightning.helper
            return AgentSetupUpdateCheck(
                defaults: defaults, memory: memory,
                dependencies: .init(
                    read: { [unowned self] cli in
                        reads += 1
                        return await store.refresh(cli, includeTools: true)
                    },
                    installed: { clis in
                        await AgentSetupUpdateIO.installed(
                            clis, home: home, searchPath: bin.path)
                    },
                    otherCopy: { clis in
                        let targets = clis.compactMap {
                            cli -> (ConductorCLIID, AgentHookProvider, URL)? in
                            guard let provider = AgentSetupTarget.target(for: cli)?.hookProvider
                            else { return nil }
                            return (cli, provider, store.hooks.destination(for: provider))
                        }
                        return await AgentSetupUpdateIO.otherCopy(targets, helper: helper)
                    },
                    otherCopyName: "Rafu Lightning",
                    connectedProviders: { connected },
                    resetStripKeys: { [unowned self] in resetKeys.append($0) },
                    present: { [unowned self] version, needs in
                        presented.append((version, needs))
                    }))
        }

        func tearDown() {
            activity.stopAnswering()
            TestDefaultsSuite.remove(suite)
            try? FileManager.default.removeItem(at: home)
        }
    }

    // MARK: - Pure rules

    @Test("Older pieces are always open; missing pieces only when known or used")
    func policyNeeds() {
        let states: [ConductorCLIID: [AgentSetupPiece: AgentSetupPieceState]] = [
            .claudeCode: [.activity: .outdated, .skills: .inPlace],
            .codex: [.activity: .missing, .skills: .inPlace],
            .grokBuild: [.activity: .missing],
            .antigravity: [.activity: .missing, .tools: .missing, .skills: .missing],
        ]
        let needs = AgentSetupUpdatePolicy.needs(
            states: states, wasInPlace: ["codex.activity"], installed: [.grokBuild, .antigravity],
            used: [.antigravity])
        #expect(needs.map(\.cli) == [.claudeCode, .codex, .antigravity])
        #expect(needs.map(\.reason) == [.olderRafu, .removed, .notConnectedHere])
        #expect(needs[0].keys == ["claudeCode.activity"])
        #expect(needs[2].pieces == [.activity, .tools, .skills])
        // Installed but never used, or used but not installed: no notice.
        #expect(
            AgentSetupUpdatePolicy.needs(
                states: [.grokBuild: [.activity: .missing]], wasInPlace: [],
                installed: [.grokBuild],
                used: []
            ).isEmpty)
        #expect(
            AgentSetupUpdatePolicy.needs(
                states: [.grokBuild: [.activity: .missing]], wasInPlace: [], installed: [],
                used: [.grokBuild]
            ).isEmpty)
    }

    @Test("A piece Rafu could not read never opens a need")
    func unreadableGivesNoNeed() {
        let needs = AgentSetupUpdatePolicy.needs(
            states: [.claudeCode: [:], .codex: [.activity: .checking]],
            wasInPlace: ["claudeCode.activity", "codex.activity"], installed: [.claudeCode],
            used: [.claudeCode])
        #expect(needs.isEmpty)
    }

    @Test("Only a new version (or the first recorded launch after a connection) checks")
    func shouldCheck() {
        #expect(AgentSetupUpdatePolicy.shouldCheck(.update, hadConnectedAgent: false))
        #expect(AgentSetupUpdatePolicy.shouldCheck(.firstRecordedLaunch, hadConnectedAgent: true))
        #expect(
            !AgentSetupUpdatePolicy.shouldCheck(.firstRecordedLaunch, hadConnectedAgent: false))
        #expect(!AgentSetupUpdatePolicy.shouldCheck(.unchanged, hadConnectedAgent: true))
        #expect(AppVersionChangeKind(.changed(from: "1", to: "2")) == .update)
        #expect(AppVersionChangeKind(.firstLaunch(current: "2")) == .firstRecordedLaunch)
        #expect(AppVersionChangeKind(.unchanged(current: "2")) == .unchanged)
    }

    @Test("The words of the alert and the card")
    func words() {
        let older = AgentSetupUpdateNeed(cli: .claudeCode, reason: .olderRafu, pieces: [.activity])
        let here = AgentSetupUpdateNeed(
            cli: .antigravity, reason: .notConnectedHere, pieces: [.activity],
            otherCopyName: "Rafu Lightning")
        #expect(
            AgentSetupUpdatePolicy.alertTitle(version: "0.1.31")
                == "Rafu was updated to version 0.1.31.")
        let body = AgentSetupUpdatePolicy.alertBody([older, older])
        #expect(
            body.hasPrefix(
                "2 agent connections are from an older Rafu. Review the changes to update them."))
        #expect(AgentSetupUpdatePolicy.alertBody([older, here]).contains("need a review"))
        #expect(
            AgentSetupUpdatePolicy.line(here)
                == "Antigravity: not connected in this copy of Rafu. Connected to Rafu Lightning only."
        )
        #expect(AgentSetupUpdatePolicy.line(older) == "Claude Code: from an older Rafu.")
        #expect(
            AgentSetupUpdatePolicy.cardLine(
                .codex, pieces: [.outdated, .inPlace], otherCopyName: nil)
                == "Codex: from an older Rafu.")
        for text in [body, AgentSetupUpdatePolicy.cardTitle, AgentSetupUpdatePolicy.cardMessage] {
            #expect(!text.contains("Canvas"))
            #expect(!text.contains("Conductor"))
        }
    }

    // MARK: - The "was connected" list

    @Test("The list fills one time from the old connected providers")
    func memorySeed() throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.memory.seedIfNeeded(connected: [.agy, .claude])
        #expect(fixture.memory.wasInPlace == ["antigravity.activity", "claudeCode.activity"])
        fixture.memory.seedIfNeeded(connected: [.codex])
        #expect(fixture.memory.wasInPlace == ["antigravity.activity", "claudeCode.activity"])
        fixture.memory.forget(.claudeCode)
        #expect(fixture.memory.wasInPlace == ["antigravity.activity"])
        fixture.memory.noteUsed(.grokBuild)
        fixture.memory.noteUsed(.grokBuild)
        #expect(fixture.memory.used == [.grokBuild])
    }

    @Test("A Connect adds the pieces to the list; a reviewed Disconnect removes them")
    func memoryFollowsConnectAndDisconnect() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.refresh()
        #expect(fixture.memory.wasInPlace.isEmpty)
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        await store.applyNow()
        #expect(fixture.memory.wasInPlace == ["codex.activity", "codex.skills"])
        await store.prepareNow(.codex, removing: true, owner: fixture.owner)
        await store.applyNow()
        #expect(fixture.memory.wasInPlace.isEmpty)
    }

    // MARK: - The check

    @Test(
        "The incident: only Rafu Lightning has Antigravity hooks; the release copy lists Antigravity"
    )
    func incident() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try fixture.install("agy")
        try fixture.install("claude")
        try fixture.writeLightningAntigravityHooks()
        let check = fixture.makeCheck()
        await check.checkNow(version: "0.1.31")

        let (version, needs) = try #require(fixture.presented.first)
        #expect(version == "0.1.31")
        // Claude Code is installed but was never used: no notice for it.
        #expect(needs.map(\.cli) == [.antigravity])
        let need = try #require(needs.first)
        #expect(need.reason == .notConnectedHere)
        #expect(need.pieces == [.activity, .tools, .skills])
        #expect(need.otherCopyName == "Rafu Lightning")
        #expect(check.cardAgents == [.antigravity])
        #expect(check.cardOtherCopy[.antigravity] == "Rafu Lightning")
        #expect(fixture.resetKeys == [[.antigravity]])
        // The read wrote no agent file.
        let hooks = try Data(contentsOf: fixture.store.hooks.destination(for: .agy))
        #expect(!String(decoding: hooks, as: UTF8.self).contains("\"rafu-activity\""))
        #expect(
            !FileManager.default.fileExists(
                atPath: fixture.home.appending(path: ".gemini/config/mcp_config.json").path))
    }

    @Test("One alert for each pair of version and open set")
    func toldOnce() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try fixture.install("agy")
        try fixture.writeLightningAntigravityHooks()
        let check = fixture.makeCheck()
        await check.checkNow(version: "0.1.31")
        await check.checkNow(version: "0.1.31")
        #expect(fixture.presented.count == 1)
        // A new launch object on the same defaults: still told.
        await fixture.makeCheck().checkNow(version: "0.1.31")
        #expect(fixture.presented.count == 1)
        await check.checkNow(version: "0.1.32")
        #expect(fixture.presented.count == 2)
    }

    @Test("A connection that was in place and is gone is listed, also when not installed")
    func removedConnection() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.memory.noteInPlace(["grokBuild.activity"])
        await fixture.makeCheck().checkNow(version: "2")
        let needs = try #require(fixture.presented.first?.1)
        #expect(needs.map(\.cli) == [.grokBuild])
        #expect(needs.first?.reason == .removed)
    }

    @Test("An agent disconnected on purpose stays out of the alert; the card may list it")
    func disconnectedAgentStaysOutOfTheAlert() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try fixture.install("claude")
        fixture.memory.noteUsed(.claudeCode)

        // Control: installed and used, not connected: the alert lists it.
        let control = fixture.makeCheck()
        await control.checkNow(version: "0.1.31")
        #expect(fixture.presented.first?.1.map(\.cli) == [.claudeCode])

        // A reviewed Disconnect: no alert at the next update, card kept.
        fixture.memory.forget(.claudeCode)
        #expect(fixture.memory.disconnected == [.claudeCode])
        let check = fixture.makeCheck()
        await check.checkNow(version: "0.1.32")
        #expect(fixture.presented.count == 1)
        #expect(check.cardAgents == [.claudeCode])

        // "Later" and a closed card never mark an agent as disconnected.
        check.dismissCard()
        #expect(fixture.memory.disconnected == [.claudeCode])

        // A reviewed Connect makes the agent eligible again.
        fixture.memory.reconnected(.claudeCode)
        #expect(fixture.memory.disconnected.isEmpty)
        await fixture.makeCheck().checkNow(version: "0.1.33")
        #expect(fixture.presented.count == 2)
    }

    @Test("A reviewed Disconnect through the store records the agent; Connect clears it")
    func storeDisconnectRecordsTheAgent() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.refresh()
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        await store.applyNow()
        #expect(fixture.memory.disconnected.isEmpty)
        await store.prepareNow(.codex, removing: true, owner: fixture.owner)
        await store.applyNow()
        #expect(fixture.memory.disconnected == [.codex])
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        await store.applyNow()
        #expect(fixture.memory.disconnected.isEmpty)
    }

    @Test("The alert list drops a disconnected agent unless a piece is from an older Rafu")
    func alertNeedsFilter() {
        let notConnected = AgentSetupUpdateNeed(
            cli: .codex, reason: .notConnectedHere, pieces: [.activity])
        let older = AgentSetupUpdateNeed(cli: .claudeCode, reason: .olderRafu, pieces: [.activity])
        let other = AgentSetupUpdateNeed(
            cli: .grokBuild, reason: .notConnectedHere, pieces: [.activity])
        let needs = [notConnected, older, other]
        #expect(
            AgentSetupUpdatePolicy.alertNeeds(needs, disconnected: [.codex, .claudeCode])
                == [older, other])
        #expect(AgentSetupUpdatePolicy.alertNeeds(needs, disconnected: []) == needs)
    }

    @Test("Nothing to update shows no alert and no card")
    func nothingToUpdate() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try fixture.install("claude")
        let check = fixture.makeCheck()
        await check.checkNow(version: "2")
        #expect(fixture.presented.isEmpty)
        #expect(check.cardAgents.isEmpty)
        check.dismissCard()
        #expect(fixture.defaults.stringArray(forKey: AgentSetupUpdateCheck.cardKey) == nil)
    }

    @Test("The card survives a new launch and Later closes it")
    func cardPersists() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try fixture.install("agy")
        try fixture.writeLightningAntigravityHooks()
        await fixture.makeCheck().checkNow(version: "2")
        let next = fixture.makeCheck()
        #expect(next.cardAgents == [.antigravity])
        #expect(next.cardOtherCopy[.antigravity] == "Rafu Lightning")
        next.dismissCard()
        #expect(fixture.makeCheck().cardAgents.isEmpty)
    }

    @Test("The Review All request goes to its window, once")
    func reviewAllRequest() throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let check = fixture.makeCheck()
        let other = ObjectIdentifier(NSObject())
        check.reviewAllRequest = AgentReviewAllRequest(owner: fixture.owner, clis: [.codex])
        #expect(check.takeReviewAllRequest(owner: other) == nil)
        #expect(check.takeReviewAllRequest(owner: fixture.owner) == [.codex])
        #expect(check.takeReviewAllRequest(owner: fixture.owner) == nil)
        check.reviewAllRequest = AgentReviewAllRequest(owner: nil, clis: [.grokBuild])
        #expect(check.takeReviewAllRequest(owner: other) == [.grokBuild])
    }

    // MARK: - Review All

    @Test("Review All shows one sheet for each agent in turn and skips a no-op")
    func reviewAllSequence() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.refresh()
        // Codex is already connected: Review All skips it.
        await store.prepareNow(.codex, removing: false, owner: fixture.owner)
        await store.applyNow()

        await store.reviewAllNow([.codex, .grokBuild, .claudeCode], owner: fixture.owner)
        #expect(store.pending?.cli == .grokBuild)
        #expect(store.reviewQueue == [.claudeCode])
        #expect(store.isReviewingAll)
        await store.applyNow()
        #expect(store.state(for: .grokBuild) == .connected)
        #expect(store.pending?.cli == .claudeCode)
        #expect(store.pendingOwner == fixture.owner)
        await store.applyNow()
        #expect(store.pending == nil)
        #expect(!store.isReviewingAll)
        #expect(!store.isBusy)
        #expect(store.state(for: .claudeCode) == .connected)
    }

    @Test("Cancel stops Review All and writes nothing more")
    func reviewAllCancel() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let store = fixture.store
        await store.refresh()
        await store.reviewAllNow([.grokBuild, .codex], owner: fixture.owner)
        #expect(store.pending?.cli == .grokBuild)
        store.cancelReview()
        #expect(store.pending == nil)
        #expect(store.reviewQueue.isEmpty)
        #expect(!store.isReviewingAll)
        #expect(!store.isBusy)
        #expect(store.state(for: .grokBuild) == .notConnected)
        #expect(store.state(for: .codex) == .notConnected)
    }

    // MARK: - Terminal strip

    @Test("After an update the strip may show again for the listed agents only")
    func forgetShownKeys() {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-update-strip")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(
            ["antigravity.tools", "antigravity.setup", "codex.setup"],
            forKey: AgentConnectNoticeStore.shownKey)
        let notices = AgentConnectNoticeStore(
            defaults: defaults, reader: { _, _ in [:] }, cache: { _, _ in nil })
        notices.forgetShown(for: [.antigravity])
        #expect(notices.shown == ["codex.setup"])
        #expect(defaults.stringArray(forKey: AgentConnectNoticeStore.shownKey) == ["codex.setup"])
    }

    @Test("Finding an installed agent looks only at files")
    func installedLooksAtFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try fixture.install("grok")
        // Not executable: not installed.
        try Data().write(to: fixture.bin.appending(path: "claude"))
        let found = await AgentSetupUpdateIO.installed(
            [.claudeCode, .grokBuild, .kimi], home: fixture.home,
            searchPath: fixture.bin.path + ":relative/bin")
        #expect(found == [.grokBuild])
    }
}
