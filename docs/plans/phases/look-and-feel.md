# Look and feel: one fan-out for all prototypes

Status: approved by the user on 2026-12-26; the spikes run first. Source: `docs/plans/look-and-feel/` (six HTML prototypes and `screenshots/`).
Rule from the user: no first or later release. All variants of all six prototypes are in scope. Order comes only from dependencies and risk. Spikes come first.

## Facts checked in the code (2026-12-26)

- **Fixed font sizes:** 637 `.font(.system(size:))` calls in 135 files, with 35 different sizes; 11, 12, 13 and 10 pt make 456 of them. Most are in `Canvas/` (45 files), `Views/` (26), `EnsembleChat/` (22) and `Meetings/` (16). There is no shared type scale. 85 fixed frame heights can clip larger text.
- **Code and terminal size:** both read `theme.editorFontSize` (`WorkspaceTerminalController.swift`, near line 1722). A separate terminal size needs a new value.
- **Themes:** 10 in `RafuThemeCatalog` (`Support/RafuTheme.swift`): Indigo, Khadi, Moss, Slate, Chalk, Dracula, Notion light and dark, GitHub light and dark.
- **Appearance settings:** `ThemeSettingsSection`, `AIThemeGeneratorSection` and `WindowSurfaceSettingsSection` in `Sources/RafuApp/Settings/`. The Settings window is 780 pt wide (`SettingsPresentationLayout`). `WindowSurfacePreference` is a pure resolver that already gives Solid for Reduce Transparency and Increase Contrast.
- **Motion:** `Support/RafuMotionGate.swift` stops loops when no one can see the screen. There is no Full / Calm / Off level. 108 animation calls; 51 read Reduce Motion.
- **Sidebar:** `WorkspaceActivityRail` (38 pt wide) is in `Views/WorkspaceNavigatorView.swift`. The window minimum is 774 x 480 and the editor minimum is 472 (`WorkspaceWindowView.swift`). The left or right edge exists (`workbench.sidebarEdge`).
- **Cards:** `CanvasCardShell` is one struct of about 900 lines in `Canvas/Views/CanvasCardViews.swift`. The board scales its content with one `scaleEffect` (`WorkspaceCanvasView.swift`, line 1087). The far-zoom faces exist (`CanvasCompactFaceMetrics`).
- **Notes:** `CanvasNoteBuffer` uses a TextKit 2 `NSTextView`. The read view uses MarkdownUI. The limit is `maximumNoteBytes = 64 * 1_024` (`CanvasAgentTools.swift`). Note images show only for workspace files. An image from outside is copied to `.rafu/ensemble-assets` with consent.
- **Effort:** `ModelPickerEffortSlider` is in `Support/RafuModelPickerPopover.swift` (894 lines).
- **Not in the app today:** a message field on the board (`ChatComposer` is used only in the chat screen), and a mascot outside the notch.
- **Icon buttons:** `RafuIconButtonStyle` exists (`Support/RafuControlStyles.swift`).
- **Disk:** 756 GB free. 37 worktrees are registered; 2 have a build folder (about 5 GB each). Disk does not limit the fan-out. The limit of 4 lanes stays, for processor load and for merges.

## Spikes (first; throwaway branches; each ends with a reference note)

| Spike | Question | How to measure | Pass limit | Fallback | Size |
|---|---|---|---|---|---|
| Glass layers and bent outline on live terminals | Do tint layers and a bowed mask over a SwiftTerm view cost typing speed, selection or clicks? | Release build, 12 terminals, 3 that print. Signposts for key-to-glyph time. Hand test of selection, links and scroll at 50, 100 and 200 % zoom. | Typing p95 within 1 ms of today. Selection and hit tests the same. No picture of the terminal. | Bent screen bends only the outline of an out-of-focus card. A focused card is always flat. | M |
| Real frost with 12 terminals | What do 12 blur regions cost while the board pans, zooms and prints? | Same board. Instruments: WindowServer and Rafu CPU, frame time, memory. Solid and Frosted window. | Pan and zoom: p95 frame at most one display frame, WindowServer at most 10 points above today, memory at most +30 MB, 0 CPU at rest. | Frost at rest only: Glass slab while the board moves, frost when it stops. A card over a card is solid. | L |
| Interface type scale | Can a script change the 637 calls to one token? What clips at Large (15) and Larger (17)? | Script on a branch. Count the calls it changes. Screenshots of 12 main screens at 3 sizes. List of clipped text and of fixed heights. | At least 90 % changed by the script. 0 pixel change at Standard. The clip list has a known size. | The token lands everywhere. Large and Larger show in Customize only when all areas pass the clip check. | M |
| Live Markdown in TextKit 2 | Can one text view hide markers away from the caret and draw images, tables and rules, with the string unchanged? | Prototype on `CanvasNoteBuffer`. Test undo, Japanese and Chinese input, dead keys, VoiceOver, and a 64 KiB note. | The saved string is byte-identical. One undo step for each edit. Marked text is correct. Typing p95 at most one frame. | Styled Markdown is the editor (markers stay, dim; image below its link line). Live drawing shows in Customize when it passes. | L |
| Image storage for notes | Where does a pasted image live, and can each of the four agent programs read it? | Test `.rafu/ensemble-assets` and a private app folder. Real sessions of Claude Code, Codex, Antigravity and Grok Build read one image from a note. | Each program reads the image with no new permission step. The note holds only a short path. Clean-up of unused images works. | The workspace folder with the consent that exists today. | S |
| One live preview from real views | Can the preview host the real rail, sidebar, card shell, chat rows and note with sample data? | Build it with the fixture pattern of `EnsembleChat/Fixtures/`. Measure memory and first draw. | No process, no file read. At most +40 MB while Settings is open, released at close. First draw at most 200 ms. A changed view breaks the build, not the preview. | Real views for all chrome. Sample text stands in for the live terminal and editor only. | M |

**At the same time:** type scale, live Markdown, preview and glass layers (4). Then real frost (it uses the glass test board) and image storage (2). Take the frost and glass measurements one at a time on a quiet Mac; a second build makes the numbers wrong.

**What waits for which spike.** The shared contracts need only the type scale and the live preview spikes. The other four
spikes can continue while the contracts land; each must end before the lane that uses it starts.

### Result: interface type scale (2026-12-26, passed)

Branch `worktree-agent-ad064330a3db36d5d`, commit `b5391a13` (throwaway; the script and its picture check are reused).

