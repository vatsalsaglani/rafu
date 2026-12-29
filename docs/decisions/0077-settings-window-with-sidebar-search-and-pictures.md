# ADR 0077: The Settings window has a sidebar, a search and preview pictures

## Status and date

Accepted, 2026-12-29 (user direction). The implementation is merged and reviewed. The hand checks in the running
app are pending.

## Context

The Settings window had a top bar with 10 tabs. A row was hard to find, a row did not show its effect, and one
setting could show in two places. Three structures were drawn in a prototype
(`docs/plans/look-and-feel/settings/index.html`): a sidebar (A), a top bar (B) and an overview page (C).
The user chose the sidebar on 2026-12-29.

## Decision

1. **A sidebar with 4 groups and 11 pages** replaces the top bar with 10 tabs. Groups: Rafu (General, Appearance,
   Notch & Island), Agents (Agents, Ensemble, Usage), Voice (Voice, Meetings), System (Providers & keys, Language
   Servers, Permissions). The window stays the standard `Settings` scene, 900 pt wide, 640 pt at least. Below
   900 pt the sidebar shows icons only.
2. **One registry of rows** (`Sources/RafuApp/Settings/Registry/`) holds the name, page, section, marks, details,
   old name and search words of each row. The page, the search and the link rows read it, so their names agree.
   The options of the Appearance page come into the search from the list that the page draws.
3. **One home for each setting.** A second page shows a link row: the value now and a button to the home row. It
   has no switch.
4. **Each picture calls the real policy** with the stored values and a fixed sample. A picture has no copy of a
   rule. A test compares the words of the picture with the policy.
5. **Hover shows a preview and stores nothing.** The picture shows a "Preview" mark.
6. **Marks** show "Leaves this Mac", cost ("Costs money" or "Uses your agent's plan"), risk and "when it applies"
   (for example "After restart"). A mark has an icon and words, never a colour alone.
7. **New confirmations** before Rafu removes a provider, an API key or a custom language server, and before it
   uninstalls a language server.

The change is a change of the interface. The implementation plan required that no stored key, value or default
changes; a test pins the keys.

## Alternatives considered

- **Top bar (structure B).** Rejected by the user's choice. Eleven pages do not fit well in one row.
- **Overview page (structure C).** Rejected by the user's choice. It adds one step before each setting.
- **A native `List(selection:)` in the sidebar.** Not used: it paints its selection in the system accent colour and
  ignores the theme tint. The rows are buttons, and the code adds the arrow keys, the letters and VoiceOver
  selection.

## Consequences

- A new setting needs a `SettingsRowID`, a registry entry and a row on its page.
- A picture changes when its policy changes. A lane that adds a picture must move a rule to the policy, not copy it.
- A user with a saved window of the old 780 pt width gets the 900 pt width.
- Texts that agents read keep their names: "Allow Full access agents" and "Allow agents to read your meetings".

## Later

A count beside a category for "not ready", a "Changed by you" mark with a reset, and a privacy page. The registry
also has a row for a Full Disk Access card that the app does not show yet; it needs a security review first.

## Revisit trigger

The sidebar no longer holds the pages at the largest text size, or a native sidebar list takes the theme colour.

## Related paths

- Reference: [`../references/settings-surface.md`](../references/settings-surface.md)
- Plan: [`../plans/look-and-feel/README.md`](../plans/look-and-feel/README.md)
- Code: `Sources/RafuApp/Settings/` (`Frame/`, `Shared/`, `Registry/`, `Pages/`, `Pictures/`)
