# The mascot in 3D

These scripts build Rafu as a ball of yarn in Blender, and make the files that
the app draws in Up next (`Resources/Mascot/3D`). The app build does not run them.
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
| `moves.py` | Every move, as numbers: idle, walk, jump, duck, roll, shake, nap, needs you, reply ready |
| `studio.py` | Lights and camera; renders one face to a picture |
| `render_layers.py` | Renders the still layers, and writes `layers.json` and `moves.json` |
| `preview_layers.py` | Draws the moves from the layers the way the app does, without a Mac |
| `export_models.py` | Writes a `.blend`, one USDZ for each move, and one GLB with all the moves |

To change only a move, edit `moves.py` and write the table again. This takes a
second and does not start Blender:

```bash
python3 script/mascot/moves.py Resources/Mascot/3D/moves.json
```

Do not add the `.blend`, USDZ or GLB files to `Resources/`: the app bundle copies
that whole folder, and the app does not read them.

When you change the geometry in Swift and in the SVG files, change
`build_mascot.py` too, then render the layers again.
See [the notch companion note](../../docs/references/notch-companion.md).
