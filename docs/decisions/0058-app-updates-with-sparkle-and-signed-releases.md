# ADR 0058: App self-update with Sparkle 2 and secret-gated signed releases

- **Status:** Accepted (2026-12-05) on the user's direction ("recommendations for all 14"). **Built on `main`**
  (merge commits `5b8ce7e4`, `3630c96c`, `9c6b398b`, `84c9012f`, `e1b0008e`, and `4dedd6a0`). Signing, notarization,
  and appcast publication wait on the user's Apple Developer Program membership and GitHub secrets.
- **Date:** 2026-12-05
- **Amended 2026-12-07:** an "Update available" status bar item, release notes from `CHANGELOG.md` (a release fails
  without a section for its version), and a repair of stale app-bundle paths. See "Amendment 2026-12-07" at the end.
- **Amended 2026-12-08: DMG only.** The release and the Sparkle feed use one signed, notarized, stapled disk image.
  There is no zip. The image has a styled Finder window (Rafu background, app and Applications link), built with
  dmgbuild with a hash-pinned install. See "Amendment 2026-12-08" at the end.
- **Related:** [`app-self-update-and-release-pipeline.md`](../references/app-self-update-and-release-pipeline.md),
  [`build-and-run.md`](../references/build-and-run.md),
  [`phase-5-hardening-distribution.md`](../plans/phases/phase-5-hardening-distribution.md),
  the decision record about Rafu popups ([`0033-rafu-popup-language.md`](0033-rafu-popup-language.md)),
  and the decision record about checking agent connections after an update
  ([`0056-agent-setup-check-and-notice-after-app-update.md`](0056-agent-setup-check-and-notice-after-app-update.md)).

## Context

Users of direct-download Rafu builds had to check GitHub Releases by hand, download the zip, replace `Rafu.app`, and
run `xattr -dr com.apple.quarantine` on every unsigned release. Because the user has a pending Apple Developer ID
membership, Rafu needs a safe update engine and a release pipeline that supports Developer ID signing, notarization,
and signed update feeds as soon as the secrets are added, while continuing to produce working ad-hoc builds until then.

## Decision

1. **Adopt Sparkle 2.10.1 (exact, MIT, binary target, macOS 12+) instead of a custom updater.** `Package.swift` pins
   `https://github.com/sparkle-project/Sparkle` at exact `2.10.1`, linked by `RafuApp` only (`RafuCore` stays
   dependency-free). `SparkleAppUpdater` wraps `SPUStandardUpdaterController` behind an `AppUpdater` protocol so unit
   tests use a fake and never instantiate Sparkle.
2. **Host the update feed on a fixed `updates` GitHub release tag.** `SUFeedURL` in release builds points to
   `https://github.com/vatsalsaglani/rafu/releases/download/updates/appcast.xml` on the public repository. GitHub's
   `/releases/latest` endpoint skips pre-releases, so a dedicated `updates` pre-release holds `appcast.xml` as a single
   stable asset updated on each release.
3. **Channel rule: beta builds receive betas; release builds receive only releases.** `script/update_appcast.py` adds
   `<sparkle:channel>beta</sparkle:channel>` to any version with a pre-release hyphen (such as `0.1.31-beta`).
   `AppUpdatePolicy.allowedChannels(for:)` uses `RafuCore`'s `SemanticVersion` parser only to decide whether the running
   build opts into the `beta` channel (`["beta"]` for pre-releases, `[]` for releases). Sparkle's own comparator compares
   build numbers (`CFBundleVersion` against `<sparkle:version>`); Rafu does not use Sparkle's deprecated custom version
   comparator.
4. **Strict availability guards.** `AppUpdatePolicy.availability` blocks the updater, in order, for:
   - Rafu Lightning (`isLightning == true`),
   - any build whose version ends in `-dev`,
   - any build missing an HTTPS `SUFeedURL` or a non-empty `SUPublicEDKey` in `Info.plist`.
   When blocked, `AppUpdateStore.start()` never creates a Sparkle object and makes no network request.
   `script/build_and_run.sh` asserts that `Rafu Lightning` never carries `SUFeedURL`.
