"""What the creek and the lava both need in Blender: the deck, a way to write materials, meshes from arrays, the render, and
the view all round. Blender 5.2, Cycles. Metres, x right, y away, z up; zero is the middle of the plinth's top."""
import math
import os
import sys
import types

import bpy
import numpy as np
from mathutils import Euler, Matrix

MODELS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLINTH = (0.226, 0.176)  # half its width and depth


class Graph:
    """a material, written as sums"""

    def __init__(self, name):
        self.mat = bpy.data.materials.new(name)
        self.mat.use_nodes = True
        self.nt = self.mat.node_tree
        self.nt.nodes.clear()
        self.out = self.nt.nodes.new("ShaderNodeOutputMaterial")

    def node(self, kind, **props):
        n = self.nt.nodes.new(kind)
        for key, value in props.items():
            setattr(n, key, value)
        return n

    def link(self, a, b):
        self.nt.links.new(a, b)

    def math(self, op, a, b=None, clamp=False):
        n = self.node("ShaderNodeMath", operation=op, use_clamp=clamp)
        for i, x in enumerate((a, b)):
            if x is None:
                continue
            if isinstance(x, (int, float)):
                n.inputs[i].default_value = x
            else:
                self.link(x, n.inputs[i])
        return n.outputs[0]

    def world(self):
        return self.node("ShaderNodeNewGeometry").outputs["Position"]

    def attribute(self, name):
        return self.node("ShaderNodeAttribute", attribute_name=name).outputs["Fac"]

    def ss(self, a, b, x):
        """smoothstep from a to b; a > b gives the falling one"""
        if a > b:
            return self.math("SUBTRACT", 1.0, self.ss(b, a, x))
        n = self.node("ShaderNodeMapRange", interpolation_type="SMOOTHSTEP")
        n.inputs["From Min"].default_value, n.inputs["From Max"].default_value = a, b
        n.inputs["To Min"].default_value, n.inputs["To Max"].default_value = 0.0, 1.0
        self.link(x, n.inputs["Value"])
        return n.outputs[0]

    def noise(self, vec, scale, detail=2.0, rough=0.5):
        n = self.node("ShaderNodeTexNoise")
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = rough
        self.link(vec, n.inputs["Vector"])
        return n.outputs[0]

    def principled(self, color, rough):
        n = self.node("ShaderNodeBsdfPrincipled")
        n.inputs["Base Color"].default_value = (*color, 1)
        n.inputs["Roughness"].default_value = rough
        n.inputs["IOR"].default_value = 1.5
        self.link(n.outputs[0], self.out.inputs["Surface"])
        return n


def build_deck():
    """the deck as Models/render.py stands it up, with a record on and the arm down; an empty scene otherwise. Gives its
    parts back"""
    sys.path.insert(0, MODELS)
    render = types.ModuleType("render")
    render.__file__ = os.path.join(MODELS, "render.py")
    source = open(render.__file__).read().rstrip()
    assert source.endswith("main()")
    exec(compile(source[: -len("main()")], render.__file__, "exec"), render.__dict__)
    tt = render.tt
    bpy.ops.wm.read_factory_settings(use_empty=True)
    tt.make_materials()
    tt.build_plinth()
    spin = tt.build_platter()
    tt.build_controls()
    tt.build_tonearm_base()
    arm = tt.build_tonearm()
    render.add_record(spin)
    render.pose_arm(arm)
    render.light_lamp()
    bpy.context.view_layer.update()
    return [o for o in bpy.data.objects if o.type in ("MESH", "CURVE")]