- **Script:** it changes 574 of 574 fixed sizes and 388 of 388 text styles in the windows. 7 calls need a hand edit. Notch, widgets, menu bar and voice orb stay out of scope.
- **Standard size looks the same:** 21 of 22 pictures have no changed pixel. The model picker differs by 128 pixels, and two runs of the old code differ there by 124. Agents and History were not drawn, because they read real data.
- **Form:** `.font(.rafu(11, weight: .medium))` reads a scale from the environment. The scale is set at each window root (about 10 roots). The default is 1, so a missed root keeps the size of today. The board resets the scale to 1 in `CanvasCardPlacement`; a popover from a card must set the window scale again.
- **Pitfall:** text in the label of a `.borderlessButton` menu loses font, weight and colour with the new form, and the compiler says nothing. 6 labels have this. Check each new menu label by picture.
- **`.body` and `@ScaledMetric` do not grow** with Dynamic Type on macOS 27.3, so text styles need the same scale. Text in a `List` with no `.font` does not grow and needs `.rafu(.body)`.
- **Clipping:** 3 fixed heights are too small at Large, 5 more at Larger, 16 have less than 4 pt to spare. 52 fixed widths hold text. About 140 more frames need a check by eye. The diff view finds the word under the pointer with a fixed 12 pt width, so it must use the scale.
- **Density:** today equals Compact, because rows of 22 pt hold 16 pt icons. The sweep adds **Comfortable**. Proposed rows (not drawn yet): file tree 26 to 30, Source Control 24 to 28, History and terminal pane 22 to 26, two-line row 40 to 46, command palette 38 to 44, panel header 24 to 28, tab 28 to 32, settings row 36 to 42. A row is never lower than the scaled line height plus 4.
- **Built (2026-12-26):** `Support/RafuTypeScale.swift` and the density in `Support/RafuMetrics.swift`. 961 calls changed, 10 roots. At Standard, 33 of 34 pictures have no changed pixel; the model picker also differs between two runs of the old code. A source test fails on a new fixed font in a window and on a borderless menu label with no scale.
- **For the next lanes:** write `.font(.rafu(11))`; in a borderless menu label `.font(.rafu(11), scale: typeScale)`; put `.rafuTypeScope()` on each new window, hosting view, and popover or sheet from a card; read a row height with `@RafuRowHeight(.fileTree)`. The settings store changes only the two values in `RafuInterfaceScale`.
- **Does not grow yet:** Markdown text in chat replies, the chat message field, the search match highlight, the word under the pointer in the diff view. The tab height stops at 34 pt, and the panel title line uses the Compact tab height.
- **Not tested:** macOS 15, and the serial test mode.

### Result: live Markdown notes (2026-12-26, passed in simulated tests)

Branch `worktree-agent-ae01aed64edc12c2f`, commit `bdc08f9d` (throwaway; about 880 lines, a good base for the real code).

- **Limits:** the saved text stays the same byte for byte; one undo step for each edit; Japanese, Chinese and dead keys are correct in simulated input. Typing p95 in a Debug build is 6.3 to 6.9 ms (the editor of today: 5.6 to 6.1 ms) for a note of 64 KiB. There is no Release number yet.
- **Method:** the text storage holds only the Markdown source. `NSTextContentStorageDelegate` gives a display paragraph of the SAME length, with markers in a font of 0.01 pt. A display paragraph of another length puts the caret in a wrong place. Rules, images, tables and callouts are drawn by a custom `NSTextLayoutFragment`. To draw a paragraph again: `storage.edited(.editedAttributes, range:, changeInLength: 0)`. No private API.
- **Limits of the method:** a table shows its source while the caret is in it, and its cells do not wrap. An image line, a rule or a table changes height when the caret enters. Tables over 200 rows and lines over 4,096 characters show plain source.
- **Risk to check before it ships:** an accessibility client that edits by range could write a word joiner into the note.
- **Hand tests before it can be on by default:** real Japanese, Chinese and dead-key input at 50, 100 and 200 % board zoom; VoiceOver; drag selection over hidden markers; find bar; Release typing speed at 120 Hz.
- **Decision:** build it as planned (size L). `notes.liveMarkdown` stays off by default, and today's styled Markdown stays as the fallback on the same text view.
- **Tooling:** a Release test build needs `-Xswiftc -enable-testing -Xswiftc -DDEBUG`, because chat tests use `ChatFixtures`, which is in Debug builds only.

### Result: one live preview from real views (2026-12-26, passed)

Branch `worktree-agent-a1ef4c26427d01f53`, commit `2332b280` (throwaway; the seams and the sandbox test are a base for the real code).

- **Limits:** first draw 54 ms with a Rafu window open (170 to 196 ms in an almost empty process); +7 to +10 MB while open; session, board, sample and view are released at close. Release build, measured while other builds ran.
- **Real views as they are:** activity rail, file tree, note card, connection lines, Ensemble bar, chat rows, composer.
- **Real views with a small seam:** board store (`usesDisk: false`; without it the bar makes a folder and a lock file), card shell (values from the environment in place of a terminal controller), model picker (`takesFocus: false`), title row (`workspaces: nil`), dot grid (its own view).
- **Stand-ins:** live terminal, live editor, status bar. They share fonts and colours with the real views.
- **Host:** a separate `NSHostingView` that takes no click and no focus and is hidden from VoiceOver. One camera (scale and offset) draws the window, moves to a part and places the mark. Make the preview after the page shows.
- **Rules for each lane:** read a new option from the environment, never from a global store, so that the preview can show it; add `.previewPart(...)` to the view; add one line to the values test. A file read or a process in a hosted view makes the sandbox test fail.
- **Open:** the code size is fixed inside the theme and needs an environment value; usage rings read `@AppStorage`; Reduce Motion and Increase Contrast cannot be set in an environment, so the resolver passes them as values; the editor tab strip must be extracted before it can show.
- **Order:** the seams land first, then the preview host, then the page.

### Interim result: glass, bent and frost test board (2026-12-26, speed not measured yet)

Branch `worktree-agent-a0a81be547bc05710`, commit `3d3423a6` (throwaway). Picture: `docs/plans/look-and-feel/comparisons/glass-test-indigo.png`.

- **A mask over the terminal does not break clicks or selection:** hit test, focus, drag selection and double click pass in each style at 50, 100 and 200 % (events given to the view directly, off-screen window).
- **Pitfall for Real frost:** a focus change must not set the terminal font again, because that clears the selection of the same drag. Change only the alpha of the background.
- **To correct in the real cards:** inverse text on frost has low contrast; the glass highlight makes the top text paler in Khadi; Bent cuts the header corners.
- **Layers for each card:** slab 4 and no mask; bent 12 and 16 masks; frost 2 blur layers.
- **Next:** dry run, then the full measurement (about 14 minutes) on a quiet Mac with Rafu Lightning closed.

**Update, same day.** The test board runs completely (commit `f00a7866` on the same branch; 12 of 12 trial runs, 12 live terminals). A locked screen gives no valid number. The trial gives a hint only: Bent was always the slowest and used about 260 to 290 MB more than Flat; Glass slab and Real frost about 90 to 110 MB more. So the real cards must avoid a bitmap for each card, and the final measurement looks at memory first. The full measurement takes about 10 minutes (`script/spike/bench_glass.sh`); its files must move to a new branch from main, connected to the real card settings.

### Result: glass, bent and frost speed (2026-12-27, typing and memory passed; frame limit failed)

Reports: [run 1](../look-and-feel/measurements/glass-2026-12-27-run1.txt) and
[run 2](../look-and-feel/measurements/glass-2026-12-27-run2.txt). Release build, commit `7db86a8f`, 12 live
terminals, M5 Pro, macOS 27.3, 120 Hz, AC power. Some rows of each run did not end.

