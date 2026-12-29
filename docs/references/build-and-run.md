# Build and run contract

- **Applies to:** local app/CLI builds, launch verification, and Codex Run
- **Last verified:** Swift 6.2.4, Xcode 26.3, macOS 26.1 on 2026-07-26

## One GUI entrypoint

Use `./script/build_and_run.sh` as the single stop, build, stage, and launch
path for the GUI. Local invocations produce **Rafu Lightning** by default; its
process name is `RafuLightning`, so the sanctioned script cannot stop a
release `Rafu` the user is editing in. A SwiftUI SwiftPM executable launched
raw is not equivalent to a foreground macOS app: it lacks the bundle metadata
and launch behavior used by normal application execution.

The script must:

1. Stop only the selected variant's process. The local default is
   `RafuLightning`; package and stage modes stop nothing.
2. Build the `RafuApp` and `rafu` products.
3. Stage `dist/Rafu Lightning.app` locally, with `Contents/MacOS`,
   `Contents/Resources`, and `Contents/SharedSupport/bin`.
4. Copy and rename the GUI executable to `Contents/MacOS/RafuLightning`.
5. Copy the CLI to `Contents/SharedSupport/bin/rafu`.
6. Render the vector seam mark with the variant token (silver for Lightning,
   gold for release) into a complete `.icns` iconset and copy it to
   `Contents/Resources/Rafu.icns`.
7. Generate local `Info.plist` metadata, including `CFBundleIconFile=Rafu.icns`
   and a `UTExportedTypeDeclarations` entry for the private editor drag UTI
   (`dev.vatsalsaglani.rafu.editor-drag`, conforming to `public.data`). The
   script asserts the staged identifier matches the Swift-side
   `UTType.rafuEditorDrag` literal after every stage — see
   [`drag-and-drop-custom-uttype.md`](drag-and-drop-custom-uttype.md) for why
   a missing or mismatched declaration silently breaks tab/file drag-and-drop.
8. Launch with `/usr/bin/open -n`.

## Supported modes

```bash
./script/build_and_run.sh             # build and launch Rafu Lightning
./script/build_and_run.sh --stage     # validate an ephemeral Lightning bundle; stop/launch nothing
./script/build_and_run.sh --package   # keep dist/Rafu Lightning.app; stop/launch nothing
./script/build_and_run.sh --verify    # launch and confirm RafuLightning exists
./script/build_and_run.sh --debug     # build and launch executable under lldb
./script/build_and_run.sh --logs      # launch, then stream process logs
./script/build_and_run.sh --telemetry # launch, then stream Rafu-subsystem logs
```

`--verify` may use a short bounded polling loop because it verifies an external process launch. Tests must not copy this approach as async synchronization.

## Build configuration: Debug or Release (2026-12-28)

- **Last verified environment:** Swift 6.4.4, macOS 27.3, M5 Pro, 2026-12-27 and
  2026-12-28.
- **Rule.** `--package` builds the app, the CLI, the hook helper and the widget
  with `-c release`. All other modes build Debug.
  `RAFU_BUILD_CONFIGURATION=debug|release` overrides this. Another value, or a
  Debug package of `Rafu`, exits 2 before a build. For an optimized Rafu
  Lightning, run `RAFU_BUILD_CONFIGURATION=release ./script/build_and_run.sh`.
- **Why.** Before this change (merge `d93a35bb`), every shipped version was a
  Debug build.
- **Proof in the script.** `ChatFixtures` exists only in `#if DEBUG`. `nm` must
  not find it in a Release binary and must find it in a Debug binary.
- **dSYMs (Release only).** Five dSYM folders with the product names go to
  `dist/<app name>.dSYMs`, about 300 MB. The script compares their UUIDs with
  the staged binaries. `script/release_local.sh` copies them to `dSYMs/` in its
  output folder and never uploads them. It deletes its version folder at the
  start, so a second build of one version removes the earlier dSYMs.
  `.github/workflows/release.yml` also builds Release, but does not keep the
  dSYMs (open).
- **App Transport Security.** The script asserts that the only such key of the
  app is `NSAllowsArbitraryLoadsInWebContent` and that the widget has none.
- **Not stripped (open).** `strip -S` breaks the ad-hoc signature of the CLI.
  Stripping needs a signing change.
- **Sizes, Debug to Release.** Main binary 253 MB to 145 MB; app 325 MB to
  206 MB; zip 95 MB to 60 MB.
- **Build time.** The first Release build of the app target took 317 s. The
  optimizer did not crash.
- **Debug text.** The Resources popover does not show the text about a debug
  build in Release.

### Tests in Release

```bash
./script/test.sh -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG --no-parallel
```

- **Not a gate.** Run it once by hand before a release. After it, package from a
  clean build, never from those objects (they have testing and `DEBUG` on).
- **Run of 2026-12-27/28 (`--no-parallel`, Release).** 1,400 s, of which 1,146 s were
  the build. 1,783 tests passed. Of 6,365 tests, three failed. One test held a
  list that the optimizer frees early (a model holds its sessions weakly); it is
  corrected with `withExtendedLifetime`. Two note toolbar tests passed alone.
  The probable cause, not proven, is a real mouse click during the run.
- **Rule for tests.** A test that relies on an object staying alive needs
  `withExtendedLifetime`.

