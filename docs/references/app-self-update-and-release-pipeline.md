# App self-update and the release pipeline

- Applies to: `Package.swift`, `Sources/RafuCore/AppUpdate/**`, `Sources/RafuApp/AppUpdate/**`,
  `Sources/RafuApp/App/RafuAppCommands.swift`, `script/build_and_run.sh`, `script/Rafu.entitlements`,
  `script/update_appcast.py`, `script/test_update_appcast.py`, `.github/workflows/release.yml`, and
  `.github/workflows/ci.yml`. Added 2026-12-08: `script/build_dmg.sh`, `script/dmg_settings.py`,
  `script/dmg-requirements.txt`, `script/test_dmg_settings.py`, `script/render_dmg_background.swift`, and `Installer/`.
  Added 2026-12-07: `Sources/RafuCore/AppUpdate/AppUpdatePendingState.swift`,
  `Sources/RafuApp/AppUpdate/AppUpdateStatusItem.swift`, `Sources/RafuApp/Services/AppBundlePathRepair.swift`,
  `CLILinkRepairer.swift`, `AntigravityToolServerRepairer.swift`,
  `Sources/RafuCore/CanvasBridge/AntigravityToolServerConfiguration.swift`, `CHANGELOG.md`, `script/changelog.py`,
  and `script/test_changelog.py`. Added 2026-12-15: `script/release_local.sh` and `script/release_checks.py` (items 30
  to 33).
- Last verified: macOS 27.2 / Xcode 27.2 / Swift 6.2, 2026-12-05 (build, staging, and unit tests verified locally;
  Developer ID signing, notarization, and live Sparkle update await the Apple Developer Program membership and GitHub
  secrets). Sections 9 to 14 (2026-12-07): Swift 6.4.2, macOS 27.2.x, Sparkle 2.10.1. On `main` both test modes
  passed: RafuCore 1437 tests and RafuApp 5243 tests, in parallel and in `--no-parallel`; the script tests (35) were
  OK; `script/changelog.py --check` reported the file valid. Not verified live: the status bar item (look,
  VoiceOver), and Markdown in Sparkle's window with a real feed. Sections 16 to 19 (2026-12-08, DMG only): macOS 27.2,
  Sparkle 2.10.1; the hard link failure was seen on the user's Mac with `v0.1.31-beta`. The update from a zip release
  to a DMG-only release is not verified live (first real test: `v0.1.32-beta`). Item 20 (2026-12-08, merged on `main`):
  format lint and build clean; parallel suite 1557 tests in 150 suites and `--no-parallel` suite 5347 tests in 470
  suites passed; the copy is not checked by hand with a real disk image. Items 21 to 29 (2026-12-08, styled disk
  image, merged on `main`): macOS 27.2, dmgbuild 2.0.0, ds_store 1.3.4, mac_alias 2.2.4, Sparkle 2.10.1;
  `script/test_dmg_settings.py` has 16 tests and needs no dmgbuild. The styled image is not yet built on the macOS 26
  hosted runner (first run: `0.1.33-beta`).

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
      (item 12); otherwise the release stops early. The release also needs What's New pages for `x.y.z`, or a reason in
      `no-pages.json` (`check-whats-new`, run by `release.yml` and `release_local.sh`; see
      [`whats-new-tour.md`](whats-new-tour.md)).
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
    2. Build the disk image: `ditto` the app into a staging folder, then `script/build_dmg.sh` (styled image with
       dmgbuild, three attempts; see items 21 to 27). Mount it read-only, check the visible names and the hidden Finder
       files, and check `codesign --verify --deep --strict` on the app inside. (Before 2026-12-08 this step was
       `hdiutil create -volname "Rafu" -fs HFS+ -format UDZO` with an `Applications` symlink and no layout.)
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

### Styled disk image: tool, layout, art (2026-12-08)

21. **Tool and pin.** `script/build_dmg.sh --app <Rafu.app> --output <dmg> [--volume-name <name>]` (volume name default
    `Rafu`) builds the image with dmgbuild 2.0.0 (MIT).
    - dmgbuild writes `.DS_Store` directly. It does not script Finder. `create-dmg` was rejected (it uses Finder
      AppleScript, unreliable on hosted runners). A committed `.DS_Store` template was rejected (untested, and no clean
      way to set the volume icon flag).
    - `script/dmg-requirements.txt` pins dmgbuild, ds_store 1.3.4 and mac_alias 2.2.4 with hashes. The script installs
      them into a temporary virtual environment with `--require-hashes --only-binary :all:`.
    - dmgbuild needs Python 3.11 or later. `/usr/bin/python3` is 3.9. The script uses `PYTHON` if set, else the first
      of `python3.13`, `python3.12`, `python3.11`, `python3` that is new enough. It makes three attempts.