- **Equal within the noise:** Flat, Glass slab, Bent screen, Real frost and frost at rest, for typing (p95 38 to
  39 ms, key to screen), memory (269 to 275 MB), processor use at rest (0.1 %) and WindowServer. All stay in
  the product. The memory range is from the Solid window. With the Frosted window the first Flat run did not
  end, so the report computes no difference there (memory 263 to 275 MB).
- **Frame limit failed for all styles, also Flat:** the limit is 8.3 ms. Pan p95 is 25 ms, zoom p95 is 33 to
  42 ms.
- **Frost decision:** Real frost stays "at rest" until a new measurement, because a slow frame can hide a
  difference.
- **Rows of the spike table:** "Glass layers and bent outline on live terminals" and "Real frost with 12
  terminals" have these numbers. Their frame limit is not met.

### Result: a pan or a zoom is not an edit of the board (2026-12-28, speed not measured)

Merge `89829f93`. A pan or zoom step was an edit of the board, and now it is not. The rules are in
[`canvas-drag-observation.md`](../../references/canvas-drag-observation.md).

- **Verification on `main` at `89829f93`:** the parallel and the `--no-parallel` runs pass, 1,783 and 6,385 tests.
- **Open, measurement:** the frame time of pan and zoom after the change. It needs wall power, an unlocked
  screen and about 10 minutes.
- **Open, zoom:** each visible card runs once for each step, and the edges are routed again. The next ideas are
  a stepped scale and culling with a margin.

### Order change: the speed measurement comes last (user direction, 2026-12-26)

"Keep running, finish all rounds and then we check on speed." The Mac stays locked, and a locked screen draws no frames, so
no valid number is possible now.

- All rounds continue without the numbers. The measurement runs at the end on the real cards: glass slab, bent screen and real frost, typing, pan, zoom and rest.
- Until then the design stays on the safe side: no picture of the terminal, no animation at rest, no blur except Real frost. Real frost is built with both forms (always, and at rest only); the default form is "at rest only" until the numbers permit the other one.
- If a style fails its limit, it gets its fallback from the spike table before the release.
- Hand checks that need an unlocked screen (pointer, keyboard, VoiceOver, input methods, two windows) go to one list for the user at the end.

### Release task: the shipped app was a Debug build (done, merge `d93a35bb`)

Found 2026-12-26: `script/build_and_run.sh` built the main app in Debug also for `--package`, so each shipped
version had no compiler optimisation (only the Meetings helper was a Release build). `--package` now builds
Release, the script checks that the Debug-only code is out, and the tests ran once in Release. The rule, the
sizes and the test results are in [`build-and-run.md`](../../references/build-and-run.md), "Build configuration:
Debug or Release". Open: `release.yml` does not keep the dSYMs; the binaries are not stripped.

## Shared contracts (before the fan-out; coordinator with one Opus implementor, on `main`, no lane open)

| Contract | Files (new unless marked) | Content |
|---|---|---|
| Settings model | `Sources/RafuApp/Appearance/AppearanceSettings.swift`, `AppearanceLook.swift`, `AppearanceResolver.swift` | One `@Observable` store on `UserDefaults`; keys below; the three looks as value sets; a pure resolver (stored value + macOS settings give the value in effect and a reason text); a list that says which options are built. |
| Type scale and density | `Support/RafuTypeScale.swift`, `Support/RafuMetrics.swift` (exists) | `Font.rafu(_:)` with an environment scale (1.0, 1.15, 1.31). Density tokens for row height and insets. **One mechanical commit** changes the 637 calls. It touches 135 files, thus it must land before any lane starts. |
| Motion level | `Support/RafuMotionLevel.swift`, `Support/RafuMotionGate.swift` (exists) | Full / Calm / Off. Reduce Motion gives Calm at most. One helper for "animate once" and "never loop". |
| Icon button | `Support/RafuControlStyles.swift` (exists) | `RafuIconButtonStyle` with a required VoiceOver name and tooltip. Rule: a word stays where a button commits, asks the user to act, or is a safety notice. |
| Customize shell | `Settings/Customize/` , `Settings/RafuSettingsView.swift` (exists) | The page with looks, changed marks, Undo, Reset and an empty preview host. A row shows only when its option is in the built list. |

Keys (prefix `appearance.`) and defaults. A missing key means today's behaviour, so an update changes nothing.

| Key | Values | Default |
|---|---|---|
| `look` | quiet, rafu, playful, custom | custom on update; rafu on a new install |
| `interfaceTextSize` | standard 13, large 15, larger 17 | standard |
| `codeFontSize`, `terminalFontSize` | points; terminal can follow code | theme value; follow |
| `readingTextSize` (chat and notes) | small 13, standard 14, large 17 | standard |
| `density` | compact, comfortable | compact (equals the spacing of today; checked by the type scale spike) |
| `motion` | full, calm, off | full |
| `sidebar.style`, `.pinned`, `.mark`, `.chatAgents` | float, grow, dock; bool; solid, tinted; ownRail, topRow | dock; true; solid; ownRail |
| `board.cards`, `.focus`, `.unfocusedTerminals` | quiet, stateEdge; glow, spotlight, plain; flat, glassSlab, bentScreen, realFrost | quiet; plain; flat |
| `board.messageField`, `.mascot`, `.emptyState` | bool; bool; pocket, thread | false; false; pocket |
| `effort.control`, `funMode`, `effort.funControl` | slider, rail, ladder; bool; gearLever, dial, stitches | slider; false; gearLever |
| `notes.liveMarkdown`, `.formatBar`, `.covers` | bool | false; true; true |

The mascot value is kept when the field is hidden. The resolver gives "no mascot" while `board.messageField` is false, and the earlier choice comes back with the field. It is separate from the notch mascot switch. The side (left or right) stays in `workbench.sidebarEdge`; theme and window stay in their keys.

Looks: **Quiet** = dock, quiet cards, plain focus, flat, calm motion. **Rafu** = float, state edge, glow, glass slab, field and mascot on, full motion, ladder. **Playful** = Rafu with spotlight and Fun mode (gear lever). A look never changes theme, text sizes or density.

Icons in place of button text are not an option. The user asked for them everywhere, so they change for all users. This is
the one visible change with all defaults.

### Built: settings, motion level, icon button, Customize page (2026-12-26)

- `Appearance/` has the store, the three looks, the resolver, the built list and the first-launch check. The list is empty, so nothing changes for a user yet, except the theme colour behind Settings ▸ Appearance.
- **To add an option:** add its case to `AppearanceBuiltOptions.list` and read `AppearanceSettings.shared.effective.<value>` at the window root; hosted views get it from the environment (see the live preview result).
- **New install:** empty settings and no Application Support folder. In doubt, today's look stays. A person who installs before the first look option is built also keeps today's look.
- **Empty board drawing:** the option gets a third value, Plain, which is today's empty board and the default. Pocket and Thread come from a look or the user's choice. Covers stay on by default, because a note with no cover does not change.
- **For the preview lane:** add the drag of the preview, the count of cut rows, and the ring on the changed part; Edit ▸ Undo must also update the explanation line.
- **For the text size and motion lane:** two older endless animations did not obey the motion level (board edges, model picker sparkle). Done in Round 1.
- Pictures: `docs/plans/look-and-feel/comparisons/customize-indigo.png` and `customize-khadi.png`.

