"""Builds the Rafu mascot in 3D: a ball of yarn with a face, two feet and one
loose end that stands up as its antenna.

Every measure is in the 512-point design space of Resources/Mascot/rafu-*.svg
and Sources/RafuApp/Notch/NotchMascotGeometry.swift. 100 design points are one
Blender unit; the front of the mascot faces -Y and it stands on Z = 0.

The ball is a true sphere, so it can roll. At rest it settles under its own
weight (REST_SCALE), which gives it the shape of the 2D sprite.

    python build_mascot.py OUTPUT.blend
"""
import math
import sys

import bpy  # first: it makes bmesh and mathutils importable
import bmesh
import numpy as np
from mathutils import Vector

S = 0.01
GROUND = 459.0          # y of the feet's lowest point in the design space
R = 160.0               # radius of the ball
CENTER_Y = 295.0        # its centre at rest, in the design space
REST_SCALE = (1.0875, 1.0875, 0.906)
FPS = 30


def P(x, y, depth=0.0):
    """Design point (y down) to Blender, `depth` points toward the viewer."""
    return Vector(((x - 256) * S, -depth * S, (GROUND - y) * S))


def bez(p0, p1, p2, p3, n):
    out = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        out.append(tuple(u**3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t**3 * d
                         for a, b, c, d in zip(p0, p1, p2, p3)))
    return out


def unsettle(x, y):
    """A design point at rest, as x and z on the round ball, in design points."""
    return (x - 256) / REST_SCALE[0], (CENTER_Y - y) / REST_SCALE[2]


def ball_point(x, y, lift=0.0):
    """The front of the ball at a design point, in ball space."""
    X, Z = unsettle(x, y)
    n = Vector((X, -math.sqrt(max(R * R - X * X - Z * Z, 0)), Z)).normalized()
    return n * (R + lift) * S


# --- scene helpers ---------------------------------------------------------
def clean():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = FPS


def srgb(h):
    h = h.lstrip("#")
    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    return tuple(lin(int(h[i:i + 2], 16)) for i in (0, 2, 4)) + (1.0,)


def mix(a, b, t):
    pa, pb = (tuple(int(h.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)) for h in (a, b))
    return "#" + "".join(f"{round(x + (y - x) * t):02X}" for x, y in zip(pa, pb))


ACCENT = "#E3A857"      # Indigo; the app recolours the accent parts per theme
COLORS = {
    "Body": ACCENT,
    "Feet": mix(ACCENT, "#000000", 0.10),
    "Rim": mix(ACCENT, "#FFFFFF", 0.36),
    "Thread": mix(ACCENT, "#FFFFFF", 0.2),
    "Blush": "#E48E66",
    "Ink": "#110D14",
    "CatchLight": "#FFFFFF",
    "Sparkle": mix(ACCENT, "#FFFFFF", 0.5),
}


