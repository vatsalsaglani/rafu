# What's New: one tour over more than one version

- **Applies to:** `Sources/RafuCore/AppUpdate/WhatsNew*.swift`, `Sources/RafuApp/WhatsNew/`,
  `Resources/WhatsNew/`, `check-whats-new` in `script/release_checks.py`, and each release that adds pages.
- **Last verified:** 2026-12-30, commit 388bbd6d (merged). Toolchain not stated.

## Rule or observed behavior

### When the window opens

- By itself: one time for each app process, 700 ms after the first workspace window restored, after an update that has
  pages in the range `floor < version <= current`.
- Not for a new install, a downgrade, a Rafu Lightning build, or a user who did not finish the introduction.
- The floor is `whatsNew.lastShownVersion`. If there is none, it is the version that the user updated from.
- A tour that did not show comes at the next launch only when an earlier tour is stored. With no stored value, nothing
  says which version the user came from.
- **Special rule:** 0.1.40-beta had no pages and showed no window. With no stored tour, an update from 0.1.39-beta or
  0.1.40-beta takes 0.1.38-beta as the floor, so the user gets the pages of 0.1.39-beta too.
- The version is stored when the window **appears**, not when it closes, so it does not come again after a crash. The
  stored value never goes down, and a development build stores nothing.
- Help ▸ What's New in Rafu: the tour of the last update again (`whatsNew.lastTourFloor`), else the newest version
  that is not newer than the app, else (a development build) the newest one.

### Which pages it shows

- The newest version comes first. In a version, **the order in the file is the order of importance**.
- At most 12 pages in all. The newest version gives at most 8. Each older version gives at most its first 4.
- **A page id that a newer version uses again replaces the older page.** It is removed before the limit counts. Use an
  old id only when the new page replaces the old one.
- A version whose file is not valid gives no page. A button with an unknown action is left out.

### Release gate

- The release version needs a folder `Resources/WhatsNew/<version>/`, or a line with a reason in
  `Resources/WhatsNew/no-pages.json`, not both. The check asks this for the version that is released only; it does not
  look for earlier versions with neither.
- No folder can be newer than that version, and two folders cannot be the same version.
- The same id in two folders is a note, not an error.

### How to add a version

1. Add `Resources/WhatsNew/<version>/whats-new.json` (most important page first, at most 8), or a line in
   `no-pages.json`. Each page needs `id`, `symbol`, `name`, `title`, `text`, `picture`, and `stills` or a known
   `scene`; at most one main button.
2. For stills, add `indigo/` and `khadi/` with a JPEG for each name.
3. A new action or scene also goes into `release_checks.py` (a test compares the names).

### Pictures

- `RAFU_WHATS_NEW_STILLS=<Resources/WhatsNew/version>` with the suite `WhatsNewPictures` writes the stills from the
  app's own views with sample data.
- **The first time, do not run the still writer together with the content test** ("Each version in the app is
  complete"): the test reads the files that the writer is making.
- The writer selects the set of stills by the folder name (`0.1.42-beta` and `0.1.41-beta` have their own sets; each
  other name writes the set of 0.1.39-beta). A new version with stills needs its own branch in `writeStills`. The writer
  does not create `indigo/` and `khadi/`.
- Ten stills in two themes are larger than the limit at the normal JPEG quality (0.62: 2,163,041 bytes). With 0.42 they
  are about 1,420,000 bytes, and the text is still sharp (0.1.42-beta).
- A selection is grey in a window that is not active. `Stage.mount(_:looksActive:)` uses `ScriptedWindow`, which is far
  off the screen.
- **`cacheDisplay` leaves a web view empty.** Take the page with `WKWebView.takeSnapshot` and draw it over the view
  picture at the web view's place (`WhatsNewChatStills.link`). See also
  [`offscreen-view-pictures.md`](offscreen-view-pictures.md).
- Limits: all pictures of one version together at most 1,500,000 bytes; `whats-new.json` at most 64 KiB.
- `RAFU_WHATS_NEW_TOUR=<folder>` draws the combined tour, also in the smallest window and with the largest text.

## Why it matters

An update can jump over more than one version. A page that is in the wrong place in the file, or an id that is used
again by mistake, hides a page from those users with no error.

## Reproduction or evidence

9,054 tests passed in both modes (parallel and `--no-parallel`) on 388bbd6d.

## Verification

```bash
./script/test.sh --filter WhatsNew
python3 -I script/release_checks.py check-whats-new --folder Resources/WhatsNew --version <version>
```

## Related code, ADRs, and phases

- `WhatsNewTour.swift`, `WhatsNewPolicy.swift`, `WhatsNewContent.swift` (RafuCore); `WhatsNewStore.swift`,
  `WhatsNewAssets.swift` (RafuApp); `Tests/RafuAppTests/WhatsNew/`.
- [`app-self-update-and-release-pipeline.md`](app-self-update-and-release-pipeline.md): the release workflow and the
  local release script run the check.
