"""Lava Veins: the light of the place. Blender 5.2, Cycles.

    Blender --background --factory-startup --python Models/places/lava_light.py -- <folder>

It reads the ground from shape.npz (lava_ground.py) and writes light.npz:
    shade    how much of the dusk's light every spot of the ground keeps with the deck standing there
    sky      what the deck sees all round it, the lava glowing"""
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stage

SUN = dict(azimuth=142.0, elevation=30.0, strength=2.2, angle=14.0, color=(1.0, 0.93, 0.86))
SKY, CLOUD = 0.85, 1.15
LAVA, HOT = 17.0, (1.0, 0.15, 0.022)  # how strongly the liquid shines, and its colour


def dusk():
    """a low sun behind haze, a sky that is paler to the left, and a soft opening in the clouds up and to the left, which
    gives the record its sheen from straight above"""
    az, el = math.radians(SUN["azimuth"]), math.radians(SUN["elevation"])
    toward = Vector((math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el)))
    lamp = bpy.data.lights.new("Dusk", "SUN")
    lamp.energy, lamp.angle, lamp.color = SUN["strength"], math.radians(SUN["angle"]), SUN["color"]
    o = bpy.data.objects.new("Dusk", lamp)
    o.rotation_euler = toward.to_track_quat("Z", "Y").to_euler()
    bpy.context.collection.objects.link(o)
    nt = bpy.context.scene.world.node_tree
    new, link = nt.nodes.new, nt.links.new
    way = new("ShaderNodeTexCoord").outputs["Generated"]
    part = new("ShaderNodeSeparateXYZ")
    link(way, part.inputs[0])
    ramp = new("ShaderNodeValToRGB")
    e = ramp.color_ramp.elements
    e[0].position, e[0].color = 0.0, (0.55, 0.50, 0.55, 1)
    e[1].position, e[1].color = 0.75, (0.20, 0.25, 0.34, 1)
    e.new(0.25).color = (0.44, 0.48, 0.56, 1)
    link(part.outputs["Z"], ramp.inputs[0])

    def between(kind, v, a, b, c, d):
        n = new("ShaderNodeMapRange")
        n.interpolation_type = kind
        for at, value in (("From Min", a), ("From Max", b), ("To Min", c), ("To Max", d)):
            n.inputs[at].default_value = value
        link(v, n.inputs["Value"])
        return n.outputs[0]

    side = between("LINEAR", part.outputs["X"], -1, 1, 1.7 * SKY, 0.35 * SKY)
    sky = new("ShaderNodeBackground")
    link(ramp.outputs[0], sky.inputs[0])
    link(side, sky.inputs[1])
    near = new("ShaderNodeVectorMath")
    near.operation = "DOT_PRODUCT"
    near.inputs[1].default_value = Vector((-0.40, 0.31, 0.86)).normalized()
    link(way, near.inputs[0])
    cloud = new("ShaderNodeBackground")
    cloud.inputs[0].default_value = (0.86, 0.88, 0.95, 1)
    link(between("SMOOTHERSTEP", near.outputs["Value"], 0.885, 1.0, 0.0, CLOUD), cloud.inputs[1])
    both = new("ShaderNodeAddShader")
    link(sky.outputs[0], both.inputs[0])
    link(cloud.outputs[0], both.inputs[1])
    link(both.outputs[0], new("ShaderNodeOutputWorld").inputs["Surface"])
    return o


def shade(f, deck):
    """the light on a sheet of paper laid where the ground is, with the deck standing on it, against the same without"""
    w, h = 740, 680
    mat = bpy.data.materials.new("Paper")
    mat.use_nodes = True
    mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.5, 0.5, 0.5, 1)
    im = bpy.data.images.new("Paper", w, h, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
    tex.image = im
    mat.node_tree.nodes.active = tex
    x, y = f["x"], f["y"]
    bpy.ops.mesh.primitive_plane_add(size=1)
    paper = bpy.context.object
    paper.scale = (x[-1] - x[0], y[-1] - y[0], 1)
    paper.location = ((x[-1] + x[0]) / 2, (y[-1] + y[0]) / 2, float(f["ground"]) + 0.0006)
    paper.data.materials.append(mat)
    got = []
    bpy.context.scene.cycles.samples = 96
    bpy.ops.object.select_all(action="DESELECT")
    paper.select_set(True)
    bpy.context.view_layer.objects.active = paper
    for gone in (False, True):
        for q in deck:
            q.hide_render = gone
        bpy.ops.object.bake(type="DIFFUSE", pass_filter={"DIRECT", "INDIRECT"}, margin=0)
        a = np.empty(w * h * 4, np.float32)
        im.pixels.foreach_get(a)
        got.append(a.reshape(h, w, 4)[..., :3].mean(-1))
    bpy.data.objects.remove(paper, do_unlink=True)
    print("lava: darkest shade", (got[0].min() / got[1].mean()).round(2), flush=True)
    return got[0] / got[1].mean()


def rock(name, strength):
    """dark rock that shines like the liquid as strongly as strength(g) says"""
    g = stage.Graph(name)
    d = g.node("ShaderNodeBsdfDiffuse")
    d.inputs[0].default_value = (0.03, 0.03, 0.031, 1)
    e = g.node("ShaderNodeEmission")
    e.inputs[0].default_value = (*HOT, 1)
    s = strength(g)
    if isinstance(s, float):
        e.inputs[1].default_value = s
    else:
        g.link(s, e.inputs[1])
    both = g.node("ShaderNodeAddShader")
    g.link(d.outputs[0], both.inputs[0])
    g.link(e.outputs[0], both.inputs[1])
    g.link(both.outputs[0], g.out.inputs["Surface"])
    return g.mat


def main():
    out = os.path.abspath(sys.argv[sys.argv.index("--") + 1])
    f = np.load(out + "/shape.npz")
    stage.build_deck()
    deck = list(bpy.data.objects)
    c = stage.setup_render(96, clamp=8.0)
    dusk()
    kept = shade(f, deck)
    # the ground, and the liquid as one sheet under it that shows where the ground goes deeper
    x, y, level = f["x"][::2], f["y"][::2], float(f["ground"])
    stage.grid_mesh(
        "Ground",
        x,
        y,
        level + f["z"][::2, ::2],
        rock("Ground", lambda g: g.math("MULTIPLY", g.ss(0.5, 1.0, g.attribute("part")), 0.10 * LAVA)),
        dict(part=f["part"][::2, ::2])
    )
    ends = np.array([x[0], x[-1]]), np.array([y[0], y[-1]])
    stage.grid_mesh("Liquid", *ends, np.full((2, 2), level - float(f["deep"])), rock("Liquid", lambda g: LAVA))
    stage.new_camera()
    sky = stage.view_all_round(out + "/sky.exr", 512)
    np.savez(out + "/light.npz", shade=kept, sky=sky)
    print(
        "lava: light from above", sky[:64].mean((0, 1)).round(3), "and from below", sky[64:].mean((0, 1)).round(3),
        flush=True
    )


main()