## Other canonical commands

```bash
script/build.sh          # swift build, behind the lock guard
script/test.sh           # swift test, behind the lock guard
swift run rafu --help
```

The Codex environment action must invoke the same script and must not duplicate the staging logic.

## The `.build/.lock` hang (verified 2026-07-26)

SwiftPM takes an exclusive `flock` on `.build/.lock` for the whole build. A
second `swift build`/`swift test` on the same checkout does not fail fast —
it blocks with **no output whatsoever**, which is indistinguishable from a
slow compile. With several agent sessions or a Codex worktree sharing one
checkout this is the single most common "the build is hung" report, and it
has cost multi-minute waits before anyone checks. A build killed mid-flight
(or a crashed session) additionally leaves the file behind with no live
holder, after which every later invocation blocks on nothing, forever.

`script/await_build_lock.sh` encodes the diagnosis, and `script/build.sh` /
`script/test.sh` call it first:

- **Held vs. present are different states.** The file existing proves
  nothing. `lsof -t .build/.lock` lists processes holding it right now; that
  is the authoritative signal.
- **The file's contents are the owning pid**, written by SwiftPM. Verified on
  this checkout: `.build/.lock` contained `82636` for a long-dead process.
- **Remove only when BOTH say nobody**: no `lsof` holder AND `kill -0
  <recorded pid>` fails. `lsof` alone can miss a process mid-startup; a
  recycled pid can make a dead owner look alive. Deleting a lock that a live
  build holds corrupts nothing on its own but lets two builds write `.build`
  concurrently, which does.
- **One SwiftPM invocation at a time — never start a second while one is
  running.** Verified 2026-07-26 during C8-07: a `swift build` started while a
  `swift test` was still running stranded both processes and left a stale
  `.build/.lock` behind, after which every subsequent invocation appeared to
  hang. Backgrounding is not itself the defect — a long suite may legitimately
  run in the background rather than blocking a session — but it removes the
  cue that would reveal the collision: the second command emits no output to
  show it is blocked. So if you background one, treat the checkout as busy and
  launch nothing else against it until that task reports. Recovery was
  `./script/await_build_lock.sh`, which found no live holder and a dead owner
  pid and removed the lock.
- **Wait, don't kill.** Default `RAFU_LOCK_ATTEMPTS=4` × `RAFU_LOCK_WAIT=180`
  — roughly nine minutes of patience for a genuinely long build — then exit 1
  and report rather than forcing it.

Evidence: with a Python process holding an `flock`, the script reported the
holder pid and exited 1 across both attempts with the lock file intact; with
a stale file (no holder, dead pid) it removed the file and exited 0.

## Stop only your own process (2026-11-29)

An agent ran `pkill -f "swift test"` to stop its own test run. The pattern matched every `swift test` on the Mac, so it also killed the coordinator's `--no-parallel` run on `main` ("Terminated: 15") and possibly runs in other worktrees. The coordinator's run had to start again, and a killed run can leave a stale `.build/.lock` (see above).

- **Rule.** Stop only the process id that you started. Keep the pid when you background a run, and use `kill <pid>`. Never use `pkill`, `killall` or `pgrep -f` with a pattern such as `swift test`, `swift`, `swiftpm` or `xctest`; a pattern cannot tell your run from another agent's.
- **Why.** One Mac holds many checkouts and agent sessions. A name or command-line pattern is global, and `pgrep -f "$w"` (the worktree sweep below) is only safe because it checks one worktree path.
- **If a run of yours must stop and you have no pid.** Wait for it, or ask the coordinator. The AGENTS rule for Rafu apps is the same idea: `pgrep -x RafuLightning` only, never a bare `Rafu`.
- **Evidence.** One incident; the "Terminated: 15" text was seen in the coordinator's serial run. No measurement.
- **The launch script follows the same rule (2026-11-29).** `script/build_and_run.sh` used `pkill -x RafuLightning` before each launch, and `--verify` used `pgrep -x`. Each worktree stages its own `dist/Rafu Lightning.app` with the same process name, so a launch check in a worktree stopped the user's Rafu Lightning from the main checkout. The script now stops and checks only processes whose executable path (`ps -o comm=`) is this checkout's `$APP_BINARY` (`own_app_pids`). Check: start Rafu Lightning from `main`, run `./script/build_and_run.sh --verify` in a worktree, and `pgrep -x RafuLightning` still lists the `main` copy.

## Launching from a Rafu terminal (2026-11-29)

Last verified: macOS 26 / Swift 6.2, script and source read on `main`; the handoff gives no test counts.

`/usr/bin/open -n` passes the caller's environment to the launched app. When `./script/build_and_run.sh` runs inside a Rafu Ensemble terminal (an agent session), that environment holds the other Rafu's `RAFU_CANVAS_*` board variables and its `rafu-canvas-shell-<id>` launcher folder first on `PATH`. Rafu Lightning then handed them to its own terminals, `claude` ran the other app's wrapper ("Rafu did not answer", exit 127), and the agent probe resolved the wrapper.