5. **Automatic checks on by default; automatic install and system profiling off.**
   - `SUEnableAutomaticChecks` is `true` by default (`SUScheduledCheckInterval` = 86,400 s, once per day), with no
     Sparkle permission prompt (`updaterShouldPromptForPermissionToCheck` returns `false`). A switch in
     `Settings ▸ General` and the app menu item `"Check for Updates…"` control it.
   - `SUAutomaticallyUpdate` and `SUAllowsAutomaticUpdates` are `false` in `Info.plist`, and
     `automaticallyDownloadsUpdates` is `false`: Rafu never downloads or installs an update without an explicit user
     click.
   - `sendsSystemProfile` is `false` and `allowedSystemProfileKeys` returns `[]`: no Mac hardware or OS profile data is
     sent.
6. **Monotonic build numbers and anti-downgrade feed check.** CI sets `RAFU_BUILD_NUMBER=${{ github.run_number }}` as
   `CFBundleVersion` and passes the same integer as `<sparkle:version>`. `CFBundleShortVersionString` holds the SemVer
   string (`<sparkle:shortVersionString>`). Before publishing, `script/update_appcast.py` verifies that the new item has
   both the highest SemVer 2.0 version and the highest integer build number in the feed (replacing an existing item only
   when the SemVer matches). Otherwise it exits 1 without modifying the feed, stopping a downgrade or an unreachable
   release before GitHub Releases is touched.
7. **Offer "Move to Applications" (`~/Applications`) with quarantine removal on user click.** When a release copy of
   Rafu launches from `~/Downloads`, `~/Desktop`, or an `/AppTranslocation/` path (resolved via
   `SecTranslocateCreateOriginalPathForURL`), `MoveToApplicationsPrompt` shows a one-time `RafuConfirmPopup` sheet
   offering to move the bundle to `~/Applications` (trashing an existing copy there only after a second destructive
   confirmation). Because the bundle keeps `com.apple.quarantine` (a move or, since 2026-12-08, a copy), `AppMover` runs
   `/usr/bin/xattr -dr com.apple.quarantine <moved bundle>` as an argument array after the move or copy, solely because the user
   explicitly confirmed moving Rafu, and then relaunches through `AppRelauncher`. Rafu never writes to `/Applications`
   and never removes quarantine outside this confirmed move.
8. **Secret-gated Developer ID signing, notarization, and appcast publication.** `.github/workflows/release.yml` gates
   each stage on its own secrets and fails the release if any group is only partly configured:
   - **Developer ID signing:** `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `MACOS_KEYCHAIN_PASSWORD`,
     `APPLE_TEAM_ID`.
   - **Notarization:** `NOTARY_KEY_P8_BASE64`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` (also requires signing secrets).
     Submits with `xcrun notarytool submit --wait --timeout 30m`, staples with `xcrun stapler staple`, and verifies
     with `spctl -a -vv -t exec` for `"Notarized Developer ID"`. Since the amendment of 2026-12-08 this is done twice
     (the app, then the disk image) and the release has no zip.
   - **Sparkle appcast:** secret `SPARKLE_ED_PRIVATE_KEY` plus repository variable `SPARKLE_PUBLIC_ED_KEY` (public key,
     never a secret). Signs the disk image (originally the zip) with Sparkle's `sign_update --ed-key-file`.
   When all secret groups are absent, the workflow continues to build and publish the ad-hoc release with the manual
   `xattr` note.
9. **Hardened Runtime and minimal entitlements.** `script/build_and_run.sh` enables `--options runtime` and a secure
   `--timestamp` only when signing with a `Developer ID Application` identity (or `RAFU_HARDENED_RUNTIME=1`), signing
   inside-out (helpers, CLI, widget extension with its own entitlements, Sparkle XPC services with
   `--preserve-metadata=entitlements`, `Autoupdate`, `Updater.app`, `Sparkle.framework`,
   `MediaRemoteAdapter.framework`, then the app bundle). `script/Rafu.entitlements` declares only two keys, each backed
   by source code:
   - `com.apple.security.device.audio-input` (`Sources/RafuApp/Voice/VoiceAudioIO.swift`,
     `Sources/RafuApp/Meetings/Capture/MeetingMicrophoneSource.swift`);
   - `com.apple.security.automation.apple-events` (`Sources/RafuApp/Notch/NotchNowPlaying.swift`).
   `com.apple.security.cs.disable-library-validation` is intentionally not added.

