import Foundation
import RafuCore
import Testing

@testable import RafuApp

// Usage for each agent profile in the notch and menu bar model, and the
// profile in agent rows (the decision record about agent profiles, ADR
// 0053). Each test builds its own `NotchCompanionModel()`, never `.shared`,
// and injects the profiles and the readers: no home folder, Keychain or
// network is read.

private nonisolated struct FixedUsageStrategy: UsageFetchStrategy {
    let id: String
    let snapshot: UsageSnapshot
    func isAvailable(_ context: UsageFetchContext) async -> Bool { true }
    func fetch(_ context: UsageFetchContext) async throws -> UsageSnapshot { snapshot }
    func shouldFallback(on error: Error) -> Bool { false }
}

/// A registry with one enabled descriptor for each snapshot, plus enabled
/// descriptors with no data for `empty` (so profile accounts of that
/// provider are read while its default account shows nothing).
private func registryReader(_ snapshots: [UsageSnapshot], empty: [UsageProviderID] = [])
    -> UsageRegistryReader
{
    UsageRegistryReader(
        descriptors: snapshots.map { snapshot in
            UsageProviderDescriptor(
                id: snapshot.providerID,
                displayName: UsageProviderRegistry.descriptor(for: snapshot.providerID)?
                    .displayName ?? snapshot.providerID.rawValue,
                authPattern: .localZeroConfig, disclosure: "fixture", defaultEnabled: true,
                makeStrategies: { _ in
                    [FixedUsageStrategy(id: snapshot.providerID.rawValue, snapshot: snapshot)]
                })
        }
            + empty.map { id in
                UsageProviderDescriptor(
                    id: id, displayName: id.rawValue, authPattern: .localZeroConfig,
                    disclosure: "fixture", defaultEnabled: true, makeStrategies: { _ in [] })
            },
        makeContext: { now in
            UsageFetchContext(
                now: now, readFile: { _ in nil }, http: .noop, credential: { _ in nil },
                cookieHeader: { _ in nil })
        },
        isEnabled: { _ in true },
        resolveCredentials: { _, _ in [:] },
        hasNetworkConsent: { _ in false })
}

private func codexRollout(primary: Double) -> String {
    #"{"payload":{"rate_limits":{"primary":{"used_percent":\#(primary),"window_minutes":300},"secondary":{"used_percent":5,"window_minutes":10080}}}}"#
}

/// Profile folders with an empty `sessions` folder each, so the reader's
/// folder check passes and the injected closure gives the contents.
private final class ProfileFolders: Sendable {
    let root = FileManager.default.temporaryDirectory.appending(
        path: "rafu-notch-accounts-\(UUID().uuidString)", directoryHint: .isDirectory)

    func folder(_ name: String) throws -> String {
        let url = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: url.appending(path: "sessions"), withIntermediateDirectories: true)
        return url.path
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

@MainActor
private final class ProfileList {
    var profiles: [AgentProfile]
    init(_ profiles: [AgentProfile]) { self.profiles = profiles }
}

@MainActor
@Suite struct NotchUsageAccountsTests {
    @Test func noProfileReadsNoAccountAndKeepsTheGlance() async {
        let model = NotchCompanionModel()
        model.usageProfiles = { [] }
        model.usageAccountReader = UsageAccountReader(
            readCodex: { _ in
                Issue.record("read an account with no profile")
                return nil
            },
            readClaude: { _, _ in [] })
        model.usageReader = registryReader([
            UsageSnapshot(
                providerID: .codex,
                windows: [UsageWindow(label: "5h", percent: 30, tokens: nil, resetsAt: nil)],
                costLine: nil, identity: nil)
        ])

        await model.refreshUsage(force: true)?.value

        #expect(model.usageAccountSnapshots.isEmpty)
        #expect(model.usageAccountCards(for: .codex, showsNames: true).isEmpty)
        #expect(model.usageSectionProviders == [.codex])
        #expect(model.islandUsageGlance?.percentText == "30%")
        #expect(model.islandUsageGlance?.spokenLabel.hasPrefix("Usage: Codex,") == true)
    }

