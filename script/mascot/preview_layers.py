"""Draws the moves from the still layers, the way the app does, to look at a
change without a Mac.

    python preview_layers.py OUTPUT.png [theme] [dipDyed|spaceDyed|threeYarns]

It needs only numpy and pillow. Keep `draw` in step with RafuMascotYarnRenderer
in Sources/RafuApp/Notch/NotchMascotYarnView.swift. Matrices have y down and
their origin on the ground, under the mascot.
"""
import json
import math
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dye  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
LAYERS = os.path.join(ROOT, "Resources/Mascot/3D")
LAYOUT = json.load(open(f"{LAYERS}/layers.json"))
MOVES = json.load(open(f"{LAYERS}/moves.json"))
BOXES, ANCHORS, RADIUS = LAYOUT["layers"], LAYOUT["anchors"], LAYOUT["radius"]
WIDE, HIGH = LAYOUT["rest"]
LIFT = 1.35                         # RafuMascotLight.lift
LEAST_YARN = .325                   # RafuMascotLight.leastYarnLuminance
WALK = 150                          # RafuMascotYarnGeometry.walkTravel
EDGE = 217                          # RafuMascotYarnGeometry.edgeInset
CLOSED_EYE = .6                     # RafuMascotYarnGeometry.closedEye
SMALL_FACE = 1.2                    # RafuMascotYarnDetail.small.faceScale
FACES = {"walk": "Working", "work": "Working", "needs-you": "NeedsYou", "reply-ready": "ReplyReady"}
SLUGS = {"Idle": "idle", "Working": "working", "NeedsYou": "needs-you", "ReplyReady": "reply-ready"}
AT_REST = dict.fromkeys(("sx", "sz", "feet", "reel", "blink", "bead", "star"), 1)
CHANNELS = ("x lift sx sz lean roll turn lx ly rx ry feet ant reel blink gx gy spin bead star tail").split()


# --- colours: RafuMascotColors and RafuMascotLight -------------------------
def rgb(text):
    return np.array([int(text.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]) / 255


def theme_colors(name, evolution=None, paper=None):
    """`paper` is the luminance of a light board: RafuMascotSurface.paper."""
    theme = json.load(open(f"{ROOT}/Resources/Themes/{name}.json"))

    def find(node, key):
        if isinstance(node, dict):
            if isinstance(node.get(key), str):
                return node[key]
            return next((v for v in (find(n, key) for n in node.values()) if v), None)

    def mix(a, b, t):
        return a + (b - a) * t

    accent, error = rgb(find(theme, "accent")), rgb(find(theme, "error") or "#E06C75")
    base = accent if theme["appearance"] == "dark" else mix(accent, np.ones(3), .18)
    if evolution:
        yarn = Dye(evolution, dye.stops(base, dye.theme_others(theme)), paper)
        return {"body": yarn, "rim": yarn, "thread": yarn, "blush": mix(base, error, .55)}
    return {"body": base, "rim": mix(base, np.ones(3), .5), "thread": mix(base, np.ones(3), .2),
            "blush": mix(base, error, .55)}


def to_linear(color):
    return np.where(color <= .04045, color / 12.92, ((color + .055) / 1.055) ** 2.4)


def from_linear(linear):
    return np.where(linear <= .0031308, linear * 12.92, 1.055 * linear ** (1 / 2.4) - .055)


def luminance(linear):
    return float(linear @ np.array([.2126, .7152, .0722]))


def lit(color):
    linear = to_linear(color)
    return from_linear(linear * min(LIFT, 1 / linear.max()))


def readable(color):
    """Lit yarn that is not too dark: more light, then white. The app mixes in
    a perceptual space, so a colour that needs white differs a little here."""
    linear = to_linear(color)
    if luminance(linear) >= LEAST_YARN:
        return color
    linear = linear * min(LEAST_YARN / luminance(linear), 1 / linear.max())
    color, amount = from_linear(linear), 0
    while luminance(to_linear(color + (1 - color) * amount)) < LEAST_YARN - .001:
        amount += .005
    return color + (1 - color) * amount


def on_paper(color, paper, contrast):
    """RafuMascotLight.onPaper"""
    linear = to_linear(color)
    return from_linear(linear * min(1, ((paper + .05) / contrast - .05) / luminance(linear)))


class Dye:
    """RafuMascotDye: a colour for each pixel of a layer, in place of one."""

    def __init__(self, evolution, stops, paper=None):
        self.channel = dye.EVOLUTIONS.index(evolution)

        def ready(colors, contrast):
            colors = [readable(lit(c)) for c in colors]
            return np.array([on_paper(c, paper, contrast) for c in colors] if paper else colors)
        self.body = ready(dye.gradient(stops), 1.8)
        self.thread = ready(dye.gradient(stops, .2), 3.05)
        self.rim = ready(dye.gradient(stops, .5)[-1:], 3.05)

    def paint(self, name, height, width):
        def pick(ramp, at):
            return np.stack([np.interp(at, np.linspace(0, 1, len(ramp)), ramp[:, i]) for i in range(3)], -1)
        if name.startswith("ball"):
            picture = Image.open(f"{LAYERS}/{'dye-small' if name == 'ball-small' else 'dye'}.png").convert("RGB")
            return pick(self.body, np.asarray(picture)[..., self.channel] / 255)
        if name == "antenna":                   # from the ball to its tip
            return pick(self.thread, 1 - np.arange(height) / max(height - 1, 1))[:, None]
        if name == "tail":                      # there and back, one and a half times
            return pick(self.body, 1 - abs(np.arange(width) / max(width - 1, 1) * 3 % 2 - 1))[None]
        if name == "foot":
            return pick(self.body, .5 if self.channel == 2 else 1)
        return self.rim[0] if name.startswith("sparkle") else self.thread[-1]


# --- poses: RafuMascotMoveTable --------------------------------------------
def pose(name, t):
    track = MOVES["moves"][name]
    t = t % track["seconds"] if track["loops"] else min(t, track["seconds"])
    frame = int(t * MOVES["fps"])
    part = t * MOVES["fps"] - frame
    p = {c: AT_REST.get(c, 0) for c in CHANNELS}
    for c, v in track["channels"].items():
        a, b = v[min(frame, len(v) - 1)], v[min(frame + 1, len(v) - 1)]
        p[c] = a + (b - a) * part
    return p


# --- drawing: RafuMascotYarnRenderer ---------------------------------------
def move(x, y):
    return np.array([[1, 0, x], [0, 1, y], [0, 0, 1.]])


def grow(x, y):
    return np.diag([x, y, 1.])


def rotate(degrees):
    c, s = math.cos(math.radians(degrees)), math.sin(math.radians(degrees))
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1.]])


