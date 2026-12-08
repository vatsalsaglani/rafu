# App self-update and the release pipeline

- Applies to: `Package.swift`, `Sources/RafuCore/AppUpdate/**`, `Sources/RafuApp/AppUpdate/**`,
  `Sources/RafuApp/App/RafuAppCommands.swift`, `script/build_and_run.sh`, `script/Rafu.entitlements`,
  `script/update_appcast.py`, `script/test_update_appcast.py`, `.github/workflows/release.yml`, and
  `.github/workflows/ci.yml`. Added 2026-12-07: `Sources/RafuCore/AppUpdate/AppUpdatePendingState.swift`,
  `Sources/RafuApp/AppUpdate/AppUpdateStatusItem.swift`, `Sources/RafuApp/Services/AppBundlePathRepair.swift`,
  `CLILinkRepairer.swift`, `AntigravityToolServerRepairer.swift`,
  `Sources/RafuCore/CanvasBridge/AntigravityToolServerConfiguration.swift`, `CHANGELOG.md`, `script/changelog.py`,
  and `script/test_changelog.py`.
- Last verified: macOS 27.2 / Xcode 27.2 / Swift 6.2, 2026-12-05 (build, staging, and unit tests verified locally;
  Developer ID signing, notarization, and live Sparkle update await the Apple Developer Program membership and GitHub
  secrets). Sections 9 to 14 (2026-12-07): Swift 6.4.2, macOS 27.2.x, Sparkle 2.10.1. On `main` both test modes
  passed: RafuCore 1437 tests and RafuApp 5243 tests, in parallel and in `--no-parallel`; the script tests (35) were
  OK; `script/changelog.py --check` reported the file valid. Not verified live: the status bar item (look,
  VoiceOver), and Markdown in Sparkle's window with a real feed. Sections 16 to 19 (2026-12-08, DMG only): macOS 27.2,
  Sparkle 2.10.1; the hard link failure was seen on the user's Mac with `v0.1.31-beta`. The update from a zip release
  to a DMG-only release is not verified live (first real test: `v0.1.32-beta`). Item 20 (2026-12-08, merged on `main`):
  format lint and build clean; parallel suite 1557 tests in 150 suites and `--no-parallel` suite 5347 tests in 470
  suites passed; the copy is not checked by hand with a real disk image.

## Rule or observed behavior

### Sparkle framework and tool paths

1. **Staging `Sparkle.framework`.** SwiftPM with `swiftbuild` places the built framework at
   `.build/out/Products/<Config>/Sparkle.framework` (`$BUILD_BIN_DIR/Sparkle.framework`). The binary-target artifact
   checkout lives under `.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-*/Sparkle.framework`.
   `script/build_and_run.sh` searches `RAFU_SPARKLE_FRAMEWORK`, `$BUILD_BIN_DIR/Sparkle.framework`,
   `swift build -c release --show-bin-path`, and `.build/artifacts/*/Sparkle/Sparkle.xcframework/macos-*/Sparkle.framework`,
   and copies it into `Contents/Frameworks/Sparkle.framework` with `ditto` (never `cp -R`, which breaks the versioned
   framework symlinks). Every variant stages it because `RafuApp` links `Sparkle.framework`.
2. **Locating `sign_update`.** Sparkle 2.10.1 includes `sign_update --ed-key-file <file> <zip>` under
   `.build/artifacts/*/Sparkle/bin/sign_update`. `.github/workflows/release.yml` uses that artifact binary first and
   falls back to downloading the exact `Package.resolved` Sparkle release tarball only if absent. The private key is
   written to a temporary file with `umask 077` and removed on step exit.

### Inside-out signing order and entitlements

