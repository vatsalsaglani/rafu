import Foundation
import Testing

@testable import RafuApp

/// The move of stored Cursor CLI state to Grok Build. Every test uses its own
/// defaults suite; none reads or writes the app's real defaults.
@Suite("Grok Build roster migration")
@MainActor
struct GrokBuildRosterMigrationTests {
    private func withSuite(_ body: (UserDefaults) throws -> Void) rethrows {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.grok-roster-migration")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        try body(defaults)
    }

    @Test("Each key of the Cursor CLI row moves or goes")
    func migratesEachKey() {
        withSuite { defaults in
            defaults.set(false, forKey: "conductorAdapterEnabled.cursor")
            defaults.set("auto", forKey: "conductorAdapterDefaultModel.cursor")
            defaults.set(Data("[]".utf8), forKey: "conductorDiscoveredModels.cursor")
            defaults.set(["claudeCode", "cursor"], forKey: AgentSetupMemory.usedKey)
            defaults.set(["cursor"], forKey: AgentSetupMemory.disconnectedKey)
            defaults.set(
                ["codex.activity", "cursor.activity"], forKey: AgentSetupMemory.wasInPlaceKey)
            defaults.set(
                ["cursor.setup", "codex.setup"], forKey: AgentConnectNoticeStore.shownKey)
            defaults.set(["cursor", "codex"], forKey: AgentSetupUpdateCheck.cardKey)
            defaults.set(
                ["cursor=Rafu Lightning", "codex=Rafu Lightning"],
                forKey: AgentSetupUpdateCheck.cardOtherCopyKey)
            defaults.set(
                ["claude", "cursor"], forKey: AgentActivityStore.connectedProvidersKey)

            GrokBuildRosterMigration.run(defaults: defaults)

            #expect(defaults.object(forKey: "conductorAdapterEnabled.cursor") == nil)
            #expect(
                defaults.object(forKey: ConductorEnableStore.key(for: .grokBuild)) as? Bool
                    == false)
            #expect(defaults.object(forKey: "conductorAdapterDefaultModel.cursor") == nil)
            #expect(defaults.object(forKey: "conductorDiscoveredModels.cursor") == nil)
            #expect(
                defaults.stringArray(forKey: AgentSetupMemory.usedKey)
                    == ["claudeCode", "grokBuild"])
            #expect(
                defaults.stringArray(forKey: AgentSetupMemory.disconnectedKey) == ["grokBuild"])
            #expect(
                defaults.stringArray(forKey: AgentSetupMemory.wasInPlaceKey) == ["codex.activity"])
            #expect(
                defaults.stringArray(forKey: AgentConnectNoticeStore.shownKey) == ["codex.setup"])
            #expect(defaults.stringArray(forKey: AgentSetupUpdateCheck.cardKey) == ["codex"])
            #expect(
                defaults.stringArray(forKey: AgentSetupUpdateCheck.cardOtherCopyKey)
                    == ["codex=Rafu Lightning"])
            #expect(
                defaults.stringArray(forKey: AgentActivityStore.connectedProvidersKey)
                    == ["claude"])
            #expect(defaults.bool(forKey: GrokBuildRosterMigration.doneKey))
        }
    }

    @Test("A second run changes nothing")
    func secondRunChangesNothing() {
        withSuite { defaults in
            defaults.set(["cursor"], forKey: AgentSetupMemory.usedKey)
            GrokBuildRosterMigration.run(defaults: defaults)
            // State written after the first run stays as it is.
            defaults.set(["cursor"], forKey: AgentSetupMemory.usedKey)
            defaults.set(true, forKey: "conductorAdapterEnabled.cursor")
            GrokBuildRosterMigration.run(defaults: defaults)
            #expect(defaults.stringArray(forKey: AgentSetupMemory.usedKey) == ["cursor"])
            #expect(defaults.object(forKey: "conductorAdapterEnabled.cursor") as? Bool == true)
        }
    }

    @Test("A user who set the new switch first keeps it")
    func newSwitchWins() {
        withSuite { defaults in
            defaults.set(false, forKey: "conductorAdapterEnabled.cursor")
            defaults.set(true, forKey: ConductorEnableStore.key(for: .grokBuild))
            GrokBuildRosterMigration.run(defaults: defaults)
            #expect(
                defaults.object(forKey: ConductorEnableStore.key(for: .grokBuild)) as? Bool
                    == true)
            #expect(defaults.object(forKey: "conductorAdapterEnabled.cursor") == nil)
        }
    }

    @Test("Nothing stored: only the done flag is written")
    func nothingStored() {
        withSuite { defaults in
            GrokBuildRosterMigration.run(defaults: defaults)
            #expect(defaults.object(forKey: ConductorEnableStore.key(for: .grokBuild)) == nil)
            #expect(defaults.object(forKey: AgentSetupMemory.usedKey) == nil)
            #expect(defaults.bool(forKey: GrokBuildRosterMigration.doneKey))
        }
    }

    @Test("Legacy entries are the id, or start with the id and a dot or an equals sign")
    func legacyEntries() {
        #expect(GrokBuildRosterMigration.isLegacyEntry("cursor"))
        #expect(GrokBuildRosterMigration.isLegacyEntry("cursor.activity"))
        #expect(GrokBuildRosterMigration.isLegacyEntry("cursor=Rafu"))
        #expect(!GrokBuildRosterMigration.isLegacyEntry("cursorX"))
        #expect(!GrokBuildRosterMigration.isLegacyEntry("grokBuild.activity"))
    }
}
