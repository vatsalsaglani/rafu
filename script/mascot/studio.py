"""Lights and camera for the mascot, and a still render of one mood.

    python studio.py FILE.blend OUTPUT.png MOOD [size] [samples] [angle] [height]

MOOD is Idle, Working, NeedsYou, ReplyReady or Asleep. `angle` turns the camera round
the mascot in degrees. `height` 0 gives the flat front view of the 2D artwork.
"""
import math
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mascot as m  # noqa: E402


def setup(size, samples, angle=0, height=4, background="#10141C", ortho=False, transparent=False):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = True
    sc.render.resolution_x = sc.render.resolution_y = size
    sc.render.film_transparent = transparent
    sc.view_settings.view_transform = "Standard"

    # The camera sees a flat backdrop; a soft warm dome lights the mascot.
    world = bpy.data.worlds.new("Studio")
    sc.world = world
    world.use_nodes = True
    nt = world.node_tree
    dome = nt.nodes["Background"]
    dome.inputs[0].default_value = (1.0, 0.93, 0.88, 1)
    dome.inputs[1].default_value = 0.38
    backdrop = nt.nodes.new("ShaderNodeBackground")
    backdrop.inputs[0].default_value = m.srgb(background)
    path = nt.nodes.new("ShaderNodeLightPath")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(path.outputs["Is Camera Ray"], mix.inputs[0])
    nt.links.new(dome.outputs[0], mix.inputs[1])
    nt.links.new(backdrop.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], nt.nodes["World Output"].inputs[0])

    target = Vector((0, 0, 2.17))

    def lamp(name, place, power, side, color):
        light = bpy.data.lights.new(name, "AREA")
        light.shape = "DISK"
        light.energy, light.size, light.color = power, side, color
        ob = bpy.data.objects.new(name, light)
        sc.collection.objects.link(ob)
        ob.location = place
        ob.rotation_euler = (target - Vector(place)).to_track_quat("-Z", "Y").to_euler()

    lamp("Key", (-4.5, -6, 7.5), 900, 5.5, (1, .95, .88))
    lamp("Fill", (6, -7, 1.5), 170, 6, (1, .90, .82))
    lamp("Back", (3.5, 6, 6), 420, 3, (1, .95, .88))

    data = bpy.data.cameras.new("Camera")
    cam = bpy.data.objects.new("Camera", data)
    sc.collection.objects.link(cam)
    a, e = math.radians(angle), math.radians(height)
    cam.location = target + 16 * Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
    cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
    if ortho:
        data.type, data.ortho_scale = "ORTHO", 5.12
    else:
        data.lens = 100
    sc.camera = cam
    return sc


if __name__ == "__main__":
    args = sys.argv[1:]
    size, samples = (int(v) for v in (args[3:5] + ["512", "48"][len(args[3:5]):]))
    angle, height = (float(v) for v in (args[5:7] + ["0", "4"][len(args[5:7]):]))
    bpy.ops.wm.open_mainfile(filepath=os.path.abspath(args[0]))
    m.show_mood(args[2])
    scene = setup(size, samples, angle, height, ortho=height == 0)
    scene.render.filepath = os.path.abspath(args[1])
    bpy.ops.render.render(write_still=True)
