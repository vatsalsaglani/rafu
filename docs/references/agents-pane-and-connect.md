# Agents pane, combined Connect, first-run notice, and the one start list

- Applies to: `Sources/RafuApp/Agents/` (the pane, its model, the integration status store, the availability store, the connect notice, the usage marks on rows), `Sources/RafuApp/AgentProfiles/` (rows, sign-in sheet), `Sources/RafuApp/Canvas/Integration/CanvasAgentStartCatalog.swift`, `CanvasAgentStartLine.swift` and `CanvasAgentProfileActions.swift`, `Sources/RafuApp/Canvas/Domain/CanvasLinkState.swift` (link reason), and the Settings sections that were reduced (`ConductorSettingsTab.swift`, `AgentProfilesSettingsSection.swift`, `AgentTrackingSettingsSection.swift`).
- Last verified: macOS 26 / Swift 6.2 (the coordinator's stated baseline), 2026-11-30. Facts are from the source on `main` and the coordinator's handoff. The handoff gives **no test counts and no test-mode results** for these packages; none are recorded here. The section "One start list for the Ensemble" was extended 2026-12-07 (Swift 6.4.2, macOS 27.2.x): on `main` after that change both test modes passed, parallel and `--no-parallel`, with RafuCore 1437 and RafuApp 5243 tests. The handoff reports no hand check for this change; the brief's manual checks (each agent's command on the login shell `PATH`, VoiceOver for "Start on Ensemble", the drag to a second window) are open.
- Decision: [`0054`](../decisions/0054-agents-and-their-setup-live-in-the-agents-pane.md), the decision that agents and their setup live in the Agents pane; amended by [`0056`](../decisions/0056-agent-setup-check-and-notice-after-app-update.md), the decision to check agent connections once after an app update.

## Rule or observed behavior

### The pane

- The Agents pane is Navigator mode ⌘6. Rail order: Files ⌘1, Search ⌘2, Source Control ⌘3, Terminals ⌘4, Ensembles ⌘5, Agents ⌘6, History ⌘7, Meetings ⌘8 (`WorkspaceNavigatorMode.allCases`; test `WorkspaceNavigatorModeShortcutTests`). Agents is usable with no folder open. Before this change History was ⌘6 and Meetings ⌘7; older notes and decision records that say "Command 1 to Command 6" describe the older rail.
- Agents and profiles live in the pane. Settings ▸ Agents keeps only a pointer with a "Show Agents" button, the email switch, the notice switch and Agent History.
- Showing the pane starts no process except the one shared agent check, and it reads setup files at most once in 10 minutes (`AgentIntegrationStatusStore.defaultMaximumAge` and `AgentAvailabilityStore.defaultMaximumAge`, both 600 s). Check Again forces a run. The panel top-alignment rule in `AGENTS.md` applies (`alignment: .top`).
- **Start glyph rule.** A row's primary Start glyph (and the profile play button) is always visible. The "quiet until hover" rule is for secondary controls (the `⋯` menu, the drag grip). See [`sidebar-panel-anatomy-and-terminal-rows.md`](sidebar-panel-anatomy-and-terminal-rows.md).

### Combined Connect

- One Connect per agent covers three pieces: activity hooks (`.activity`), Rafu's tool entry (`.tools`, Antigravity only) and Rafu's skills (`.skills`). `AgentSetupTarget.target(for:)` is the table: Claude Code (hooks, skills), Codex (hooks, skills), Cursor (hooks only: Rafu knows no skills folder and never guesses a vendor folder), Antigravity (hooks, tool entry, skills). OpenCode, Cline, Kimi and Gemini CLI have nothing to connect. Claude Code and Codex get Rafu's tools at each Ensemble start, so they have no tool entry.
- The state word is "Connected" only when every piece is in place (`AgentSetupState.combine`). Some pieces in place, or one for an older Rafu (a moved app, older skill files, or a file Rafu could not read), gives "Needs update". "Receiving" means connected and a live session sends activity.
- Order of writes: hooks, then the tool entry, then skills. A failure stops the steps after it; each written step stays. Disconnect removes the hook and tool entries and **leaves the skill files**.
- **Skills are read again before they are written.** After the person confirms the sheet, `installSkills` plans each skill again and stops with "A skill file changed after the review. Review the change again; Rafu stopped before that skill." if the plan differs. Only `apply()` writes; `prepare` reads and builds the reviewed change.
- All file work runs off the main actor. A review sheet shows in the one window that asked (`pendingOwner`); a Connect in one window updates the rows in every window.

