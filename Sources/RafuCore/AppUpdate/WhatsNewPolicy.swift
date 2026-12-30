/// Decides if the What's New window opens by itself at this launch, and which
/// versions it shows. Pure.
public enum WhatsNewPolicy {
    /// The defaults key that holds the app version that showed a tour last. It
    /// never goes down.
    public static let lastShownVersionKey = "whatsNew.lastShownVersion"
    /// The defaults key that holds the floor of the last automatic tour, so that
    /// Help shows the same tour until the next update.
    public static let lastTourFloorKey = "whatsNew.lastTourFloor"

    /// The versions with content that are new for this user, and the version that
    /// the user knows (`floor`). Nil: the window does not open.
    ///
    /// A new install, a downgrade, a Rafu Lightning build and a user who has not
    /// finished the introduction see no window. A user who quit before the window
    /// showed gets it at the next launch, but only when an earlier tour is stored:
    /// else nothing says which version the user came from.
    public static func versionsAfterLaunch(
        change: AppVersionChange, isLightning: Bool, introductionIsComplete: Bool,
        lastShownVersion: String?, contentVersions: [String]
    ) -> (floor: String, versions: [String])? {
        guard !isLightning, introductionIsComplete else { return nil }
        let previous: String?
        switch change {
        case .firstLaunch: return nil
        case .unchanged: previous = nil
        case .changed(let from, _): previous = from
        }
        guard
            let floor = [lastShownVersion, previous.map(floorOfUpdate)].lazy.compactMap(\.self)
                .first(where: isVersion)
        else { return nil }
        let versions = range(after: floor, to: change.current, in: contentVersions)
        return versions.isEmpty ? nil : (floor, versions)
    }

    /// What Help > What's New shows: the tour of the last update again, else the
    /// newest version that is not newer than the app, else (a development build)
    /// the newest one of all.
    public static func versionsForMenu(
        current: String, lastShownVersion: String?, lastTourFloor: String?,
        contentVersions: [String]
    ) -> [String] {
        let app = SemanticVersion(current)
        if let app, let lastTourFloor, lastShownVersion.flatMap(SemanticVersion.init) == app {
            let versions = range(after: lastTourFloor, to: current, in: contentVersions)
            if !versions.isEmpty { return versions }
        }
        let known = contentVersions.compactMap { name in
            SemanticVersion(name).map { (name: name, version: $0) }
        }
        let usable = known.filter { entry in app.map { entry.version <= $0 } ?? false }
        let newest = (usable.isEmpty ? known : usable).max { $0.version < $1.version }
        return newest.map { [$0.name] } ?? []
    }

    /// True when a tour that shows now moves `lastShownVersionKey` to `current`.
    public static func recordsShown(
        current: String, newestInTour: String, lastShownVersion: String?
    ) -> Bool {
        guard let app = SemanticVersion(current), let newest = SemanticVersion(newestInTour),
            newest <= app
        else { return false }
        return lastShownVersion.flatMap(SemanticVersion.init).map { $0 < app } ?? true
    }

    /// 0.1.40-beta had no pages and showed no window, also to a user who came
    /// from 0.1.38-beta. With no stored tour, an update from 0.1.39-beta or
    /// 0.1.40-beta gives the pages of 0.1.39-beta too.
    private static func floorOfUpdate(from previous: String) -> String {
        guard let version = SemanticVersion(previous),
            let first = SemanticVersion("0.1.39-beta"), let last = SemanticVersion("0.1.40-beta"),
            first <= version, version <= last
        else { return previous }
        return "0.1.38-beta"
    }

    private static func isVersion(_ text: String) -> Bool { SemanticVersion(text) != nil }

    /// The names with `floor < version <= current`.
    private static func range(after floor: String, to current: String, in names: [String])
        -> [String]
    {
        guard let floor = SemanticVersion(floor), let current = SemanticVersion(current) else {
            return []
        }
        return names.filter { name in
            SemanticVersion(name).map { floor < $0 && $0 <= current } ?? false
        }
    }
}
