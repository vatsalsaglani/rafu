import Foundation
import Observation
import RafuWidgetShared

/// The user's Live Activity settings as the controller reads them from
/// `UserDefaults`. The Settings section writes the keys; this model reads
/// them again after each `UserDefaults.didChangeNotification` and calls
/// `onChange` when a value changed.
///
/// - `liveActivity.enabled`: the master switch "Show Rafu in the Dynamic
///   Island". Default off.
/// - `liveActivity.scenes`: which of the four states are on, and their
///   order (`RafuActivitySceneSettings`, JSON). Default: all four on.
/// - `liveActivity.showsRequestText`: "Show the request text". Default on.
///   Off: the island shows "<agent> asks to run a command" and no Allow.
/// - `liveActivity.name.style` and `liveActivity.name.custom`: the name
///   beside the mascot (`RafuActivityWordmark`). Default: no name.
///
/// No value here is a credential.
@MainActor
@Observable
final class RafuLiveActivitySettings {
    static let shared = RafuLiveActivitySettings()

    static let enabledKey = "liveActivity.enabled"
    static let scenesKey = RafuActivitySceneSettings.storageKey
    static let showsRequestTextKey = "liveActivity.showsRequestText"

    private(set) var isEnabled: Bool
    private(set) var scenes: RafuActivitySceneSettings
    private(set) var showsRequestText: Bool
    /// The sanitized name beside the mascot, or `nil` for no name.
    private(set) var wordmark: String?

    /// The controller's hook. Called after each change.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    /// `observesDefaults` is `false` in tests: they call the setters, which
    /// read the values again at once.
    init(defaults: UserDefaults = .standard, observesDefaults: Bool = true) {
        self.defaults = defaults
        let values = Self.read(defaults)
        isEnabled = values.isEnabled
        scenes = values.scenes
        showsRequestText = values.showsRequestText
        wordmark = values.wordmark
        guard observesDefaults else { return }
        observer = NotificationCenter.default.addObserver(
            // Not `queue: .main`: a post on another thread then waits until the main
            // thread has run the block, so each background write of a setting
            // stops while the main thread is busy, and for ever when the main
            // thread waits for that work.
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.reload() }
            } else {
                Task { @MainActor in self?.reload() }
            }
        }
    }

    /// Reads the keys again; calls `onChange` when a value changed.
    func reload() {
        let values = Self.read(defaults)
        guard
            values.isEnabled != isEnabled || values.scenes != scenes
                || values.showsRequestText != showsRequestText || values.wordmark != wordmark
        else { return }
        isEnabled = values.isEnabled
        scenes = values.scenes
        showsRequestText = values.showsRequestText
        wordmark = values.wordmark
        onChange?()
    }

    // MARK: Writing (tests; the Settings section writes the keys itself)

    func setEnabled(_ value: Bool) {
        defaults.set(value, forKey: Self.enabledKey)
        reload()
    }

    func setScenes(_ value: RafuActivitySceneSettings) {
        defaults.set(value.encoded(), forKey: Self.scenesKey)
        reload()
    }

    func updateScenes(_ change: (inout RafuActivitySceneSettings) -> Void) {
        var value = scenes
        change(&value)
        setScenes(value)
    }

    func setShowsRequestText(_ value: Bool) {
        defaults.set(value, forKey: Self.showsRequestTextKey)
        reload()
    }

    func setNameStyle(_ value: RafuActivityNameStyle) {
        defaults.set(value.rawValue, forKey: RafuActivityWordmark.styleKey)
        reload()
    }

    func setCustomName(_ value: String) {
        defaults.set(
            RafuActivityWordmark.sanitized(value) ?? "", forKey: RafuActivityWordmark.customKey)
        reload()
    }

    private static func read(_ defaults: UserDefaults) -> (
        isEnabled: Bool, scenes: RafuActivitySceneSettings, showsRequestText: Bool,
        wordmark: String?
    ) {
        (
            defaults.bool(forKey: enabledKey),
            RafuActivitySceneSettings.decode(defaults.data(forKey: scenesKey)),
            defaults.object(forKey: showsRequestTextKey) == nil
                ? true : defaults.bool(forKey: showsRequestTextKey),
            RafuActivityWordmark.resolve(
                style: RafuActivityNameStyle(
                    storedValue: defaults.string(forKey: RafuActivityWordmark.styleKey)),
                custom: defaults.string(forKey: RafuActivityWordmark.customKey))
        )
    }
}
