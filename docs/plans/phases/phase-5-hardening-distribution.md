# Phase 5 — Hardening and distribution

- **Status:** Partially pulled forward (2026-12-05: Developer ID signing, Hardened Runtime, notarization, and Sparkle self-updates are built on `main`, gated on GitHub secrets; remaining hardening, performance, and clean-machine release verification stay planned)
- **Depends on:** Phase 4 feature set; continuous earlier-phase tests remain required
- **Canonical scope:** v0.4 §13, §14, §15 Phase 5, and §18

## Pulled-forward distribution status (2026-12-05)

Signing, notarization, and direct self-updates were pulled forward from this phase (see the decision record about app updates with Sparkle and signed releases, [`0058`](../../decisions/0058-app-updates-with-sparkle-and-signed-releases.md), and [`app-self-update-and-release-pipeline.md`](../../references/app-self-update-and-release-pipeline.md)).

- **Done on `main`:**
  - Sparkle 2.10.1 dependency (`Package.swift`), `AppUpdateStore` / `AppUpdatePolicy` guards (disabled in Rafu Lightning, `-dev`, and unconfigured builds), `"Check for Updates…"` menu item, `Settings ▸ General` Updates section, and `beta` channel routing for pre-releases.
  - One-time `"Move to Applications"` (`~/Applications`) prompt with App Translocation resolution, post-move quarantine removal on explicit user click, and `AppRelauncher`.
  - Inside-out signing in `script/build_and_run.sh` (helpers, CLI, widget extension, Sparkle XPC services with preserved entitlements, `Sparkle.framework`, `MediaRemoteAdapter.framework`, app bundle) with Hardened Runtime (`--options runtime` + `--timestamp`) for Developer ID identities and minimal entitlements in `script/Rafu.entitlements` (`device.audio-input`, `automation.apple-events`).
  - Secret-gated Developer ID import, `notarytool submit --wait`, `stapler staple`, `spctl -a -vv -t exec`, and EdDSA-signed `appcast.xml` publication (`script/update_appcast.py` with anti-downgrade order checks and CI tests) in `.github/workflows/release.yml`.
- **Waits on the Apple Developer Program membership and GitHub secrets:**
  - Apple Developer Program approval and agreement acceptance.
  - Exporting the `Developer ID Application` `.p12` certificate and adding `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `MACOS_KEYCHAIN_PASSWORD`, and `APPLE_TEAM_ID`.
  - Creating the App Store Connect notarization API key and adding `NOTARY_KEY_P8_BASE64`, `NOTARY_KEY_ID`, and `NOTARY_ISSUER_ID`.
  - Generating the Sparkle EdDSA keypair (`generate_keys`) and adding `SPARKLE_ED_PRIVATE_KEY` (secret) and `SPARKLE_PUBLIC_ED_KEY` (repository variable).
  - Running the first signed and notarized test release to verify `spctl`, MediaRemote Now Playing under Hardened Runtime, the WidgetKit App Group, Keychain access, and one live Sparkle update from the previous beta.

## Update polish status (2026-12-07)

Built on `main` (commit `a7d41dd0`, merge `b5fb5d63`); amendment of the decision record about app updates (ADR 0058).
Toolchain: Swift 6.4.2, macOS 27.2.x, Sparkle 2.10.1. Both test modes on `main` passed (RafuCore 1437 and RafuApp 5243
tests, parallel and `--no-parallel`); script tests 35 OK; `changelog.py --check` valid.

- **Done:** "Update available" status bar item and Settings row (pending version in `appUpdate.pendingVersion`; Sparkle's
  own alert unchanged); release notes from `CHANGELOG.md` (the release fails early when the version has no section;
  inline Markdown in the appcast item plus `sparkle:fullReleaseNotesLink`; no `sparkle:releaseNotesLink`); re-point of a
  stale `~/.local/bin/rafu` link and of Rafu's own Antigravity tool entry at launch and after "Move and Restart".
  Live check: a dangling `rafu-lightning` link was re-pointed; an `agy` entry that named an existing other copy was left.
- **Not verified:** the look of the status bar item, VoiceOver, and Markdown in Sparkle's window with a real feed. The
  first possible test is the update from `0.1.31-beta` to `0.1.32-beta`.
- **Before each release:** rename `## [Unreleased]` in `CHANGELOG.md` to `## [x.y.z] - YYYY-MM-DD`.
- **Added to the first-signed-release checklist:** check the appcast item format after the release (see the note
  [`app-self-update-and-release-pipeline.md`](../../references/app-self-update-and-release-pipeline.md)).

## Goal

Make Rafu reliable, secure, accessible, measurable, signed, and notarized enough for daily use and external direct distribution.

## Scoped deliverables

