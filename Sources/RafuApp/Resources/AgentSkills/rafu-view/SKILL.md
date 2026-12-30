---
name: rafu-view
description: Show native views (tables, charts, stats, checklists, file links) on a Rafu Ensemble with the view_render and view_update tools, or by voice with show_view. Use with the json-render-swift-use skill for the spec language and charts.
---

# Views on a Rafu Ensemble

Read the installed `json-render-swift-use` skill for the spec language, the standard components and the charts. This file adds only what is Rafu-specific. The `view_render` tool description lists the exact component vocabulary of this Rafu version. [references/components.md](references/components.md) gives the exact props and item shapes of every Rafu component below.

Do not read Rafu's source code. Use these skills and the tool description. If a prop is unclear, render a small spec and read the validator error.

## Tools

- `view_render { title?, spec, near? | x?, y? }` adds a view card. `spec` is `{root, elements, state?}`, at most 48 KiB per call; grow it with `view_update` patches. The result has `node_id`.
- `view_update { node_id, spec | patches | reset: true }`. Give exactly one. `patches` is JSON Lines, one `{op, path, value}` per line, against the current spec. A changed spec resets the view's state. Use `node_update` to rename or move the card.
- Voice: `show_view` takes the same spec keys flat beside `title`, `node` and `reset`.
- Voice: `compose_view { prompt, context?, title?, near? }` asks Rafu to compose a view from the board data it already has; Rafu picks and arranges its own parts with the OpenAI Decisions API and the user's key. It runs only when called, never after a failed `show_view`. Agents in terminals do not have it.
- A card holds at most 256 KiB of spec and an Ensemble at most 50 views.

## Rafu components

FileLink{path,line?,label?} · CardLink{node,label?} · TerminalStatus{node} · AgentStatus{node} · DiffSummary{files} · IconLibraryIcon{pack,icon,size?} · KeyValue{items} · Timeline{events} · Stat{label,value,delta?,unit?,intent?} · Markdown{text} · Mermaid{source} · Code{text,language?} · Callout{kind?,title?,text?} · Checklist{title?,items} · Questions{title?,items} · FileTree{title?,entries} · Figure{src?,caption?,title?}

`path` is relative to the workspace root. `node` is a node id or title from `ensemble_describe`. Item shapes (`items`, `events`, `files`, `entries`) are in [references/components.md](references/components.md).

## Actions you may name in `on`

`open_file {path, line?}`, `focus_node {node}`, `open_url {url}` (https only; Rafu asks the user), and the built-in state actions: `setState`, `pushState`, `removeState`, `validateForm`, `toggleState`, `incrementState`. Nothing in a view starts a process or types into a terminal.

## Agent control

- Off: refused. Tell the user; do not retry.
- Ask: the user approves in Rafu. The approval shows the title, the element count and the component types, never your text. A `pending_approval` result has a `request_id` for `action_status`.
- Allow: runs at once.
- Every view change is one undo step, and the notice offers Undo.

## Errors

An invalid spec comes back as `Invalid value for "spec": …` with the validator's codes, element ids and types. Fix those elements and call again once. Do not resend the same spec.

## Images

`Image {src}` with an `https` source shows a placeholder until the user allows images from the web (for this Ensemble, for that host, or for all in Settings). Prefer workspace paths, and `data:` URLs for small icons.

## State and Reset View

The view's state is saved with the Ensemble and is reset when the spec changes. Keys that start with `_` and password inputs are never saved. The user has Reset View; `view_update { reset: true }` does the same.

## Good views

- One number: `Stat`. Rows: `Table`, with `rows` bound to state so you can patch them. A series: a chart. Steps: `Timeline`. Files: `DiffSummary` or `FileLink`.
- Keep a view under 60 elements. Put data in `state` and bind it; patch `/state/...` to update.
- See [references/examples.md](references/examples.md) for three complete specs.

## Tabs, segments and toggles do not switch content

`Tabs`, `ToggleGroup` and `ButtonGroup` only show which item is selected. They do not hide or show their children. If you put one section per tab under `Tabs` and stop there, every section shows at once and a tab click changes nothing.

To switch content, do both:

1. Bind the control's value to state: `"value": {"$bindState": "/tab"}`, and put the first value in `state` (`"tab": "todo"`).
2. Give each section a `visible` rule for its own value: `"visible": {"$state": "/tab", "eq": "todo"}`.

