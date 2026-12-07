# ADR 0054: Agents and their setup live in the Agents pane; Settings keeps app-wide agent preferences

- **Status:** Accepted on the user's direction. **Built on `main`** (the Agents pane, the combined Connect, the
  profile start in an Agent Terminal, and the first-run notice; see [`agents-pane-and-connect.md`](../references/agents-pane-and-connect.md)).
  The handoff gives no acceptance date; the work merged between 2026-11-29 and 2026-11-30.
- **Date:** 2026-11-30 (written)
- **Amended by:** the decision record about checking agent connections after an app update ([`0056-agent-setup-check-and-notice-after-app-update.md`](0056-agent-setup-check-and-notice-after-app-update.md), 2026-12-05): adds one launch read per agent after an app version change (off the main actor, no writes) with one popup sheet and an Agents-pane card, and makes partial hook entries read `.outdated` for every agent.
- **Amended 2026-12-07:** one no-review exception (Rafu re-points its own Antigravity tool entry when it names a Rafu
  app that is gone or temporary), and Start on Ensemble for every launchable agent (see the end of this record).
- **Amends in words:**
  - the decision about agent profiles ([`0053-agent-profiles.md`](0053-agent-profiles.md)): profile lifecycle, status
    and sign-in move from Settings to the Agents pane, and decision 22 changes (a profile now applies to an Agent
    Terminal started from the pane or the command palette);
  - the decision about Antigravity as a supported agent ([`0050-antigravity-as-a-supported-agent.md`](0050-antigravity-as-a-supported-agent.md)):
    its Connect is part of the combined Connect, and a Disconnected link has a new reason, `tools_not_connected`;
  - agent hooks (no decision record of their own; see [`agent-hooks-and-now-playing.md`](../references/agent-hooks-and-now-playing.md)):
    Rafu may read an agent's hook and skill files once when that agent starts (see decision 7).
- **Related:** the decision about the one workbench Navigator ([`0002-native-workbench-navigation.md`](0002-native-workbench-navigation.md)),
  the decision about Navigator number keys ([`0043-navigator-edge-zen-mode-and-number-keys.md`](0043-navigator-edge-zen-mode-and-number-keys.md)),
  the decision about usage for each profile (amendments in [`0017-usage-provider-trust-transition.md`](0017-usage-provider-trust-transition.md)
  and [`0027-connected-usage-refresh.md`](0027-connected-usage-refresh.md)).

## Context

Agent setup was spread over Settings: one section for the agent roster and models, one for profiles, one for activity
hooks, and separate Connect buttons for hooks, tools and skills. A person had to know which section held which piece.
The source diff of this change shows those Settings sections shrinking and a new `Sources/RafuApp/Agents/` folder.

## Decision

1. **The Agents pane is the one place for agents.** It is a Navigator mode, ⌘6, between Ensembles and History. The
   rail order is Files ⌘1, Search ⌘2, Source Control ⌘3, Terminals ⌘4, Ensembles ⌘5, Agents ⌘6, History ⌘7, Meetings ⌘8.
   It needs no open folder. It lists each agent with its state, the profiles under Claude Code and Codex, each agent's
   Setup, the agent sessions of the window, and the account folders found on the Mac.
2. **It is one Navigator mode, not a new surface.** The one-Navigator rule of the decision about the workbench
   Navigator (one icon-only rail, one system sidebar toggle, editor-hosted details) holds. The pane adds a mode to the
   same rail and sidebar.
3. **Settings keeps only app-wide agent preferences.** Settings ▸ Agents keeps: a pointer to the pane with a "Show
   Agents" button, the switch "Show the account email of each profile", the switch for the first-run notice, and Agent
   History. Nothing else about agents moves out of the pane.
4. **One combined Connect for each agent.** It covers activity hooks, Rafu's tool entry (Antigravity only) and Rafu's
   skills, in one review sheet. The state word is "Connected" only when every piece is in place; "Needs update"
   when some are or one is for an older Rafu. Disconnect removes the configuration entries and leaves the skill
   files. Before it writes a skill file, Rafu reads the file again and stops if it changed after the review. Cursor
   gets no skills (Rafu knows no skills folder for it). Claude Code and Codex get Rafu's tools at each Ensemble start,
   so they have no tool entry to connect.
5. **One shared agent check.** The pane, the command palette and the notice use one availability store. It runs again
   only when its result is older than 10 minutes, or on Check Again. Showing the pane starts no other process.
6. **Starting an agent in the pane may be one always-visible glyph.** A primary action (Start) may always show.
   "Quiet until hover" stays the rule for secondary controls.
