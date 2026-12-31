# The Customize live preview from real views

- Applies to: `Sources/RafuApp/Settings/Customize/Preview/`, `Support/RafuPreviewPart.swift`, and every lane
  that adds an appearance option.
- Last verified: 2026-12-26, macOS 27.3, on `main` at `2889a35c`.

## Rule or observed behaviour

The preview on the Customize page hosts the **real** views — activity rail, file tree, note card, connection
lines, Ensemble bar, chat rows, composer — in a separate `NSHostingView` that takes no click and no focus and
is hidden from VoiceOver. A stand-in is used only for the live terminal, the live editor and the status bar.

**Rules for a lane that adds an option.**

- Read the new option from the environment, never from a global store, so that the preview can show another
  value in the same process.
- Mark the view with `.previewPart(...)` (`RafuPreviewPart`: rail, sidebar, titleRow, editor, terminalCard,
  otherCard, noteCard, links, boardBar, emptyBoard, chatRows, composer, modelPicker, chatAgents). The frames
  live in `RafuPreviewPartFrames`, keyed by the named coordinate space `rafuPreviewWindow`; more than one
  view may report the same part and the oldest report counts. In the app the frames object is absent and
  `previewPart` adds no view at all.
- Add one line to the values test.

**The seams the real views needed.** Each one is small and named:

- board store `usesDisk: false` — without it the Ensemble bar makes a folder and a lock file;
- card shell: values from the environment in place of a terminal controller;
- model picker `takesFocus: false`;
- title row `workspaces: nil`;
- dot grid as a view of its own.

**A file read or a process start in a hosted view makes the sandbox test fail.** The guard is the kernel
sandbox, not a spy: `PreviewSandbox.enter()` denies `process-fork`, `process-exec*`, `network*` and
`file-write*` with SIGKILL and denies reads under the home folder, then draws the page. Two facts about it:

- `sandbox_init` works **one time for each process**, so the check must run in a Swift Testing **exit test**,
  which has a process of its own and from which nothing can remove the sandbox. `PreviewSandbox.isAvailable`
  calls `sandbox_check` first and skips when the tests already run inside a sandbox.
- The profile must still allow a few writes, or the draw itself dies: `/dev`, the per-process Metal shader
  cache, `IntlDataCache.le`, and write **data** under `Resources` (the image loader asks for write access to
  the icons). Reads stay open for the test bundle, `Resources`, the folder lists that `getcwd` needs, and
  `~/Library/Input Methods`.

**Memory is measured without the graphics pool.** The budget test reads `phys_footprint`
(`TASK_VM_INFO`), which does not hold what the GPU keeps, so the preview's measured cost is the app-side
cost only. Measured in Release while other builds ran: first draw 54 ms with a Rafu window already open
(170 to 196 ms in an almost empty process), +7 to +10 MB while the page is open, and the session, board,
sample and view all released at close. The budget in the plan is +40 MB and 200 ms.

**A picture test of the preview needs two rules together.** Wait until two drawings in a row are equal
**and** set the calm motion level. The first rule alone is not enough: with full motion the gold ring that marks the
changed part rests at full strength for a while and then fades, so two equal drawings are not the end state. A test with the
first rule only failed 3 of 3 runs on its own (`stillPicture` in `CustomizeLivePreviewTests.swift`).

## Why it matters

The preview exists so that a person sees the real chrome and not a drawing of it. That only stays true while
every option is readable from the environment, and it only stays safe while no hosted view can touch the
disk, the network or a process.

## Reproduction or evidence

`Tests/RafuAppTests/AppearancePreview/PreviewSandbox.swift` (sandbox and rig) and
`CustomizeLivePreviewTests.swift` (parts, scenes, budget).

## Verification

```bash
./script/test.sh --filter CustomizeLivePreviewTests
```

Run it with the normal home folder. The sandbox of `PreviewSandbox` blocks reads below `NSHomeDirectory()`. With
`CFFIXED_USER_HOME` set to a folder that does not contain the checkout, a read of `Package.swift` is allowed, and
"The detector finds a process start, a file read, a file write and a socket" fails (2026-12-31).

## Related code, ADRs, and phases

`Sources/RafuApp/Settings/Customize/`, `Sources/RafuApp/Canvas/Integration/WorkspaceCanvasStore.swift`
(`usesDisk`); [`appearance-options.md`](appearance-options.md),
[`offscreen-view-pictures.md`](offscreen-view-pictures.md); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