## Built: Round 1 (first wave, merged on `main` 2026-12-26)

Merge commits: settings and Customize page `302d07ff`, preview seams `fab3a14f`, sidebar pill `11d634c7`,
terminal cards `410fc287`, text sizes and motion `8f56f088`, live preview `b331225b`.

| Part | Options in the built list | Comparison pictures | Remaining differences |
|---|---|---|---|
| Settings and Customize page | — (the page itself; the built list gates each row) | `customize-indigo.png`, `customize-khadi.png` | The list started empty; a row shows only when its option is built. |
| Preview seams | — (seams only) | — | The code size is fixed inside the theme, usage rings read `@AppStorage`, Reduce Motion and Increase Contrast come as values, the editor tab strip is not extracted. |
| Sidebar pill | `sidebar.style`, `.pinned`, `.mark`, `.chatAgents` | `sidebar-*` (18 sheets) | Dock keeps today's rail; the prototype has a header row. The panels show their real buttons and file icons. |
| Terminal cards | `board.cards`, `.focus`, `.unfocusedTerminals` | `board-card-*` (10 sheets), `glass-test-indigo.png` | Bent screen and Real frost are a later wave; only Flat and Glass slab are built. |
| Text sizes and motion | `codeFontSize`, `terminalFontSize`, `readingTextSize`, `motion` | `text-*` (12 sheets) | Long code lines wrap; a terminal size change clears the selection. `interfaceTextSize` and `density` are the fourth wave, not this one. |
| Live preview | — (the preview host and page) | `preview-*`, `customize-*` (40 sheets) | The terminal and the editor are stand-ins; the parts of Round 2 show when they are merged. Hidden from VoiceOver, takes no click and no focus, by design. |

**Verification.** Serial (`./script/test.sh --no-parallel`) on `main`: 1,777 and 6,013 tests pass.
The parallel run on `main` ran with four builds at the same time (load above 80) and reported 6 issues in
4 suites (closed-window save order, launcher listener, remote image loader, live preview); these suites pass
when they run without the others (56 tests). By the triage table in
[`AGENTS.md`](../../../AGENTS.md) that is scheduler starvation under load, not a failure and not a passing
run either. One of them, "Memory and first draw stay in the limits, and the sample goes at close", ended
with SIGABRT in its exit-test process; the cause is not known. **The open parallel run is done:
it passes on `main` with Round 2 (1,777 and 6,130 tests). The SIGABRT is explained and corrected on 2026-12-27**
(a nil font from AppKit; see [the reference note](../../references/monospaced-system-font-nil.md)).

### Hand checks for the user at the end of Round 1

Nothing here is a defect report; these need an unlocked screen, a pointer, a keyboard or an input method.

- **Sidebar:** click, drag and the text pointer on a peek above the editor, above a terminal and above an
  Ensemble board; Escape while a terminal has the focus; resize in Float and in Grow on both edges;
  two windows; the frosted window.
- **Cards:** the resize cursor and the corner arcs; the hover icons; the direction of the glow; the model
  text with each real agent; 12 cards while the board pans and zooms; Reduce Transparency; Increase Contrast.
- **Text sizes:** the terminal size while an agent runs; two windows; the scroll position in a long chat and
  in a long preview; motion Off in popovers and sheets.
- **Preview:** drag; arrow keys; a click on a part; opening and closing Settings.
- **Everywhere:** VoiceOver and Full Keyboard Access.

## Built: Round 2 (second wave, merged on `main` 2026-12-26)

Merge commits: effort controls `c29773e4`, notes step 1 `3266952f`, message field with mascot, approval
bar and empty states `b891a74a`.

| Part | Options in the built list | Comparison pictures | Remaining differences |
|---|---|---|---|
| Effort controls | `effort.control`, `funMode`, `effort.funControl` | `effort-*` (7 sheets) | No "Codex can start subagents" text beside Ultra, because the app has no such text and no real session has shown it. The guard uses the macOS switch. |
| Notes, step 1 | `notes.formatBar` | `notes-*` (16 sheets) | Covers, icons, pictures and live Markdown are Round 3 (notes step 2). |
| Message field and mascot | `board.messageField`, `board.mascot`, `board.emptyState` | `board-field-*`, `board-mascot-*`, `board-far-zoom-*`, `board-empty-*`, `board-preview-*` | The three looks now carry the prototype's values for these options. |

- **Effort controls.** Slider, Rail and Ladder as the plain forms; Gear lever, Dial and Stitches in Fun
  mode. The cover on the Codex Fast switch shows **only in Fun mode**, and Return does not pass
  through it.
- **Notes, step 1.** Styled Markdown, the slash menu, the `@` list, the format bar (`notes.formatBar`),
  block moves and the three sizes (panel, board card, small card). Styled Markdown, the slash menu, the
  `@` list and the block moves are visible to every user with no option.
- **Message field and mascot.** The field (`board.messageField`, Control-Command-K), the mascot, the
  approval bar on the card (Allow is one time only), the far-zoom agent faces and the Pocket and Thread
  empty states. For every user, with no option: the approval bar, the far-zoom faces, and the model name
  in full or not at all.

**Verification on `main`.** `./script/test.sh` and `./script/test.sh --no-parallel` both pass, each with
1,777 (`RafuCoreTests`) and 6,130 (`RafuAppTests`) tests. This also closes the open "parallel
run on a quiet Mac" of Round 1.

**Decision records written:** the record about the board message field and the board mascot (ADR 0069)
and the record about Fun mode (ADR 0070). The records about live Markdown notes and about note pictures
stay for Round 3.

### Hand checks for the user — added by Round 2

- **Effort:** the drag and the haptic of the lever, the dial and the stitches; a click on the guard; the
  Fun mode edge on the real popover (the 20 pt corner is measured on macOS 27 only).
- **Notes:** real Japanese, Chinese and dead-key input in a note; a block drag and its Undo; copy in Read
  mode; the menus on a zoomed board and on two screens; the link field.
- **Message field and mascot:** Allow and Deny on a real request; send to a new agent, to a stopped agent
  and with a file; the walk of the mascot; the field after hide and show.

## Built: Round 3 (third wave, merged on `main` 2026-12-27)

| Part | What is built | Remaining differences from the prototype |
|---|---|---|
| Fun mode places | The places where Fun mode shows, with the usage rings drawn by `UsageRingClusterView.swift` and `TerminalTitleUsageRings.swift` | — |
| Notes, step 2 | Covers, icons, pictures and live Markdown (`notes.liveMarkdown`, off by default) | A mention pill shows an `@`; Mermaid and SVG stay as source in live mode; a table has no hover tools; "Use a sample picture" is not built |
| Bent screen and Real frost | The two glass looks of a terminal card that has no keyboard focus | Real frost uses the terminal's own colour and has no shadow |
| The yarn mascot | A user request, outside the prototype: the 3D ball of yarn in the Up next panel, and after Round 3 in all places that show the mascot | The Live Activity has the Indigo colours in every theme |