7. **Profiles start in an Agent Terminal.** The profile rows in the pane and the command palette ("Agent Terminal:
   Claude Code · Personal") start an Agent Terminal with that profile. The only environment change is the one folder
   variable (`CLAUDE_CONFIG_DIR` or `CODEX_HOME`) and the remove list of the decision about agent profiles. A missing
   folder stops the start with a message; Rafu never falls back to the default account. The tab reads "Claude Code ·
   Personal". The Agent Terminal sheet still starts the default account. Activity, Up next, Agent History and the
   first-run notice still use the default account's files, and the row says so: "Activity and Up next use your default
   account."
8. **First-run notice (a bounded read at agent start).** When an agent starts and is not connected, the terminal shows a
   one-line strip with Connect…. It shows once for each agent and need (`<agent>.setup`, `<agent>.tools`; at most five
   keys stored in `agentConnectNotice.shown`), and the switch `agentConnectNotice.enabled` (default on) turns it off.
   It runs only when Rafu started the agent or the foreground process is the agent. It does one bounded read of that
   agent's hook and skill files (and `~/.gemini/config/mcp_config.json` for Antigravity in an Ensemble terminal): no
   symbolic link, at most 1 MB, regular files only, off the main actor, nothing logged. It writes nothing; Connect
   opens the pane's combined review. A terminal that runs a profile gets no notice, because the files that Rafu reads
   belong to the default account.
9. **A new link reason.** `list_connections` gives `linkReason: tools_not_connected` for an Antigravity terminal in an
   Ensemble whose tool entry is not connected. The agent must tell the user to connect it in Rafu; it must not retry or
   restart the terminal.

## Alternatives considered

- **Leave the pieces in Settings.** This is the state that the change replaced; the handoff gives no further reason.
- **A Connect button for each piece.** Replaced by the combined Connect, so "Connected" cannot mean "half connected".

## Consequences

- Hook and skill files are now read in three cases: when the pane shows (at most once in 10 minutes), when an agent
  starts with the notice on (once for each agent and need), and at Connect or Disconnect.
- Two parts still use the default account only when a profile runs: activity and Up next, and the notice.
- Old documents that say "Settings ▸ Agents ▸ Activity tracking" describe where the control was; the pane is the place now.

## Revisit trigger

A request to apply a profile to hooks and Up next; a new agent with its own setup pieces; a second kind of notice.

## Amendment 2026-12-07: one exception to the reviewed setup change, and Start on Ensemble for every agent

1. **Exception to decision 4 ("one review sheet").** Rafu re-points its own Antigravity tool entry with no review
   sheet, at launch and after "Move and Restart", only when the entry names a Rafu app that is gone or temporary (see
   the amendment of the same date in [`0050`](0050-antigravity-as-a-supported-agent.md) for the exact conditions, and
   the decision record about app updates ([`0058`](0058-app-updates-with-sparkle-and-signed-releases.md)) for the shared
   rule). After a re-point the integration status refreshes (`AgentIntegrationStatusStore.refresh(.antigravity,
   includeTools: true)`), so the Agents pane does not keep "Needs update" for an entry that is correct again. Connect
   and Disconnect still always show a review.
2. **Decision 6 (starting an agent in the pane) now covers each launchable agent.** "Start on Ensemble", the drag of
   the row onto a board, and the main Start button with an Ensemble selected work for each installed, launchable agent
   of the roster, not only Claude Code and Codex. Claude Code and Codex keep their account choice (Default or a
   profile); the other agents have no account. A process still starts only in a visible terminal node. This record had
   no sentence that limited Start on Ensemble to two agents, so this changes no earlier text; it is recorded because
   the Agents pane is the place of the decision. See [`agents-pane-and-connect.md`](../references/agents-pane-and-connect.md).

## Amendment 2026-12-07: Grok Build replaces the Cursor CLI row

On the user's direction. Decision 4 says "Cursor gets no skills" and that Antigravity is the only agent with a tool
entry. Both lines change for the roster: the row "Cursor CLI" is now "Grok Build" (see the amendment of the same date
in [`0018`](0018-conductor-external-agent-orchestration.md)). The combined Connect of Grok Build has these parts, in
one review sheet:

1. **Activity.** Rafu's own hook file `~/.grok/hooks/rafu.json` (`rafu-lightning.json` for Rafu Lightning;
   `GROK_HOME` is honoured). Rafu owns the whole file.
2. **Answers from Up next.** An opt-in answer hook entry with its own review, Connect and Disconnect (see the
   Grok Build amendment in [`0042`](0042-answer-agent-requests-from-up-next.md)).
3. **Rafu tools.** One reviewed `[mcp_servers.rafu]` table in `~/.grok/config.toml`, so Antigravity is no longer the
   only agent with a tool entry (see [`0060`](0060-grok-build-receives-ensemble-messages.md)).
4. **Removal of the old Cursor entries.** Rafu's old entries in `~/.cursor/hooks.json` are removed only inside this
   reviewed Connect, as a second section. The removal makes a backup, checks the bytes again before the write and
   refuses a symbolic link. Each app copy removes only the entries of its own helper.

Stored state with the old Cursor id moves once to the Grok Build id (guard `rosterMigration.grokBuild.done`).
Grok Build is not a hand-off target in Agent History. Details: [`grok-build-cli.md`](../references/grok-build-cli.md).

## Related paths

`Sources/RafuApp/Agents/`, `Sources/RafuApp/AgentProfiles/`, `Sources/RafuApp/AgentTracking/`,
`Sources/RafuApp/Terminal/AgentTerminalLaunchService.swift`, `Sources/RafuApp/Canvas/Domain/CanvasLinkState.swift`,
`Sources/RafuApp/Settings/ConductorSettingsTab.swift`.