def setup_render(samples, look="AgX - Medium High Contrast", exposure=0.0, clamp=10.0):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        for device in prefs.devices:
            device.use = True
        scene.cycles.device = "GPU"
    except Exception as error:
        print("GPU unavailable:", error)
    c = scene.cycles
    c.samples = samples
    c.use_denoising = True
    c.denoiser = "OPENIMAGEDENOISE"
    c.max_bounces = 6
    c.glossy_bounces = 4
    c.volume_bounces = 1
    c.sample_clamp_indirect = clamp
    c.seed = 0
    scene.render.use_persistent_data = True
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = look
    scene.view_settings.exposure = exposure
    world = bpy.data.worlds.new("Sky")
    world.use_nodes = True
    world.node_tree.nodes.clear()
    scene.world = world
    return c


def save_as(kind, depth):
    """what the next render is written as"""
    ims = bpy.context.scene.render.image_settings
    if hasattr(ims, "media_type"):
        ims.media_type = "IMAGE"
    ims.file_format = kind
    ims.color_mode = "RGB"
    ims.color_depth = depth


def mesh_object(name, points, corners, sizes, mat, values=None):
    """a mesh from its points and, face after face, the corners of each; values: numbers kept with every point"""
    m = bpy.data.meshes.new(name)
    m.vertices.add(len(points))
    m.vertices.foreach_set("co", points.astype(np.float32).ravel())
    m.loops.add(len(corners))
    m.loops.foreach_set("vertex_index", corners.astype(np.int32))
    m.polygons.add(len(sizes))
    m.polygons.foreach_set("loop_start", np.concatenate([[0], np.cumsum(sizes)[:-1]]).astype(np.int32))
    m.update(calc_edges=True)
    m.polygons.foreach_set("use_smooth", np.ones(len(sizes), bool))
    for key, value in (values or {}).items():
        m.attributes.new(key, "FLOAT", "POINT").data.foreach_set("value", value.astype(np.float32).ravel())
    m.materials.append(mat)
    o = bpy.data.objects.new(name, m)
    bpy.context.collection.objects.link(o)
    return o


def grid_mesh(name, xs, ys, z, mat, values=None):
    """a sheet over a grid of places, z high at each"""
    nx, ny = len(xs), len(ys)
    x, y = np.meshgrid(xs, ys)
    i, j = np.meshgrid(np.arange(nx - 1), np.arange(ny - 1))
    a = (j * nx + i).ravel()
    quads = np.stack([a, a + 1, a + 1 + nx, a + nx], -1)
    return mesh_object(name, np.stack([x, y, z], -1).reshape(-1, 3), quads.ravel(), np.full(len(quads), 4), mat, values)


def view_all_round(path, samples):
    """what a point in the middle of the deck sees: 256 x 128, the far side in the middle, linear light"""
    import OpenImageIO as oiio
    w, h = 256, 128
    scene = bpy.context.scene
    cam = scene.camera
    cam.data.type = "PANO"
    try:
        cam.data.panorama_type = "EQUIRECTANGULAR"
    except Exception:
        cam.data.cycles.panorama_type = "EQUIRECTANGULAR"
    cam.data.clip_start = 0.001
    cam.matrix_world = Euler((math.radians(90), 0, 0)).to_matrix().to_4x4()
    scene.render.film_transparent = False
    scene.render.resolution_x, scene.render.resolution_y = w, h
    scene.cycles.samples = samples
    save_as("OPEN_EXR", "32")
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    f = oiio.ImageInput.open(path)
    seen = np.asarray(f.read_image(0, 0, 0, 3, "float")).reshape(h, w, 3)
    f.close()
    os.remove(path)
    return seen


def new_camera():
    cam = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
    bpy.context.collection.objects.link(cam)
    bpy.context.scene.camera = cam
    return cam


def looking_down(cam, x0, x1, y0, y1):
    """the camera straight above a stretch of ground, without perspective"""
    cam.data.type = "ORTHO"
    cam.data.sensor_fit = "HORIZONTAL"
    cam.data.ortho_scale = x1 - x0
    cam.data.clip_end = 10
    cam.matrix_world = Matrix.Translation(((x0 + x1) / 2, (y0 + y1) / 2, 2.0))