def material(name, rough, coat=0.0, emit=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    c = srgb(COLORS[name.split(".")[0]])
    b.inputs["Base Color"].default_value = c
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = 0.0
    if coat:
        b.inputs["Coat Weight"].default_value = coat
        b.inputs["Coat Roughness"].default_value = 0.08
    if emit:
        b.inputs["Emission Color"].default_value = c
        b.inputs["Emission Strength"].default_value = emit
    m.diffuse_color = c
    return m


def twist_image(size=128):
    """A tileable normal map of three-ply yarn: u along the strand, v across."""
    v, u = (np.mgrid[0:size, 0:size].astype(np.float32) + 0.5) / size
    h = np.abs(np.sin(np.pi * (u + v * 1.0) * 1.0)) ** 0.6
    h += 0.10 * np.sin(2 * np.pi * (u * 3 + v * 4)) + 0.06 * np.sin(2 * np.pi * (u * 7 + v * 5))
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * size / 20
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * size / 20
    n = np.stack([-dx, -dy, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    rgba = np.ones((size, size, 4), np.float32)
    rgba[..., :3] = n * 0.5 + 0.5
    img = bpy.data.images.new("RafuYarnNormal", size, size, alpha=False)
    img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(rgba.ravel())
    img.update()
    img.pack()
    return img


def twist(mat, img, strength):
    nt = mat.node_tree
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.inputs["Strength"].default_value = strength
    nm.uv_map = "UVMap"
    nt.links.new(tex.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], nt.nodes["Principled BSDF"].inputs["Normal"])


def make_materials():
    return {
        "Body": material("Body", 0.7),
        "Feet": material("Feet", 0.7),
        # What lies under the strands has no texture coordinates, so no twist.
        "Body.Core": material("Body.Core", 0.7),
        "Feet.Core": material("Feet.Core", 0.7),
        "Rim": material("Rim", 0.55),
        "Thread": material("Thread", 0.5),
        "Blush": material("Blush", 0.5),
        "Ink": material("Ink", 0.16),
        "CatchLight": material("CatchLight", 0.3, emit=1.0),
        "Sparkle": material("Sparkle", 0.35, emit=0.45),
    }


def empty(name, loc, parent=None):
    o = bpy.data.objects.new(name, None)
    o.empty_display_size = 0.2
    bpy.context.collection.objects.link(o)
    o.location = loc if parent is None else Vector(loc) - world(parent)
    o.parent = parent
    return o


def world(o):
    v = Vector(o.location)
    while o.parent:
        o = o.parent
        v += Vector(o.location)
    return v


def mesh_object(name, verts, faces, mat, parent, smooth=True, origin=None):
    """Vertices are in scene space; the object's origin sits at `origin`."""
    origin = Vector(origin) if origin is not None else world(parent)
    base = world(parent) if parent else Vector()
    me = bpy.data.meshes.new(name)
    me.from_pydata([Vector(v) - origin for v in verts], [], faces)
    me.materials.append(mat)
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.polygons.foreach_set("use_smooth", [smooth] * len(me.polygons))
    me.update()
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.location = origin - base
    o.parent = parent
    return o


def merge(parts):
    verts, faces = [], []
    for v, f in parts:
        n = len(verts)
        verts += v
        faces += [tuple(i + n for i in q) for q in f]
    return verts, faces


def tube(points, radius, sides=12, closed=False):
    """A round tube along scene-space points; `radius` is a number or f(t)."""
    pts = [Vector(p) for p in points]
    n = len(pts)
    rad = radius if callable(radius) else (lambda t: radius)
    verts, faces = [], []
    tan = []
    for i in range(n):
        a = pts[(i - 1) % n] if closed else pts[max(i - 1, 0)]
        b = pts[(i + 1) % n] if closed else pts[min(i + 1, n - 1)]
        tan.append((b - a).normalized())
    ref = Vector((0, 1, 0)) if abs(tan[0].y) < 0.9 else Vector((1, 0, 0))
    nrm = (ref - tan[0] * ref.dot(tan[0])).normalized()
    frames = []
    for i in range(n):
        if i:
            nrm = (nrm - tan[i] * nrm.dot(tan[i])).normalized()
        frames.append((nrm.copy(), tan[i].cross(nrm)))
    rings = []
    def ring(c, u, v, r):
        rings.append(len(verts))
        for k in range(sides):
            a = 2 * math.pi * k / sides
            verts.append(c + (u * math.cos(a) + v * math.sin(a)) * r)
    if not closed:                       # rounded caps
        for j in range(3):
            a = math.pi / 2 * (1 - (j + 0.25) / 3)
            ring(pts[0] - tan[0] * rad(0) * math.sin(a), *frames[0], rad(0) * math.cos(a))
    for i in range(n):
        ring(pts[i], *frames[i], rad(i / (n - 1)))
    if not closed:
        for j in reversed(range(3)):
            a = math.pi / 2 * (1 - (j + 0.25) / 3)
            ring(pts[-1] + tan[-1] * rad(1) * math.sin(a), *frames[-1], rad(1) * math.cos(a))
    pairs = list(zip(rings, rings[1:])) + ([(rings[-1], rings[0])] if closed else [])
    for a, b in pairs:
        for k in range(sides):
            k2 = (k + 1) % sides
            faces.append((a + k, a + k2, b + k2, b + k))
    if not closed:
        faces.append(tuple(rings[0] + k for k in reversed(range(sides))))
        faces.append(tuple(rings[-1] + k for k in range(sides)))
    return verts, faces


def resample(pts, n, closed=False):
    pts = [Vector(p) for p in pts]
    if closed:
        pts = pts + [pts[0]]
    d = [0.0]
    for a, b in zip(pts, pts[1:]):
        d.append(d[-1] + (b - a).length)
    out, j = [], 0
    for i in range(n if closed else n + 1):
        s = d[-1] * i / n
        while j < len(d) - 2 and d[j + 1] < s:
            j += 1
        t = (s - d[j]) / max(d[j + 1] - d[j], 1e-9)
        out.append(pts[j].lerp(pts[j + 1], t))
    return out, d[-1]


def cord(points, radius, pitch, plies=2, sides=8, step=2.2, closed=False, samples=None):
    """A twisted thread: `plies` tubes wound round the path."""
    total = resample(points, 8, closed)[1]
    n = samples or max(int(total / (step * S)), 8)
    pts, total = resample(points, n, closed)
    turns = total / (pitch * S)
    if closed:
        turns = round(turns)
    m = len(pts)
    tan = []
    for i in range(m):
        a = pts[(i - 1) % m] if closed else pts[max(i - 1, 0)]
        b = pts[(i + 1) % m] if closed else pts[min(i + 1, m - 1)]
        tan.append((b - a).normalized())
    y = Vector((0, 1, 0))
    parts = []
    for p in range(plies):
        line = []
        for i in range(m):
            u = (y - tan[i] * y.dot(tan[i])).normalized()
            v = tan[i].cross(u)
            a = 2 * math.pi * (turns * i / (m if closed else m - 1) + p / plies)
            line.append(pts[i] + (u * math.cos(a) + v * math.sin(a)) * radius * 0.46 * S)
        parts.append(tube(line, radius * 0.62 * S, sides, closed))
    return merge(parts)


def ellipsoid(center, rx, ry, rz, axis=None, seg=32, rings=20):
    """`ry` is the depth radius, along `axis` (default: toward the viewer)."""
    axis = (axis or Vector((0, -1, 0))).normalized()
    up = Vector((0, 0, 1))
    right = up.cross(-axis).normalized()
    up = (-axis).cross(right).normalized() * -1
    if up.z < 0:
        up = -up
    c = Vector(center)
    verts, faces = [c + axis * ry * S], []
    for i in range(1, rings):
        a = math.pi * i / rings
        for k in range(seg):
            b = 2 * math.pi * k / seg
            verts.append(c + axis * math.cos(a) * ry * S
                         + right * math.sin(a) * math.cos(b) * rx * S
                         + up * math.sin(a) * math.sin(b) * rz * S)
    verts.append(c - axis * ry * S)
    last = len(verts) - 1
    for k in range(seg):
        k2 = (k + 1) % seg
        faces.append((0, 1 + k, 1 + k2))
        faces.append((last, last - seg + k2, last - seg + k))
        for i in range(rings - 2):
            a, b = 1 + i * seg, 1 + (i + 1) * seg
            faces.append((a + k, b + k, b + k2, a + k2))
    return verts, faces


def sparkle(cx, cy, r, thick):
    w = r * 0.28
    n = w * 0.4
    q = [((0, -r), (n, -w), (w, -n), (r, 0)), ((r, 0), (w, n), (n, w), (0, r)),
         ((0, r), (-n, w), (-w, n), (-r, 0)), ((-r, 0), (-w, -n), (-n, -w), (0, -r))]
    line = []
    for a in q:
        line += bez(*a, 8)[:-1]
    m = len(line)
    verts = [P(cx, cy, thick), P(cx, cy, -thick)]
    for f in (0.45, 1.0):
        for side in (1, -1):
            d = thick * (0.72 if f < 1 else 0.10)
            verts += [P(cx + x * f, cy + y * f, side * d) for x, y in line]
    A, B, C, D = 2, 2 + m, 2 + 2 * m, 2 + 3 * m
    faces = []
    for k in range(m):
        k2 = (k + 1) % m
        faces += [(0, A + k, A + k2), (1, B + k2, B + k),
                  (A + k, C + k, C + k2, A + k2), (B + k2, D + k2, D + k, B + k),
                  (C + k, D + k, D + k2, C + k2)]
    return verts, faces


# --- yarn ------------------------------------------------------------------
STRAND = 9.4            # distance between two strands, in design points
TWIST = 15.0            # length of one turn of the ply
# The same distance for the ball that the app draws at 18 to 44 points. There a
# strand of STRAND is less than one pixel, and the ball looks like a flat disc.
# To change it, run `render_layers.py Resources/Mascot/3D --small`.
SMALL_STRAND = 28.0


# The yarn that evolved has a gradient of three theme colours. `dye_at` says where
# on it (0 to 1) a point of a strand is, for each way to dye: dipped from the
# feet up, in colours that change along the strand, and one colour for each
# winding. The order is that of RafuMascotEvolution.
WINDING_COLOR = (0, .5, 1, .5, 0, 1)


def dye_at(point, band=0, strand=0, along=0.0, uneven=0.0):
    """`point` is on a ball of radius 1, `along` is in turns of the large ball."""
    dipped = .5 - .56 * (.40 * point.x + .92 * point.z) + .05 * uneven
    spaced = 1 - abs((along + .09 * strand + .31 * band + .03 * uneven) % 1 * 2 - 1)
    return tuple(min(max(value, 0), 1) for value in (dipped, spaced, WINDING_COLOR[band]))


def write_dye(mesh, dyes):
    """`render_layers.py --dye` renders this attribute."""
    layer = mesh.attributes.new("dye", "FLOAT_COLOR", "POINT")
    layer.data.foreach_set("color", [value for dye in dyes for value in (*dye, 1)])


def wind(bands, radius, strand=STRAND, segments=72, seed=1, squash=(1, 1, 1), thick=.59):
    """Winds yarn round a ball. A band is (axis, first, last, height): strands on
    parallel circles round `axis`, from offset `first` to `last` (in strands),
    `height` points above the ball. `thick` is the radius of a strand, in strands.
    Only the outer half of a strand is made. The last list is `dye_at` of each point."""
    rnd, vat = np.random.default_rng(seed), np.random.default_rng(5)
    verts, faces, uvs, dyes = [], [], [], []
    arc = [math.radians(a) for a in (-105, -55, -18, 18, 55, 105)]
    for band, (axis, first, last, height) in enumerate(bands):
        n = Vector(axis).normalized()
        u = n.orthogonal().normalized()
        v = n.cross(u)
        base = radius + height
        for k in range(first, last + 1):
            d = (k + rnd.uniform(-.08, .08)) * strand
            if abs(d) >= base - strand * 0.35:
                continue
            r = math.sqrt(base * base - d * d)
            phase, sway = rnd.uniform(0, 6.28, 2), rnd.uniform(.5, 1.0) * strand / 9
            w = strand * rnd.uniform(thick - .03, thick + .03)
            segs = max(int(segments * r / base), 14)
            start = len(verts)
            turns = max(round(2 * math.pi * r / TWIST), 3)
            uneven = vat.uniform(-1, 1)
            for i in range(segs + 1):
                a = 2 * math.pi * i / segs
                off = d + sway * math.sin(2 * a + phase[0])
                rr = math.sqrt(max(base * base - off * off, 1)) + 0.7 * sway * math.sin(3 * a + phase[1])
                c = n * off + (u * math.cos(a) + v * math.sin(a)) * rr
                up = c.normalized()
                t = (-u * math.sin(a) + v * math.cos(a)).normalized()
                side = t.cross(up)
                for j, b in enumerate(arc):
                    p = c + (up * math.cos(b) + side * math.sin(b)) * w
                    verts.append(Vector((p.x * squash[0], p.y * squash[1], p.z * squash[2])) * S)
                    uvs.append((turns * i / segs, j / (len(arc) - 1)))
                    dyes.append(dye_at(p / radius, band, k, a / (2 * math.pi) * r / R, uneven))
            m = len(arc)
            for i in range(segs):
                for j in range(m - 1):
                    a0 = start + i * m + j
                    faces.append((a0, a0 + 1, a0 + m + 1, a0 + m))
    return verts, faces, uvs, dyes


def yarn_object(name, wound, mat, parent, at=(0, 0, 0)):
    """`wound` is in the space of an object that sits at `at` under `parent`."""
    verts, faces, uvs, dyes = wound
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.materials.append(mat)
    layer = me.uv_layers.new(name="UVMap")
    for loop in me.loops:
        layer.data[loop.index].uv = uvs[loop.vertex_index]
    write_dye(me, dyes)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.update()
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.parent, o.location = parent, at
    return o


def core(radius, squash=(1, 1, 1)):
    """A plain ball under the strands, so no gap shows through."""
    v, f = ellipsoid((0, 0, 0), radius * squash[0], radius * squash[1], radius * squash[2], seg=40, rings=24)
    return v, f


def small_ball(parent, skin, strand=SMALL_STRAND):
    """The ball with few, thick strands, wound in the directions of `build`. A
    band is (axis, first, last, top): offsets, and the height of the outside of
    a strand over R, in design points. The outline stays that of the fine ball,
    because `shade` lies on both. The strands have no ply: it is smaller than a
    pixel, and only makes noise."""
    thick = .53
    half = thick * strand
    bands = [((.05, .02, 1), -150, 150, 2), ((-.85, .25, -.62), -50, 50, 5), ((.80, -.30, -.62), -17, 56, 8)]
    wound = [(axis, round(a / strand), round(b / strand), top - half) for axis, a, b, top in bands]
    axis = Vector(wound[0][0]).normalized()
    inner = R - half - 5
    caps = [ellipsoid(axis * side * (inner - 6) * S, 40, 15, 40, axis * side, 20, 10) for side in (1, -1)]
    child("SmallCore", *merge([core(inner), *caps]), skin, parent)
    yarn_object("SmallYarn", wind(wound, R, strand, thick=thick), skin, parent)


# --- the mascot ------------------------------------------------------------
ANTENNA = [((262, 172), (258, 140), (262, 112), (276, 96)),
           ((276, 96), (292, 78), (314, 70), (312, 48)),
           ((312, 48), (310, 28), (284, 22), (272, 36)),
           ((272, 36), (262, 48), (268, 68), (284, 78)),
           ((284, 78), (292, 83), (300, 86), (308, 86))]
LOOP = (291, 52)
EYES = {"Left": 194, "Right": 318}
# mood: center y, width, height, shift x (RafuMascotGeometry.eyePose)
EYE_POSE = {"Idle": (302, 58, 74, 0), "Working": (310, 56, 62, 6), "NeedsYou": (296, 64, 82, 0)}
FACE_LIFT = 5.0         # the face sits on top of the strands
TAIL_LENGTH = 2 * math.pi * R   # one turn of the ball


def small_mouths(parent, ink):
    """The mouths of the small ball: wider and thicker, so they still read at 18
    to 44 points. Only `render_layers.py` makes them, as with `small_ball`."""
    idle = bez((235, 353), (245, 372), (267, 372), (277, 353), 18)
    child("MouthIdleSmall", *tube(on_face(idle), 8.5 * S, 12), ink, parent)
    working = bez((239, 359), (248, 368), (264, 368), (273, 359), 12)
    child("MouthWorkingSmall", *tube(on_face(working), 8.5 * S, 12), ink, parent)
    gasp = [(256 + 14 * math.cos(2 * math.pi * k / 28), 364 + 17 * math.sin(2 * math.pi * k / 28)) for k in range(28)]
    child("MouthNeedsYouSmall", *pad(gasp, 4, 4), ink, parent)


def flat(x, y, depth=0.0):
    """A design point at rest in ball space, `depth` points toward the viewer."""
    X, Z = unsettle(x, y)
    return Vector((X, -depth, Z)) * S


def antenna_line():
    out = []
    total = len(ANTENNA)
    for i, seg in enumerate(ANTENNA):
        for j, (x, y) in enumerate(bez(*seg, 24)[(1 if i else 0):]):
            t = (i + j / 24) / total
            # The loose end passes in front of the rising thread, as a real loop.
            out.append(flat(x, y, (0 if t < 0.35 else 11 * (t - 0.35) / 0.65) - 2))
    return out


def eye_parts(mood, x):
    cy, w, h, shift = EYE_POSE[mood]
    # The ball settles, and the eyes with it: size them for the round ball.
    w, h = w / REST_SCALE[0], h / REST_SCALE[2]
    c = ball_point(x + shift, cy, FACE_LIFT)
    # Halfway between the surface and the viewer, so the eyes look ahead.
    axis = (c.normalized() + Vector((0, -1, 0)) * 1.2).normalized()
    d = 16
    ball = ellipsoid(c, w / 2, d, h / 2, axis)
    right = (-axis).cross(Vector((0, 0, 1))).normalized()
    up = -right.cross(-axis).normalized()
    if up.z < 0:
        up = -up
    lights = []
    for fx, fy, r in ((0.67, 0.30, 0.18 * w), (0.32, 0.71, 0.075 * w)):
        px, py = (fx - 0.5) * w, (0.5 - fy) * h
        k = math.sqrt(max(1 - (px / (w / 2)) ** 2 - (py / (h / 2)) ** 2, 0))
        hit = c + (right * px + up * py + axis * d * k) * S
        nn = (right * px / (w / 2) ** 2 + up * py / (h / 2) ** 2 + axis * k / d).normalized()
        lights.append(ellipsoid(hit, r, 2.6 if r > 6 else 1.8, r * 1.15, (nn + axis).normalized(), 20, 10))
    return c, ball, merge(lights)


def on_face(line, lift=FACE_LIFT):
    return [ball_point(x, y, lift) for x, y in line]


def pad(outline, lift, puff):
    """A closed design-space outline laid on the ball as a soft pad."""
    cx = sum(p[0] for p in outline) / len(outline)
    cy = sum(p[1] for p in outline) / len(outline)
    n, rings = len(outline), 7
    def at(x, y, t):
        return ball_point(x, y, lift + puff * math.sqrt(max(1 - t * t, 0)) - 4 * t**8)
    verts, faces = [at(cx, cy, 0)], []
    for i in range(1, rings + 1):
        t = i / rings
        verts += [at(cx + (x - cx) * t, cy + (y - cy) * t, t) for x, y in outline]
    for k in range(n):
        k2 = (k + 1) % n
        faces.append((0, 1 + k, 1 + k2))
        for i in range(rings - 1):
            a, b = 1 + i * n, 1 + (i + 1) * n
            faces.append((a + k, b + k, b + k2, a + k2))
    return verts, faces


def child(name, verts, faces, mat, parent, origin=(0, 0, 0), smooth=True):
    """Like mesh_object, but in the space of `parent`, whatever its scale."""
    o = mesh_object(name, verts, faces, mat, None, smooth, Vector(origin))
    o.parent = parent
    return o


def node(name, parent=None, at=(0, 0, 0)):
    o = empty(name, (0, 0, 0))
    o.parent, o.location = parent, at
    return o


def build():
    M = make_materials()
    ply = twist_image()
    for name in ("Body", "Feet", "Rim"):
        twist(M[name], ply, 0.8)

    root = node("Rafu")
    walker = node("Walker", root)                       # travel, height and lean
    turn = node("Turn", walker)                         # turn to the side
    squash = node("Squash", turn)                       # settle, squash and stretch
    squash.scale = REST_SCALE
    hub = (GROUND - CENTER_Y) / REST_SCALE[2]
    ball = node("Ball", squash, (0, 0, hub * S))        # rolls round its centre

    # The bands cross above the eyes like a roof. The other way up they would
    # look like lowered eyebrows.
    yarn = [((.05, .02, 1), -17, 17, -6.5), ((1, -.12, -.05), -2, 3, -5.5), ((-.85, .25, -.62), -6, 6, -4.5),
            ((.80, -.30, -.62), -2, 6, -3), ((-.25, .55, -.85), 5, 10, -2.5), ((.35, .85, .45), -9, -4, -2)]
    # Caps close the two small holes where the first winding turns round itself.
    axis = Vector(yarn[0][0]).normalized()
    caps = [ellipsoid(axis * side * (R - 18) * S, 34, 15, 34, axis * side, 20, 10) for side in (1, -1)]
    child("BallCore", *merge([core(R - 5.5), *caps]), M["Body.Core"], ball)
    yarn_object("BallYarn", wind(yarn, R), M["Body"], ball)
    # Two lighter turns: the gold thread that outlines the 2D sprite.
    yarn_object("BallThread", wind([((.10, 1, .06), 0, 1, -2.6)], R, seed=4), M["Rim"], ball)

    sole = (1.0, 1.25, .62)
    for side, x in (("Left", 208), ("Right", 304)):
        at = ((x - 256) / REST_SCALE[0] * S, -.42, 17 / REST_SCALE[2] * S)
        foot = node("Foot" + side, squash, at)
        child(f"Foot{side}Core", *core(24, sole), M["Feet.Core"], foot)
        yarn_object(f"Foot{side}Yarn", wind([((.2, .1, 1), -4, 4, 0), ((-.7, .3, .7), -1, 1, 1.5)], 24, 6.4, 30, 7, sole),
                    M["Feet"], foot)

    for name, x in (("BlushLeft", 144), ("BlushRight", 368)):
        oval = [(x + 26 * math.cos(2 * math.pi * k / 32), 356 + 15 * math.sin(2 * math.pi * k / 32)) for k in range(32)]
        child(name, *pad(oval, 3, 1), M["Blush"], ball)

    pivot = flat(262, 152)
    ant = node("Antenna", ball, pivot)
    child("AntennaThread", *shift(cord(antenna_line(), 5.4, 24, plies=2, step=1.8), pivot), M["Thread"], ant)
    loop = flat(*LOOP) - pivot
    child("LoopBead", *shift(ellipsoid(flat(*LOOP, 2), 12, 12, 13, seg=28, rings=18), pivot + loop), M["Thread"], ant).location = loop
    trail = node("Trail", ant, loop)
    def arc(a0, a1, n=20):
        return [Vector((math.cos(a), 0, -math.sin(a))) * 46 * S
                for a in (math.radians(a0 + (a1 - a0) * i / n) for i in range(n + 1))]
    child("TrailThread", *merge([tube(arc(-125, -35), lambda t: (2.4 + 1.3 * t) * S, 12),
                                 tube(arc(-162, -136, 8), lambda t: (1.3 + 0.8 * t) * S, 10),
                                 ellipsoid(arc(-35, -35, 1)[0], 7.5, 7.5, 7.5, seg=20, rings=14)]), M["Thread"], trail)
    for name, (x, y, r) in (("SparkleBig", (342, 44, 24)), ("SparkleSmall", (232, 50, 12))):
        v, f = sparkle(x, y, r, r * 0.34)
        child(name, *shift((v, f), P(x, y)), M["Sparkle"], ant, smooth=False).location = flat(x, y) - pivot

    # Faces: one group of eyes and one mouth for each mood.
    for mood in EYE_POSE:
        gaze = node("Eyes" + mood, ball)
        for side, x in EYES.items():
            c, eye, lights = eye_parts(mood, x)
            lid = node(f"Eye{mood}{side}", gaze, c)
            child(f"Eye{mood}{side}Ball", *shift(eye, c), M["Ink"], lid)
            child(f"Eye{mood}{side}Light", *shift(lights, c), M["CatchLight"], lid)
    happy = [tube(on_face(bez((x - 25, 312), (x - 21, 280), (x + 21, 280), (x + 25, 312), 24), 6), 7 * S, 12)
             for x in EYES.values()]
    child("EyesReplyReady", *merge(happy), M["Ink"], ball)
    asleep = [tube(on_face(bez((x - 25, 294), (x - 21, 322), (x + 21, 322), (x + 25, 294), 24), 6), 6 * S, 12)
              for x in EYES.values()]
    child("EyesAsleep", *merge(asleep), M["Ink"], ball)
    child("MouthIdle", *tube(on_face(bez((240, 356), (248, 369), (264, 369), (272, 356), 18)), 4.5 * S, 12), M["Ink"], ball)
    child("MouthWorking", *tube(on_face(bez((247, 362), (253, 366), (261, 366), (267, 362), 12)), 4.5 * S, 12), M["Ink"], ball)
    gasp = [(256 + 11 * math.cos(2 * math.pi * k / 28), 364 + 13 * math.sin(2 * math.pi * k / 28)) for k in range(28)]
    child("MouthNeedsYou", *pad(gasp, 4, 4), M["Ink"], ball)
    smile = bez((234, 350), (238, 388), (274, 388), (278, 350), 28) + [(278 - 44 * k / 12, 350) for k in range(1, 12)]
    smile = [(256 + (x - 256) * 1.09, 362 + (y - 362) * 1.12) for x, y in smile]
    child("MouthReplyReady", *pad(smile, 4, 4), M["Ink"], ball)

    # The yarn that the ball leaves behind when it rolls. Its length is one turn;
    # the clips scale it from nothing. It starts under the ball and runs to -X.
    line = [Vector((-TAIL_LENGTH * i / 160, 0 + 7 * math.sin(i / 9.0) * min(i / 20, 1), 5.4)) * S for i in range(161)]
    tail = node("Tail", root)
    child("TailThread", *cord(line, 5.4, 24, plies=2, step=4.0, sides=6), M["Body.Core"], tail)
    tail.scale = (0.001, 0.001, 0.001)
    return root


def shift(part, by):
    by = Vector(by)
    return [Vector(v) - by for v in part[0]], part[1]


# --- moods -----------------------------------------------------------------
# Parts that belong to some moods only.
MOOD_PARTS = {
    "Idle": ["EyesIdle", "MouthIdle"],
    "Working": ["EyesWorking", "MouthWorking", "Trail"],
    "NeedsYou": ["EyesNeedsYou", "MouthNeedsYou", "LoopBead"],
    "ReplyReady": ["EyesReplyReady", "MouthReplyReady", "SparkleBig", "SparkleSmall"],
    "Asleep": ["EyesAsleep", "MouthIdle"],
}


def show_mood(mood):
    parts = {p for ps in MOOD_PARTS.values() for p in ps}
    for name in parts:
        on = name in MOOD_PARTS[mood]
        for o in [bpy.data.objects[name], *bpy.data.objects[name].children_recursive]:
            o.hide_render = o.hide_viewport = not on
    bpy.data.objects["Antenna"].rotation_euler = (0, math.radians(-6 if mood == "Working" else 0), 0)


if __name__ == "__main__":
    clean()
    build()
    show_mood("Idle")
    tris = sum(len(p.vertices) - 2 for o in bpy.data.objects if o.type == "MESH" for p in o.data.polygons)
    print("objects", len(bpy.data.objects), "triangles", tris)
    bpy.ops.wm.save_as_mainfile(filepath=sys.argv[1])
