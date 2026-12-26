"""Adds every move as a clip, and writes a .blend, one USDZ for each move, and
one GLB with all the clips.

    python export_models.py OUTPUT_FOLDER
"""
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mascot as m  # noqa: E402
import moves  # noqa: E402

FPS = moves.FPS
HIDDEN = (0.001,) * 3         # not zero: a zero scale loses the children's places
EXPORT_SCALE = 0.025          # about 11 cm tall, a toy on a desk in AR
CHANNELS = ("location", "rotation_euler", "scale")
REST = {}


def remember():
    for ob in bpy.data.objects:
        REST[ob.name] = (ob.location.copy(), ob.rotation_euler.copy(), ob.scale.copy())


def rest():
    for name, (place, turn, scale) in REST.items():
        ob = bpy.data.objects[name]
        ob.location, ob.rotation_euler, ob.scale = place, turn, scale


def apply(p, face):
    """Puts the mascot in a pose of moves.py."""
    o, S = bpy.data.objects, m.S
    o["Walker"].location = (p["x"] * S, 0, p["lift"] * S)
    o["Walker"].rotation_euler.y = math.radians(p["lean"])
    yaw = math.radians(p["turn"])
    o["Turn"].rotation_euler.z = yaw
    sx, sy, sz = m.REST_SCALE
    o["Squash"].scale = (sx * p["sx"], sy * p["sx"], sz * p["sz"])
    o["Ball"].rotation_euler.y = math.radians(p["roll"])
    o["Antenna"].rotation_euler.y = math.radians(p["ant"])
    o["Antenna"].scale = (max(p["reel"], .001),) * 3
    for side, dx, dy in (("Left", p["lx"], p["ly"]), ("Right", p["rx"], p["ry"])):
        foot = o["Foot" + side]
        step = Matrix.Rotation(-yaw, 3, "Z") @ Vector((dx, 0, 0))
        foot.location = REST[foot.name][0] + Vector((step.x / sx, step.y / sy, dy / sz + (1 - min(p["feet"], 1)) * 30)) * S
        foot.scale = (max(p["feet"], .001),) * 3
    if face in ("Idle", "Working", "NeedsYou"):
        o["Eyes" + face].rotation_euler = (p["gy"] / m.R, 0, p["gx"] / m.R)
        for side in ("Left", "Right"):
            o[f"Eye{face}{side}"].scale = (1, .3 + .7 * p["blink"], p["blink"])
    if face == "Working":
        o["Trail"].rotation_euler.y = math.radians(p["spin"])
    if face == "NeedsYou":
        o["LoopBead"].scale = (p["bead"],) * 3
    if face == "ReplyReady":
        for name in ("SparkleBig", "SparkleSmall"):
            o[name].scale = (p["star"],) * 3
            o[name].rotation_euler.y = math.radians((p["star"] - 1) * 57)
    o["Tail"].location.x = p["x"] * S
    o["Tail"].scale = (p["tail"], 1, 1) if p["tail"] > .002 else HIDDEN


def moving(face):
    names = ["Walker", "Turn", "Squash", "Ball", "Antenna", "FootLeft", "FootRight", "Tail"]
    if face in ("Idle", "Working", "NeedsYou"):
        names += ["Eyes" + face, f"Eye{face}Left", f"Eye{face}Right"]
    return names + {"Working": ["Trail"], "NeedsYou": ["LoopBead"],
                    "ReplyReady": ["SparkleBig", "SparkleSmall"]}.get(face, [])


def title(name):
    return name.replace("-", " ").title().replace(" ", "")


def bake(name):
    """One action for each move, with one slot for each moving part."""
    _, seconds, loops, face = moves.MOVES[name]
    act = bpy.data.actions.new(title(name))
    act.use_fake_user = True
    names = moving(face)
    for n in names:
        ob = bpy.data.objects[n]
        ob.animation_data_create()
        ob.animation_data.action = act
        ob.animation_data.action_slot = act.slots.new("OBJECT", n)
    last = round(seconds * FPS)
    for f in range(last + 1):
        apply(moves.pose(name, f / FPS), face)
        for n in names:
            for c in CHANNELS:
                bpy.data.objects[n].keyframe_insert(c, frame=f)
    for layer in act.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                for fc in bag.fcurves:
                    for k in fc.keyframe_points:
                        k.interpolation = "LINEAR"
    act.use_frame_range = True
    act.frame_start, act.frame_end = 0, last
    act.use_cyclic = loops
    for n in names:
        bpy.data.objects[n].animation_data.action = None


