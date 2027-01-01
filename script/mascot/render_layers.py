"""Renders the mascot as the still layers that the app moves.

    python render_layers.py OUTPUT_FOLDER
    python render_layers.py OUTPUT_FOLDER --small [STRAND]
    python render_layers.py OUTPUT_FOLDER --dye

The second form renders only the layers for 18 to 44 points: `ball-small`, the
ball with thick strands, and the three `mouth-...-small`. It leaves the other
files as they are. STRAND is for a comparison;
the value in use is SMALL_STRAND in build_mascot.py.

The third form renders only `dye` and `dye-small`, the maps for the yarn that
evolved. They have the edges of `ball` and `ball-small`, pixel for pixel. Red,
green and blue are `dye_at` in build_mascot.py, not colours.

Each layer is a front view of one part of the round ball, cut to its edges.
layers.json gives the place of each picture in ball space: design points from
the centre of the ball, y down. Tinted layers hold only light and shade; the
app multiplies them by a theme colour.

The light on the ball is in two layers, so it can roll. `ball` is the yarn in
even light, and turns. `shade` is the light of the room, and does not.
"""
import json
import os
import sys
import tempfile

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mascot as m  # noqa: E402
import moves  # noqa: E402
import studio  # noqa: E402

LIT = 0.93             # the light on a white part that shows its theme colour unchanged
LIFT = 1.35            # the brightest light kept, over LIT; RafuMascotLight.lift repeats it
SHADOW = 0.45          # how much of the shadow round the eyes and mouth stays
RELIEF = 1.15          # how deep the strands look
SMALL_RELIEF = 1.9     # the same for the thick strands
SPAN = 680             # the side of the square that is rendered, in design points
FINE = 2               # rendered pixels for each saved pixel
SCALE = 0.5            # saved pixels for each design point


def objs(names):
    out = []
    for n in names:
        o = bpy.data.objects[n]
        out += [x for x in [o, *o.children_recursive] if x.type == "MESH"]
    return out


def setup(strand):
    m.clean()
    m.build()
    o = bpy.data.objects
    m.small_ball(o["Ball"], bpy.data.materials["Body.Core"], strand)
    m.small_mouths(o["Ball"], bpy.data.materials["Ink"])
    o["Squash"].scale = (1, 1, 1)
    # A smooth ball takes the light of the room, and the shadows of the face.
    m.child("Smooth", *m.core(m.R), bpy.data.materials["Body"].copy(), o["Ball"])
    plain = o["Smooth"].data.materials[0]
    for link in list(plain.node_tree.links):
        if link.to_socket.name == "Normal":
            plain.node_tree.links.remove(link)
    size = round(SPAN * SCALE * FINE)
    sc = studio.setup(size, 48, 0, 0, ortho=True, transparent=True)
    sc.camera.data.ortho_scale = SPAN * m.S
    sc.camera.location.z = o["Ball"].location.z
    for mat in (*bpy.data.materials,):
        b = mat.node_tree.nodes["Principled BSDF"]
        if mat.name.split(".")[0] in ("Body", "Feet", "Rim", "Thread", "Blush", "Sparkle"):
            b.inputs["Base Color"].default_value = (1, 1, 1, 1)
            b.inputs["Emission Strength"].default_value = 0.25 if mat.name == "Sparkle" else 0
            b.inputs["Specular IOR Level"].default_value = 0.15
        elif mat.name == "Ink":
            b.inputs["Specular IOR Level"].default_value = 0.3
    o["Tail"].scale = (1, 1, 1)
    # A light at the camera looks the same whichever way the ball has rolled.
    head = bpy.data.lights.new("Head", "AREA")
    head.shape, head.size, head.energy = "DISK", 2.0, 1500
    o = bpy.data.objects.new("Head", head)
    o.location, o.rotation_euler = sc.camera.location, sc.camera.rotation_euler
    sc.collection.objects.link(o)
    return sc


def shoot(sc, show, hide=(), catch=(), even=False):
    """`show` is drawn; `hide` masks it; `catch` shows only the shadows on it."""
    shown, masked, caught = set(objs(show)), set(objs(hide)), set(objs(catch))
    for o in bpy.data.objects:
        if o.type == "LIGHT":
            o.hide_render = even != (o.name == "Head")
        elif o.type == "MESH":
            o.hide_render = o not in shown | masked | caught
            o.is_holdout = o in masked
            o.is_shadow_catcher = o in caught
    path = os.path.join(tempfile.mkdtemp(), "layer.exr")
    fmt = sc.render.image_settings
    fmt.file_format, fmt.color_mode, fmt.color_depth = "OPEN_EXR", "RGBA", "32"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    img = bpy.data.images.load(path)
    w, h = img.size
    px = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    os.remove(path)
    px = px.reshape(h, w, 4)[::-1]            # premultiplied, linear, top row first
    return px.reshape(h // FINE, FINE, w // FINE, FINE, 4).mean((1, 3))


def encode(x):
    x = np.clip(x, 0, 1)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055)