22. **Settings (`script/dmg_settings.py`).** UDZO, HFS+, window rectangle `((200, 160), (640, 432))`, icon size 128,
    text size 13, `Rafu.app` at (176, 186), `Applications` at (464, 186), volume icon
    `Contents/Resources/Rafu.icns` of the app. `compression_level` is not set: dmgbuild 2.0.0 ignores it (it prints a
    `FutureWarning`). The image is about 1% larger than an `hdiutil` zlib level 9 image from the same bundle.
23. **The window rectangle includes the title bar.** The dmgbuild `window_rect` is the whole window frame. The title bar
    is about 28 pt (measured with `CGWindowList`; AppKit says 32 on macOS 27). A 640 by 400 window cut the bottom of a
    640 by 400 background. So the art is 640 by 440 with all content in the top 400 pt, and the window is 640 by 432.
    Do not make the window the same size as the art.
24. **The art is in `Installer/`, not in `Resources/`, and is committed.** `script/build_and_run.sh` copies all of
    the top-level `Resources/` into the app bundle, so art in `Resources/` would ship inside Rafu.app.
    - Files: `Installer/background.png` (640 by 440) and `Installer/background@2x.png` (1280 by 880). dmgbuild finds
      the `@2x` file next to the 1x file and joins them with `tiffutil` into `.background.tiff`.
    - They are rendered once by hand: `swift script/render_dmg_background.swift Installer/fonts Installer`. CI does not
      render, because the rendering is not bit-exact across macOS versions.
    - Design: Indigo `#10141C` background with a dot weave; two Khadi `#82745A` patches with dashed stitch borders; a gold
      `#E3A857` zigzag thread arrow with a straight shaft and a chevron; the title "Rafu" (Instrument Serif, 44) with
      "રફૂ" (Noto Serif Gujarati, weight 500, 30 pt, `#9AA3B8`) beside it on one baseline, like the wordmark of the empty
      workspace; the hint "Drag Rafu to Applications" (Instrument Serif Italic, 19).
25. **Fonts and licence.** The fonts are under the SIL Open Font License 1.1 and are committed in `Installer/fonts`
    with `OFL.txt` and `NotoSerifGujarati-OFL.txt`. The Noto Serif Gujarati source is the `google/fonts` commit
    `8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5`, path `ofl/notoserifgujarati`. Do not render Apple system fonts into
    shipped art.
26. **Sparkle ignores the Finder files.** Sparkle 2.10.1 `SUDiskImageUnarchiver` skips top-level names that start with
    ".", symbolic links and files that are not packages. So `.DS_Store`, `.background.tiff` and `.VolumeIcon.icns` do not
    change what Sparkle installs. The user sees only `Rafu.app` and `Applications`.
27. **Release workflow changes (`.github/workflows/release.yml`).**
    - New step "Set up Python for the disk image": `actions/setup-python` pinned to commit
      `6d4fd22b20465ccc0f7354476588e8df7c9ca0e0` (v7.1.0), Python 3.13, `update-environment: false`. With
      `update-environment: false` the action does not change `python3` for the other steps. Only the "Build disk
      image" step uses it, through `PYTHON: ${{ steps.python.outputs.python-path }}`.
    - "Build disk image" calls `script/build_dmg.sh`, then checks: `hdiutil imageinfo` shows `Format: UDZO`;
      `.DS_Store`, `.background.tiff` and `.VolumeIcon.icns` exist and are not empty; the visible names are exactly
      `Applications Rafu.app`; `readlink Applications` is `/Applications`; `codesign --verify --deep --strict` passes on
      the app inside.
    - The signing, notarization and staple steps are unchanged.
    - `script/test_dmg_settings.py` (16 tests, no dmgbuild needed) runs in the existing CI command
      `python3 -I -m unittest discover -s script -p 'test_*.py'`.
28. **Preview a styled image on your Mac (pitfalls).** The command is in [`build-and-run.md`](build-and-run.md),
    "Preview the styled disk image".
    - **Use a real bundle.** An `.app` without `Contents/MacOS/<executable>` (a placeholder) shows Finder's "not
      allowed" badge on its icon in the image. `script/build_dmg.sh` refuses an app with no `Contents/MacOS`.
    - **Never use the volume name `Rafu` for a preview.** If a real release image is mounted, the preview volume gets
      the name `Rafu 1`. Use `--volume-name "Rafu Preview"`.
    - Never launch the release app (`Rafu`) to check the image. Use the Rafu Lightning bundle.
29. **Not verified yet.**
    - The build of this image on the macOS 26 hosted runner (first run: `0.1.33-beta`).
    - The icon label colour in light mode. In dark mode the labels are white. The Khadi patch colour gives about 4.5 to 1
      contrast for white text and for black text.
    - A Finder AppleScript query of the background picture fails with error -10000. Do not use it as a check. Look at
      the mounted window instead.