## Alternatives considered

- **Build a small custom Foundation + CryptoKit updater.** Rejected on user direction: Developer ID signing is pending,
  and Sparkle 2 provides a battle-tested EdDSA-verified archive installer, XPC helper, and bundle replacement flow.
- **Use GitHub `/releases/latest` for the feed.** Rejected: GitHub excludes pre-releases from `/releases/latest`.
- **Move to `/Applications` directly.** Rejected: `/Applications` may not be writable by a standard user;
  `~/Applications` is user-owned and writable without privilege escalation.

## Consequences

- `RafuApp` links `Sparkle.framework` and stages it in `Contents/Frameworks` for every bundle variant (including
  Rafu Lightning, so `dyld` resolves it at launch), while the updater stays completely disabled in Lightning and `-dev`
  builds.
- Sparkle uses its own XPC services (`Downloader.xpc`, `Installer.xpc`) only when the user checks for or installs an
  update in a configured release build.
- Signing, notarization, and the first live Sparkle update remain unverified until the Apple Developer Program
  membership is approved and the secrets are added to GitHub.
- Hardened Runtime may affect the MediaRemote Now Playing adapter (`/usr/bin/perl` loading
  `MediaRemoteAdapter.framework`) and the WidgetKit extension's App Group; both must be tested on the first signed
  release.

## Revisit trigger

Mac App Store distribution (which replaces Sparkle), a Sparkle 3 release, or a Hardened Runtime failure in
`MediaRemoteAdapter.framework` on the first signed release.

## Amendment 2026-12-07: update indicator, release notes from a changelog, repair of stale bundle paths

Made on the user's direction of 2026-12-07 (the decisions are listed in the brief
`.rafu/plans/briefs/updates-polish-brief.md`). Built on `main` (commit `a7d41dd0`, merge `b5fb5d63`). Decisions 1 to 9
above are unchanged, including the guards of decision 4 and the rule that Rafu never installs without a click.

1. **"Update available" item.** When Sparkle found a new version and the user did not install it, each workspace
   window shows an item in the status bar and Settings ▸ General ▸ Updates shows one row. A click runs the same check
   as the menu item "Check for Updates…", so Sparkle shows its update window again.
   - The state comes only from `SPUUpdaterDelegate` events (`updater(_:didFindValidUpdate:)`,
     `updaterDidNotFindUpdate(_:error:)`, `updater(_:userDidMake:forUpdate:state:)`,
     `updater(_:didFinishUpdateCycleFor:error:)`). The pure state is `AppUpdatePendingState` in `RafuCore`.
   - The item goes away after Install, after Skip, and when a check finds no update. It stays after "Remind Me Later"
     and after a restart.
   - The pending version is kept in `UserDefaults` under `appUpdate.pendingVersion`, because Sparkle checks once a day
     and not at each launch. A stored version shows only when it is higher than the running version. A build that the
     guards of decision 4 block (Rafu Lightning, `-dev`, no feed) never reads or writes the key.
   - Sparkle's own alert for a scheduled check is unchanged. Rafu adds no gentle-reminder delegate; the item is an
     addition.
2. **Release notes come from `CHANGELOG.md`, and a release fails without a section.** The release workflow reads the
   section of the released version. It goes to the top of the GitHub release notes and into the appcast item as
   `<description sparkle:format="markdown">`, with `sparkle:fullReleaseNotesLink` set to the GitHub release page. The
   item has no `sparkle:releaseNotesLink`, because Sparkle ignores an inline description when that link exists. If
   `CHANGELOG.md` has no section for the version, the release stops early, before the build. There is no fallback.
   Before each release the section `## [Unreleased]` is renamed to `## [x.y.z] - YYYY-MM-DD`.
