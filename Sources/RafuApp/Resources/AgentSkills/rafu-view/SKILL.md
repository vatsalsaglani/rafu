---
name: rafu-view
description: Show the user things as native views in Rafu. Use it without being asked whenever a chat reply shows or compares pictures, screenshots, sounds, videos, changed files, test results, steps, options or numbers, and for tables, charts, stats, checklists and file links on a Rafu Ensemble (the view_render and view_update tools) or by voice (show_view). Use with the json-render-swift-use skill for the spec language and charts.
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

For less than a rich view, write a `rafu` block. No tool call is necessary. A broken block costs the user the view: they see its source as text, and nobody tells you.

```rafu
facts: Release
Version | 0.1.41
+ Tests | 8611 passed
```

The fence lines are exactly ` ```rafu ` and ` ``` `, at the left edge: not in a list, not in a quote, nothing after `rafu`. The first line is `kind: title`. Then one row for each line, with ` | ` between the cells. A mark and a space can start a row: `+` good or done, `x` bad, `!` warning, `>` now or recommended, `-` not started, `~` changed. At most 6 blocks in a reply, 4,096 bytes in a block and 200 bytes in a cell.

- `facts`: label | value. `+ Tests | 8611 passed`
- `tests`: the first row has only the counts, `212 passed | 1 failed | 0 skipped | 41 s`. Then the problems, each with `x` or `!`: `x keepsTheTab | expected 2, got 1 | Tests/TabTests.swift:40`
- `steps`: text | note, each row with a mark. Several can have `>`. `> Sign the app | 2 min`
- `files`: path | lines | note, with `+` new, `~` changed or `-` deleted. `~ Sources/App.swift | +42 -7 | new menu`
- `compare`: a head row, `Option | Speed | Risk`, then rows with the same number of cells. `> SQLite | fast | low`
- `chart`: label | number and unit. One unit for all rows, and no number below zero. `Debug | 32 s`
- `timeline`: time | title | note. `x 09:14 | Tests failed | 2 of 8611`
- `choice`: the title is the question. 2 to 6 answers, id | label | note. `> a | Beta | testers only`. The answer of the user goes into the message field.
- `link`: title | path or https address | note. `The plan | docs/plan.md`
- `show`: path | caption. `/tmp/shot.png | The start page`. A picture shows in the reply. A sound (wav, mp3, m4a, aac, flac, aiff) gets a small player, and several sounds get the numbers 1, 2, 3, so the user can answer with a number. A video (mp4, mov, m4v; make an .mp4 from a .webm or .mkv file) opens beside the chat. `~` on exactly two pictures makes a pair, before and after. To let the user compare sounds, put them in one block, one row for each, with a short caption that names the difference. Finish the file before you write the block. Rafu plays only a file on this Mac, no web address, and nothing plays before the user presses Play.

**Paths.** A relative path starts at the folder where you started. In a Git worktree, or when the file is not below the folder where you started, write the absolute path. This holds for blocks, for links and for pictures.

### Common mistakes

- Wrong: `Release state` as the first line. Right: `facts: Release state`.
- Wrong: the block in a list, with space before the fence. Right: the fence at the left edge.
- Wrong: `tests: 136 passed, 0 failed`. Right: `tests: Unit tests`, then the row `136 passed | 0 failed`.
- Wrong: `- a | Beta` in a `choice`. Right: `a | Beta`.
- Wrong: `docs/plan.md` from a worktree. Right: `/Users/me/app-fix/docs/plan.md`.

### Before you send

1. The fence is at the left edge, and the block has an end line.
2. The first line is one of the 10 kinds, a colon, a space and a title.
3. Each row has ` | ` between its cells, and the cells of its kind.
4. The marks are at the start of the row, with one space after them.
5. Each path is right from the folder where you started, or it is absolute.

### Pictures in a reply

Rafu Chat shows a local picture in your reply. One picture: a normal Markdown picture with its absolute path, `![The start page](/tmp/shot.png)`. Several pictures with captions, or a pair to compare: a `show` block. If you have a tool that sends files to the user (Claude Code: `SendUserFile`), use the tool and do not write the block too. Save pictures in the project or in a temporary folder: they show at once. Rafu shows only the name of a file in a hidden folder, and it never loads a picture from the web.

[references/examples.md](references/examples.md) has one full block of each kind, and more mistakes.
<!-- /rafu:reply-views -->
