# rafu-view examples

Three complete `spec` objects for `view_render`. Each is valid against the Rafu catalog vocabulary in the `view_render` tool description.

## A row of stats

```json
{
  "root": "row",
  "elements": {
    "row": { "type": "Stack", "props": { "direction": "horizontal", "gap": "md" }, "children": ["tests", "time"] },
    "tests": { "type": "Stat", "props": { "label": "Tests", "value": { "$state": "/tests" }, "intent": "good" }, "children": [] },
    "time": { "type": "Stat", "props": { "label": "Duration", "value": { "$state": "/seconds" }, "unit": "s" }, "children": [] }
  },
  "state": { "tests": 412, "seconds": 38 }
}
```

## Failing tests by suite, bound to state

`columns` are header labels and `rows` is a 2D array of cell strings. Patch `/state/rows/N` later with `view_update` to change one row.

```json
{
  "root": "card",
  "elements": {
    "card": { "type": "Card", "props": { "title": "Failing tests" }, "children": ["table"] },
    "table": {
      "type": "Table",
      "props": { "columns": ["Suite", "Failing"], "rows": { "$state": "/rows" }, "sortable": true },
      "children": []
    }
  },
  "state": { "rows": [["Voice", "2"], ["Board", "1"]] }
}
```

## A change summary with file links

```json
{
  "root": "card",
  "elements": {
    "card": { "type": "Card", "props": { "title": "This change" }, "children": ["diff", "entry"] },
    "diff": {
      "type": "DiffSummary",
      "props": { "files": [{ "path": "Sources/App/Main.swift", "added": 12, "removed": 3 }] },
      "children": []
    },
    "entry": { "type": "FileLink", "props": { "path": "Sources/App/Main.swift", "line": 40, "label": "Start here" }, "children": [] }
  }
}
```
<!-- rafu:reply-views -->

## Blocks in a reply

One correct block of each kind. The rules are in SKILL.md, "Blocks in a reply".

```rafu
facts: Release
Version | 0.1.41
+ Tests | 8611 passed
```

```rafu
tests: Unit tests
212 passed | 1 failed | 0 skipped | 41 s
x keepsTheTab | expected 2, got 1 | Tests/TabTests.swift:40
```

```rafu
steps: Release
+ Build
> Sign the app | 2 min
- Publish
```

```rafu
files: Changes
~ Sources/App.swift | +42 -7 | new menu
+ Tests/AppTests.swift | +30 -0
```

```rafu
compare: Store
Option | Speed | Risk
> SQLite | fast | low
Files | slow | low
```

```rafu
chart: Build time
Debug | 32 s
Release | 74 s
```

```rafu
timeline: Today
09:10 | Build started
x 09:14 | Tests failed | 2 of 8611
```

```rafu
choice: Which channel?
> a | Beta | testers only
b | Stable | all users
```

```rafu
link: Read more
The plan | docs/plan.md
The report from the worktree | /Users/me/app-fix/docs/report.md:12
```

```rafu
show: The toolbar
~ shots/toolbar-before.png | Before
~ shots/toolbar-after.png | After
```

### Common mistakes

- Wrong: a `tests` block with a row for each suite, `Core | 41 passed`. Right: `facts` with these rows.
- Wrong: a `chart` with `107 s` and `2 min`. Right: `107 s` and `120 s`.
- Wrong: a `compare` head of 2 cells above rows of 3 cells. Right: the same number of cells in each row.
- Wrong: a bar at the end of a row, or an empty line in the block. Right: nothing after the last cell, and no empty line.

Wrong: the counts are in the title, and each row ends with a bar.

```text
tests: 136 passed | 0 failed | panel tests
! PanelTests.hold | slow |
```

Right:

```text
tests: Panel tests
136 passed | 0 failed
! PanelTests.hold | slow
```

Wrong: the ids of the answers are missing.

```text
choice: Which channel?
- Beta
- Stable
```

Right:

```text
choice: Which channel?
beta | Beta
stable | Stable
```
<!-- /rafu:reply-views -->