- **The script.** `open_app` runs `env -u RAFU_CANVAS_BRIDGE_CLI -u RAFU_CANVAS_WRAPPER_DIR -u RAFU_CANVAS_SOCKET -u RAFU_CANVAS_LAUNCH_PID -u RAFU_CANVAS_TOKEN PATH="$(clean_launch_path)" /usr/bin/open -n "$APP_BUNDLE"`. `clean_launch_path` drops every `PATH` entry whose last name starts with `rafu-canvas-shell-`.
- **The app.** It no longer trusts its inherited environment either: `TerminalChildEnvironment.sanitizeOwnEnvironment()` runs first at launch, so a Rafu started by hand (`open -n`, a different script) is also clean. Full account and the other three fixes: [`agent-terminals.md`](agent-terminals.md), "Starting Rafu from a Rafu terminal leaks the other app's board environment".
- **Own process only.** `own_app_pids` stops and checks only processes whose executable is this checkout's `$APP_BINARY` (see the section above). It does not stop another checkout's Lightning.
- **Check.** From a Rafu Ensemble terminal run `./script/build_and_run.sh --verify`, then in a new Rafu Lightning terminal run `echo $PATH | tr : '\n' | grep rafu-canvas-shell` (it should print nothing) and start Claude Code. Verified 2026-11-30: after the fix, `ps eww` of the launched Rafu Lightning showed no `RAFU_CANVAS_*` variable, and `claude` started normally in its board terminal.

## Parallel test gate on a busy machine (2026-11-30)

With several worktrees building at once (load average about 40 to 50), the parallel suite (`./script/test.sh`) fails a different set of time-based tests on each run: remote image redirects, the launcher listener cap, the language-server transport, the meeting process group and the sidebar single click. Each of those passes when run alone. This is scheduler starvation, not a code failure and not a passing run; change nothing. Judge the parallel gate only on a quiet machine, and re-run a failing test alone first (`swift test --filter "<exact test name>"`). The suite names and the earlier cases are in [`time-sensitive-tests.md`](time-sensitive-tests.md).

## Reclaiming worktree build caches (verified 2026-07-26)

Each `.build` is 2-5 GB. Phase fan-outs accumulate them: this repository
reached **20 build directories totalling 48 GB with 13 GB free**. SwiftPM
does not fail cleanly on ENOSPC — the symptom is a corrupt module cache and
"cannot find type in scope" errors that look like source bugs, so the agent
that hits it debugs the wrong thing.

Phase agents delete their own `.build` as their last step (see AGENTS.md,
"Worktree build cache"). The coordinator sweeps already-merged worktrees
from the primary checkout:

```bash
git worktree list --porcelain \
| awk '/^worktree /{w=$2} /^branch /{b=$2; sub("refs/heads/","",b); print w"\t"b}' \
| while IFS=$'\t' read -r w b; do
    [ "$b" = "main" ] && continue                                  # never the primary checkout
    [ -d "$w/.build" ] || continue
    git merge-base --is-ancestor "$b" main 2>/dev/null || continue # merged branches only
    pgrep -f "$w" >/dev/null 2>&1 && continue                      # skip anything live
    rm -rf "$w/.build"
  done
```

All three guards are load-bearing. Skipping `main` protects the checkout the
coordinator builds and launches from; the merge-base test keeps unmerged work
rebuildable; the `pgrep` test is what stops this from destroying an in-flight
agent's build. Swap `rm -rf` for `echo` to dry-run — do that first when any
agent is running.

Evidence: the sweep above reclaimed **29.5 GB** in one pass (13 GiB free ->
43 GiB), keeping `main`, two actively-running phase worktrees, and one
unmerged branch.

## CI and resource validation

The bootstrap GitHub workflow uses the explicit `macos-26` hosted-runner label and pins the official `actions/checkout` v6 tag commit verified on 2026-07-12. CI runs `script/verify.sh`; foreground GUI launch verification remains local.

**`script/verify.sh` registers a staged bundle before the tests (2026-10-20).**
After `script/build.sh` it runs
`RAFU_APP_NAME="Rafu Lightning" RAFU_KEEP_STAGE=1 ./script/build_and_run.sh --stage`
(`RAFU_KEEP_STAGE=1` keeps `dist/.RafuLightning-stage.app` instead of deleting
it), then `lsregister -f` on that bundle, and fails unless `lsregister -dump`
lists `dev.vatsalsaglani.rafu.editor-drag-v2`. It runs the tests with
`RAFU_REQUIRE_DRAG_TYPE_DECLARATION=1`, so the gated
`EditorTabStripDropRoutingTests` cannot skip silently. Then it unregisters
(`lsregister -u`) and deletes the staged bundle (also on exit through a trap;
`lsregister -u` cannot scan a deleted bundle, so the order is unregister, then
delete). Registering launches nothing. A fresh CI runner has never registered a
Rafu bundle, and without that registration AppKit does not route the private
drag type to SwiftUI drop targets; see
[`drag-and-drop-custom-uttype.md`](drag-and-drop-custom-uttype.md), "Tests need
the Launch Services declaration". The release workflow runs the same
`script/verify.sh`. The trailing `--stage` plist assertion is unchanged.