3. **Stale bundle paths are re-pointed with no click, in two places only.** At launch, and after a successful "Move
   and Restart", Rafu re-points:
   - the terminal link `~/.local/bin/rafu` or `rafu-lightning`, and
   - Rafu's own Antigravity tool-server entry in `~/.gemini/config/mcp_config.json` (see the exception recorded in
     [`0050`](0050-antigravity-as-a-supported-agent.md) and [`0054`](0054-agents-and-their-setup-live-in-the-agents-pane.md)).

   Both use one rule (`BundledCLIPathRepairPolicy`). Rafu re-points only when the recorded path is a Rafu bundle path
   that no longer exists, or is in Downloads, on the Desktop or in AppTranslocation, and the running bundle is in none
   of these places. A link or entry that names another installed copy that exists is left alone: the copy the user
   linked wins, and only "Install Command Line Tool" or the reviewed "Update…" changes it. Rafu never creates the link
   or the entry. It never touches a regular file, a directory, or an item that is not Rafu's own. Each app copy acts
   only on its own names (`rafu` for Rafu, `rafu-lightning` for Rafu Lightning).

   Alternatives not chosen: waiting for a click on "Update…" for the Antigravity entry (this left "Needs update" in the
   Agents pane after a move), and repairing other places (the inventory in
   [`app-self-update-and-release-pipeline.md`](../references/app-self-update-and-release-pipeline.md) found no other
   user file that holds a bundle path).

Revisit trigger for this amendment: a new user-file entry that holds a path into the app bundle (add it to the
inventory and decide whether it needs the same repair), or a Sparkle version that changes how an inline description is
used.

## Amendment 2026-12-08: DMG only

Made on the user's direction after a failure on the user's own Mac (macOS 27.2) with `v0.1.31-beta`. Built on `main`
(commit `6f03332e`, merged). Decisions 1 to 7 and 9 above are unchanged. Decision 8 changes in one point: the release
asset is not a zip.

**Decision.** The release publishes only `Rafu-v<version>-macos-arm64.dmg`, and the Sparkle feed item points to that
same file. The disk image is signed with Developer ID, notarized and stapled. There is no zip asset.