def straight(px):
    a = np.clip(px[..., 3:4], 0, 1)
    return np.where(a > 1e-4, px[..., :3] / np.maximum(a, 1e-4), 0), a


def light(px):
    rgb, a = straight(px)
    return (rgb @ np.array([0.2126, 0.7152, 0.0722]))[..., None], a


def grey(value, a):
    return np.concatenate([encode(np.repeat(value, 3, -1)), a], -1)


def write_layout(out, data):
    with open(f"{out}/layers.json", "w") as f:
        json.dump(data, f, indent=1, sort_keys=True)
        f.write("\n")


def dye_maps(sc, out, boxes):
    """Where each strand is on the gradient, in the edges of the two balls."""
    from PIL import Image, PngImagePlugin
    mat = bpy.data.materials.new("Dye")
    mat.use_nodes = True
    tree = mat.node_tree
    tree.nodes.clear()
    dye = tree.nodes.new("ShaderNodeAttribute")
    dye.attribute_name = "dye"
    glow = tree.nodes.new("ShaderNodeEmission")
    end = tree.nodes.new("ShaderNodeOutputMaterial")
    tree.links.new(dye.outputs["Color"], glow.inputs["Color"])
    tree.links.new(glow.outputs["Emission"], end.inputs["Surface"])
    for core in ("BallCore", "SmallCore"):
        mesh = bpy.data.objects[core].data
        m.write_dye(mesh, [m.dye_at(v.co / (m.R * m.S)) for v in mesh.vertices])
    for name, ball, yarn in (("dye", "ball", ["BallCore", "BallYarn", "BallThread"]),
                             ("dye-small", "ball-small", ["SmallCore", "SmallYarn"])):
        for o in objs(yarn):
            o.data.materials.clear()
            o.data.materials.append(mat)
        place, a = straight(shoot(sc, yarn, even=True))
        # Opaque, with the middle of the gradient where there is no yarn: the app
        # reads numbers, and the edge of the ball comes from the ball.
        place = np.where(a > .02, place, .5)
        box = boxes[ball]
        x, y = (round((box[k] + SPAN / 2) * SCALE) for k in "xy")
        w, h = (round(box[k] * SCALE) for k in ("width", "height"))
        px = np.round(np.clip(place[y:y + h, x:x + w], 0, 1) * 255).astype(np.uint8)
        info = PngImagePlugin.PngInfo()
        info.add(b"sRGB", b"\0")
        Image.fromarray(px, "RGB").save(f"{out}/{name}.png", optimize=True, pnginfo=info)


