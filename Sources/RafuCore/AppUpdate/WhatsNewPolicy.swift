/// Decides if the What's New window opens by itself at this launch. Pure.
public enum WhatsNewPolicy {
    /// The defaults key that holds the last version that showed the window.
    public static let lastShownVersionKey = "whatsNew.lastShownVersion"

    /// True only one time for each version, after an update to a version that
    /// has content. A new install, a downgrade, a Rafu Lightning build and a
    /// user who has not finished the introduction see no window.
    public static func opensAfterLaunch(
        change: AppVersionChange, isLightning: Bool, introductionIsComplete: Bool,
        lastShownVersion: String?, contentVersions: [String]
    ) -> Bool {
        guard !isLightning, introductionIsComplete,
            case .changed(let from, let to) = change,
            let old = SemanticVersion(from), let new = SemanticVersion(to), new > old,
            lastShownVersion.flatMap(SemanticVersion.init) != new
        else { return false }
        return contentVersions.contains { SemanticVersion($0) == new }
    }

    /// The content that the menu item shows: that of this version, else the
    /// newest one. A version string that is not valid is left out.
    public static func versionToShow(current: String, contentVersions: [String]) -> String? {
        let known = contentVersions.compactMap { name in
            SemanticVersion(name).map { (name, $0) }
        }
        let current = SemanticVersion(current)
        return known.first { $0.1 == current }?.0 ?? known.max { $0.1 < $1.1 }?.0
    }
}