```json
{"root": "tabs",
 "state": {"tab": "todo"},
 "elements": {
  "tabs": {"type": "Tabs",
   "props": {"tabs": [{"label": "To do", "value": "todo"}, {"label": "Done", "value": "done"}],
             "value": {"$bindState": "/tab"}, "variant": "segmented"},
   "children": ["todo", "done"]},
  "todo": {"type": "Checklist", "props": {"items": {"$bindState": "/todo"}},
   "visible": {"$state": "/tab", "eq": "todo"}},
  "done": {"type": "Checklist", "props": {"items": {"$bindState": "/done"}},
   "visible": {"$state": "/tab", "eq": "done"}}}}
```

`defaultValue` alone selects a tab but switches nothing. Use the bound `value` and the `visible` rules.
<!-- rafu:reply-views -->

## Rich views in a reply

Rafu Chat can show a view in your reply. Use the smallest one: text; then one of the blocks below; then a rich view, only for tabs, a table to sort, a chart with much data, or a form.

1. Call `reply_view { title, spec }`. It takes the spec language of `view_render`. The result has a name.
2. Write the answer in a sentence. Then write this block at the left edge, with that name. Without it the user does not see the view.

```rafu
view: Release state
k7m2q-9xdp4
```

- One view is open at a time. It closes when the user writes to you, when you make a new view, or when you stop.
- While you work, change it with `reply_view { name, patches }`. Patch `/state/...`; then the user keeps the tab and the filter.
- A form: bind each input to `/state`, and give one `Button` the action `draft_answer {fields: [{label, value: {"$state": "/form/x"}}]}` (1 to 8 fields). It puts the answer in the message field of the user. Nothing is sent, so do not wait: end your turn.
- Bars with long names: `BarChart` with `"orientation": "horizontal"`. Put the unit of a `Stat` in `unit`, not in `value`.
- Not available: `Dialog`, `Drawer`, `Popover`, `Carousel`, `Image`, `Figure`, `Mermaid`, `CardLink`, `TerminalStatus`, `AgentStatus`, `IconLibraryIcon`, password inputs, `focus_node` and `open_url`.
- An error names the element and the reason. Correct it and call again once. If it fails again, write text. "This view is closed" means: make a new view.

## Blocks in a reply

For less than a rich view, write a `rafu` block. No tool call is necessary. The first line is `kind: title`. Then one row for each line, with ` | ` between the cells, no empty line, and nothing before the row. A mark can start a row: `+` good or done, `x` bad, `!` warning, `>` now or recommended (one for each block), `-` not started, `~` changed. At most 6 blocks in a reply and 200 bytes in a cell. If a rule is broken, the user sees the source.

```rafu
facts: Release
Version | 0.1.41
+ Tests | 8611 passed
```

- `facts`: 2–12 rows, label | value. Marks `+`, `x`, `!`.
- `tests`: first the counts, `212 passed | 1 failed | 0 skipped | 41 s`; then up to 12 problems with `x` or `!`: `x keepsTheTab | expected 2, got 1 | Tests/TabTests.swift:40`.
- `steps`: 2–12 rows, text | note, each with `+`, `>`, `-`, `x` or `!`: `> Sign the app | 2 min`.
- `files`: 1–24 rows, path | lines | note, each with `+` new, `~` changed or `-` deleted: `~ Sources/App.swift | +42 -7 | new menu`.
- `compare`: a head row, `Option | Speed | Risk`; then 2–8 rows of the same 2–5 cells: `> SQLite | fast | low`.
- `chart`: 2–12 rows, label | number and unit, one unit for all, no number below zero: `Debug | 32 s`.
- `timeline`: 2–16 rows, time | title | note, a mark is optional: `x 09:14 | Tests failed | 2 of 8611`.
- `choice`: the title is the question; 2–6 answers, id | label | note: `> a | Beta | testers only`. The answer of the user goes into the message field.
- `link`: 1–4 rows, title | an https address or a path of the project | note: `The plan | docs/plan.md`.
- `show`: 1–12 rows, path | caption: `/tmp/shot.png | The start page`. `~` on exactly two rows makes a pair, before and after.

### Pictures in a reply

Rafu Chat shows a local picture in your reply. One picture: a normal Markdown picture with its absolute path, `![The start page](/tmp/shot.png)`. Several pictures with captions, or a pair to compare: a `show` block. If you have a tool that sends files to the user (Claude Code: `SendUserFile`), use the tool and do not write the block too. Save pictures in the project or in a temporary folder: they show at once. Rafu shows only the name of a file in a hidden folder, and it never loads a picture from the web.

[references/examples.md](references/examples.md) has one full block of each kind.
<!-- /rafu:reply-views -->
