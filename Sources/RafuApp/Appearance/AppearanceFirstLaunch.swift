import Foundation
import RafuCore

/// Gives the Rafu look to a new install, and only to it.
///
/// The sign of a new install is that this app copy left nothing on this Mac:
/// its defaults domain is empty AND its Application Support folder does not
/// exist. Each earlier version wrote window frames and Rafu's own keys to that
/// domain, thus an update cannot have both signs. `app.lastLaunchedVersion` or
/// `firstLaunchExperienceVersion` alone is not enough: an update from a
/// version before the key, or a user who closed the introduction, has no key.
/// Each doubt gives the appearance of today.
///
/// `run` must be the first code of the app that uses the defaults, because
/// the migrations and AppKit write to the same domain.
nonisolated enum AppearanceFirstLaunch {
    static func isNewInstall(storedKeys: [String]?, hasSupportFolder: Bool) -> Bool {
        (storedKeys ?? []).isEmpty && !hasSupportFolder
    }

    /// With no built option of a look there is no Rafu look to give. Nothing
    /// is stored then, so a user who installs such a version keeps the
    /// appearance they know when an update brings the first option.
    @discardableResult
    static func run(
        defaults: UserDefaults, domain: String?, supportFolder: URL,
        built: Set<AppearanceOption> = AppearanceBuiltOptions.list
    ) -> Bool {
        guard let domain, built.contains(where: \.isSetByLook),
            isNewInstall(
                storedKeys: defaults.persistentDomain(forName: domain).map { Array($0.keys) },
                hasSupportFolder: FileManager.default.fileExists(atPath: supportFolder.path))
        else { return false }
        defaults.set(AppearanceLook.rafu.rawValue, forKey: AppearanceLook.key)
        return true
    }
}