- **The yarn mascot** in Up next is built and tested on macOS 27.3 through its
  picture sheets only. It is not yet seen in the running panel and its CPU is not
  measured. The rules are in
  [`notch-companion.md`](../../references/notch-companion.md), section "Mascot:
  the yarn ball as merged (2026-12-27)".
- **The yarn mascot in all places** (user direction of 2026-12-27, merged on
  `main` the same day, merge `b97840da`): the board and its Customize preview,
  the pictures of a stopped card and of an empty Ensemble, the notch strip, the
  Dynamic Island capsule and the Live Activity. Increase Contrast keeps the vector
  mascot. The parallel run of the implementing agent passed (6,337 + 1,777
  tests). The running app, CPU, the real Live Activity, VoiceOver and a second
  window are not checked. The rules are in the same note, section "Mascot: the
  yarn ball in all places (2026-12-27)".
- **Real frost** is experimental and shows the blur only while the board is still
  (0.32 s after the last movement). A card over a card, and every card while one
  is dragged, stays solid; Reduce Transparency and Increase Contrast give Flat.
  The rules are in the amendment of 2026-12-27 to the decision record about the
  frosted window base (ADR 0038), and the drawing nuances in
  [`glass-terminal-cards.md`](../../references/glass-terminal-cards.md).

**Verification on `main`.** Serial: 1,777 and 6,258 tests pass. Parallel, while another
worktree built: three tests failed. The launcher listener test and two tests of "Closed window save ordering repair"
reached a time limit; alone they pass in milliseconds, and they pass in the serial run. The drawing tests hold the one
main thread, so tests with a time limit wait. Keep new drawing tests short.
At this merge no speed or CPU number was measured for Real frost or for the mascot. Real frost was measured on
2026-12-27 (see "Result: glass, bent and frost speed").

**Decision records written:** the record about live Markdown in notes and picture
storage (ADR 0071), accepted on the user's direction of 2026-12-26, and the
amendment of 2026-12-27 to the record about the frosted window base (ADR 0038).

### Hand checks for the user — added by Round 3

- **Notes:** paste, drop and pick pictures; the consent sheet; the resize handle;
  VoiceOver and a Japanese or Chinese input method in live mode; an agent that
  writes while the user types; Undo, then close and reopen a note; a second window.
- **Real frost:** the real blur in a dark and a light theme and with a Frosted
  window; the change from slab to frost after a pan; a selection by drag into a
  frosted card.
- **The mascot:** the roll, the walk, the nap and the wake on the pointer in the
  panel, and its CPU.

## Built: Round 4 (interface text and density, merged on `main` 2026-12-27)

Merge commit `b735be60`.

**What is built.** One interface text size (Standard, Large, Larger) and one density (Compact,
Comfortable) for every window. Each window root reads them with `rafuTypeScope()`; views ask for a
scaled value with `.font(.rafu(..))`, `.rafuFrame(..)`, `@RafuScaled` and `@RafuRowHeight`. At Standard
with Compact the app draws the earlier pixels, which the comparison pictures prove. A row grows with its
text and is never lower than its own text plus 4 pt. The rules are in the decision record about the
interface text size and density (ADR 0072) and in
[`text-sizes-and-motion-level.md`](../../references/text-sizes-and-motion-level.md).

**Differences from the prototype.** The app has real toolbars, file icons, a chat header and a chat
message field, so the file tree of the app shows one or two rows fewer than the prototype at the same
window height. The slash menu of a note is not in the preview.

**Limits.** The scale is for windows only: the notch, the Dynamic Island activity, the widgets and the
menu bar item keep their own sizes (the user agreed on 2026-12-26). The content of a board card stays at
scale 1, because the board zoom already scales it. System pop-up menus and segmented pickers keep the
macOS size, and the permission guide keeps its size.

**Verification on `main`, with nothing else running.** The format check is clean. Parallel: 1,777
(`RafuCoreTests`) and 6,280 (`RafuAppTests`) tests pass in 57 s. Serial: the same 1,777 and 6,280 tests
pass. The suite "Live preview of the Customize page" went from about 57 s to 34.9 s in the serial run.

**Correction to the Round 3 test note above.** The parallel failures after Round 3 (three, then seven in
a second run) came while another worktree built. Each test passed alone and in the serial run, and the parallel
run on the later `main`, with nothing else running, passes. So the cause was the load of the Mac.

### Hand checks for the user — added by Round 4

- Change the text size and the density while a terminal runs and an edited file is open.
- The menus and the pop-up menus at each size.
- The pointer over words in the diff view at Larger.
- A frosted window and Real frost at Larger.
- A second window, and keyboard only.

### Hand checks for the user — added by the yarn mascot in all places

- **CPU:** measured in the capsule on 2026-12-28: at rest 0.2 %, needs you 4.9 %
  (limit 6 %), working 3.9 % at 20 pictures a second (limit 3 %), so the rate is 14
  now. Open: "working" again at 14, hover, and reply ready, against the limits in
  [`notch-companion.md`](../../references/notch-companion.md).
- **Notch strip and Dynamic Island capsule:** at rest, working, needs you and
  reply ready; the hop at the top edge of the screen.
- **Live Activity:** each size, also with Increase Contrast.
- **Board:** the mascot at zoom 0.5, 1 and 2 in a light and a dark theme, two
  windows, VoiceOver.

### Result: the contrast of the older themes

The user answered yes on 2026-12-27. Notion Light, GitHub Light, Dracula, Notion Dark and GitHub Dark
now obey the rule of Rafu's own themes: text, accent, state and Git colours and the remote indicator reach
4.5:1 on each surface, also on a selected row, and the button label reaches 4.5:1 on the accent. Only the
five theme files changed. The shared fallbacks did not change, because user-made themes use them.
`BundledThemeContrastTests` now measures the resolved colours of all ten themes. It also checks that the
Codex and Antigravity marks differ, that the orange of Claude shows, and that a selected row differs from
the elevated background (menus and popups) by 1.1:1 or more. Two light themes are below that and were not
changed: Notion Light has 1.005 and GitHub Light has 1.07. The test holds them at these values.

"Lowest" is the lowest ratio of that colour on all surfaces. A colour that is not in a table passed before
and did not change. A Git colour has the value of its state colour: added and staged = success, modified =
warning, deleted and conflict = error, renamed and untracked = info, ignored = secondary text.

**Notion Light**

| Colour | Old → new | Lowest, old → new |
|---|---|---|
| accent and focus ring | `#2383E2` → `#016EC9` | 3.43 → 4.56 |
| button label (window background on the accent) | value not changed | 3.59 → 4.77 |
| error | `#E06C75` → `#CA373C` | 2.83 → 4.50 |
| warning | `#E8894A` → `#A45A22` (the number colour of this theme) | 2.29 → 4.57 |
| info | `#82A7F0` → `#0B6E99` (the function colour of this theme) | 2.13 → 5.01 |
| success | `#7CC08A` → `#3B7A59` | 1.90 → 4.51 |

**GitHub Light**

| Colour | Old → new | Lowest, old → new |
|---|---|---|
| error | `#E06C75` → `#CF222E` | 2.81 → 4.71 |
| warning | `#E8894A` → `#956401` | 2.28 → 4.50 |
| info | `#82A7F0` → `#0969DA` (the accent) | 2.11 → 4.56 |
| success | `#7CC08A` → `#197E36` | 1.89 → 4.53 |
| remote indicator | `#1B7C83` → `#167980` | 4.34 → 4.52 |

