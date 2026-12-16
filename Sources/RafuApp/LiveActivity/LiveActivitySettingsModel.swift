import Foundation
import Observation
import RafuWidgetShared

/// The `UserDefaults` keys of the Live Activity settings. The scene list has
/// its own key, `RafuActivitySceneSettings.storageKey` (`liveActivity.scenes`).
enum LiveActivitySettingsKeys {
    /// Master switch "Show Rafu in the Dynamic Island". Default off.
    static let enabled = "liveActivity.enabled"
    /// "Show the request text". Default on.
    static let showsRequestText = "liveActivity.showsRequestText"
}

/// What the Settings section needs from the Live Activity controller. The
/// controller conforms and is registered in `LiveActivityStatusRegistry`; the
/// section never starts or ends an activity itself. Conform with an
/// `@Observable` class so the section updates when the status changes.
@MainActor
protocol LiveActivityStatusProviding: AnyObject {
    /// One line: "Active", "Ended by macOS", "Not accepted: <reason>". An
    /// empty string hides the status line.
    var statusText: String { get }
    /// `true` when "Start again" can do something now.
    var canStartAgain: Bool { get }
    /// `false` when this build cannot show buttons in the island (no Team ID
    /// in the signature, or no app intents metadata).
    var showsControls: Bool { get }
    /// Asks the controller to request the activity again.
    func startAgain()
}

/// The provider used until the controller registers: no status, no action,
/// and no "without buttons" note.
@MainActor
final class NoLiveActivityStatus: LiveActivityStatusProviding {
    var statusText: String { "" }
    var canStartAgain: Bool { false }
    var showsControls: Bool { true }
    func startAgain() {}
}

/// Where the controller registers itself for the Settings section.
@MainActor
enum LiveActivityStatusRegistry {
    static var provider: any LiveActivityStatusProviding = NoLiveActivityStatus()
}

/// The state behind the "Live Activity" Settings section. Every change is
/// written to `UserDefaults` at once; the controller reads the same keys.
/// The list logic (move, toggle, normalise) is `RafuActivitySceneSettings`.
@MainActor
@Observable
final class LiveActivitySettingsModel {
    /// `true` in a build with ActivityKit 313.3 (the macOS 27.3 SDK) and
    /// without `-DRAFU_NO_LIVE_ACTIVITY`. Without it the section is hidden.
    static let isFeatureBuilt: Bool = {
        #if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
            true
        #else
            false
        #endif
    }()

    /// `true` when the running macOS is 27.3 or later.
    static var systemSupportsLiveActivity: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    static let unavailableText = "Needs macOS 27.3 or later."

    @ObservationIgnored private let defaults: UserDefaults

    /// `false` on a macOS before 27.3: the controls show, disabled.
    let isSupported: Bool

    private(set) var isEnabled: Bool
    private(set) var scenes: RafuActivitySceneSettings
    private(set) var showsRequestText: Bool
    /// The name beside the mascot. Default `off`: no name.
    private(set) var nameStyle: RafuActivityNameStyle
    /// The stored, sanitized custom name ("" when none).
    private(set) var customName: String
    /// The selected row, for the Move Up and Move Down buttons.
    var selection: RafuActivityScene.Kind?

    init(
        defaults: UserDefaults = .standard,
        isSupported: Bool = LiveActivitySettingsModel.systemSupportsLiveActivity
    ) {
        self.defaults = defaults
        self.isSupported = isSupported
        isEnabled = defaults.bool(forKey: LiveActivitySettingsKeys.enabled)
        scenes = RafuActivitySceneSettings.decode(
            defaults.data(forKey: RafuActivitySceneSettings.storageKey))
        showsRequestText =
            defaults.object(forKey: LiveActivitySettingsKeys.showsRequestText) as? Bool ?? true
        nameStyle = RafuActivityNameStyle(
            storedValue: defaults.string(forKey: RafuActivityWordmark.styleKey))
        customName =
            RafuActivityWordmark.sanitized(
                defaults.string(forKey: RafuActivityWordmark.customKey) ?? "") ?? ""
    }

    /// Reads the stored values again (the section appeared).
    func reload() {
        isEnabled = defaults.bool(forKey: LiveActivitySettingsKeys.enabled)
        scenes = RafuActivitySceneSettings.decode(
            defaults.data(forKey: RafuActivitySceneSettings.storageKey))
        showsRequestText =
            defaults.object(forKey: LiveActivitySettingsKeys.showsRequestText) as? Bool ?? true
        nameStyle = RafuActivityNameStyle(
            storedValue: defaults.string(forKey: RafuActivityWordmark.styleKey))
        customName =
            RafuActivityWordmark.sanitized(
                defaults.string(forKey: RafuActivityWordmark.customKey) ?? "") ?? ""
    }

    // MARK: Derived state

    /// The kinds in the user's order.
    var order: [RafuActivityScene.Kind] { scenes.normalized().order }

    /// "Show the request text" does nothing while requests are off.
    var requestTextControlIsEnabled: Bool {
        isSupported && scenes.isOn(.request)
    }

    var canMoveSelectionUp: Bool {
        isSupported && selection.map(scenes.canMoveUp) == true
    }

    var canMoveSelectionDown: Bool {
        isSupported && selection.map(scenes.canMoveDown) == true
    }

    func isOn(_ kind: RafuActivityScene.Kind) -> Bool { scenes.isOn(kind) }

    func rowLabel(for kind: RafuActivityScene.Kind) -> String {
        RafuActivityPresentation.settingsRowLabel(
            kind: kind, isOn: scenes.isOn(kind),
            position: scenes.position(of: kind) ?? 0, count: order.count)
    }

    // MARK: Changes

    func setEnabled(_ value: Bool) {
        guard isSupported else { return }
        isEnabled = value
        defaults.set(value, forKey: LiveActivitySettingsKeys.enabled)
    }

    func setShowsRequestText(_ value: Bool) {
        guard isSupported else { return }
        showsRequestText = value
        defaults.set(value, forKey: LiveActivitySettingsKeys.showsRequestText)
    }

    func setNameStyle(_ value: RafuActivityNameStyle) {
        guard isSupported else { return }
        nameStyle = value
        defaults.set(value.rawValue, forKey: RafuActivityWordmark.styleKey)
    }

    /// Sanitizes and stores the custom name. Call it when the edit ends, not
    /// on each key: a cut while an input method composes breaks the text.
    func setCustomName(_ value: String) {
        guard isSupported else { return }
        let clean = RafuActivityWordmark.sanitized(value) ?? ""
        customName = clean
        defaults.set(clean, forKey: RafuActivityWordmark.customKey)
    }

    func setOn(_ value: Bool, for kind: RafuActivityScene.Kind) {
        guard isSupported else { return }
        change { $0.setOn(value, for: kind) }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard isSupported else { return }
        change { $0.move(fromOffsets: source, toOffset: destination) }
    }

    func moveUp(_ kind: RafuActivityScene.Kind) {
        guard isSupported else { return }
        change { $0.moveUp(kind) }
    }

    func moveDown(_ kind: RafuActivityScene.Kind) {
        guard isSupported else { return }
        change { $0.moveDown(kind) }
    }

    func moveSelectionUp() {
        if let selection { moveUp(selection) }
    }

    func moveSelectionDown() {
        if let selection { moveDown(selection) }
    }

    private func change(_ edit: (inout RafuActivitySceneSettings) -> Void) {
        var next = scenes.normalized()
        edit(&next)
        scenes = next
        defaults.set(next.encoded(), forKey: RafuActivitySceneSettings.storageKey)
    }
}