Validate theme resources with `jq empty Resources/Themes/*.json`, the SVG with
`xmllint --noout Resources/AppIcon/rafu-icon-seam.svg`, and icon generation with
`script/generate_app_icon.sh`. The release app of a pre-release version (a hyphen in
the version, such as `0.1.31-beta`) uses `Resources/AppIcon/rafu-icon-seam-beta.svg`,
the same icon with a diagonal BETA ribbon (third argument `beta`); a stable version and
Rafu Lightning keep the plain icon. The ribbon uses plain polygons and outline letter
paths only: no `<text>` and no `clipPath`. `sips` draws both, but other SVG viewers
did not (the band went past the rounded corner and the letters changed), so a shape
must stay inside the tile by its own coordinates (checked on macOS 27.2, 5 Dec 2026).
A copied SVG is not a macOS bundle icon: the staged
bundle needs a complete `.icns` file at its Resources root and a matching
`CFBundleIconFile` entry. On the verified macOS 26.1 host, `plutil -lint` rejected
otherwise valid plain JSON at the opening `{`, so it is not the canonical
theme-JSON check.

## Troubleshooting order

1. Classify the failure as compiler, linker, package graph, staging script, bundle metadata, or runtime launch.
2. Run the narrowest direct build that exposes it: `swift build --product RafuApp` or `swift build --product rafu`.
3. Inspect `dist/Rafu Lightning.app/Contents/Info.plist`,
   `Contents/Resources/Rafu.icns`, and executable permissions for local
   staging failures. A release-package check instead uses `dist/Rafu.app`.
   Rebuild and relaunch the bundle before treating a previously cached Dock
   icon as current evidence.
4. Use `--logs` or `--telemetry` for startup/runtime behavior and `--debug` for a symbolized crash.
5. Do not add an ad hoc second run script.
6. If a running app is unresponsive, run `sample <pid> 5 -file <out.txt>` and
   read the main-thread call graph before changing code. A process in state R
   at about 50% CPU with idle `mach_msg` slices between bursts is a livelock,
   not a deadlock. Worked example:
   [`editor-gutter-ruler-tiling.md`](editor-gutter-ruler-tiling.md), "Feedback
   loop". Silent `swift test` with 0% CPU: see
   [`test-keychain-isolation.md`](test-keychain-isolation.md).

## Related material