def play(name):
    """Shows the face of a move and makes its clip the active one."""
    _, seconds, _, face = moves.MOVES[name]
    rest()
    for ob in bpy.data.objects:
        if ob.animation_data:
            ob.animation_data.action = None
    m.show_mood(face)
    act = bpy.data.actions[title(name)]
    for n in moving(face):
        ob = bpy.data.objects[n]
        ob.animation_data_create()
        ob.animation_data.action = act
        ob.animation_data.action_slot = next(s for s in act.slots if s.name_display == n)
    sc = bpy.context.scene
    sc.frame_start, sc.frame_end = 0, round(seconds * FPS)
    sc.frame_set(0)


def build():
    m.clean()
    root = m.build()
    remember()
    for name in moves.MOVES:
        rest()
        bake(name)
    return root


def main(out):
    os.makedirs(out, exist_ok=True)
    root = build()
    sc = bpy.context.scene
    play("idle")
    bpy.ops.wm.save_as_mainfile(filepath=f"{out}/rafu-yarn.blend", compress=True)

    for name in moves.MOVES:
        play(name)
        root.scale = (EXPORT_SCALE,) * 3
        bpy.context.view_layer.update()
        bpy.ops.object.select_all(action="DESELECT")
        for ob in bpy.data.objects:
            if not ob.hide_viewport and (name == "roll" or not ob.name.startswith("Tail")):
                ob.select_set(True)
        bpy.ops.wm.usd_export(
            filepath=f"{out}/rafu-yarn-{name}.usdz", selected_objects_only=True, export_animation=True,
            export_materials=True, generate_preview_surface=True, generate_materialx_network=False,
            export_textures_mode="NEW", export_uvmaps=True, export_normals=True,
            convert_orientation=True, export_global_up_selection="Y",
            export_global_forward_selection="NEGATIVE_Z", root_prim_path="/Rafu3D",
            export_custom_properties=False, author_blender_name=False, triangulate_meshes=True)

    # The GLB holds every part and all the clips. A part that does not belong to
    # a clip is a thousandth of its size in that clip.
    rest()
    for ob in bpy.data.objects:
        ob.hide_viewport = ob.hide_render = False
        if ob.animation_data:
            ob.animation_data.action = None
    parts = list(dict.fromkeys(p for ps in m.MOOD_PARTS.values() for p in ps))
    for name, (_, seconds, _, face) in moves.MOVES.items():
        act = bpy.data.actions[title(name)]
        for n in parts:
            ob = bpy.data.objects[n]
            on = n in m.MOOD_PARTS[face]
            if on and n in moving(face):
                continue
            ob.animation_data_create()
            ob.animation_data.action = act
            ob.animation_data.action_slot = act.slots.new("OBJECT", n)
            ob.scale = (1, 1, 1) if on else HIDDEN
            for f in (0, round(seconds * FPS)):
                ob.keyframe_insert("scale", frame=f)
            ob.scale = (1, 1, 1)
            ob.animation_data.action = None
    for name in moves.MOVES:
        act = bpy.data.actions[title(name)]
        for slot in act.slots:
            tracks = bpy.data.objects[slot.name_display].animation_data.nla_tracks
            tr = tracks.new()
            tr.name = act.name
            tr.strips.new(act.name, 0, act).action_slot = slot
            tr.mute = name != "idle"
    for n in parts:                                     # with no clip: the idle face
        if n not in m.MOOD_PARTS["Idle"]:
            bpy.data.objects[n].scale = HIDDEN
    root.scale = (EXPORT_SCALE,) * 3
    sc.frame_set(0)
    bpy.ops.export_scene.gltf(
        filepath=f"{out}/rafu-yarn-all-moves.glb", export_format="GLB", export_yup=True,
        export_animations=True, export_animation_mode="NLA_TRACKS", export_merge_animation="NLA_TRACK",
        export_force_sampling=False, export_optimize_animation_size=False,
        export_optimize_animation_keep_anim_object=True, export_tangents=True)


if __name__ == "__main__":
    main(os.path.abspath(sys.argv[1]))