### The shared agent check

One availability store (`AgentAvailabilityStore.shared`) serves the pane, the command palette and the start catalog. It runs again only when its result is older than 10 minutes or on Check Again.

### First-run notice

- A one-line strip in the terminal when an agent starts and is not connected. Connect… opens the pane's combined review for that agent (the strip says "Connected." after the write). Not Now and OK close it; Don't Show Again turns the switch off; "Show Setup Notices Again" clears the shown keys (pane and Settings).
- Keys: `<agent>.setup` (hooks and skills, any Rafu terminal) and `<agent>.tools` (Antigravity's tool entry, Ensemble terminal only). The shown list is `UserDefaults` key `agentConnectNotice.shown` (agent and need names only: no path, no file content). The switch is `agentConnectNotice.enabled`, default on. A key shows in one terminal only; a key is cleared when its need is in place again, so a later removal shows one new notice.
- **Trigger.** Only when Rafu started the agent, or the foreground process is the agent. **Gate order, each step stops with no file read:** the switch is on; the key was not shown; tools need only in an Ensemble terminal; the cached state is not "in place". Only then one read runs.
- **The one bounded read** (`AgentIntegrationStatusStore.refresh(_:includeTools:)`): that agent's hook and skill files, plus `~/.gemini/config/mcp_config.json` for Antigravity in an Ensemble terminal. No symbolic link, at most 1 MB, regular files only, off the main actor, nothing logged. A file Rafu cannot read (link, over 1 MB, invalid JSON, read error) keeps its cached state and never shows as "not connected": no notice. The notice writes nothing.
- A terminal that runs an agent profile gets no notice (`hasProfile` stops it before any read): hooks are read from the default account's folder only, so a profile session would get a wrong answer.
- The store is inactive until app launch calls `activate()`, so a test process that makes terminals never reads the real agent files through `shared`.

### Post-update check and reconnect notice (2026-12-05)

- On the first launch of a new app version (`AppVersionChange.thisLaunch.isUpdate`), or on the first launch of a build with this check when an agent was already connected, `AgentSetupUpdateCheck.shared.start()` runs once after `AgentConnectNoticeStore.shared.activate()`. It reads each configurable agent's files once off the main actor through `AgentIntegrationStatusStore.refresh(_:includeTools:)`, checks executable files on `PATH` without starting a process, and checks whether the other app copy has hook entries. It writes no agent file.
- Partial activity hook entries (at least one Rafu entry, not all events) now read `.outdated` for every provider (`AgentHookConfiguration.activityState`), not only Antigravity.
- Per-copy memory in `UserDefaults` (`AgentSetupMemory`): `agentSetup.wasInPlace` (`<agent>.<piece>`, seeded once from `agentTrackingConnectedProviders` before the first read; cleared on reviewed Disconnect), `agentSetup.usedAgents`, and `agentSetup.disconnectedAgents` (excluded from the alert sheet unless a piece is `.outdated`, kept on the Agents-pane card).
- One `RafuPopupPresenter` sheet (`AgentSetupUpdatePopup`, never `NSAlert`) shows on the first key workspace window, once per pair of version and sorted open keys (`agentSetup.updateNotice.told`). The Agents pane shows `AgentSetupUpdateCard` (`agentSetup.updateNotice.card`, `agentSetup.updateNotice.otherCopy`) with `"Update…"` per agent and `"Review All…"` (runs the existing combined review sheet for each agent in sequence; Cancel stops). Open agents also have their terminal strip shown keys cleared so the strip can appear once more.

### Link reason `tools_not_connected`

`list_connections` gives `linkReason: "tools_not_connected"` for a Disconnected link when a terminal runs Antigravity and the cached tool-entry state says it is not connected (or is stale, naming another copy of Rafu). An unknown state (never read) keeps the plain "not connected": no false reason. The text is "Antigravity runs here without Rafu's tools. Connect them in Agents, then start agy again." The skill text (`tools.md`) tells an agent that the user must connect it in Rafu and that it must not retry or restart the terminal. See also [`canvas-interaction.md`](canvas-interaction.md) (link states).

### Profiles in an Agent Terminal

See [`agent-terminals.md`](agent-terminals.md), "Starting a profile in an Agent Terminal". The running row says "Activity and Up next use your default account." (`AgentsPanelModel.profileActivityLimit`).

### One start list for the Ensemble

`CanvasAgentStartCatalog` is the one list of agents a person can start on an Ensemble. It serves the board's Add palette (Agents section), the menu bar Ensemble ▸ Add to Ensemble ▸ Agent, the command palette and the Agents pane. Since 2026-12-07 it lists every ready roster agent, not only the two with accounts.

- For each ready kind (Claude Code, Codex) in kind order: Default, then its profiles in store order. Entry id `agent.<kind>.default` or `agent.<kind>.<profile uuid>`; title "Claude Code · <profile>".
- **Agents with no accounts (2026-12-07).** After the account entries, one entry for each ready agent that has no profile kind (Antigravity, OpenCode, Cursor CLI, Gemini CLI, Kimi CLI, Cline, and each later roster entry). Its title is the display name alone (for example "Ensemble: Add Antigravity" in the command palette); the Add palette row has no profile icon or profile name.
- **"Start on Ensemble" in the pane is for every launchable agent.** The Start menu, the context menu, the accessibility actions and the row drag all have it. Claude Code and Codex keep their account choice; the others have none. A process still starts only in a visible terminal node, and the pane makes no message link.
- **The main Start button and Return follow the place for every agent.** With an Ensemble tab selected, the main Start button and Return start the agent on that Ensemble (before this change that held for Claude Code and Codex only). With no Ensemble selected they start a terminal, and "Start on Ensemble" is disabled with "Open an Ensemble first".
- **The typed line has one source,** `CanvasAgentStartLine` (see [`ensemble-agent-terminal-tools.md`](ensemble-agent-terminal-tools.md), section 12). `CanvasAgentProfiles.addAgentNode(cli:board:session:center:dropAt:)` calls the account path for Claude Code and Codex, and a path with no account choice for the others.
- **Folder trust.** An `agy` started from the pane or by a drag arms the folder-trust answer watch (user decision 2026-12-07; see [`antigravity-folder-trust-answer.md`](antigravity-folder-trust-answer.md)).
- **Known limit.** The typed line is a bare command name. If that command is not on the login shell `PATH`, the node shows "command not found" in the visible terminal. Rafu does not type an absolute path (see section 12 of the note above for why).
- **Steps to add a new agent CLI** so that it starts on an Ensemble: a `ConductorCLIID` case and display name; a case in the exhaustive `CanvasAgentStartLine.agentName` switch (a missing case fails to compile); an entry in `CanvasAgentLaunch.executables`; a case in `AgentTerminalLaunchShape.forCLI`; and a word in `AgentIdentityMatcher` so the node gets its icon and state.
- A profile whose last check said signed out or expired is disabled with the status word. An unknown status (not checked yet, or the check failed) allows a start.
- `CanvasAgentProfiles.addAgentNode(kind:profile:board:session:center:dropAt:)` is the one entry point. The node gets the choice as its own, so a board default never changes it. A full board shows a notice and starts nothing.
- **`center:` is an exact point; `dropAt:` is a drop.** `center` (board units) puts the node there. `dropAt` puts the node on the nearest free spot around the point, with the set-down ring (the free-spot rule). With neither, the node appears at the middle of the visible board.
- **Drag payload** `CanvasBoardDragPayload.agentStart(kind:profile:)` carries ids only (the kind and an optional profile UUID), never a name or path. A drop whose profile id is not in the list now shows "That profile is not in the list any more. Nothing started." and never falls back to the Default account.
- **Second drag payload (2026-12-07)** `CanvasBoardDragPayload.rosterAgentStart(cli:)` for an agent with no accounts; JSON `{"rosterAgentStart":{"cli":"antigravity"}}`. An unknown `cli` does not decode. The old case is unchanged; see [`drag-and-drop-custom-uttype.md`](drag-and-drop-custom-uttype.md).

### Usage rings on Agents rows

- A row shows two concentric rings: 5-hour outside, weekly inside, from the usage pipeline's last read (`AgentRowUsage`). No data means no ring, and no 5-hour or weekly percent (an organisation or Console sign-in, or a Claude Code profile with token totals only) means no ring. It never shows a made-up 0%.
- A collapsed Claude Code or Codex agent row shows its Default account's rings; once expanded, the Default child shows them instead (`agentRowShowsRings`).
- Antigravity has no account children, so its row always shows rings. The `agy -p /usage` report has a 5-hour and a weekly window for each model group; the row shows the **most used group** (highest used percent in either window; a tie goes to the higher 5-hour percent, then to the group listed first). The group's name is in the tooltip and the VoiceOver value. The desktop-app read has one window for each group and shows no ring.

### Testing nuance: a MainActor SwiftUI view in a nonisolated test (2026-12-07)

A nonisolated Swift Testing test that called a static function of a MainActor SwiftUI view compiled with no warning and then crashed at run time with signal 5. Mark such a test `@MainActor`. Observed while testing the Agents pane start rules (Swift 6.4.2, macOS 27.2.x).

## Why it matters

- "Connected" that can mean half connected sends people to read three Settings sections. One state word and one review sheet make the state honest.
- The notice is the only place Rafu reads hook and skill files without a click on Connect or the pane. The gate order and the bounds keep that read rare and small.
- The `tools_not_connected` reason came from a real failure: Antigravity ran in an Ensemble terminal with no Rafu tools and the old reasons said only "not connected".

## Reproduction or evidence

- Source read on `main` for each rule above. Tests exist for each part (the names below); this note records no counts because the handoff has none.
- A test must **not read `NSEvent.modifierFlags`**. It is the live keyboard of the whole login session (the source comment says so), so a test that reads it depends on the keys held on the machine. `WorkspaceSidebarView.activateRow(flags:)` takes the flags as a parameter, and the sidebar activation tests now pass their own flags.

## Verification

```bash
swift test --filter AgentsPanelModel
swift test --filter AgentIntegrationStatusStore
swift test --filter AgentConnectNotice
swift test --filter AgentAvailabilityStore
swift test --filter AgentTerminalProfile
swift test --filter CanvasBridgePeerLinkReason
swift test --filter "Navigator mode shortcuts"
./script/test.sh                 # parallel
./script/test.sh --no-parallel   # serial, the CI gate
```

Hand checks still owed: the pane in a second window, keyboard reach and VoiceOver on the rows and the strip, the usage rings in Indigo and Khadi.

## Related code, ADRs, and phases

- Decisions: [`0054`](../decisions/0054-agents-and-their-setup-live-in-the-agents-pane.md), [`0053`](../decisions/0053-agent-profiles.md) (agent profiles), [`0050`](../decisions/0050-antigravity-as-a-supported-agent.md) (Antigravity), [`0002`](../decisions/0002-native-workbench-navigation.md) (one Navigator).
- Notes: [`agent-profiles.md`](agent-profiles.md), [`agent-terminals.md`](agent-terminals.md), [`antigravity-activity-and-bridge.md`](antigravity-activity-and-bridge.md), [`agent-hooks-and-now-playing.md`](agent-hooks-and-now-playing.md), [`usage-provider-contract.md`](usage-provider-contract.md).
- Phase: [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), status 2026-11-30.