- Recovery: local/remote crash restoration, incompatible agent rollback, corrupt/noexec upload recovery, watch overflow, disk-full/permission flows, network/sleep/wake, stale SSH/IPC sockets, moved app/CLI.
- Security: documented threat model, CLI/protocol fuzz and negative tests, path traversal/symlink tests, askpass/host-key review, secret scanner fixtures, dependency/build/release-signing process.
- Accessibility/design: VoiceOver, Full Keyboard Access, Reduce Motion/Transparency, Increase Contrast, light/dark/accent behavior, localization readiness, toolbar/compact-window checks.
- Performance: Release regression suite and stored baselines for all §14 fixtures and budgets.
- Distribution: Developer ID signing, hardened runtime/required entitlements, nested launcher/askpass signatures, notarization, signed agent manifest/checksums, privacy policy, reproducible GitHub release artifacts. Direct updater remains deferred until reliability is established.

## Explicit non-goals

- New editor/Git/AI features, general extension host, App Store-specific redesign, or direct updater before core release reliability.
- Cosmetic custom glass work that conflicts with standard controls or measured accessibility/performance.

## Owned paths

- Reliability owner: restoration, watcher, network/process recovery paths and integration tests across existing domains.
- Security owner: `Rafu/Security`, protocol/CLI fuzz fixtures, threat model, agent manifest verification.
- Accessibility/performance owner: `Rafu/DesignSystem`, UI audit fixes, performance fixtures/traces.
- Distribution owner: project signing settings, entitlements, release scripts/manifests, packaging/privacy/release docs.
- Integration owner controls version numbers, bundle metadata, shared build settings, and release candidate assembly.

## Locked decisions

- Developer ID notarized direct download first.
- Preserve user work over automatic recovery convenience.
- Standard system UI and accessibility behavior before custom visual treatment.
- Agent releases carry checksums/build identity; nested helpers are signed.
- Privacy documentation explains SSH agent and AI data flow.

## Open blockers to resolve

- Final bundle identifier, supported macOS deployment range, signing identities, notarization credentials, and release ownership.
- Whether release builds keep always-on theme hot reload.
- Dirty remote-buffer restoration disclosure/storage protection.
- GitHub release artifact format, checksum/signature publication, and update policy.
- Any budget miss from earlier phases; misses require a measured remediation decision, not relabeling.

## Required project references

- [`../../references/project-structure.md`](../../references/project-structure.md)
- [`../../references/build-and-run.md`](../../references/build-and-run.md)
- [`../../references/concurrency.md`](../../references/concurrency.md)
- [`../../references/swiftui-appkit-boundary.md`](../../references/swiftui-appkit-boundary.md)

## Required skills and capabilities

- `.agents/skills/swift-concurrency-pro` for recovery races, cancellation, sleep/wake, and stress review.
- `.agents/skills/swiftui-expert-skill` and `.agents/skills/swiftui-pro` for accessibility, invalidation, and Instruments-driven review.
- `.agents/skills/apple-design` for restraint, feedback, typography, and reduced-motion/transparency behavior.
- `.agents/skills/improve-animations` only as a read-only audit producing bounded plans; it does not implement fixes.
- `build-macos-apps:build-run-debug`, `build-macos-apps:telemetry`, and `build-macos-apps:window-management` for release-candidate behavior; use `build-macos-apps:test-triage` only after a failure.
- `build-macos-apps:signing-entitlements` and `build-macos-apps:packaging-notarization` for exported artifact validation.

## Worktree decomposition and integration order

1. Integration owner freezes the release candidate and publishes exact build/version inputs.
2. Reliability, security, and accessibility/performance worktrees audit in parallel; distribution worktree prepares scripts against unchanged artifacts.
3. Integrate correctness/security fixes first, then accessibility/performance fixes.
4. Rebuild a clean Release candidate; sign nested code and app in the required order.
5. Archive, notarize, staple/validate, assemble checksums/manifests, then run clean-machine smoke tests.
6. Publish only after all evidence and privacy/release docs match the artifact.

## Verification and measurements

- Full §18 test matrix plus disk-full, permission, sleep/wake, network transition, stale sockets, corrupt upload, app move, and crash restoration.
- Fuzz/negative frame and IPC sizes, protocol versions, traversal/symlink boundaries, malformed Git/provider data, and secret scanner fixtures.
- VoiceOver, keyboard-only, contrast, reduced motion/transparency, light/dark, compact windows, multiple displays, and localization expansion.
- Release Instruments fixtures: 50,000 files, 100 tabs, large JSON/diff, IME, rapid external writes, high-latency SSH, disconnect every operation, watch overflow.
- Validate roughly `<150 MB` idle local target, `20–40 MB` remote client increment, `<25 MB` remote agent, one-frame typing p95, zero persistent Git processes, and no preloading.
- Inspect exported app/helpers with `codesign`, `spctl`, entitlements/plists; validate notarization and agent manifest/checksums on a clean machine.

## Exit criteria

- Recovery paths preserve user work and all supported remote targets receive a verified compatible agent.
- Threat model and negative tests cover every documented trust boundary.
- Performance and accessibility gates pass or have an explicitly approved evidence-backed exception.
- Notarized build and signed helpers install/run cleanly; CLI install remains reversible across app movement/update.
- GitHub release artifacts, checksums, privacy notes, and reproducible commands match the tested candidate.

## Documentation handoff

Record the release commit/version, build/archive/notary commands, identities/entitlements without secrets, checksums, supported platforms, test and trace artifacts, threat-model changes, accessibility results, known limitations, rollback procedure, and publication checklist.
