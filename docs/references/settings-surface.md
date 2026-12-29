# Settings window: sidebar, rows, search and pictures

- **Applies to:** the Settings command, the Settings window frame, sidebar, search, pages, rows and preview
  pictures, and their tests (`Sources/RafuApp/Settings/`).
- **Last verified:** 2026-12-29, by a read of the source after the merge. Swift, Xcode and macOS versions are not
  recorded. The hand checks in the running app are pending.
- **Decision:** the record about the Settings window with a sidebar, search and pictures
  ([ADR 0077](../decisions/0077-settings-window-with-sidebar-search-and-pictures.md)).

## Rule or observed behavior

### Host and routing

- Settings opens only as the standard SwiftUI `Settings` scene (`RafuSettingsView`). `⌘,` and each "Settings…"
  entry point call `openSettings`.
- To open a page or a row, call `SettingsPaneRouter.shared.request(page, row:)` and then `openSettings`. With a row,
  the window opens its Advanced fold, scrolls to it and marks it for 1.4 seconds (an outline with less motion).
- The old editor-hosted Settings tab is unreachable code that still exists: `SettingsCanvas`,
  `WorkspaceSession.showSettings`/`settingsVisible` and the `.settings` route. `RafuSettingsSection`,
  `RafuSettingsRow` and `LanguageServerCatalogRow` are also still in the source. They are cleanup work.

### Frame

- Four groups, 11 pages (`SettingsPane`, `SettingsPaneGroup`). Width 900 pt, 640 pt at least
  (`SettingsPresentationLayout`). Below 900 pt the sidebar shows icons only.
- `Command-F` and `/` go to the search. A text field takes `/` as text.
- **Page lifetime is load-bearing.** A page is built on the first visit and then kept. A hidden page has
  `.opacity(0)`, `.disabled(true)` and `.accessibilityHidden(true)`. A plain `switch` runs each load again on each
  visit; an eager build runs all loads when Settings opens. Opacity alone leaves hidden controls focusable.
- A page stays alive, so `onAppear` runs one time. Use `.onSettingsPageShown`. A page that shows a macOS
  permission uses `.onSettingsPageActive`, which also reads again when Rafu becomes active, because the user comes
  back from System Settings with a new state.
- **The grey title band** goes away only with `FlatWindowChrome` and an own title row (`SettingsTitleRow`).
  Each change of `navigationTitle` makes SwiftUI set `titleVisibility` to visible again, after `updateNSView` ran.
  This brought the macOS title and the band back when the user opened another page (found 2026-12-29).
  `FlatWindowChrome` observes `titleVisibility` and hides the title and the band in the same run-loop turn, and
  Settings gives its title in the topology token, so that the timed passes run too. Test: `SettingsTitleBarTests`.
  `titlebarAppearsTransparent` alone leaves the band. `FlatWindowChrome` sets `isMovable` to false, so the title
  row has a `WindowDragHandle`; without it the user cannot move the window.
- **Old window width.** macOS keeps the window frame. `SettingsOldWindowWidth` widens a window that has exactly the
  old 780 pt width to 900 pt and keeps it on the screen. Without this, each user sees only icons after the update.
  The test is the width alone, so a window that a user sets to exactly 780 pt is widened again at the next open.
- **Sidebar.** It is a column of buttons, not a `List`, because a native list paints the system accent. The column
  is one Tab stop; arrows and letters move in it. The focus ring shows only after a key (Tab, arrow or letter), not
  when the window opens or after a click.

### Rows and search

- Each row has a `SettingsRowID` and one registry entry. `SettingsRow`, `SettingsSwitchRow`, `SettingsChoiceRow`
  and `SettingsLinkRow` take the title from it.
- A view of your own needs `.settingsAnchor(id)`, else the search cannot go to it. The anchor identity is on a
  background, not on the row: `Group(subviews:)` of a section takes the identity of its rows, and `scrollTo` then
  finds nothing.
- The search needs all words. It matches the title, old title, page, section, old place and key words. The current
  value of a row is not in the index. A row with `isBuilt: false` is left out.
- A row with a risk mark is never inside `SettingsAdvanced`.

### Pictures and preview

- A picture calls the real policy and has no copy of a rule. Hover never writes a value.
- **One `SettingsPreviewModel` for each picture.** With one shared model, both pictures of a page show "Preview".
  A section that no picture shows gets `.environment(nil as SettingsPreviewModel?)`.
- After a click, the model shows no preview until the pointer leaves the control. Else the picture shows the way
  back.
- **A picture keeps one height in all states** (`SettingsSteady`, hidden variants). Else the rows move below the
  pointer and the preview goes on and off.
- The selected segment is bold and changes the width of a segment control. A hidden copy with each selection keeps
  the width.
- `@RafuScaled(1)` rounds to a whole point. A drawing reads `\.rafuTypeScale` from the environment.

### Text and controls

- Each font is `.font(.rafu(size, weight:))`. `RafuTypeScaleSourceTests` refuses `.system(size:)`.
- `CustomizeMenu` cuts a name at 130 pt. `SettingsNameMenu` shows long names (microphone, model).
- A text column in a SwiftUI `Grid` can break a line although there is room. `layoutPriority` helps
  (`LanguageServerTable`).

### System access

- `UNUserNotificationCenter` stops a process with no app bundle. `SystemTerminalAttentionNotifier.access()` and
  `request()` check the bundle first.
- To know that a key exists, call `SecItemCopyMatching` with no result pointer
  (`KeychainAISecretStore.hasSecret`). This does not read the key.

### Usage page

- Exact usage numbers exist only with consent. A fixture must give consent (`UsageSettingsFixture`, `connected`).
- The rings in a terminal title bar draw the used share and ignore the "Remaining" choice.

## Why it matters

Each rule above comes from a fault or a limit that shows only in the running window or in a picture: repeated loads,
a grey band, a window that cannot move, icons only after an update, a preview that flickers, or a test process that
stops.

## Reproduction or evidence

Picture tests draw the window for comparison with the prototype. They are off in a normal run.

- `RAFU_SETTINGS_PICTURES`: the output folder. It turns the suites on.
- `RAFU_SETTINGS_SHOTS`: draws only the pictures whose name starts with this text.
- `RAFU_SETTINGS_SIZE`: `standard`, `large` or `larger`.
- `CFFIXED_USER_HOME`: an empty folder. It is necessary, so that no page reads a file or a default of the user.

Draw through `RafuSettingsView` to show the real title bar. A picture that draws `SettingsWindowFrame` alone does
not show it. Comparison pictures: `docs/plans/look-and-feel/comparisons/settings-*`.

## Verification

```bash
swift test --filter SettingsPresentationTests
CFFIXED_USER_HOME=<empty folder> RAFU_SETTINGS_PICTURES=<folder> swift test --filter SettingsPictures
```

Check the test count of a filtered run (see [`test-runner-nuances.md`](test-runner-nuances.md)).

## Related code, ADRs, and phases

- `Sources/RafuApp/Settings/RafuSettingsView.swift`, `SettingsPaneNavigation.swift`, `Frame/`, `Shared/`,
  `Registry/`, `Pages/`, `Pictures/`
- `Sources/RafuApp/Views/FlatWindowChrome.swift`
- `Tests/RafuAppTests/Settings/`, `Tests/RafuAppTests/SettingsPresentationTests.swift`
- [`flat-window-chrome-titlebar-merge.md`](flat-window-chrome-titlebar-merge.md),
  [`ui-design-language.md`](ui-design-language.md)
- [`../plans/look-and-feel/README.md`](../plans/look-and-feel/README.md)
