# The mascot in 3D

These scripts build Rafu as a ball of yarn in Blender, and make the files that
the app draws in Up next, in the notch strip and on the board
(`Resources/Mascot/3D`). The app build does not run them.
They need Python 3.13 and three packages, in an environment outside the
repository:

```bash
uv venv --python 3.13 /tmp/rafu-mascot
uv pip install --python /tmp/rafu-mascot/bin/python bpy==5.3.1 numpy pillow
/tmp/rafu-mascot/bin/python script/mascot/render_layers.py Resources/Mascot/3D
/tmp/rafu-mascot/bin/python script/mascot/preview_layers.py /tmp/rafu-moves.png
/tmp/rafu-mascot/bin/python script/mascot/export_models.py /tmp/rafu-mascot-models
```

| Script | What it does |
|---|---|
| `build_mascot.py` | Builds the model from the numbers in `NotchMascotGeometry.swift` |
| `moves.py` | Every move, as numbers: idle, walk, jump, duck, roll, shake, nap, work in one place, needs you, reply ready |
| `studio.py` | Lights and camera; renders one face to a picture |
| `render_layers.py` | Renders the still layers, and writes `layers.json` and `moves.json` |
| `preview_layers.py` | Draws the moves from the layers the way the app does, without a Mac |
| `export_models.py` | Writes a `.blend`, one USDZ for each move, and one GLB with all the moves |

To change only a move, edit `moves.py` and write the table again. This takes a
second and does not start Blender:

```bash
python3 script/mascot/moves.py Resources/Mascot/3D/moves.json
```

`swift test` runs `moves.py` and compares its table with the file in
`Resources`, so a change to only one of the two fails. It skips the comparison
when the Mac has no `python3`.

## The small ball

Up next draws `ball` at 88 points. At 18 to 44 points its strands are less than a
pixel wide, so the strip, the board and the Live Activity draw `ball-small`: the
same ball with thick strands. `SMALL_STRAND` in `build_mascot.py` is the distance
between two of them. The small ball also has three mouths of its own
(`small_mouths`: idle, working and needs you), wider and thicker than those of Up
next. The smile of a ready reply is the same picture. To change the strands or a
mouth, edit the numbers, then render only these four layers and the four pictures for the Live Activity (`Resources/Mascot/Stills`):

```bash
/tmp/rafu-mascot/bin/python script/mascot/render_layers.py "$PWD/Resources/Mascot/3D" --small
RAFU_YARN_STILLS="$PWD/Resources/Mascot/Stills" \
  ./script/test.sh --filter LiveActivityYarnStillTests
```

To compare distances first, make a copy of `Resources/Mascot/3D` for each one,
with the number as its name, and render into it with `--small NUMBER`. Then
`RAFU_YARN_CANDIDATES=<folder of the copies>` with `RAFU_YARN_PICS` (below) and
`--filter NotchMascotSmall` writes `yarn-small-candidates.png`.

## Pictures

To see what macOS draws, write the labelled sheets. `preview_layers.py` is a
copy of the drawing code; the sheets come from the drawing code itself:

```bash
RAFU_YARN_PICS="$PWD/docs/plans/look-and-feel/comparisons" \
  ./script/test.sh --filter 'NotchMascotYarnPictureTests|NotchMascotSmall|LiveActivityYarnStill'
```

This writes `yarn-*.png` and prints the contrast in each theme and the
cost of one frame. Without the variable the tests write no file.

Do not add the `.blend`, USDZ or GLB files to `Resources/`: the app bundle copies
that whole folder, and the app does not read them.

When you change the geometry in Swift and in the SVG files, change
`build_mascot.py` too, then render the layers again.
See [the notch companion note](../../docs/references/notch-companion.md).