- [ADR 0001](../decisions/0001-swiftpm-bootstrap.md)
- `script/build_and_run.sh`
- `.codex/environments/environment.toml`
- [GitHub Actions runner images](https://github.com/actions/runner-images)
- [GitHub checkout action](https://github.com/actions/checkout)

The staged app bundle—Lightning locally or Rafu in release-package mode—is
not a sealed, Developer ID-signed application. It must never be uploaded
outside the existing unsigned-release workflow. Phase 5 owns nested-code
signing, resource sealing, hardened runtime, notarization, and Gatekeeper
validation.

## Packaging and releases

- `./script/build_and_run.sh --package` stages
  `dist/Rafu Lightning.app` without stopping, launching, or deleting it.
  Release CI sets `RAFU_APP_NAME=Rafu`, which instead stages `dist/Rafu.app`.
  A package is a Release build (see "Build configuration: Debug or Release").
- `RAFU_VERSION=<semver>` overrides `CFBundleShortVersionString` at staging
  time; the release workflow also stamps the same version into
  `Sources/RafuCore/BuildInformation.swift` before building.
  `RAFU_BUILD_NUMBER=<integer>` sets `CFBundleVersion` (workflow `github.run_number`
  in CI, `1` locally), which Sparkle compares against `<sparkle:version>`.
- **Sparkle framework staging (2026-12-05):** `script/build_and_run.sh` copies
  `Sparkle.framework` into `Contents/Frameworks` using `ditto` for every variant
  (because `RafuApp` links it). Release `Rafu` bundles receive `SUFeedURL`,
  `SUEnableAutomaticChecks=true`, `SUScheduledCheckInterval=86400`,
  `SUAutomaticallyUpdate=false`, `SUAllowsAutomaticUpdates=false`, and
  `SUPublicEDKey` (when `SPARKLE_PUBLIC_ED_KEY` is set). The script fails if
  `Rafu Lightning` carries `SUFeedURL`.
- **Hardened Runtime and entitlements (2026-12-05):** when `RAFU_SIGN_IDENTITY`
  is a `Developer ID Application` identity (or `RAFU_HARDENED_RUNTIME=1`), the
  script signs inside-out with `--options runtime`, a secure `--timestamp`, and
  `script/Rafu.entitlements` (`com.apple.security.device.audio-input`,
  `com.apple.security.automation.apple-events`). Ad-hoc and Apple Development
  builds keep `--timestamp=none` and skip `script/Rafu.entitlements`.
- `.github/workflows/release.yml`: pushing a `release/v<semver>` branch
  builds, verifies, and publishes a GitHub release named for that
  version. The only asset is `Rafu-v<version>-macos-arm64.dmg` (no zip, since
  2026-12-08: an unzipped app in a synced Downloads folder got hard links and
  failed the launch-time integrity check). Developer ID signing, notarization
  of the app and then of the disk image (`xcrun notarytool` + `stapler` +
  `spctl`), and Sparkle `appcast.xml` publication (on the fixed `updates`
  pre-release tag) are each gated on their own GitHub secrets; partial secret
  groups fail the release, while all-absent secrets produce the ad-hoc build
  with the manual `xattr -dr com.apple.quarantine` note. See
  [`app-self-update-and-release-pipeline.md`](app-self-update-and-release-pipeline.md)
  and [`test-runner-nuances.md`](test-runner-nuances.md).
- The generated Info.plist declares `CFBundleDocumentTypes` for
  `public.folder` so `open -a Rafu <folder>` (the CLI's mechanism) routes as
  a document-open event, and sets `NSAppleEventsUsageDescription` to cover both
  Now Playing and terminal programs.

See [`app-variants-and-state-isolation.md`](app-variants-and-state-isolation.md)
for bundle/process/state identity, CLI pairing, and the intentionally empty
Lightning state.

### Preview the styled disk image (2026-12-08)

Last verified: macOS 27.2, 2026-12-08. The preview is a local check only. It
never touches the release app.

```bash
RAFU_KEEP_STAGE=1 ./script/build_and_run.sh --stage      # keeps dist/.RafuLightning-stage.app
./script/build_dmg.sh --app "dist/.RafuLightning-stage.app" \
  --output <scratch>/Rafu-Preview.dmg --volume-name "Rafu Preview"
open <scratch>/Rafu-Preview.dmg
```

- Without `RAFU_KEEP_STAGE=1`, `--stage` deletes the bundle at the end (see
  "`script/verify.sh` registers a staged bundle"). Delete `dist/.RafuLightning-stage.app`
  yourself when you finish.
- The app must be a real bundle. A placeholder `.app` with no executable in
  `Contents/MacOS` shows Finder's "not allowed" badge on its icon in the image.
- Do not use the volume name `Rafu`. A mounted real image makes it `Rafu 1`.
- Needs Python 3.11 or later (`PYTHON=<path>` if `python3` is the system 3.9).
- The window rule, the art files and the pins are in
  [`app-self-update-and-release-pipeline.md`](app-self-update-and-release-pipeline.md),
  items 21 to 29.

## Swift 6.4 and Metal toolchain checks

- **Applies to:** local Rafu Lightning builds with Xcode's Swift 6.4 toolchain.
- **Last verified environment:** Apple Swift 6.4 (swiftlang-6.4.0.34.1),
  macOS 27.0.1 (26A434), 2026-10-17.
- **Observed failure:** SwiftTerm's `Shaders.metal` build failed because the
  optional Metal toolchain was absent. The build output also reported a missing
  `Shaders.dia`; that secondary message did not identify the cause.
- **Diagnostic:** `xcrun metal --version` reported the missing toolchain.
  `xcodebuild -downloadComponent MetalToolchain` installed component 27A266a.
  The first retry still failed tool lookup. After the component reported
  `installed`, `xcrun --kill-cache` and `xcrun metal --version` resolved it.
- **Separate compiler failure:** the three private `Shape` types in
  `RafuWorkbenchStyles.swift` inherited the app target's default main-actor
  isolation. Swift 6.4 rejected their `path(in:)` protocol witnesses with
  `ConformanceIsolation`. These value types only calculate paths from a
  `CGFloat` and a rectangle; explicitly mark the types `nonisolated`.
  Do not weaken concurrency checking for the target.
- **The component can disappear (2026-10-19):** on macOS 27.0.1 (26A434),
  `xcodebuild -showComponent MetalToolchain -json` reported the component as
  uninstalled although this note records it installed on 2026-10-17. The first
  build failed in `CompileMetalFile` for `Shaders.metal` (the missing
  `Shaders.dia` message is secondary). `xcodebuild -downloadComponent
  MetalToolchain` reinstalled 27A266a (about 839 MB). Cause not established;
  an OS update is a possible reason. After an OS or Xcode update, check the
  component before diagnosing a Metal build failure as a source bug.
- **Verification commands:** `xcodebuild -showComponent MetalToolchain -json`,
  `xcrun metal --version`, `./script/build_and_run.sh --verify`, and
  `./script/test.sh`.
- **Related:** `Package.swift`, `Sources/RafuApp/Support/RafuWorkbenchStyles.swift`,
  ADR 0001, and `docs/plans/phases/pre-initial-push-workbench.md`.

- **Resource layout:** this Swift 6.4 build emitted
  `Rafu_RafuApp.bundle/Contents/Resources/Grammars`, not the older flat
  `Rafu_RafuApp.bundle/Grammars` path. Its generated accessor searches
  `Bundle.main.resourceURL`. The canonical script now stages structured
  bundles in `Contents/Resources` and includes `SwiftTerm_SwiftTerm.bundle`.
  (App-root staging for flat bundles was removed on 2026-11-21; see "The
  release bundle must verify".) Its grammar check follows the
  emitted layout. Reproduce with a cold local build and inspect the generated
  `resource_bundle_accessor.swift` before changing bundle placement.

- **Historical test gate:** the runtime review on 2026-10-17 built and
  launched the app, but `./script/test.sh` stopped at compilation in
  `LanguageServersCatalogModelTests.swift:40`. Swift Testing's `#expect`
  expansion accessed main-actor-isolated `ServerPack.all` from a nonisolated
  autoclosure. No tests ran. This is a separate test compile failure; a
  successful GUI build does not establish a passing suite. Preserve the
  failed build cache for diagnosis rather than deleting it to retry.
  The initial repair awaited the pack IDs before `#expect`. A later test
  compile exposed four direct calls in `ServerPackTests` with the same
  isolation error. The final repair marks the immutable `ServerPack.all`
  catalog `nonisolated`; the assertion compares local IDs without an actor
  hop. Integration must verify the repair; the failed review did not run
  any tests. See
  [`test-source-policy-and-bookmark-isolation.md`](test-source-policy-and-bookmark-isolation.md)
  for test isolation, source-check limits, and the separate fixture warning.

## Command Line Tools selected instead of Xcode (2026-11-15)

- **Applies to:** a new Mac where `xcode-select` points at the Command Line
  Tools (CLT) and Xcode is installed in `/Applications`.
- **Last verified environment:** macOS 27.2 (26B8119), Mac17,13, SDK 27.2,
  2026-11-15. The Swift version string of the failing CLT toolchain was not
  recorded.
- **Observed failures:** the CLT toolchain has no SwiftUI macro plugins, so
  `@State` and `@Entry` fail to compile. It also has no Metal toolchain, so
  SwiftTerm's `Shaders.metal` fails. Both look like source bugs; they are not.
- **Fix:** `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`,
  then `xcodebuild -runFirstLaunch`, then `xcodebuild -downloadComponent
  MetalToolchain` (installed Metal Toolchain 27B47).
- **Interim workaround before the fix:** `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  swift build --build-system native` copies the `.metal` file instead of
  compiling it. Use it only to get a build; it does not replace the fix.
- **Verification commands:** `xcode-select -p`, `xcodebuild -showComponent
  MetalToolchain -json`, `./script/build.sh`.
- **Related:** the Metal section above, and
  [`dynamic-island-macs.md`](dynamic-island-macs.md) (the work that hit this).

## Helper resources and signing (2026-10-18)

Applies to Lightning's canonical launcher on Apple Swift 6.4, macOS 27.0.1
(26A434), arm64. Keep executable helpers and frameworks in `Contents/Helpers`;
keep interpreted scripts and licences in `Contents/Resources`. The MediaRemote
licence in `Helpers` made `codesign --deep` treat plain text as nested code and
reject the app. The launcher had ignored that error and still reported success.
Nested helper signing errors now fail the launch script. With structured SwiftPM
resource bundles, outer signing and `codesign --verify --deep --strict` must also
pass. The older flat SwiftPM bundle-at-app-root case was an accepted exception
here. That exception is removed (see "The release bundle must verify" below).

Verify with `./script/build_and_run.sh --verify` and
`codesign --verify --deep --strict 'dist/Rafu Lightning.app'`.
`NotchSystemMediaTests.systemMediaBundleLayout` checks the runtime resource paths.
See [agent hooks and Now Playing](agent-hooks-and-now-playing.md) and
[the Ensemble phase](../plans/phases/ensemble-canvas.md).

## SDK stamp, signing identity, and the widget gallery check (2026-11-15)

- **Applies to:** `script/build_and_run.sh` and the new `script/sdk_link_flags.sh`
  and `script/check_sdk_stamp.sh` (commit 2968d3a).
- **Last verified environment:** Swift 6.4.2, Xcode with macOS 27.2 SDK (26B118),
  Darwin 27.2.0, Mac17,13, 2026-11-15.

**SDK stamp.** SwiftPM binaries were stamped `sdk 15.0`. The script now passes
`script/sdk_link_flags.sh <min>` to all four `swift build --product` calls
(relink only). `script/check_sdk_stamp.sh` fails when the stamped sdk major is
below the selected SDK major, or minos differs from `RAFU_EXPECT_MINOS`
(`MIN_SYSTEM_VERSION`, which must equal Package.swift `.macOS(.v15)`). Its
`--self-test` (fake `vtool`) runs in `verify.sh`. Cause, evidence and side
effects: [`sdk-build-version-stamp.md`](sdk-build-version-stamp.md).

**Signing identity.**

- `RAFU_SIGN_IDENTITY`; when it is not set, see "Which identity signs" below.
  The script signs the hook helper, then
  the appex with its unchanged entitlements, then the MediaRemote framework, then
  the app.
- With a real identity, `codesign --verify --strict` on the appex and
  `codesign --verify --deep --strict` on the app are fatal on failure.
- `RAFU_SIGN_KEYCHAIN` (optional) adds `--keychain` to the signing calls.
- CI needs neither variable.
- A real Apple Development identity was **not** tested: none on the machine. A
  throwaway self-signed identity in a private keychain was tested and deleted.

**Which identity signs (2026-12-29).** Last verified: macOS 27.3 (Darwin 27.3.0),
one Developer ID identity on the Mac.

| `RAFU_SIGN_IDENTITY` | Variant | Identity | If signing fails |
|---|---|---|---|
| not set | Rafu Lightning | the one `Developer ID Application` identity of the Mac; ad-hoc when there is none or more than one | one warning, then all items ad-hoc |
| not set | Rafu | ad-hoc; the release never picks an identity by itself | the script stops |
| `-` or empty | both | ad-hoc (the opt-out) | the script stops |
| a name | both | that name | the script stops |

- Reason: an ad-hoc build is a new application to macOS each time, so macOS asks
  again for the microphone, screen recording and automation permissions and for
  Rafu's own Keychain items. A Developer ID gives the same requirement at each
  build (CHECKED: two different binaries signed with one identifier have the same
  `codesign -d -r-` text, with the team and no `cdhash`). That the permissions then stay is INFERRED; the hand check is owed.
  Expect one new question for each permission after the change. If an old record
  blocks one, use `tccutil reset <service> dev.vatsalsaglani.rafu.lightning`.
- This does not change the question for Claude Code's sign-in item; that has
  another cause and fix, see
  [`claude-keychain-usage-credential.md`](claude-keychain-usage-credential.md).
- The script prints which identity signs. macOS can ask for the private key the
  first time ("codesign wants to sign using key"): choose Always Allow. Each
  `codesign` call with a detected identity has a limit of 60 s (`alarm` of
  `/usr/bin/perl`, because macOS has no `timeout`), so a question that nobody
  answers in an agent shell ends in the ad-hoc fallback and not in a hang.
- A detected identity uses `--timestamp=none`: a secure timestamp needs Apple's
  server, and Rafu Lightning is never notarized.
- The Hardened Runtime is on, as in the release, so a debugger or Instruments
  cannot attach. The `--debug` mode turns it off for a detected identity. For
  another mode use `RAFU_HARDENED_RUNTIME=0`. `get-task-allow` is not used.
- A function that runs as an `if` condition has no `set -e` in it. So each
  signing call in `sign_bundle` and `sign_sparkle` has its own `|| return 1`;
  without it a failed nested signature would pass silently.

**Widget gallery check** (ADR 0039; gallery visibility with ad-hoc signing is
unconfirmed):

1. `security find-identity -v -p codesigning`.
2. `RAFU_SIGN_IDENTITY="Apple Development: Name (TEAMID)" ./script/build_and_run.sh --verify`.
   Repeat the variable on every call: `--verify` rebuilds and re-signs.
3. Verify with `codesign` and `vtool`.
4. If the gallery ignores `dist`, copy the app to `/Applications` and launch it
   once. Then `pluginkit -mv | grep rafu`.
5. Edit Widgets, search "Rafu Lightning". If it is not listed, `killall chronod`.
6. For sample data: `defaults write dev.vatsalsaglani.rafu.lightning
   RafuWidgetSampleSnapshot -bool YES`.

Plain `swift build` / `swift test` outside the script still stamp 15.0; only the
staged bundle is checked.

### Stop the Now Playing helper with the app (2026-10-19)

The Lightning `mediaremote-adapter.pl` helper (started through
`/usr/bin/perl`) was left running with parent pid 1 after a worktree's
Lightning app was stopped by its pid. Stopping only the app pid does not stop
the helper. After stopping a worktree's Lightning app, also find and stop that
Lightning's `mediaremote-adapter.pl` process (match its full path under the
worktree's `dist/Rafu Lightning.app`, never a bare name that could match the
release app's helper). Cause of the orphaning was not investigated.

## Live Activity build switches (2026-12-15)

- **Applies to:** `script/build_and_run.sh`, `script/release_local.sh`, and any
  build that touches the Live Activity code.
- **Last verified environment:** macOS 27.3 (26C62), Mac17,13, Xcode 27.3 (27C47),
  2026-12-15. The Swift version was not recorded.
- **Selection by SDK.** With the macOS 27.3 SDK or later the script draws the PNG
  art and writes `Metadata.appintents` into the app and the extension. With an
  older SDK the feature is compiled out and the script says so. The SwiftPM
  default build system ignores `SDKROOT` and `--sdk`; select the Xcode with
  `xcode-select`.
- **`RAFU_REQUIRE_LIVE_ACTIVITY=1`** (used by `script/release_local.sh`). The script
  fails when the SDK is below 27.3, when the identity has no Team ID, when the
  metadata step did not run, or when ActivityKit is not a weak load in the app
  or the extension. Without it the script prints a note and goes on.
- **`RAFU_NO_LIVE_ACTIVITY`** is a compile flag, not a script variable:
  `swift build -Xswiftc -DRAFU_NO_LIVE_ACTIVITY` proves the feature-out side on a
  Mac that has the 27.3 SDK. CI builds without the feature on its older image.
- **Xcode 27.3 needs the Metal Toolchain component.** Without it SwiftTerm's
  `Shaders.metal` fails with the default build system. Fix:
  `xcodebuild -downloadComponent MetalToolchain` (see "Swift 6.4 and Metal
  toolchain checks" above).
- **Island buttons need a Team ID.** An ad-hoc Rafu Lightning shows the island
  without buttons. For a button check, set `RAFU_SIGN_IDENTITY` to a Developer ID
  identity (a Developer ID identity signs with the Hardened Runtime, see
  "Packaging and releases"). Buttons worked with Developer ID plus the Hardened
  Runtime.
- **A stale LaunchServices record hides the extension.** "Active" in Settings with
  an empty island can mean `chronod` logged "Ignoring restricted or unknown
  extension dev.vatsalsaglani.rafu.lightning.widgets", because LaunchServices
  still held a second Rafu Lightning copy with the same bundle id in a deleted
  worktree's `dist/` folder (seen 2026-12-15). `build_and_run.sh` now has a
  `register_app` step that runs before each launch: it unregisters
  (`lsregister -u`) the records of same-named app copies whose bundle no longer
  exists, then runs `lsregister -f -R` and `pluginkit -a` for the staged app and
  extension. It does not unregister a copy that still exists, so unregister a
  worktree's `dist` app with `lsregister -u "<app path>"` before you delete the
  worktree. If it already happened by hand: `lsregister -u "<stale app path>"`, then
  `lsregister -f -R "dist/Rafu Lightning.app"` and
  `pluginkit -a ".../RafuWidgets.appex"`. The first `getAllDescriptors` call can then
  time out once (chronod watchdog, `CHSErrorDomain` 1001, 10 s) on the cold first
  launch; a retry 3 s later succeeded. Diagnose with
  `log show --predicate 'process == "chronod" AND eventMessage CONTAINS[c] "lightning"'`
  and `lsregister -dump | grep "path:.*Rafu Lightning.app"`. Details:
  [`macos-live-activities.md`](macos-live-activities.md), item 14.

## The release bundle must verify (2026-11-21)

- **Applies to:** `script/build_and_run.sh` for both variants, the release
  workflow (`.github/workflows/release.yml`, `RAFU_APP_NAME=Rafu
  ./script/build_and_run.sh --package`), and `Bundle.rafuResources`
  (`Sources/RafuApp/Support/RafuResourceBundle.swift`).
- **Last verified environment:** Swift 6.4.2, macOS 27.2, Darwin 27.2.0,
  2026-11-21. The CI toolchain and the old SwiftPM layout were NOT run here;
  only the next CI run can confirm them.
- **What was wrong:** the installed release app, v0.1.24-beta, failed
  `codesign --verify --strict` with "code has no resources but signature
  indicates they must be present". Its resource bundles
  (`Rafu_RafuApp.bundle`, `SwiftTerm_SwiftTerm.bundle`) sat at the `.app` root.
  On the older SwiftPM of the CI runner, the bundles are flat and their
  generated accessor looks only at the `.app` root, and the script copied them
  there. `codesign` cannot seal content at the bundle root, and a trailing
  `|| true` hid the failure.
- **Rule:** the resource bundles go in `Contents/Resources` for every
  toolchain, the app is signed, and `codesign --verify --deep --strict` must
  pass or the script exits 1 (both variants; no `|| true`). The script also
  fails if any `*.bundle` sits at the `.app` root.
- **How the old accessor still works:** Rafu's code no longer calls
  `Bundle.module`. It calls `Bundle.rafuResources`, which checks
  `Contents/Resources`, then the `.app` root, then `Bundle.module` (the last
  only for `swift test` and `swift run`). The old accessor traps when it cannot
  find its bundle, so nothing may evaluate `Bundle.module` in a packaged app.
  SwiftTerm's `Bundle.module` is read only by its optional Metal renderer
  (`MetalTerminalRenderer.candidateBundles`). Rafu never turns that renderer
  on (`useMetalRenderer` defaults to `false`), so SwiftTerm's bundle is copied
  but unused. If Rafu ever enables the Metal renderer on an old toolchain,
  re-check this.
- **Why not a symlink or another option:** on a toy `.app` (2026-11-21),
  `codesign --force --sign -` failed with "unsealed contents present in the
  bundle root" for BOTH a real directory and a symlink to
  `Contents/Resources/X.bundle` at the root. Only the `Contents/Resources`
  layout signed and verified. Selecting a newer Xcode in the workflows needs a
  runner image that has one; that cannot be checked from a laptop.
- **Verify (local, non-launching):**
  `RAFU_APP_NAME="Rafu Lightning" ./script/build_and_run.sh --stage`, then
  `codesign --verify --deep --strict` on the staged bundle (the script does it).
  Never build or launch the release variant locally. After a release run:
  `codesign --verify --deep --strict --verbose=2 Rafu.app` on the app inside
  the mounted `.dmg` asset (there is no zip), and `ls Rafu.app` must show only
  `Contents`.
- **Related:** [`claude-keychain-usage-credential.md`](claude-keychain-usage-credential.md).

## CI SDK limit: at most 10 items in one `CommandsBuilder` block

Applies to `Sources/RafuApp/App/RafuAppCommands.swift` and every `Commands` body.
Verified 5 Dec 2026: CI (Xcode 26.6, macOS 26.5 SDK) fails with "extra argument in
call" when one `var body: some Commands` block has 11 items; the local toolchain
(Swift 6.4.2 on macOS 27.2) builds the same code. A local build that passes is
therefore not proof. Keep each block at 10 items or fewer; wrap related items in
`Group { … }` (each `Group` counts as one item).

## "unable to spawn process … MetalToolchain-…/metal": a stale build plan

Verified 7 Dec 2026 on macOS 27.2. macOS mounts the Metal toolchain under
`/var/run/com.apple.security.cryptexd/mnt/com.apple.MobileAsset.MetalToolchain-<version>.<random>/`,
and the random part can change (after a restart or an asset update). SwiftPM keeps the old
path in its cached build plans, so SwiftTerm's `Shaders.metal` step fails with
"unable to spawn process … (No such file or directory)". `touch Package.swift` does not fix
it. Check the current path with `xcrun --find metal`, then, with the build lock free,
delete only the generated plans: `rm -rf .build/out/Intermediates.noindex/XCBuildData`.
The next build makes new plans and keeps the compiled objects.