### Local release on this Mac while no hosted image has the macOS 27.3 SDK (2026-12-15)

30. **Why.** The Live Activity needs the macOS 27.3 SDK, and no hosted GitHub image has it (`macos-26` has Xcode 26.x;
    the `xcode-27` image has SDKs 27.0 to 27.2; checked 2026-12-15). A hosted build has no Live Activity code.
    `.github/workflows/release.yml` therefore has an early step that fails below SDK 27.3 with "Build this release on
    the Mac with script/release_local.sh", so a pushed `release/v...` branch cannot publish a build without the
    feature. Since 2026-12-16 both `ci.yml` and `release.yml` run on the `xcode-27` image, and a first step selects
    the newest `/Applications/Xcode_*.app` (`sort -V`), so they take Xcode 27.3 when GitHub adds it; until then CI
    builds and tests with the feature compiled out (SDK 27.2) and the release step still stops early. Decision: the decision record about Rafu in
    the system Dynamic Island as a Live Activity (ADR 0061), which amends the decision record about app updates with
    Sparkle and signed releases (ADR 0058).
31. **Runbook** (`script/release_local.sh X.Y.Z`):
    1. Add the CHANGELOG line "The Dynamic Island / Live Activity feature needs macOS 27.3 or later." to the version
       section, merge to `main`, push, and wait for a green CI run. That one text goes to the GitHub release and to
       the Sparkle item. Do not add a version section outside a release.
    2. `script/release_local.sh X.Y.Z --dry-run` checks: clean tree, the commit is on `origin/main`, CI is green, the
       SDK is 27.3 or later, `appintentsmetadataprocessor` is present, exactly one Developer ID identity, the notary
       key and issuer id (the file `notary-issuer-id.txt` in `~/Documents/rafu-signing`, or `RAFU_NOTARY_ISSUER_ID`),
       the Sparkle keys, the changelog section and the line above, the tag is absent, and the build number fits the
       feed order. It builds nothing and sends nothing to Apple.
    3. `script/release_local.sh X.Y.Z` builds, runs the serial tests, packages with `RAFU_REQUIRE_LIVE_ACTIVITY=1`,
       notarizes and staples the app and the disk image, writes the notes and the appcast into
       `dist/release-local/vX.Y.Z/`, and stops. The version stamp in `Sources/RafuCore/BuildInformation.swift` is
       restored at exit.
    4. Review the files, then `script/release_local.sh X.Y.Z --publish`: it rechecks, runs `gh release create` and
       uploads the appcast. Nothing uploads without `--publish`.
    5. Environment: `RAFU_SIGNING_DIR` (default `~/Documents/rafu-signing`), `RAFU_SIGN_IDENTITY`,
       `RAFU_NOTARY_KEY_ID`, `RAFU_NOTARY_ISSUER_ID`. Secrets stay in files; the script passes paths and never prints
       them. If a run is killed, restore the stamp with `git checkout Sources/RafuCore/BuildInformation.swift`.
32. **Build number.** `CFBundleVersion` is the highest published `sparkle:version` plus 1 (there is no workflow run
    number on this path). A later return to the workflow must start above that number.
33. **Not verified.** A full `release_local.sh` run (build, notarize, publish) is not recorded in the handoff for this
    increment; a notarized, installed-from-DMG build of the Live Activity is not verified on the device.

### The shipped app is a Release build (2026-12-28)

34. **Configuration.** `script/build_and_run.sh --package` builds the app, CLI, hook helper and widget with
    `-c release` (merge `d93a35bb`). Every version shipped before this was a Debug build. A Debug package of `Rafu`
    exits 2. The full rule, the proof and the Release test command are in [`build-and-run.md`](build-and-run.md),
    "Build configuration: Debug or Release". Verified with Swift 6.4.4 on macOS 27.3.
35. **Sizes, Debug to Release.** Main binary 253 MB to 145 MB; app 325 MB to 206 MB; zip 95 MB to 60 MB. The binaries
    are not stripped, because `strip -S` breaks the ad-hoc signature of the CLI (open; needs a signing change).
36. **dSYMs.** `script/release_local.sh` copies the five dSYM folders (about 300 MB) to `dSYMs/` in its output folder
    (`dist/release-local/vX.Y.Z/`) and never uploads them. Keep them to read crash reports. The script deletes its
    version folder at the start, so a second build of one version removes the earlier dSYMs. `release.yml` also builds
    Release, but does not keep the dSYMs (open).
37. **Release tests are not a gate.** Run them once by hand before a release, then package after a clean build.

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
python3 -I -m unittest script/test_dmg_settings.py   # 16 tests, no dmgbuild needed
# Preview the styled image: see build-and-run.md, "Preview the styled disk image".
# After a release run (items 16 to 19 and 21 to 27), on the downloaded disk image:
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
