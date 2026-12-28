import AppKit
import Observation

/// The one store of the look and feel of Rafu. A view reads the value in
/// effect; only the Customize page reads the choice of the user:
///
///     AppearanceSettings.shared.effective.sidebarStyle
///
/// Only the user's own changes are stored. A value that Rafu does not know,
/// for example from a newer version, gives the value of the look and stays in
/// the defaults until the user changes that option.
@MainActor
@Observable
final class AppearanceSettings {
    static let shared: AppearanceSettings = {
        let settings = AppearanceSettings()
        settings.followSystem()
        return settings
    }()

    private(set) var look = AppearanceLook.custom
    /// The choice of the user: the look with the user's changes on it.
    private(set) var chosen = AppearanceValues()
    /// What Rafu draws.
    private(set) var effective = AppearanceValues()
    private(set) var system: AppearanceSystemSettings
    /// The built options whose choice is not the one of the look.
    private(set) var changed: Set<AppearanceOption> = []
    private(set) var canUndo = false
    /// Rises with each change and each Undo. A window that keeps the value of
    /// its own change knows if Undo still takes back that change.
    private(set) var changeSerial = 0

    let built: Set<AppearanceOption>

    /// The page also shows older settings that keep their own keys. It reads
    /// them from here and changes them with `changeOther`.
    @ObservationIgnored let defaults: UserDefaults
    /// The stored value before the last change, `nil` for no value, of only
    /// the keys that it changed. One level, for the page.
    @ObservationIgnored private var undoValues: [String: Any?] = [:]

    private static let keys = [AppearanceLook.key] + AppearanceOption.allCases.map(\.key)
    /// The older settings on the page: theme, window, side, file icons.
    static let otherKeys = [
        "themeChoice", ThemeAppearancePreference.lightChoiceKey,
        ThemeAppearancePreference.darkChoiceKey, WindowSurfacePreference.styleKey,
        WindowSurfacePreference.frostLevelKey, WorkbenchLayoutPreferences.sidebarEdgeKey,
        FileIconProvider.colouredFileIconsKey,
    ]

    init(
        defaults: UserDefaults = .standard,
        built: Set<AppearanceOption> = AppearanceBuiltOptions.list,
        system: AppearanceSystemSettings = .current
    ) {
        self.defaults = defaults
        self.built = built
        self.system = system
        read()
    }

    /// The built options that a look sets and the user changed.
    var changesOfLook: Int { changed.count(where: \.isSetByLook) }

    func note(for option: AppearanceOption) -> AppearanceNote? {
        AppearanceResolver.note(
            for: option, chosen: chosen, effective: effective, system: system)
    }

    // MARK: Changes

    /// Stores one choice. `nil` goes back to the value of the look. Returns
    /// false when nothing changed or when the option has no such value.
    @discardableResult
    func set(_ option: AppearanceOption, to raw: AppearanceRaw?) -> Bool {
        let field = option.field
        let standard = field.read(look.values)
        let raw = raw ?? standard
        var next = chosen
        guard field.write(&next, raw), next != chosen else { return false }
        return change {
            defaults.set(raw == standard ? nil : raw?.stored, forKey: option.key)
        }
    }

    /// Picks a look: each option that a look sets gets the value of the look.
    @discardableResult
    func choose(_ newLook: AppearanceLook) -> Bool {
        guard AppearanceLook.picks.contains(newLook) else { return false }
        return replace(look: newLook)
    }

    /// Goes back to the look with no changes. Text sizes, density and the
    /// other options that no look sets stay.
    @discardableResult
    func reset() -> Bool { replace(look: look) }

    /// Takes back the last change, also of a look, in one step.
    @discardableResult
    func undo() -> Bool {
        guard canUndo else { return false }
        for (key, value) in undoValues { defaults.set(value, forKey: key) }
        undoValues = [:]
        canUndo = false
        changeSerial += 1
        read()
        return true
    }

    private func replace(look newLook: AppearanceLook) -> Bool {
        let owned = AppearanceOption.allCases.filter(\.isSetByLook)
        guard newLook != look || owned.contains(where: { defaults.object(forKey: $0.key) != nil })
        else { return false }
        return change {
            for option in owned { defaults.removeObject(forKey: option.key) }
            if newLook != look { defaults.set(newLook.rawValue, forKey: AppearanceLook.key) }
        }
    }

    /// Changes older settings (`otherKeys`) as one step that Undo takes back.
    @discardableResult
    func changeOther(_ write: (UserDefaults) -> Void) -> Bool {
        change { write(defaults) }
    }

    private func change(_ write: () -> Void) -> Bool {
        let keys = Self.keys + Self.otherKeys
        let before = keys.map { defaults.object(forKey: $0) }
        write()
        var old: [String: Any?] = [:]
        for (key, value) in zip(keys, before)
        where (value as? NSObject) != (defaults.object(forKey: key) as? NSObject) {
            old.updateValue(value, forKey: key)
        }
        guard !old.isEmpty else { return false }
        undoValues = old
        canUndo = true
        changeSerial += 1
        read()
        return true
    }

    // MARK: Reading

    private func read() {
        let look =
            defaults.string(forKey: AppearanceLook.key).flatMap(AppearanceLook.init(rawValue:))
            ?? .custom
        let standard = look.values
        var chosen = standard
        var changed: Set<AppearanceOption> = []
        for option in AppearanceOption.allCases {
            let field = option.field
            guard let raw = AppearanceRaw(stored: defaults.object(forKey: option.key)),
                field.write(&chosen, raw), field.read(chosen) != field.read(standard),
                built.contains(option)
            else { continue }
            changed.insert(option)
        }
        self.look = look
        self.chosen = chosen
        self.changed = changed
        resolve()
    }

    private func resolve() {
        let next = AppearanceResolver.resolve(chosen, built: built, system: system)
        // Each window reads this value, thus no write without a change.
        if effective != next { effective = next }
    }

    // MARK: macOS settings

    func systemChanged(to system: AppearanceSystemSettings) {
        guard self.system != system else { return }
        self.system = system
        resolve()
    }

    /// Only `shared` calls this, one time. It lives as long as the app.
    private func followSystem() {
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemChanged(to: .current) }
        }
    }
}