    @Test func theGlanceTakesTheHighestWindowOfAllAccountsAndNamesIt() async throws {
        let folders = ProfileFolders()
        let personal = AgentProfile(
            kind: .codex, name: "Personal", configDirectory: try folders.folder("personal"))
        let work = AgentProfile(
            kind: .codex, name: "Work", configDirectory: try folders.folder("work"))
        let workFolder = work.configDirectory
        let model = NotchCompanionModel()
        model.usageProfiles = { [personal, work] }
        model.usageAccountReader = UsageAccountReader(
            readCodex: { url in
                let percent: Double = url.path.hasPrefix(workFolder) ? 82 : 40
                return (codexRollout(primary: percent), Date())
            },
            readClaude: { _, _ in [] })
        model.usageReader = registryReader([
            UsageSnapshot(
                providerID: .codex,
                windows: [UsageWindow(label: "5h", percent: 30, tokens: nil, resetsAt: nil)],
                costLine: nil, identity: nil)
        ])

        await model.refreshUsage(force: true)?.value

        #expect(model.usageAccountSnapshots.count == 2)
        let cards = model.usageAccountCards(for: .codex, showsNames: true)
        #expect(cards.map(\.label) == ["Personal", "Work"])
        #expect(cards.allSatisfy { $0.icon == .fallback })
        #expect(model.usageAccountCards(for: .claude, showsNames: true).isEmpty)
        let glance = try #require(model.islandUsageGlance)
        #expect(glance.percentText == "82%")
        #expect(glance.spokenLabel.hasPrefix("Usage: Work, Codex,"))
    }

    @Test func namesOffShowsNumbersAndNoIcon() async throws {
        let folders = ProfileFolders()
        let personal = AgentProfile(
            kind: .codex, name: "Personal", configDirectory: try folders.folder("personal"))
        let model = NotchCompanionModel()
        model.usageProfiles = { [personal] }
        model.usageAccountReader = UsageAccountReader(
            readCodex: { _ in (codexRollout(primary: 90), Date()) }, readClaude: { _, _ in [] })
        model.usageReader = registryReader([], empty: [.codex])

        await model.refreshUsage(force: true)?.value

        UsageProfileNamesPreference.$override.withValue(.init(true)) {
            model.setUsageShowsProfileNames(false)
            let cards = model.usageAccountCards(for: .codex, showsNames: false)
            #expect(cards.map(\.label) == ["Codex 1"])
            #expect(cards.first?.icon == nil)
            #expect(
                model.islandUsageGlance?.spokenLabel.hasPrefix("Usage: Codex 1, Codex,") == true)
            // Only a profile has Codex data: the section still lists Codex.
            #expect(model.usageSectionProviders == [.codex])
            model.setUsageShowsProfileNames(true)
        }
    }

    @Test func aCodexProfileOlderThanSixHoursDoesNotTakeTheGlance() async throws {
        let folders = ProfileFolders()
        let old = AgentProfile(
            kind: .codex, name: "Old", configDirectory: try folders.folder("old"))
        let model = NotchCompanionModel()
        model.usageProfiles = { [old] }
        model.usageAccountReader = UsageAccountReader(
            readCodex: { _ in (codexRollout(primary: 99), Date().addingTimeInterval(-7 * 3_600)) },
            readClaude: { _, _ in [] })
        model.usageReader = registryReader([
            UsageSnapshot(
                providerID: .codex,
                windows: [UsageWindow(label: "5h", percent: 30, tokens: nil, resetsAt: nil)],
                costLine: nil, identity: nil)
        ])

        await model.refreshUsage(force: true)?.value

        // The card still shows, with its age; the glance keeps today's 30%.
        #expect(model.usageAccountCards(for: .codex, showsNames: true).count == 1)
        #expect(model.islandUsageGlance?.percentText == "30%")
    }

