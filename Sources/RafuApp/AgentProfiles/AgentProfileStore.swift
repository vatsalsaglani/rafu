import Foundation
import Observation
import RafuCore
import Synchronization

extension AgentProfileKind {
    /// The roster entry of this kind. The roster type lives in the app target,
    /// so the core type keeps its own two-case kind.
    nonisolated var cli: ConductorCLIID {
        switch self {
        case .claude: .claudeCode
        case .codex: .codex
        }
    }
}

/// Settings > Agents > "Show account email". Off by default. While it is Off,
/// Rafu does not ask a status check for the email and shows none.
nonisolated enum AgentProfileEmailPreference {
    static let key = "agents.profiles.showEmail"

    /// A switch a test can flip, without user defaults.
    final class TestSwitch: Sendable {
        private let value: Mutex<Bool>
        init(_ isOn: Bool) { value = Mutex(isOn) }
        var isOn: Bool {
            get { value.withLock { $0 } }
            set { value.withLock { $0 = newValue } }
        }
    }

    /// Tests set this for one task tree instead of writing user defaults.
    @TaskLocal static var override: TestSwitch?

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        override?.isOn ?? (defaults.object(forKey: key) as? Bool ?? false)
    }
}

/// The list of agent profiles, kept in user defaults as one JSON array. The
/// list holds names and folder paths only: no credential, no token and no
/// email. Every change goes through `AgentProfileValidation` and returns a
/// `Result`; nothing here starts a process or reads a profile folder.
@Observable
@MainActor
final class AgentProfileStore {
    static let key = "agents.profiles"
    static let limit = 16

    /// The one list of the app. Settings and the Ensemble read the same
    /// instance, so a change in one shows in the other at once.
    static let shared = AgentProfileStore()

    private(set) var profiles: [AgentProfile]

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Bytes that do not decode give an empty list and no crash. They stay
        // in place until the next successful change writes a new list.
        if let data = defaults.data(forKey: Self.key),
            let decoded = try? JSONDecoder().decode([AgentProfile].self, from: data)
        {
            profiles = decoded
        } else {
            profiles = []
        }
    }

    func profile(id: UUID) -> AgentProfile? {
        profiles.first { $0.id == id }
    }

    func profiles(of kind: AgentProfileKind) -> [AgentProfile] {
        profiles.filter { $0.kind == kind }
    }

    /// Adds a profile for a folder that exists. `workspaceRoots` are the open
    /// workspace folders; a profile folder may not lie inside one.
    @discardableResult
    func add(
        kind: AgentProfileKind,
        name: String,
        folder: String,
        home: String = NSHomeDirectory(),
        workspaceRoots: [String] = [],
        cleansProviderVariables: Bool = true,
        expectedSignIn: AgentProfileSignInKind? = nil,
        createdByRafu: Bool = false,
        icon: AgentProfileIcon? = nil,
        isDirectory: (String) -> Bool = AgentProfileStore.folderExists
    ) -> Result<AgentProfile, AgentProfileValidation.Problem> {
        guard profiles.count < Self.limit else { return .failure(.limitReached) }
        let validName: String
        switch AgentProfileValidation.name(
            name, kind: kind, existing: profiles, excluding: nil)
        {
        case .success(let value): validName = value
        case .failure(let problem): return .failure(problem)
        }
        let validFolder: String
        switch AgentProfileValidation.folder(
            folder, kind: kind, home: home, workspaceRoots: workspaceRoots,
            existing: profiles, excluding: nil, isDirectory: isDirectory)
        {
        case .success(let value): validFolder = value
        case .failure(let problem): return .failure(problem)
        }
        let profile = AgentProfile(
            kind: kind, name: validName, configDirectory: validFolder,
            cleansProviderVariables: cleansProviderVariables,
            expectedSignIn: expectedSignIn, createdByRafu: createdByRafu, icon: icon)
        profiles.append(profile)
        persist()
        return .success(profile)
    }

    @discardableResult
    func rename(_ id: UUID, to name: String) -> Result<AgentProfile, AgentProfileValidation.Problem>
    {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            return .failure(.profileNotFound)
        }
        let kind = profiles[index].kind
        switch AgentProfileValidation.name(name, kind: kind, existing: profiles, excluding: id) {
        case .success(let value):
            profiles[index].name = value
            persist()
            return .success(profiles[index])
        case .failure(let problem):
            return .failure(problem)
        }
    }

    /// Sets or clears the icon. The caller passes an icon that the app
    /// catalogue validated.
    @discardableResult
    func setIcon(_ id: UUID, to icon: AgentProfileIcon?)
        -> Result<AgentProfile, AgentProfileValidation.Problem>
    {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            return .failure(.profileNotFound)
        }
        profiles[index].icon = icon
        persist()
        return .success(profiles[index])
    }

    /// Removes the profile from the list only. The folder stays on disk; a
    /// later package decides whether Rafu offers to delete a folder it made.
    @discardableResult
    func remove(_ id: UUID) -> Result<AgentProfile, AgentProfileValidation.Problem> {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            return .failure(.profileNotFound)
        }
        let removed = profiles.remove(at: index)
        persist()
        return .success(removed)
    }

    nonisolated static func folderExists(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
            && isFolder.boolValue
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(profiles) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
