import Foundation

/// A section of a page, for example "Alerts" of Notch & Island.
nonisolated struct SettingsSectionID: Hashable, Sendable {
    let page: SettingsPane
    let section: String
}

/// Who pays when a setting is on, with the reason in words.
nonisolated enum SettingsCost: Hashable, Sendable {
    case money(String)
    /// The plan or the credit of the agent that the user chose.
    case agentPlan(String)

    var text: String {
        switch self {
        case .money(let text), .agentPlan(let text): text
        }
    }
}

/// What the page, the search and the details of one row need to know. The
/// state of the row is not here, because it changes.
nonisolated struct SettingsRowInfo: Identifiable, Equatable, Sendable {
    let id: SettingsRowID
    /// The name on the page and in the search.
    let title: String
    /// The words of the row before the sidebar. Only for the search: never
    /// show them.
    var oldTitle = ""
    /// For example "General › Notch".
    let oldPlace: String
    let page: SettingsPane
    /// Empty: the rows at the top of the page, with no title.
    let section: String
    var isAdvanced = false
    /// What leaves this Mac. `nil`: nothing.
    var leavesThisMac: String?
    var cost: SettingsCost?
    /// The words of the risk mark, for example "No sandbox".
    var risk: String?
    /// When a change applies. `nil`: at once.
    var applies: String?
    /// Limits and exceptions, behind the info button.
    var details: String?
    /// The value of a new Rafu.
    var standard: String?
    /// More words for the search.
    var keywords = ""
    /// The row was not in Settings before the sidebar.
    var isNew = false
    /// False until the page shows the row. The search leaves it out.
    var isBuilt = true

    var sectionID: SettingsSectionID { .init(page: page, section: section) }
}

/// The one list of all rows. Each page has its own file.
nonisolated enum SettingsRegistry {
    static let all: [SettingsRowInfo] =
        SettingsRowsGeneral.all + SettingsRowsAppearance.all + SettingsRowsNotch.all
        + SettingsRowsAgents.all + SettingsRowsEnsemble.all + SettingsRowsUsage.all
        + SettingsRowsVoice.all + SettingsRowsMeetings.all + SettingsRowsProviders.all
        + SettingsRowsLanguageServers.all + SettingsRowsPermissions.all

    private static let byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }

    static func info(_ id: SettingsRowID) -> SettingsRowInfo {
        guard let info = byID[id] else { preconditionFailure("No row \(id.rawValue)") }
        return info
    }
}

nonisolated extension SettingsRowID {
    var info: SettingsRowInfo { SettingsRegistry.info(self) }
    var title: String { info.title }
}
