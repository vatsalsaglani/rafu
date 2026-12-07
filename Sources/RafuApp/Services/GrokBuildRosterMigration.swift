import Foundation
import RafuCore

/// Moves stored state of the old Cursor CLI roster entry to Grok Build, or
/// removes it, once.
///
/// Grok Build took the place of the Cursor CLI row. The roster id was
/// `cursor`; it is now `grokBuild`. Every place that kept the old id is in
/// `UserDefaults`, and no file on disk decodes the roster id. The run is
/// guarded by `doneKey`, is idempotent, and is called at launch before any
/// store reads its keys. Main actor: the key names belong to main-actor
/// stores.
///
/// - The enable switch moves to the new id, unless the new key is set.
/// - The default model and the discovered model list are removed: their ids
///   belong to the old program.
/// - The "used" and "disconnected" agent lists name the new id.
/// - The "was connected" list, the connect notice list, the update card and
///   its other-copy list lose each entry of the old id: the old pieces (the
///   Cursor hook file) are not the new ones.
/// - The connected hook providers lose `cursor`.
///
/// The Agents pane expansion ids (`agent.cursor`, `setup.cursor`) live in
/// window scene storage, not in `UserDefaults`; they name no row now and do
/// nothing.
///
/// The old key names are literal in this one file. The new names come from
/// the stores' own key functions.
enum GrokBuildRosterMigration {
    static let doneKey = "rosterMigration.grokBuild.done"
    /// The raw roster id of the Cursor CLI row.
    static let legacyID = "cursor"

    static let legacyEnabledKey = "conductorAdapterEnabled.cursor"
    static let legacyDefaultModelKey = "conductorAdapterDefaultModel.cursor"
    static let legacyDiscoveredModelsKey = "conductorDiscoveredModels.cursor"

    static func run(defaults: UserDefaults) {
        guard !defaults.bool(forKey: doneKey) else { return }
        moveEnableSwitch(defaults)
        defaults.removeObject(forKey: legacyDefaultModelKey)
        defaults.removeObject(forKey: legacyDiscoveredModelsKey)
        for key in [AgentSetupMemory.usedKey, AgentSetupMemory.disconnectedKey] {
            rename(in: key, defaults)
        }
        for key in [
            AgentSetupMemory.wasInPlaceKey, AgentConnectNoticeStore.shownKey,
            AgentSetupUpdateCheck.cardKey, AgentSetupUpdateCheck.cardOtherCopyKey,
            AgentActivityStore.connectedProvidersKey,
        ] {
            removeLegacyEntries(in: key, defaults)
        }
        defaults.set(true, forKey: doneKey)
    }

    private static func moveEnableSwitch(_ defaults: UserDefaults) {
        let newKey = ConductorEnableStore.key(for: .grokBuild)
        if defaults.object(forKey: newKey) == nil,
            defaults.object(forKey: legacyEnabledKey) != nil
        {
            defaults.set(defaults.bool(forKey: legacyEnabledKey), forKey: newKey)
        }
        defaults.removeObject(forKey: legacyEnabledKey)
    }

    /// Replaces `cursor` with `grokBuild` in the string list at `key`.
    private static func rename(in key: String, _ defaults: UserDefaults) {
        guard let values = defaults.stringArray(forKey: key), values.contains(legacyID) else {
            return
        }
        var renamed = Set(values.filter { $0 != legacyID })
        renamed.insert(ConductorCLIID.grokBuild.rawValue)
        defaults.set(renamed.sorted(), forKey: key)
    }

    /// Removes each entry that is `cursor`, or starts with `cursor.` or
    /// `cursor=`, from the string list at `key`. Keeps the order.
    private static func removeLegacyEntries(in key: String, _ defaults: UserDefaults) {
        guard let values = defaults.stringArray(forKey: key) else { return }
        let kept = values.filter { !isLegacyEntry($0) }
        guard kept.count != values.count else { return }
        defaults.set(kept, forKey: key)
    }

    static func isLegacyEntry(_ value: String) -> Bool {
        value == legacyID || value.hasPrefix(legacyID + ".") || value.hasPrefix(legacyID + "=")
    }
}