**Dracula**

| Colour | Old → new | Lowest, old → new |
|---|---|---|
| selection | `#44475A` → `#404355` | |
| accent and focus ring | `#BD93F9` → `#C5A0FA` (the Dracula purple, made lighter) | 3.79 → 4.55 |
| error | `#E06C75` → `#FF928C` (the Dracula red `#FF5555`, made lighter) | 2.86 → 4.53 |
| warning | `#E8894A` → `#FFB86C` (the Dracula orange) | 3.53 → 5.73 |
| info | `#82A7F0` → `#90B1F2` | 3.81 → 4.53 |
| success `#7CC08A` | not changed | 4.25 → 4.54 |

**Notion Dark**

| Colour | Old → new | Lowest, old → new |
|---|---|---|
| selection | `#2F4B5B` → `#213642` | |
| accent and focus ring | `#529CCA` → `#59A3D1` | 3.06 → 4.54 |
| error | `#E06C75` → `#FF7369` (the code colour of this theme) | 2.88 → 4.73 |
| secondary text `#9B9B9B` | not changed | 3.32 → 4.52 |
| warning `#E8894A` | not changed | 3.56 → 4.85 |
| info `#82A7F0` | not changed | 3.83 → 5.23 |
| success `#7CC08A` | not changed | 4.29 → 5.84 |
| remote indicator `#4DAB9A` | not changed | 3.34 → 4.55 |

**GitHub Dark**

| Colour | Old → new | Lowest, old → new |
|---|---|---|
| selection | `#1F3A5F` → `#162C4A` | |
| accent and focus ring | `#2F81F7` → `#4493F8` | 3.06 → 4.54 |
| error | `#E06C75` → `#FF7B72` (the keyword colour of this theme) | 3.59 → 5.58 |
| secondary text `#8B949E` | not changed | 3.73 → 4.57 |
| warning `#E8894A` | not changed | 4.43 → 5.43 |

The Dracula purple, red and orange are in the table of the Dracula project's README, and `#4493F8`, `#CF222E` and
`#9A6700` (the start of the new warning) are in GitHub's Primer colour files; both were read on 2026-12-27.
No published Notion palette was checked.

**What also changes, because it follows these colours**

- Terminal: red, green, yellow and blue follow error, success, warning and info where a theme now sets
  them, and cyan follows the remote indicator (GitHub Light). A dark theme that sets no warning keeps the
  terminal yellow `#D4A24E`.
- Hover rows and chips use the selection colour, so they are darker in the three dark themes. A selected
  row on a card is weaker than before: against the card, Dracula 1.29 → 1.21, Notion Dark 1.52 → 1.11 and
  GitHub Dark 1.51 → 1.23 (Indigo has 1.11).
- Find matches and the matching bracket follow the accent (Notion Light, Dracula, Notion Dark, GitHub
  Dark). The
  Git marks in the editor margin follow the state colours. The diff line backgrounds did not change,
  because the five files now give them as explicit values.
- Glass slab, Bent screen and Real frost count the colours that a theme now sets. Real frost: Dracula
  opacity 0.50 → 0.51, GitHub Light 0.87 → 0.82. The side shade of Bent screen is weaker in Dracula
  (0.21 → 0.16). Glass slab and Bent screen are stronger in GitHub Light.
- The notch surfaces are black also in a light theme. There, the colours of the two light themes go from
  4.0 to 9.8 down to 3.7 to 4.1. Khadi and Chalk have 2.7 to 3.6.
- Widgets, usage rings, the notch mascot and the menu bar mark take the new colours.

The orange of Claude did not change. In the light themes it is 2.7 to 2.9 on a card or a selected row, as
before.

Pictures, old at the left and new at the right:
[Notion Light](../look-and-feel/comparisons/theme-contrast-notion-light.png),
[GitHub Light](../look-and-feel/comparisons/theme-contrast-github-light.png),
[Dracula](../look-and-feel/comparisons/theme-contrast-dracula.png),
[Notion Dark](../look-and-feel/comparisons/theme-contrast-notion-dark.png),
[GitHub Dark](../look-and-feel/comparisons/theme-contrast-github-dark.png).

**Decision record written:** the record about the interface text size and density (ADR 0072), accepted on
the user's direction of 2026-12-26.

## Built: replies on the board ("Flow", merged on `main`)

**Status.** Flow parts 1 to 3 are merged (`main` at `228ca8e7`): the rules and the
store, the stack with the option "Replies on the board" (Flow, Slips, Off), and
the questions, notices and problems. **Open:** part 4, the slip on the link
between two agents. The rules are in the record about replies on the board (ADR
0075) and in [`board-replies.md`](../../references/board-replies.md). Comparison
pictures: `docs/plans/look-and-feel/comparisons/replies-*`.

**Verification on `main`.** The parallel and the `--no-parallel` runs pass, 1,800
+ 6,606 tests.

**Not checked by hand yet:** the real glass, real agents, VoiceOver, a second
window, frame rate and memory.

## Built: the Settings window with a sidebar, search and pictures (merged on `main`)

**Status (2026-12-29).** Built, merged and reviewed. Hand checks by the user are pending. The window has a sidebar
with 4 groups and 11 pages, a search, one registry of rows, preview pictures, link rows and new confirmations for
removals. The rules are in the decision record about the Settings window (ADR 0077) and in
[`settings-surface.md`](../../references/settings-surface.md). Comparison pictures:
`docs/plans/look-and-feel/comparisons/settings-*`.

**Later:** a count beside a category, "Changed by you" with a reset, a privacy page, a Full Disk Access card.

### Hand checks for the user — Settings window

- Open Settings after an update (a saved window of the old width gets the new one); drag the window by its title.
- The sidebar with Tab, arrows and letters; `Command-F` and `/`; search by an old name of a row.
- The preview under the pointer on each page with a picture; the stored value does not change until a click.
- The four new confirmations: provider, API key, custom server, uninstall of a server.
- The narrow window at the largest text; Indigo and Khadi; Reduce Motion; VoiceOver; a second window open.
- The permission guide and each permission card, also after a return from System Settings.

## Rule for all lanes: the app looks like the prototype

User direction (2026-12-26): "I want the implementation output as at is in the proto". The prototypes in
[`docs/plans/look-and-feel/`](../look-and-feel/README.md) are the visual contract, not only an idea.

- Take sizes, radii, colours, texts and order from the prototype's HTML and CSS, and use the theme tokens for its variables.
- Do not put a plain system control or a grey form group where the prototype has a designed one.
- Each lane makes side-by-side pictures (prototype and app, one dark and one light theme), looks at them, and lists each
  remaining difference with its reason. The coordinator checks these pictures before the merge.
- The pictures stay in the project: `docs/plans/look-and-feel/comparisons/<part>-<theme>.png`, prototype at the left and app
  at the right, with a label on each. The coordinator commits them and shows them to the user in the chat (user direction,
  2026-12-26).
- Accessibility, the macOS settings and the architecture rules stay stronger than the prototype. Say so when they cause a difference.