    @Test func aRemovedProfileDisappearsBeforeTheNextRead() async throws {
        let folders = ProfileFolders()
        let personal = AgentProfile(
            kind: .codex, name: "Personal", configDirectory: try folders.folder("personal"))
        let model = NotchCompanionModel()
        let box = ProfileList([personal])
        model.usageProfiles = { box.profiles }
        model.usageAccountReader = UsageAccountReader(
            readCodex: { _ in (codexRollout(primary: 50), Date()) }, readClaude: { _, _ in [] })
        model.usageReader = registryReader([], empty: [.codex])

        await model.refreshUsage(force: true)?.value
        #expect(model.usageAccountCards(for: .codex, showsNames: true).count == 1)
        box.profiles = []
        #expect(model.usageAccountCards(for: .codex, showsNames: true).isEmpty)
    }

    // MARK: Agent rows

    @Test func anAgentRowShowsItsProfileAfterTheTitle() {
        let rows = NotchAgentRow.rows(from: [
            NotchTerminalInput(
                id: UUID(), title: "claude", cli: .claudeCode, status: .running,
                boardID: UUID(), cardID: UUID(), cardTitle: "Refactor", profileName: "Personal"),
            NotchTerminalInput(
                id: UUID(), title: "codex", cli: .codex, status: .running, boardID: UUID(),
                cardID: UUID(), cardTitle: "Docs"),
        ])
        #expect(rows.map(\.shownTitle) == ["Refactor · Personal", "Docs"])
        #expect(rows[0].accessibilityLabel.hasPrefix("Refactor · Personal, Claude Code"))
    }

    @Test func upNextTitleKeepsFullAccessAndTakesTheProfile() {
        let row = NotchAgentRow(
            id: UUID(), title: "codex", cli: .codex, phase: .needsYou, fullAccess: true)
        let titled = row.preferringCardTitle("Release", profileName: "Work")
        #expect(titled.shownTitle == "Release · Work")
        #expect(titled.fullAccess)
        #expect(row.preferringCardTitle(nil).shownTitle == "codex")
    }

    @Test func profileNameComesFromTheNodeSelection() {
        let suite = TestDefaultsSuite.name("NotchUsageAccountsTests")
        let defaults = UserDefaults(suiteName: suite)!
        defer { TestDefaultsSuite.remove(suite) }
        let work = AgentProfile(kind: .claude, name: "Work", configDirectory: "/tmp/rafu-w")
        let personal = AgentProfile(
            kind: .claude, name: "Personal", configDirectory: "/tmp/rafu-p")
        let assignments = AgentProfileAssignmentStore(defaults: defaults)
        let profiles = CanvasAgentProfiles(
            assignments: assignments, loadProfiles: { [work, personal] },
            folderExists: { _ in true }, status: { _ in nil })
        let board = UUID()
        let card = UUID()
        assignments.setNodeChoice(
            .profile(personal.id), board: CanvasID(rawValue: board),
            card: CanvasCardID(rawValue: card), kind: .claude)

        CanvasAgentProfiles.$override.withValue(profiles) {
            @MainActor func name(_ cli: ConductorCLIID, showsNames: Bool = true, node: UUID? = nil)
                -> String?
            {
                NotchCompanionModel.agentProfileName(
                    board: board, card: node ?? card, cli: cli, workspace: nil,
                    showsNames: showsNames)
            }
            #expect(name(.claudeCode) == "Personal")
            #expect(name(.claudeCode, showsNames: false) == "Claude 2")
            // No Codex profile, another node on the default account, and an
            // agent with no profiles: no suffix.
            #expect(name(.codex) == nil)
            #expect(name(.claudeCode, node: UUID()) == nil)
            #expect(name(.grokBuild) == nil)
        }
    }
}