3. **Signing order.** When signing with a `Developer ID Application` identity (or `RAFU_HARDENED_RUNTIME=1`),
   `script/build_and_run.sh` passes `--options runtime` and a secure `--timestamp` (`--timestamp=none` only for ad-hoc
   `-`) and signs from the inside out:
   1. `Contents/Helpers/rafu-agent-events`
   2. `Contents/Helpers/RafuMeetingsWorker`
   3. `Contents/SharedSupport/bin/rafu` (when Hardened Runtime is active)
   4. `Contents/PlugIns/RafuWidgets.appex` with its own sandbox entitlements
   5. Inside each non-symlink `Sparkle.framework/Versions/*`:
      - `XPCServices/*.xpc` with `--preserve-metadata=entitlements` (preserves Sparkle's Downloader sandbox entitlements)
      - `Autoupdate` and `Updater.app`
      - `Sparkle.framework` itself
   6. `Contents/Helpers/MediaRemoteAdapter.framework`
   7. The `.app` bundle with `script/Rafu.entitlements` (`com.apple.security.device.audio-input` and
      `com.apple.security.automation.apple-events`; no `disable-library-validation`).
   The script then asserts `codesign --verify --deep --strict`, confirms every listed item carries the `runtime` flag,
   and confirms both entitlements are present in `codesign -d --entitlements - --xml`.

### Appcast order and version comparison

4. **Build numbers vs. SemVer.** Sparkle compares `CFBundleVersion` (`RAFU_BUILD_NUMBER`, set to `github.run_number` in
   CI) against `<sparkle:version>`. `CFBundleShortVersionString` holds the SemVer string (`<sparkle:shortVersionString>`).
   `RafuCore`'s `SemanticVersion` is used only to decide whether the running build subscribes to the `beta` channel
   (`AppUpdatePolicy.allowedChannels(for:)`); Rafu does not use Sparkle's deprecated custom version comparator.
5. **Anti-downgrade feed check.** `script/update_appcast.py` requires each new item to have both the highest SemVer 2.0
   version and the highest integer build number in the feed (except when replacing an item with the exact same SemVer).
   Otherwise it exits 1 without modifying `appcast.xml`, failing the release before publication. `.github/workflows/ci.yml`
   runs `python3 -I -m unittest script/test_update_appcast.py` on every push.

### Move to Applications, App Translocation, and quarantine

6. **App Translocation has no public header.** `SecTranslocateCreateOriginalPathForURL` is exported by
   `Security.framework` without a public header. `AppTranslocation.originalURL(of:)` looks it up at runtime with
   `dlopen`/`dlsym` so `MoveToApplicationsPrompt` moves the original bundle rather than the read-only translocated copy.
7. **`FileManager` keeps `com.apple.quarantine` (move, and since 2026-12-08 copy; see item 20).** Putting a quarantined
   download in `~/Applications` with `FileManager` keeps its quarantine attribute, which causes macOS to translocate it
   again on the next launch. After
   the user explicitly clicks `"Move and Restart"`, `AppMover` runs `/usr/bin/xattr -dr com.apple.quarantine <moved bundle>`
   as an argument array on the moved bundle only, and then relaunches via `AppRelauncher`.

### "Update available" item and the delegate events (2026-12-07)

9. **Delegate events, not a user-driver delegate.** `SparkleUpdaterDelegate` implements four optional
   `SPUUpdaterDelegate` methods: `updater(_:didFindValidUpdate:)`, `updaterDidNotFindUpdate(_:error:)`,
   `updater(_:userDidMake:forUpdate:state:)` and `updater(_:didFinishUpdateCycleFor:error:)`. They feed the pure
   `AppUpdatePendingState` (`RafuCore`). Sparkle facts (from the 2.10.1 source and headers, read by the advisor):
   - `updaterDidNotFindUpdate(_:error:)` is preferred over the older form when both exist
     (`SPUBasicUpdateDriver.m:267-270`).
   - `updater(_:userDidSkipThisVersion:)` is deprecated; use the `userDidMake` choice (`.skip`, `.install`,
     `.dismiss`, where `.dismiss` is "Remind Me Later").
   - `didFinishUpdateCycleFor` also follows "Remind Me Later" and Skip with `error == nil`, and a finished check with
     no update gives `SUNoUpdateError`. So `.cycleFinished` must only reset "installing"; it must never clear the
     pending version.
   - A network error sends neither found nor not-found, so the item stays.
   - `-[SPUUpdater checkForUpdates]` shows a dismissed update again (`SPUUpdater.h:95-109`); the item's click uses it.
10. **Optional delegate methods with a wrong Swift name compile and are never called.** They are Objective-C optional
    requirements. The guard test `theSparkleDelegateImplementsTheEventSelectors` (in `AppUpdateStoreTests`) checks that
    an instance `responds(to:)` each of the four selectors. **Do not write this guard by walking
    `objc_copyClassList` in a test: that crashed the test process.** Use an instance and `responds(to:)`.
11. **The pending version is stored** in `UserDefaults` key `appUpdate.pendingVersion` because Sparkle checks once a day
    and not at launch. A build blocked by `AppUpdatePolicy` (Rafu Lightning, `-dev`, no feed) never reads or writes it,
    so the item cannot show in Rafu Lightning by the real flow.

### Release notes from `CHANGELOG.md` (2026-12-07)

12. **Changelog step.** `.github/workflows/release.yml` runs `script/changelog.py` right after the version is derived
    from the branch name. The release fails early (before the build) when `CHANGELOG.md` has no section
    `## [<version>] - YYYY-MM-DD` with at least one list line. **Before pushing a `release/v<semver>` branch, rename
    `## [Unreleased]` to `## [x.y.z] - YYYY-MM-DD` and add a new empty `## [Unreleased]`.** The section goes to the top
    of the GitHub release notes and into the appcast item.
13. **Appcast item shape.** The item has `<description sparkle:format="markdown">` with the section text and
    `sparkle:fullReleaseNotesLink` (the GitHub release page), and it has **no** `sparkle:releaseNotesLink`
    (`script/update_appcast.py --notes-file`). Sparkle facts:
    - The inline description is used only when the item has no `sparkle:releaseNotesLink` (`SUUpdateAlert.m:181`).
    - `markdown` is accepted by the source (`SUAppcastItem.m:531-543`), although the public header
      (`SUAppcastItem.h`) lists only `html` and `plain-text`. Markdown shows in an `NSTextView` (no web view), needs
      macOS 12 or later (Sparkle's `CHANGELOG`), and Rafu's minimum is macOS 15.
    - Probe by the advisor: with Sparkle's parse options, XML-escaped description text (no CDATA) keeps its newlines
      and `<`, `&` and `]]>` come back unchanged, so `xml.etree.ElementTree` text is enough.
    - `sparkle:fullReleaseNotesLink` feeds the "Version History" button of the "up to date" alert.

### Which user files hold a path into the app bundle (2026-12-07)

14. **Inventory and repair.** Method: `grep` in `Sources` for bundle-path uses, then each hit was read. A path that
    this search did not find is not covered.

    | Place | Holds a bundle path? | After "Move and Restart" | Action |
    |---|---|---|---|
    | `~/.local/bin/rafu` or `rafu-lightning` (symlink, `CLIInstaller.install`); the file in the bundle is always named `rafu` | Yes | Broken | Rafu re-points (`CLILinkRepairer`) |
    | Antigravity tool entry in `~/.gemini/config/mcp_config.json`, `mcpServers.rafu` or `rafu-lightning`, `args ["_canvas-mcp","agy"]` | Yes (`command`) | Stale ("Needs update") | Rafu re-points (`AntigravityToolServerRepairer`) |
    | Agent hook entries (Claude Code, Codex, Cursor, Antigravity) | No: they name the helper copy in Application Support | Valid | Self-heals (`AgentHookSetupModel.refreshHelperAtLaunch`) |
    | Claude Code and Codex tool servers in an Ensemble terminal | No user file: a temporary file or arguments for each start | New path at the next start | None |
    | `RAFU_CANVAS_BRIDGE_CLI` and the wrapper scripts | Environment of one terminal | Die with the app | None |
    | Now Playing adapter, meetings worker, resource bundle, Permissions pane | Computed at each launch | Correct after restart | None |
    | Privacy permissions (TCC), Dock tile, widget registration | Not Rafu's files | System behaviour | None; do not touch |

    The repair runs at launch (`AppBundlePathRepair.runAtLaunch()`, off the main actor) and after a successful "Move and
    Restart", before the relaunch. After an entry repair, `AgentIntegrationStatusStore.refresh(.antigravity,
    includeTools: true)` re-reads the entry so the Agents pane does not show "Needs update". One rule serves both
    (`BundledCLIPathRepairPolicy`): re-point only when the new target is executable and not translocated, the recorded
    path is `…/<name>.app/Contents/SharedSupport/bin/rafu`, and the old path is missing, or in Downloads, on the Desktop
    or in AppTranslocation while the running bundle is in none of them. A link or entry that names another installed
    copy that exists stays (the copy the user linked wins). Rafu never creates the link or the entry, and the entry is
    touched only when it has exactly the keys `args` and `command` (public read-only accessor
    `readRafuEntryCommand(destination:entryName:)`). Live check done in Rafu Lightning: a dangling `rafu-lightning`
    link was re-pointed (log line "Command link: repoint", off the main thread); an `agy` entry that pointed at an
    existing other copy was left unchanged.

### First-signed-release checklist

15. **Steps required before the first signed and notarized release:**
   0. Rename `## [Unreleased]` in `CHANGELOG.md` to `## [x.y.z] - YYYY-MM-DD` before the release branch is pushed
      (item 12); otherwise the release stops early.
   1. Receive Apple Developer Program approval and accept agreements in App Store Connect.
   2. Create a `Developer ID Application` certificate, export as `.p12`, and add GitHub secrets:
      `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `MACOS_KEYCHAIN_PASSWORD`, `APPLE_TEAM_ID`.
   3. Create an App Store Connect API key for notarization and add GitHub secrets:
      `NOTARY_KEY_P8_BASE64`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`.
   4. Generate the Sparkle EdDSA keypair with `.build/artifacts/sparkle/Sparkle/bin/generate_keys` (no Apple membership
      needed). Add the private key as GitHub secret `SPARKLE_ED_PRIVATE_KEY` and the public key as repository variable
      `SPARKLE_PUBLIC_ED_KEY` (not a secret).
   5. Publish a test release (for example `release/v0.1.31-beta`) and verify:
      - the release has only `Rafu-v<version>-macos-arm64.dmg` (no zip asset); on the downloaded image,
        `xcrun stapler validate <dmg>` and `spctl -a -t open --context context:primary-signature -vv <dmg>` say
        `Notarized Developer ID`; after mounting it, `codesign --verify --deep --strict --verbose=2 <mount>/Rafu.app`
        and `spctl -a -vv -t exec <mount>/Rafu.app` (`Notarized Developer ID`);
      - the first launch of the app copied from the image to `/Applications`, with Google Drive for desktop (or another
        sync tool) active on `~/Downloads`: no "damaged" message, and `find <app> -type f -links +1` prints nothing
        (item 18);
      - Now Playing (`MediaRemoteAdapter.framework` loaded via `/usr/bin/perl`) under Hardened Runtime;
      - WidgetKit extension and App Group behavior;
      - Keychain access and permissions (first signed build looks like a new app once; subsequent signed updates keep
        grants);
      - One real Sparkle update from the previous beta, plus `xattr -lr` on the updated bundle;
      - The appcast item format: `spctl` must say `Notarized Developer ID` (first bullet), and after the release run
        `gh release download updates --pattern appcast.xml --dir <scratch>` and confirm the new item has
        `<description sparkle:format="markdown">`, `sparkle:fullReleaseNotesLink`, `<sparkle:channel>beta</sparkle:channel>`
        for a pre-release, and no `sparkle:releaseNotesLink`.
   6. State of releases when this was written (advisor, checked with `gh` on 2026-12-07; tags exist on the remote only):
      `v0.1.30-beta` was built without `SUPublicEDKey`, so its updater says "Updates are not set up in this build" and
      it gets no offer; no `updates` release existed yet, so the first release after this change creates the first
      feed. The first live test of the status bar item and of Markdown in Sparkle's window is the update from
      `0.1.31-beta` to `0.1.32-beta`.

### DMG only: why there is no zip, and how the release is built (2026-12-08)

16. **A zip can break a correct signature in a synced Downloads folder.** Verified on the user's Mac (macOS 27.2) with
    `v0.1.31-beta`, which was signed, notarized and stapled, and which `spctl` accepted.
    - Google Drive for desktop mirrors `~/Downloads`. After Archive Utility unzipped `Rafu.app` there, Google Drive made
      temporary hard links to files in the app. DriveFS log (`~/Library/Application Support/Google/DriveFS/Logs/drive_fs.txt`):
      `content_sync_manager.cc:255:RegisterUpload Creating hard link to /Users/<user>/Downloads/Rafu.app/Contents/_CodeSignature/CodeResources ...`.
    - The user moved the app to `/Applications`. A move on the same volume keeps the inodes, so the links stayed.
    - At first launch `syspolicyd` logged `(libsandbox.1.dylib) detected external hard link at <private> in bundle
      <private>`, `bundle integrity scan failed: ... failed hard link check`, `Failed bundle integrity check: 1, 19` and
      `GK evaluateScanResult: 0`. macOS showed "Rafu is damaged and can't be opened".
    - `spctl -a` and `codesign --verify --deep --strict` both passed: neither runs this launch-time hard link check.
      Removing the quarantine attribute made Gatekeeper skip the check. Later Google Drive removed its links.
    - So a passing `spctl` or `codesign --verify` does not prove that the app will launch on a user's Mac.
17. **Release steps (`.github/workflows/release.yml`).** There are two notarization submissions, in this order:
    1. Package the app (`script/build_and_run.sh --package`), then notarize it from a temporary zip in `$RUNNER_TEMP`
       (never published; timeout 30 minutes) and staple the app.
    2. Build the disk image: `ditto` the app and an `Applications` symlink into a staging folder (top level is only
       `Rafu.app` and `Applications`), then `hdiutil create -volname "Rafu" -fs HFS+ -format UDZO` (three attempts).
       Mount it read-only and check `codesign --verify --deep --strict` on the app inside.
    3. `codesign --timestamp` the disk image (no `--options runtime`), with the Developer ID identity.
    4. Notarize the disk image (timeout 20 minutes), staple it, and require `spctl -a -t open --context
       context:primary-signature -vv <dmg>` to print `Notarized Developer ID`. Mount it and run
       `xcrun stapler validate` on the app inside.
    5. Only then: checksum, `sign_update` (EdDSA), and the appcast item. The signature and the `length` therefore
       describe the stapled file (stapling changes the file; signing earlier would break the feed).
    The job timeout is 95 minutes (cold build, serial tests, two notarizations). A re-run for a version that already has
    a release uploads the disk image and deletes an old `Rafu-v<version>-macos-arm64.zip` asset of the same version.
    Without the notarization secrets the same steps run and publish an ad-hoc disk image with the manual `xattr` note.
18. **Sparkle and the feed.** Sparkle 2.10.1 installs an update from a `.dmg` (`SUDiskImageUnarchiver`). A
    `v0.1.31-beta` build should update to a DMG-only release through the same feed URL. **Not verified live.** The first
    real test is the update to `v0.1.32-beta`. `script/update_appcast.py` refuses a `--url` whose last path part differs
    from `basename(--archive)`, so the feed cannot name a file that was not signed.
19. **Diagnose a "damaged" report.** Look for a hard link check failure and for files with more than one link:

    ```bash
    /usr/bin/log show --last 3h --style compact --predicate 'process == "syspolicyd"' | grep -iE "hard link|integrity|evaluateScanResult"
    find <app> -type f -links +1
    ```

    In zsh `log` is a shell builtin, so write `/usr/bin/log`. A match for "hard link" or a non-empty `find` output means
    that a sync tool linked files in the bundle. Use `<user>` and not the real account name when you copy log lines
    into a document or an issue.

20. **"Move to Applications" copies, it does not move (2026-12-08, done).** The follow-up from item 19 is finished.
    `AppMover` (`Sources/RafuApp/AppUpdate/AppMover.swift`) now:
    - copies with `FileManager.copyItem`: an APFS clone on the same volume, a real copy across volumes. The copy has
      new inodes with link count 1, so hard links that a sync tool made in the source bundle do not carry over.
      Symbolic links inside frameworks stay links. Both are proven in `Tests/RafuAppTests/AppUpdate/AppMoverTests.swift`.
    - clears `com.apple.quarantine` on the copy (the copy keeps the attribute), as before.
    - moves the source to the Trash only when its volume is writable (`volumeIsReadOnly` is false). A failed trash is
      logged (error domain and code public, path private) and does not fail the install.
    - From a mounted disk image the source stays. The user ejects the image.
    - Not checked by hand with a real disk image yet. Check it on the first release run: start Rafu from the mounted
      DMG, accept the move, confirm the app in `~/Applications` runs, and confirm `find <app> -type f -links +1` is empty.

## Why it matters

- A single unsigned or untimestamped nested Mach-O causes Apple notarization to reject the entire archive.
- Stripping Sparkle's Downloader XPC entitlements breaks downloads; `--preserve-metadata=entitlements` prevents that.
- Failing a release when any secret group is partially configured prevents shipping a build that appears signed or
  updatable when it is not.

## Reproduction or evidence

- `script/build_and_run.sh` staging and Info.plist assertions verified locally on macOS 27.2 / Xcode 27.2 / Swift 6.2.
- `script/test_update_appcast.py` verifies SemVer order, build-number monotonicity, duplicate replacement, beta channel
  tagging, and archive length matching.
- `AppUpdatePolicyTests`, `SemanticVersionTests`, `AppUpdateStoreTests`, `AppLocationPolicyTests`, and `AppMoverTests`
  verify availability guards, channel selection, Move to Applications policy, quarantine argument array, and
  `AppRelauncher` arguments.

- 2026-12-07: `AppUpdatePendingStateTests` (state table), `AppUpdateStoreTests` (including
  `theSparkleDelegateImplementsTheEventSelectors`), `CLILinkRepairerTests`, `AntigravityToolServerRepairerTests`,
  `AntigravityToolServerConfigurationTests`, `script/test_changelog.py` (includes a check that the real `CHANGELOG.md`
  passes), and `script/test_update_appcast.py`.

## Verification

```bash
python3 -I -m unittest script/test_update_appcast.py
python3 -I -m unittest discover -s script -p 'test_*.py'
python3 -I script/changelog.py --check --file CHANGELOG.md
swift test --filter "AppUpdate|SemanticVersion|AppLocationPolicy|AppMover|CLILinkRepairer|AntigravityToolServer"
./script/build_and_run.sh --stage
# After a release run (items 16 to 19), on the downloaded disk image:
gh release view v<version> --json assets --jq '.assets[].name'   # only the .dmg
xcrun stapler validate <dmg>
spctl -a -t open --context context:primary-signature -vv <dmg>   # Notarized Developer ID
```

## Related code, ADRs, and phases

- Decision: [`0058-app-updates-with-sparkle-and-signed-releases.md`](../decisions/0058-app-updates-with-sparkle-and-signed-releases.md)
  (App self-update with Sparkle 2 and secret-gated signed releases).
- Phase: [`phase-5-hardening-distribution.md`](../plans/phases/phase-5-hardening-distribution.md).
- Related notes: [`build-and-run.md`](build-and-run.md),
  [`app-variants-and-state-isolation.md`](app-variants-and-state-isolation.md).