## Lanes

| Lane | Owns (only these) | Needs | Delivers | Tests | Size, model |
|---|---|---|---|---|---|
| Customize page and preview | `Settings/Customize/`, `Settings/ThemeSettingsSection.swift`, `WindowSurfaceSettingsSection.swift`, `Appearance/` | Contracts, preview spike | One large preview from real views, which goes to the changed part; rows for each built option; "macOS setting wins" text on the row | Resolver and look tests; Undo and Reset tests | L, Opus |
| Sidebar pill | `Views/WorkspaceWindowView.swift`, `WorkspaceNavigatorView.swift`, `WorkspaceSidebarView.swift`, `WorkbenchLayoutPreferences.swift`, `WorkbenchSplitHandle.swift`, `EnsembleChat/Screen/ChatAgentRail.swift`, `EnsembleChatScreen.swift` | Contracts | Centred pill; Float, Grow, Dock; peek and pinned; both edges; solid or tinted mark; chat agents in own rail or top row; small window uses peek below the 472 pt editor minimum | Pure layout rule tests (width, edge, small window); Zen mode and Command 1 to 6 unchanged | L, Opus |
| Board cards | `Canvas/Views/CanvasCardViews.swift`, `CanvasCardChrome.swift`, `CanvasAgentStartViews.swift`, `CanvasAgentStartButtons.swift`, `Canvas/Adapters/CanvasTerminalCard.swift` | Contracts, glass spike | Sleek card; Quiet and State edge; Glow, Spotlight, Plain; Flat and Glass slab; icons for button text; stopped and exited faces | Pure style resolver tests; card accessibility names | L, Opus |
| Notes, step 1 | `Canvas/Adapters/CanvasNoteEditor.swift`, `CanvasNoteCard.swift`, `Canvas/Domain/CanvasNoteSyntax.swift`, `Canvas/Views/CanvasNoteCommands.swift`, new `Canvas/Notes/` | Contracts | Styled Markdown; slash menu; format bar; callouts; move a block (drag, Option-Up, Option-Down); the three sizes (panel, board card, small card) | String-in, string-out tests for each command; 64 KiB limit | L, Opus |
| Effort controls | `Support/RafuModelPickerPopover.swift`, new `Support/EffortControls/` | Contracts | Rail, ladder; Fun mode gear lever, dial, stitches; guard on the Codex speed switch; haptic at a stop | Pure draft and apply tests from the prototype list (16 cases) | M, Opus |
| Board field and mascot | `Canvas/Views/WorkspaceCanvasView.swift`, `CanvasSeedLayer.swift`, `CanvasBar.swift`, `CanvasCardViews.swift`, `CanvasTerminalCard.swift`, new `Canvas/MessageField/`, new `Canvas/Mascot/` | Board cards merged | Floating message field (existing or new agent; a new agent starts in a visible terminal card); mascot on the focused terminal; Allow and Deny on the card; far-zoom cards; Pocket and Thread empty states | Routing tests; mascot-exists rule; approval reuse tests | L, Opus |
| Notes, step 2 | The note files of step 1, `Canvas/Integration/CanvasAgentActions.swift` (note part), `CanvasAssetImport.swift`, `Canvas/Adapters/CanvasImagePool.swift` | Step 1 merged; live Markdown and image spikes | Live Markdown drawing; images by paste, drop and three sizes; covers and icons; agent adds and agent replaces with a visible diff, Keep or Apply, one undo step | Diff and merge tests; image store bounds and clean-up; both test modes | L, Opus |
| Text sizes and motion | `Terminal/WorkspaceTerminalController.swift` (font part), `Editor/` font read, `EnsembleChat/Screen/ChatStyle.swift`, `Support/ChatMotion.swift` | Contracts | Code size, separate terminal size, chat and note size; each loop and transition obeys the motion level | Pure size and motion tests | M, Sonnet |
| Bent screen and real frost | `CanvasCardViews.swift`, `CanvasTerminalCard.swift`, `Settings/WindowSurfacePreference.swift`, `WorkspaceTerminalController.swift` (alpha part) | Board field merged; both terminal spikes | Bent screen; Real frost or its fallback; solid for Reduce Transparency, Increase Contrast and overlap | Resolver tests; Release measurements repeated | L, Opus |
| Fun mode places | `Views/UsageRingView.swift`, `Views/GitCommitComposerView.swift`, `Canvas/Views/CanvasCardChrome.swift` | Effort controls merged | The ideas marked "build" below | Motion-level tests | S, Sonnet |
| Interface text and density sweep | All files, alone | All other lanes merged | Large and Larger pass the clip check in each area; Comfortable density (Compact is today) | Clip list at zero; matrix below | L, Opus |

**Hot files, one owner in each wave.** `CanvasCardViews.swift` and `CanvasTerminalCard.swift`: Board cards, then Board field and mascot, then Bent screen and real frost. `WorkspaceCanvasView.swift`: only Board field and mascot. `WorkspaceWindowView.swift` and `WorkspaceNavigatorView.swift`: only Sidebar pill. `RafuModelPickerPopover.swift`: only Effort controls. `CanvasNoteEditor.swift`: Notes step 1, then step 2. `CanvasCardChrome.swift`: Board cards, then Fun mode places. `WorkspaceTerminalController.swift`: Text sizes and motion, then Bent screen and real frost. The coordinator owns `Package.swift`, `AGENTS.md`, `docs/references/README.md` and the built-options list.

**Fun ideas in `effort.html`.**

| Idea | Decision | Reason |
|---|---|---|
| Haptic when the lever or slider enters a stop | Build | One system call; also good with Fun mode off. |
| Usage ring as a rev counter | Build | A still drawing; the numbers stay. |
| Guard on the Codex speed switch | Build | Prevents a slip to more usage. |
| One thread stitch on a card when a long turn ends | Build | Runs once, has an end. |
| Needle draws one thread on an empty board | Build | It is the Thread empty state. |
| Sewn check mark after a commit | Build | 0.2 s, once. |
| Dots beside Ultra for "Codex can start subagents" | Build only after a check | The app has no such text today. A real Codex session must show it first. |
| Mascot that walks without an end; moving dashes on each link; glow behind each card | Drop | Each has no end or a cost on each card. The notch pattern used 15 % CPU. |

## Earlier chat lanes that are not built (not planned again here)

- **Attachments in the chat field.** It needs a store for a pasted picture, the same need as note images. Notes step 2 delivers one store; the attachments lane must use it and must not make a second one. It owns `ChatComposer.swift`. The board message field wraps `ChatComposer` and does not edit it, so there is no conflict.
- **Frames in the side panel.** It edits `WorkspaceCanvasView.swift` and the card views. It must not run in the same wave as Board cards, Board field and mascot, or Bent screen and real frost.

**Order, changed by the user on 2026-12-26:** attachments in chat do not wait for this plan. They run now, in parallel, with
the work that shows subagents in chat. The attachments lane therefore creates the one image store, and Notes step 2 uses it.
Both lanes merge before the mechanical font commit, because that commit edits the same chat files.

