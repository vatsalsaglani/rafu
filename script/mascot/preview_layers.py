"""Draws the moves from the still layers, the way the app does, to look at a
change without a Mac.

    python preview_layers.py OUTPUT.png [theme]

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

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
LAYERS = os.path.join(ROOT, "Resources/Mascot/3D")
LAYOUT = json.load(open(f"{LAYERS}/layers.json"))
MOVES = json.load(open(f"{LAYERS}/moves.json"))
BOXES, ANCHORS, RADIUS = LAYOUT["layers"], LAYOUT["anchors"], LAYOUT["radius"]
WIDE, HIGH = LAYOUT["rest"]
LIFT = 1.35                         # RafuMascotLight.lift
FACES = {"walk": "Working", "needs-you": "NeedsYou", "reply-ready": "ReplyReady"}
SLUGS = {"Idle": "idle", "Working": "working", "NeedsYou": "needs-you", "ReplyReady": "reply-ready"}
AT_REST = dict.fromkeys(("sx", "sz", "feet", "reel", "blink", "bead", "star"), 1)
CHANNELS = ("x lift sx sz lean roll turn lx ly rx ry feet ant reel blink gx gy spin bead star tail").split()


# --- colours: RafuMascotColors and RafuMascotLight -------------------------
def rgb(text):
    return np.array([int(text.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]) / 255


def theme_colors(name):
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
    return {"body": base, "rim": mix(base, np.ones(3), .5), "thread": mix(base, np.ones(3), .2),
            "blush": mix(base, error, .55)}


def lit(color):
    linear = np.where(color <= .04045, color / 12.92, ((color + .055) / 1.055) ** 2.4)
    linear = linear * min(LIFT, 1 / linear.max())
    return np.where(linear <= .0031308, linear * 12.92, 1.055 * linear ** (1 / 2.4) - .055)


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

    def draw(self, name, place, tint=None, opacity=1, left=None):
        box = BOXES[name]
        a = np.asarray(Image.open(f"{LAYERS}/{name}.png").convert("RGBA"), np.float32) / 255
        a = a.copy()
        if tint is not None:
            a[..., :3] *= lit(tint)
        a[..., :3] *= a[..., 3:]
        h, w = a.shape[:2]
        full = self.view @ place @ move(box["x"], box["y"]) @ grow(box["width"] / w, box["height"] / h)
        if abs(np.linalg.det(full)) < 1e-6:
            return
        corners = (full @ np.array([[0, w, 0, w], [0, 0, h, h], [1, 1, 1, 1]]))[:2]
        x0, y0 = np.maximum(np.floor(corners.min(1)).astype(int) - 1, 0)
        x1, y1 = np.ceil(corners.max(1)).astype(int) + 1
        x0 = max(x0, int(left)) if left is not None else x0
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


def draw(stage, face, p, colors, reach=1):
    body, thread, x = colors["body"], colors["thread"], p["x"] * reach
    if p["tail"] > .002:
        start = stage.view @ np.array([x - BOXES["tail"]["width"] * p["tail"] * reach, 0, 1])
        stage.draw("tail", move(x, 0), body, left=start[0])
    standing = move(x, -p["lift"]) @ rotate(p["lean"]) @ grow(WIDE * p["sx"], HIGH * p["sz"])
    hub = standing @ move(0, -LAYOUT["hub"])
    ball = hub @ rotate(p["roll"])

    antenna = about(ball, ANCHORS["antenna"], p["ant"], p["reel"])
    stage.draw("antenna", antenna, thread)
    if face == "Working":
        stage.draw("trail", about(antenna, ANCHORS["loop"], p["spin"]), thread)
    if face == "NeedsYou":
        stage.draw("bead", about(antenna, ANCHORS["loop"], 0, p["bead"]), thread)
    if face == "ReplyReady":
        for name, anchor in (("sparkle-big", "sparkleBig"), ("sparkle-small", "sparkleSmall")):
            stage.draw(name, about(antenna, ANCHORS[anchor], (p["star"] - 1) * 57, p["star"]), colors["rim"])
    stage.draw("ball", ball, body)
    stage.draw("shade", hub)

    def feature(name, at, source, gaze=(0, 0), blink=1, tint=None, opacity=1):
        turn = math.radians(p["turn"]) + gaze[0] / RADIUS
        ring = math.sqrt(max(RADIUS ** 2 - at[1] ** 2, 1))
        begin = math.asin(max(-1, min(1, at[0] / ring)))
        if math.cos(begin + turn) > .05:
            narrow = math.cos(begin + turn) / math.cos(begin)
            place = ball @ move(ring * math.sin(begin + turn), at[1] + gaze[1]) @ grow(narrow, blink)
            stage.draw(name, place @ move(-source[0], -source[1]), tint, opacity)

    for name in ("blush-left", "blush-right"):
        feature(name, middle(name), middle(name), tint=colors["blush"], opacity=.85)
    slug = SLUGS[face]
    if face == "ReplyReady":
        at = (0, middle("eyes-reply-ready")[1])
        feature("eyes-reply-ready", at, at)
    elif p["blink"] <= .2:
        at = (0, middle("eyes-asleep")[1])
        feature("eyes-asleep", at, at)
    else:
        for side in ("eye", "eyeRight"):
            feature("eye-" + slug, ANCHORS[side + face], ANCHORS["eye" + face], (p["gx"], p["gy"]), p["blink"])
    at = (0, middle("mouth-" + slug)[1])
    feature("mouth-" + slug, at, at)

    if p["feet"] > .01:
        fx, fy = ANCHORS["foot"]
        for side, dx, dy in ((1, p["lx"], p["ly"]), (-1, p["rx"], p["ry"])):
            at = (side * fx + dx / WIDE, fy - dy / HIGH - 30 * (1 - min(p["feet"], 1)))
            stage.draw("foot", hub @ move(*at) @ grow(p["feet"], p["feet"]) @ move(-fx, -fy), body)


def frame(name, t, width, height, scale, theme="indigo", reach=1, middle_x=None):
    """One moment of a move. `scale` is pixels for each design point."""
    at = width / 2 if middle_x is None else middle_x
    stage = Stage(width, height, move(at, height - 53 * scale) @ grow(scale, scale))
    draw(stage, FACES.get(name, "Idle"), pose(name, t), theme_colors(theme), reach)
    return stage.pixels


def main(out, theme="indigo"):
    """Six moments of each move, one row for each."""
    names = list(MOVES["moves"])
    sheet = np.zeros((180 * len(names), 1200, 4), np.float32)
    for row, name in enumerate(names):
        for column in range(6):
            t = MOVES["moves"][name]["seconds"] * (column + .5) / 6
            wide = name in ("roll", "walk")
            cell = frame(name, t, 200, 180, .12 if wide else .27, theme, middle_x=40 if name == "roll" else None)
            sheet[row * 180:(row + 1) * 180, column * 200:(column + 1) * 200] = cell
    Image.fromarray(np.uint8(np.clip(sheet[..., :3], 0, 1) * 255)).save(out)


if __name__ == "__main__":
    main(*sys.argv[1:])
