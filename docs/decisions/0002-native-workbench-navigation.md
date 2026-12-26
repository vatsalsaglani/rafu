# ADR 0002: Use one native workbench navigator and editor-hosted details

- **Status:** Accepted
- **Date:** 2026-07-13

## Context

The pre-first-commit shell placed Files permanently on the left and Git in a
permanent right inspector. Hands-on review showed duplicated sidebar controls, a
compressed principal-toolbar icon, cramped Git content, weak tabs, and no natural
home for workspace search, history, branch workflows, or arbitrary editor splits.
The initial product scope has expanded to require those capabilities before the
first public push.

Three deliberately different interface proposals were compared: minimal native
chrome, a fully dockable workbench, and a familiar VS Code/Zed/GitHub Desktop
workbench. All converged on editor-hosted diffs, recursive splits, and one
authoritative file selection. They differed mainly on permanent navigation.

## Decision

Rafu uses one primary **Navigator** that switches between Files, Search, and
Source Control. A narrow activity strip selects the mode but never duplicates the
system sidebar toggle. The Navigator may be placed on the leading or trailing
edge. Contextual detail can appear opposite it, but Git is not permanently
confined to a right inspector.

Editor tabs, diffs, Markdown previews, and search-result previews are all editor
items hosted by recursive horizontal/vertical editor groups. File identity is
authoritative across the active tab and Files selection. The native window title
and active tab identify the file; no `.principal` toolbar icon is shown.

The default remains restrained: Files Navigator, one editor group, and no detail
pane. Power features appear when invoked.

## Note 2026-11-15: no panel close button

The panel `×` was a second sidebar toggle, which this decision forbids, and it
is removed. The active rail icon is now the in-panel way to hide the sidebar:
tooltip "Hide <Panel>", VoiceOver value "Selected, sidebar shown" (plus the
attention count). ⌘B and the titlebar button are unchanged. See ADR 0031 §i and
[`sidebar-panel-anatomy-and-terminal-rows.md`](../references/sidebar-panel-anatomy-and-terminal-rows.md).

## Note 2026-11-19: Ensembles panel

The Navigator gains a sixth mode, `WorkspaceNavigatorMode.ensemble` (raw value
`"ensemble"`, title "Ensembles"). It sits after Terminals and before History. It
lists the workspace's Ensembles and, when an Ensemble tab is selected, that
board's nodes. This adds a mode; it does not change the decision. The activity
strip stays icon-only, and there is still one system sidebar toggle. ⇧⌘E and the
palette entry "Show Ensembles" show the panel. An older build decodes the unknown
raw value to `.files` through the tolerant decoder, so no migration is needed.
Merged as 411c450 (commit 721c8c5). Details:
[`sidebar-panel-anatomy-and-terminal-rows.md`](../references/sidebar-panel-anatomy-and-terminal-rows.md),
"Ensembles panel".

## Amendment 2026-12-26: the strip may be a centred pill with three open states

Round 1 of the look-and-feel plan built the sidebar pill. The decision text above
does not change: the Navigator is still one quiet, icon-only activity strip with
editor-hosted details, and there is still **one** system sidebar toggle.

What the amendment adds:

- The strip may be drawn as a **centred pill** (36 pt wide, 5 pt from the window
  edge; a closed pill takes a 38 pt column, so the editor starts 46 pt from the
  edge). The icons and their order do not change.
- The sidebar has three open styles, chosen by `appearance.sidebar.style`:
  **Float** (the panel lies over the editor), **Grow** (pill and panel are one
  surface, and the editor moves aside) and **Dock** (today's behaviour, and the
  default). Each style works on the left and the right edge.
- A floating or grown sidebar is either a **peek** (over the editor) or
  **pinned** (beside it). The window decides: when the pane is wider than the
  editor's 472 pt minimum allows, it cannot pin and shows a peek instead
  (`WorkbenchSidebarLayout.widestPinned`).
- A **pin button** sits in the header of each panel, and only in a floating or
  grown sidebar (`RafuSidebarPinButton`, 22 pt, "Keep Sidebar Open"). This is
  not a second sidebar toggle: it changes where the open sidebar stands, never
  whether it is shown, and it is disabled while the window is too narrow.
  The one system toggle (⌘B and the titlebar button) keeps its sole ownership
  of visibility; its tooltip now reads "Keep Sidebar Open" from a peek that can
  pin (see the amendment of the same date in ADR 0043).

The default stays Dock and pinned, so with all defaults nothing changes.
Details: [`appearance-options.md`](../references/appearance-options.md) and
`Sources/RafuApp/Views/WorkbenchSidebarLayout.swift`.

## Alternatives considered

- Keep Files left and Git permanently right. Simple, but permanently sacrifices
  width and leaves Search/History without a coherent home.
- Fully dock every tool pane. Flexible, but too much layout machinery and choice
  for Rafu's focused premise.
- One modal Navigator with no activity strip. Most compact, but less discoverable
  for users arriving from VS Code, Zed, GitLens, and GitHub Desktop.

## Consequences

- `WorkspaceSession` needs explicit Navigator, command, restoration, and editor
  layout state rather than accumulating unrelated booleans.
- Git change clicks open titled side-by-side diff editor items.
- The prior AGENTS guidance requiring one Files/Changes container is superseded.
- Arbitrary splits require drag/drop targets, focused group routing, empty-group
  collapse, and versioned restoration.
- The activity strip is intentionally the only nonstandard permanent chrome and
  must remain visually quiet, accessible, and icon-only with tooltips.

## Revisit trigger

Revisit if measured window-width, accessibility, or usability evidence shows the
activity strip costs more clarity than it provides.

## Related material

- `docs/plans/phases/pre-initial-push-workbench.md`
- `Sources/RafuApp/Views/WorkspaceWindowView.swift`
- `Sources/RafuApp/Models/WorkspaceSession.swift`