**Done on 2026-12-26:** attachments in chat and subagent rows are on `main`. The store is `RafuAttachmentStore`
(`Sources/RafuCore/Attachments/`). Notes step 2 uses that type with its own folder and policy; it must not make a second
store. The frames lane is still open. See [Ensemble Chat](ensemble-chat.md).

## Waves, merge order, and the check after each wave

After each wave the coordinator merges in the order given, runs `./script/test.sh` and `./script/test.sh --no-parallel` on `main`, runs `./script/build_and_run.sh --verify`, and gives the user a Rafu Lightning build. Each lane deletes its `.build` last. With all defaults the app must look as it does today, except for the icon buttons.
The documentor then updates the reference notes, the decision records and this plan before the next wave starts.

| Wave | Lanes (merge order) | The user looks at |
|---|---|---|
| Spikes | Six spikes, 4 then 2 | The spike numbers; frost on the real Mac |
| Contracts | One branch on `main` | Nothing changed at defaults; the empty Customize page |
| First | Customize page, Text sizes and motion, Sidebar pill, Board cards | One preview; pill in three states on both edges; card looks |
| Second | Effort controls, Notes step 1, Board field and mascot | Effort controls in each picker; note commands; field, mascot, empty states |
| Third | Fun mode places, Notes step 2, Bent screen and real frost (the frames lane can run after this wave) | Agent edit with diff; images; 12 terminals with frost |
| Fourth | Interface text and density sweep, alone | Largest text in each area; the three looks, final |

## Test matrix (by hand, 10 rows; each theme once, each option value at least once)

| Theme | Window | Edge, sidebar | Board | macOS setting | Input |
|---|---|---|---|---|---|
| Indigo | Solid | Left, Float peek | State edge, Glow, Glass slab, mascot | none | Pointer |
| Khadi | Frosted | Right, Float pinned | Quiet, Spotlight, Bent screen | none | Keyboard only |
| Moss | Solid | Left, Grow | State edge, Plain, Flat | Reduce Motion | VoiceOver |
| Slate | Frosted | Right, Dock | Quiet, Glow, Real frost | none | Pointer |
| Chalk | Frosted | Left, Float | State edge, Glow, Real frost | Reduce Transparency | Pointer |
| Dracula | Solid | Right, Grow | Quiet, Spotlight, Glass slab | Increase Contrast | Keyboard only |
| Notion light | Solid | Left, Dock, small window | Field hidden, no mascot | none | VoiceOver |
| Notion dark | Frosted | Right, Float, small window | Thread empty state | Reduce Motion | Pointer |
| GitHub light | Solid | Left, Float | Far zoom, stopped and exited | none | Largest text, Comfortable |
| GitHub dark | Frosted | Right, Dock | 12 terminals, Fun mode | none | Second window |

Automatic tests cover the pure rules for every value: the resolver (stored value and macOS setting), the looks, the layout rules, and the note string commands. No test for each combination.

## Decision records, budgets, risks

**Decision records.**
- Change the record about one quiet navigator with an icon strip (ADR 0002): the strip can be a centred pill with three open states; still one sidebar toggle. **Amended 2026-12-26.**
- Change the record about the navigator edge and Zen mode (ADR 0043): peek and pinned on both edges. **Amended 2026-12-26** (Command B pins a closed or floating sidebar).
- Change the record about the frosted window base and solid cards (ADR 0038): only for Real frost. Glass slab and Bent screen stay opaque and need no change. **Amended 2026-12-26** (the pill and its card are opaque; Glass slab is a drawing on an opaque card; Real frost still owes the change). **Amended 2026-12-27** for Real frost.
- **Written 2026-12-26:** the record about appearance options and the three looks (ADR 0068).
- Change the record about files outside the workspace on a card (ADR 0025, its fourth amendment): only if images go to a private folder.
- **Written 2026-12-26:** the record about the board message field and the board mascot (ADR 0069) and the record about Fun mode (ADR 0070).
- No record is open now. **Written 2026-12-27:** the record about live Markdown in notes and picture storage (ADR 0071) and the record about the interface text size and density (ADR 0072).

**Budgets.**
- Idle workspace below 150 MB.
- Zero added CPU at rest on a board with 12 terminals.
- No animation without an end. Mascot at most 2 % CPU, only on the focused card while its agent works.
- Typing p95 at most one display frame in the editor, a terminal and a 64 KiB note.
- No bitmap of a live terminal.
- Preview at most +40 MB, released when Settings closes.

**Risks.**
- The mechanical font commit conflicts with every open branch. Land it with no lane open.
- Real frost can bring back "a card shows through a card". The overlap rule makes that card solid.
- Live Markdown can break input methods. The spike decides, and Styled Markdown stays.
- A look that changes many keys can surprise the user. Undo restores all keys in one step.
- The preview can start a process by accident. Fixture services only, with a test that fails on a process start.
- An agent write during typing can lose text. Keep or Apply, never silent.

## Flowchart

```mermaid
flowchart LR
  S2["Test: type scale"] --> C["Shared parts on main"]
  S4["Test: live preview"] --> C
  S1["Test: glass and bent"] --> S5["Test: real frost"]
  S3["Test: live notes"]
  S6["Test: note images"]
  C --> A1["Customize page"]
  C --> A2["Text sizes and motion"]
  C --> A3["Sidebar pill"]
  C --> A4["Board cards"]
  S1 --> A4
  A1 --> M1{"Round 1: tests, build"}
  A2 --> M1
  A3 --> M1
  A4 --> M1
  M1 --> B1["Effort controls"]
  M1 --> B2["Notes, step 1"]
  M1 --> B3["Message field and mascot"]
  B1 --> M2{"Round 2: tests, build"}
  B2 --> M2
  B3 --> M2
  M2 --> D1["Fun mode"]
  M2 --> D2["Notes, step 2"]
  M2 --> D3["Bent screen and real frost"]
  S3 --> D2
  S6 --> D2
  S5 --> D3
  D1 --> M3{"Round 3: tests, build"}
  D2 --> M3
  D3 --> M3
  M3 --> E1["Menu text size and density"]
  E1 --> M4{"Round 4: final check"}
```

## Decisions of the user

The user agreed with all five recommendations below on 2026-12-26 and gave the go-ahead to start.

1. **Where note images live.** Recommendation: the workspace folder `.rafu/ensemble-assets`, because each agent can read it with no new permission and the rule exists. The other choice is a private app folder; it keeps Git clean but needs a checked read path for each agent program.
2. **Real frost, if it fails its limit.** Recommendation: frost at rest only, Glass slab while the board moves, and a solid card where cards overlap. This also changes the record about solid cards.
3. **What an update does.** Recommendation: a user who updates keeps today's appearance (shown as "Custom"); only a new install starts with the Rafu look.
4. **What interface text size covers.** Recommendation: windows only. The notch, the Dynamic Island activity, widgets and the menu bar item keep their sizes, because their space is fixed.
5. **When the two earlier chat lanes run.** Recommendation: attachments after Notes step 2 (it uses the same image store); frames after the third wave (it needs the board files alone).

Not certain: the scale values 1.15 and 1.31 come from the prototype sizes 15 and 17 pt; the type scale spike confirms them. "Three sizes" for notes is read as panel, board card and small card.