def main(out, only_small=False, strand=m.SMALL_STRAND, only_dye=False):
    from PIL import Image, PngImagePlugin
    os.makedirs(out, exist_ok=True)
    sc = setup(strand)
    if only_dye:
        with open(f"{out}/layers.json") as f:
            dye_maps(sc, out, json.load(f)["layers"])
        return
    places = {}

    def save(name, px, at=(0, 0)):
        """Cuts the picture to its edges. `at` is the point it turns round."""
        px = np.round(np.clip(px, 0, 1) * 255).astype(np.uint8)
        px[px[..., 3] == 0] = 0
        ys, xs = np.nonzero(px[..., 3].max(1))[0], np.nonzero(px[..., 3].max(0))[0]
        x0, x1, y0, y1 = max(xs[0] - 1, 0), xs[-1] + 2, max(ys[0] - 1, 0), ys[-1] + 2
        cut = px[y0:y1, x0:x1]
        info = PngImagePlugin.PngInfo()
        info.add(b"sRGB", b"\0")
        Image.fromarray(cut, "RGBA").save(f"{out}/{name}.png", optimize=True, pnginfo=info)
        half = SPAN / 2
        places[name] = {"x": x0 / SCALE - half, "y": y0 / SCALE - half,
                        "width": cut.shape[1] / SCALE, "height": cut.shape[0] / SCALE}

    def tinted(name, show, hide=()):
        value, a = light(shoot(sc, show, hide))
        save(name, grey(np.minimum(value / (LIT * LIFT), 1), a))

    skins = [bpy.data.materials["Body"], bpy.data.materials["Rim"],
             bpy.data.objects["Smooth"].data.materials[0], bpy.data.materials["Body.Core"]]
    def paint(level):                          # darker yarn keeps its shadows
        for mat, k in zip(skins, (1, 1.25, 1, 1)):
            mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (level * k,) * 3 + (1,)
    paint(.4)
    smooth, inside = light(shoot(sc, ["Smooth"], even=True))
    edge = np.min(smooth[inside[..., 0] > .99])

    def wound(name, yarn, bright=64, relief=RELIEF):
        """Only the strands stay: divide by the light on a smooth ball."""
        value, a = light(shoot(sc, yarn, even=True))
        strands = value / np.maximum(smooth, edge)
        strands = strands / np.percentile(strands[a[..., 0] > .99], bright)
        save(name, grey(np.clip(strands, 0, 1) ** relief, a))
    def inked(name, show):
        """Ink in its own colours over a softened shadow on the yarn."""
        ink = shoot(sc, show)
        shadow = shoot(sc, show, catch=["Smooth"])[..., 3:4] * SHADOW
        px = ink.copy()
        px[..., 3:4] = ink[..., 3:4] + (1 - ink[..., 3:4]) * np.where(shadow > .02, shadow, 0)
        rgb, a = straight(px)
        save(name, np.concatenate([encode(rgb), a], -1))

    def small_mouths():
        for mood, slug in (("Idle", "idle"), ("Working", "working"), ("NeedsYou", "needs-you")):
            inked(f"mouth-{slug}-small", [f"Mouth{mood}Small"])

    wound("ball-small", ["SmallCore", "SmallYarn"], 80, SMALL_RELIEF)
    if only_small:
        paint(1)
        small_mouths()
        with open(f"{out}/layers.json") as f:
            data = json.load(f)
        data["layers"].update(places)
        write_layout(out, data)
        dye_maps(sc, out, data["layers"])
        return
    wound("ball", ["BallCore", "BallYarn", "BallThread"])
    paint(.8)
    skins[2].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (1, 1, 1, 1)
    value, a = light(shoot(sc, ["Smooth"]))
    save("shade", np.concatenate([np.zeros(value.shape[:2] + (3,)), a * (1 - encode(value / (LIT * LIFT)))], -1))

    paint(1)
    tinted("foot", ["FootLeft"])
    tinted("blush-left", ["BlushLeft"], ["Smooth"])
    tinted("blush-right", ["BlushRight"], ["Smooth"])
    tinted("antenna", ["AntennaThread"])
    tinted("bead", ["LoopBead"])
    tinted("trail", ["TrailThread"])
    tinted("sparkle-big", ["SparkleBig"])
    tinted("sparkle-small", ["SparkleSmall"])

    for mood, slug in (("Idle", "idle"), ("Working", "working"), ("NeedsYou", "needs-you")):
        inked(f"eye-{slug}", [f"Eye{mood}Left"])
    inked("eyes-reply-ready", ["EyesReplyReady"])
    inked("eyes-asleep", ["EyesAsleep"])
    for mood, slug in (("Idle", "idle"), ("Working", "working"), ("NeedsYou", "needs-you"), ("ReplyReady", "reply-ready")):
        inked(f"mouth-{slug}", [f"Mouth{mood}"])
    small_mouths()

    # The loose yarn is longer than the picture, so the camera follows it.
    strip = []
    cam = sc.camera
    top, cam.data.ortho_scale = cam.location.copy(), SPAN * m.S
    cam.location.z = 0
    for i in range(2):
        cam.location.x = (-SPAN * (i + .5)) * m.S
        value, a = light(shoot(sc, ["TailThread"]))
        strip.insert(0, grey(np.minimum(value / (LIT * LIFT), 1), a))
    cam.location = top
    save("tail", np.concatenate(strip, 1))
    places["tail"].update(x=-places["tail"]["width"], y=-places["tail"]["height"])

    def spot(o):
        v = o.matrix_world.translation - bpy.data.objects["Ball"].matrix_world.translation
        return [round(v.x / m.S, 2), round(-v.z / m.S, 2)]

    bpy.context.view_layer.update()
    o = bpy.data.objects
    anchors = {"antenna": spot(o["Antenna"]), "loop": spot(o["Trail"]), "sparkleBig": spot(o["SparkleBig"]),
               "sparkleSmall": spot(o["SparkleSmall"]), "foot": spot(o["FootLeft"])}
    for mood in m.EYE_POSE:
        anchors["eye" + mood] = spot(o[f"Eye{mood}Left"])
        anchors["eyeRight" + mood] = spot(o[f"Eye{mood}Right"])
    data = {"layers": places, "anchors": anchors, "radius": m.R, "tuck": moves.TUCK,
            "hub": round(o["Ball"].location.z / m.S, 2), "rest": [m.REST_SCALE[0], m.REST_SCALE[2]]}
    write_layout(out, data)
    moves.write(f"{out}/moves.json")
    dye_maps(sc, out, places)                  # last: it changes the yarn's material


if __name__ == "__main__":
    small = "--small" in sys.argv
    main(os.path.abspath(sys.argv[1]), small, float(sys.argv[3]) if len(sys.argv) > 3 else m.SMALL_STRAND,
         "--dye" in sys.argv)