def about(parent, point, degrees=0, scale=1):
    return parent @ move(*point) @ rotate(degrees) @ grow(scale, scale) @ move(-point[0], -point[1])


def middle(name):
    b = BOXES[name]
    return b["x"] + b["width"] / 2, b["y"] + b["height"] / 2


class Stage:
    def __init__(self, width, height, view):
        self.pixels, self.view = np.zeros((height, width, 4), np.float32), view

    def draw(self, name, place, tint=None, opacity=1, left=None, right=None):
        box = BOXES[name]
        a = np.asarray(Image.open(f"{LAYERS}/{name}.png").convert("RGBA"), np.float32) / 255
        a = a.copy()
        if isinstance(tint, Dye):
            a[..., :3] *= tint.paint(name, *a.shape[:2])
        elif tint is not None:
            a[..., :3] *= readable(lit(tint)) if name in ("ball", "ball-small", "foot", "tail") else lit(tint)
        a[..., :3] *= a[..., 3:]
        h, w = a.shape[:2]
        full = self.view @ place @ move(box["x"], box["y"]) @ grow(box["width"] / w, box["height"] / h)
        if abs(np.linalg.det(full)) < 1e-6:
            return
        corners = (full @ np.array([[0, w, 0, w], [0, 0, h, h], [1, 1, 1, 1]]))[:2]
        x0, y0 = np.maximum(np.floor(corners.min(1)).astype(int) - 1, 0)
        x1, y1 = np.ceil(corners.max(1)).astype(int) + 1
        x0 = max(x0, int(left)) if left is not None else x0
        x1 = min(x1, int(right)) if right is not None else x1
        x1, y1 = min(x1, self.pixels.shape[1]), min(y1, self.pixels.shape[0])
        if x1 <= x0 or y1 <= y0:
            return
        back = np.linalg.inv(full) @ move(x0, y0)
        shrink = round(1 / max(np.linalg.norm(full[:2, 0]), 1e-3))
        if shrink > 1:                          # average first, so small sizes stay smooth
            hh, ww = h // shrink * shrink, w // shrink * shrink
            a = a[:hh, :ww].reshape(hh // shrink, shrink, ww // shrink, shrink, 4).mean((1, 3))
            back = grow(1 / shrink, 1 / shrink) @ back
        planes = [np.asarray(Image.fromarray(a[..., i]).transform(
            (x1 - x0, y1 - y0), Image.Transform.AFFINE, tuple(back[:2].ravel()),
            resample=Image.Resampling.BILINEAR)) for i in range(4)]
        over = np.stack(planes, -1) * opacity
        under = self.pixels[y0:y1, x0:x1]
        under[:] = over + under * (1 - over[..., 3:])


def reach(half, travel):
    return min(max((half - EDGE) / travel, 0), 1)


def draw(stage, face, p, colors, half=math.inf, small=False):
    """`half` is half of the panel's width, in design points. `small` is
    RafuMascotYarnDetail.small: thick strands, a larger face and stronger mouths."""
    body, thread = colors["body"], colors["thread"]
    turn = 2 * math.pi * RADIUS
    roll, step = reach(half, turn), reach(half, WALK)
    x = p["tail"] * turn * roll + (p["x"] - p["tail"] * turn) * step
    standing = move(x, -p["lift"]) @ rotate(p["lean"]) @ grow(WIDE * p["sx"], HIGH * p["sz"])
    hub = standing @ move(0, -LAYOUT["hub"])
    ball = hub @ rotate(p["roll"])

    fx, fy = ANCHORS["foot"]
    feet = [(side * fx + dx * step / WIDE, fy - dy / HIGH - 30 * (1 - min(p["feet"], 1)))
            for side, dx, dy in ((1, p["lx"], p["ly"]), (-1, p["rx"], p["ry"]))]
    if p["tail"] > .002:
        near = (hub @ np.array([*feet[0], 1]))[0]
        end = x + (near - x) * min(max(p["feet"] * 2, 0), 1)
        start = x - BOXES["tail"]["width"] * p["tail"] * roll
        left, right = ((stage.view @ np.array([at, 0, 1]))[0] for at in (start, end))
        stage.draw("tail", move(x, 0), body, left=left, right=right)

    antenna = about(ball, ANCHORS["antenna"], p["ant"], p["reel"])
    stage.draw("antenna", antenna, thread)
    if face == "Working":
        stage.draw("trail", about(antenna, ANCHORS["loop"], p["spin"]), thread)
    if face == "NeedsYou":
        stage.draw("bead", about(antenna, ANCHORS["loop"], 0, p["bead"]), thread)
    if face == "ReplyReady":
        for name, anchor in (("sparkle-big", "sparkleBig"), ("sparkle-small", "sparkleSmall")):
            stage.draw(name, about(antenna, ANCHORS[anchor], (p["star"] - 1) * 57, p["star"]), colors["rim"])
    stage.draw("ball-small" if small else "ball", ball, body)
    stage.draw("shade", hub)                # the app keeps it on the small ball

    def feature(name, at, source, gaze=(0, 0), blink=1, tint=None, opacity=1):
        turn = math.radians(p["turn"]) + gaze[0] / RADIUS
        ring = math.sqrt(max(RADIUS ** 2 - at[1] ** 2, 1))
        begin = math.asin(max(-1, min(1, at[0] / ring)))
        if math.cos(begin + turn) > .05:
            narrow = math.cos(begin + turn) / math.cos(begin)
            place = ball @ move(ring * math.sin(begin + turn), at[1] + gaze[1]) @ grow(narrow, blink)
            if small and tint is None:
                place = place @ grow(SMALL_FACE, SMALL_FACE)
            stage.draw(name, place @ move(-source[0], -source[1]), tint, opacity)

    for name in ("blush-left", "blush-right"):
        at = middle(name)
        ring = math.sqrt(max(RADIUS ** 2 - at[1] ** 2, 1))
        facing = math.cos(math.asin(max(-1, min(1, at[0] / ring))) + math.radians(p["turn"]))
        shown = min(max((facing - .4) / .15, 0), 1)     # RafuMascotYarnGeometry.cheekOpacity
        if shown > 0:
            feature(name, at, at, tint=colors["blush"], opacity=.85 * shown)
    slug = SLUGS[face]
    if face == "ReplyReady":
        at = (0, middle("eyes-reply-ready")[1])
        feature("eyes-reply-ready", at, at)
    elif p["blink"] * p["sz"] < CLOSED_EYE:
        at = (0, middle("eyes-asleep")[1])
        feature("eyes-asleep", at, at)
    else:
        for side in ("eye", "eyeRight"):
            feature("eye-" + slug, ANCHORS[side + face], ANCHORS["eye" + face], (p["gx"], p["gy"]), p["blink"])
    mouth = "mouth-" + slug + ("-small" if small and face != "ReplyReady" else "")
    at = (0, middle(mouth)[1])
    feature(mouth, at, at)

    if p["feet"] > .01:
        for at in feet:
            stage.draw("foot", hub @ move(*at) @ grow(p["feet"], p["feet"]) @ move(-fx, -fy), body)


def frame(name, t, width, height, scale, theme="indigo", half=math.inf, middle_x=None, small=False,
          evolution=None):
    """One moment of a move. `scale` is pixels for each design point."""
    at = width / 2 if middle_x is None else middle_x
    stage = Stage(width, height, move(at, height - 53 * scale) @ grow(scale, scale))
    draw(stage, FACES.get(name, "Idle"), pose(name, t), theme_colors(theme, evolution), half, small)
    return stage.pixels


def main(out, theme="indigo", evolution=None):
    """Six moments of each move, one row for each."""
    names = list(MOVES["moves"])
    sheet = np.zeros((180 * len(names), 1200, 4), np.float32)
    for row, name in enumerate(names):
        for column in range(6):
            t = MOVES["moves"][name]["seconds"] * (column + .5) / 6
            wide = name in ("roll", "walk")
            cell = frame(name, t, 200, 180, .12 if wide else .27, theme, middle_x=40 if name == "roll" else None,
                         evolution=evolution)
            sheet[row * 180:(row + 1) * 180, column * 200:(column + 1) * 200] = cell
    Image.fromarray(np.uint8(np.clip(sheet[..., :3], 0, 1) * 255)).save(out)


if __name__ == "__main__":
    main(*sys.argv[1:])