**Reason (verified on the user's Mac).** `v0.1.31-beta` was signed, notarized and stapled, and `spctl` accepted it.
Google Drive for desktop mirrors `~/Downloads`. After Archive Utility unzipped `Rafu.app` there, Google Drive made
temporary hard links to files inside the app. The DriveFS log
(`~/Library/Application Support/Google/DriveFS/Logs/drive_fs.txt`) shows
`content_sync_manager.cc:255:RegisterUpload Creating hard link to /Users/<user>/Downloads/Rafu.app/Contents/_CodeSignature/CodeResources ...`.
The user moved the app to `/Applications` (same volume, so the inodes stayed). At first launch `syspolicyd` logged
`detected external hard link at <private> in bundle <private>`, `bundle integrity scan failed: ... failed hard link
check`, `Failed bundle integrity check: 1, 19` and `GK evaluateScanResult: 0`, and macOS said "Rafu is damaged and
can't be opened". `spctl -a` and `codesign --verify --deep --strict` both passed, because they do not run this
launch-time hard link check. Removing the quarantine attribute made Gatekeeper skip the check. Later Google Drive
removed its links. A zip that the user unzips in a synced folder can break a correct signature; a disk image is
mounted, so the app is copied out of it by the user's drag to Applications and no unzip happens in Downloads.

**Consequences.**

- The workflow notarizes twice. The app goes in a temporary zip that is never published; the ticket is stapled to the
  app. Then the disk image is built, signed, notarized and stapled. The checksum, the EdDSA signature and the appcast
  item come after the last step, so they describe the final stapled file.
- Sparkle 2.10.1 installs an update from a `.dmg` (`SUDiskImageUnarchiver`). `v0.1.31-beta` should update to a DMG-only
  release through the same feed URL. This is not verified live; the first real test is the update to `v0.1.32-beta`.
- `script/update_appcast.py` refuses a `--url` whose last path part differs from the base name of `--archive`.
- The release notes tell the user to drag Rafu from the disk image straight to Applications, and not to copy it into a
  synced folder.
- Follow-up done (2026-12-08): "Move to Applications" (decision 7) now copies with `FileManager.copyItem` (new
  inodes, so no carried hard links), clears quarantine on the copy, and trashes the source only when its volume is
  writable; from a mounted disk image the source stays. Not yet checked by hand with a real disk image. See
  [`app-self-update-and-release-pipeline.md`](../references/app-self-update-and-release-pipeline.md), item 20.

**Styled disk image (2026-12-08, merged on `main`).** The disk image has a styled Finder window: the Rafu background,
`Rafu.app` and an `Applications` link at fixed places, and the Rafu volume icon.

- **Tool.** `script/build_dmg.sh` calls dmgbuild 2.0.0 (MIT). dmgbuild writes the Finder layout (`.DS_Store`)
  directly and does not script Finder. dmgbuild, ds_store 1.3.4 and mac_alias 2.2.4 are pinned with hashes in
  `script/dmg-requirements.txt`. They are installed into a temporary virtual environment with `--require-hashes` and
  `--only-binary :all:`, so a changed package on the index fails the build. dmgbuild needs Python 3.11 or later.
  `/usr/bin/python3` on macOS is 3.9, so the release workflow installs Python 3.13 for this one step.
- **Art.** The background is committed in `Installer/` (`background.png`, `background@2x.png`) and is rendered once by
  hand with `script/render_dmg_background.swift`. CI does not render it, because text rendering is not bit-exact across
  macOS versions. The fonts are under the SIL Open Font License 1.1 and are committed with their licence texts.
- **Alternatives rejected.**
  - `create-dmg`: it drives Finder with AppleScript, and AppleScript is unreliable on a hosted runner.
  - A committed `.DS_Store` template: not tested here, and it has no clean way to set the volume icon flag.
  - Plain `hdiutil create` (the earlier image): no background, no icon places, no volume icon.
- **Not changed.** Signing, notarization, stapling, the checksum, the EdDSA signature and the appcast item still work on
  the final file, in the same order. Sparkle 2.10.1 `SUDiskImageUnarchiver` skips top-level names that start with a dot,
  symbolic links and non-package files, so the Finder files do not change what Sparkle installs.
- **Not verified live.** The macOS 26 hosted runner has not built this image yet; the first run is the release of
  `0.1.33-beta`. Details and the measured rules: [`app-self-update-and-release-pipeline.md`](../references/app-self-update-and-release-pipeline.md),
  items 21 to 29.

Revisit trigger for this amendment: a Sparkle update from a `.dmg` that fails live, a notarization limit for disk
images, a dmgbuild release that changes the layout or the hash pin, or a runner build of the styled image that fails or
shows a wrong window.

## Amendment 2026-12-15: local release for a limited time

No hosted image has the macOS 27.3 SDK. Until one has, a release is built, signed, notarized and uploaded from the
user's Mac with `script/release_local.sh`, which copies the steps of the workflow; the upload runs only with
`--publish`. `release.yml` stops early below SDK 27.3. The signing and notarization rules do not change. The build
number is the highest published `sparkle:version` plus 1. The CHANGELOG section of the version must state that the
Dynamic Island feature needs macOS 27.3. See the decision record about Rafu in the system Dynamic Island as a Live
Activity ([`0061-rafu-in-the-system-dynamic-island-as-a-live-activity.md`](0061-rafu-in-the-system-dynamic-island-as-a-live-activity.md))
and the runbook in [`app-self-update-and-release-pipeline.md`](../references/app-self-update-and-release-pipeline.md).

## Related paths

`Package.swift`, `Package.resolved`, `Sources/RafuCore/AppUpdate/AppUpdatePolicy.swift`,
`Sources/RafuCore/AppUpdate/SemanticVersion.swift`, `Sources/RafuApp/AppUpdate/AppUpdater.swift`,
`Sources/RafuApp/AppUpdate/AppUpdateStore.swift`, `Sources/RafuApp/AppUpdate/AppUpdateLaunchHook.swift`,
`Sources/RafuApp/AppUpdate/AppUpdateSettingsSection.swift`, `Sources/RafuApp/AppUpdate/AppLocationPolicy.swift`,
`Sources/RafuApp/AppUpdate/AppMover.swift`, `Sources/RafuApp/AppUpdate/MoveToApplicationsPrompt.swift`,
`Sources/RafuApp/App/RafuAppCommands.swift`, `Sources/RafuApp/App/ExternalOpenRequests.swift`,
`script/Rafu.entitlements`, `script/build_and_run.sh`, `script/update_appcast.py`, `script/test_update_appcast.py`,
`script/build_dmg.sh`, `script/dmg_settings.py`, `script/dmg-requirements.txt`, `script/test_dmg_settings.py`,
`script/render_dmg_background.swift`, `Installer/`, `.github/workflows/release.yml`, `.github/workflows/ci.yml`.
