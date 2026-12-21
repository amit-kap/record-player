"""Bakes the Studio's floor: a matte dark sweep that fades away behind the deck, with the soft shadow the deck
throws on it under one large light. Run by scripts/build-studio.sh.

App axes: x right, y up, z toward the viewer. Blender has them as x, -z, y."""
import math
import os
import sys

import bpy
import mathutils
import numpy as np

MODEL, OUT = sys.argv[sys.argv.index("--") + 1:]
WORK = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "build", "studio")

GROUND = -0.090  # `groundHeight` in TurntableSpec
FLOOR = 4.0      # metres the picture covers (`floorSize` in StudioEnvironment)
PIXELS = 2048
SHADOWED = 2.0   # metres in the middle that take the deck's shadow

# The sweep, as display values 0...255: `NEAR` in front of the deck to `FAR` behind it, along `AXIS` (x, z).
NEAR, FAR = 80, 9
AXIS = np.array([-0.22, -0.975]) / math.hypot(-0.22, -0.975)
STARTS, ENDS = -0.42, 0.72
SIDES = 0.12     # how much the sweep darkens toward its sides

# The large light behind the deck's left shoulder, and the room's own light, which opens the shadow.
AZIMUTH, ELEVATION, DISTANCE = -104, 50, 2.2
RADIUS = DISTANCE * math.tan(math.radians(27))
SOFTNESS, POWER, ROOM = 1.5, 12.0, 0.9


def shadow():
    """How much of the light reaches each point of the floor, 1 where the deck takes none of it."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    bpy.ops.wm.usd_import(filepath=MODEL)
    deck = [o for o in scene.objects if o.type == "MESH"]
    for part in deck:
        part.visible_camera = False

    bpy.ops.mesh.primitive_plane_add(size=12, location=(0, 0, GROUND))
    paint = bpy.data.materials.new("floor")
    paint.use_nodes = True
    surface = paint.node_tree.nodes["Principled BSDF"]
    surface.inputs["Base Color"].default_value = (0.5, 0.5, 0.5, 1)
    surface.inputs["Roughness"].default_value = 1
    surface.inputs["Specular IOR Level"].default_value = 0
    bpy.context.object.data.materials.append(paint)

    scene.world = bpy.data.worlds.new("room")
    scene.world.use_nodes = True
    room = scene.world.node_tree.nodes["Background"]
    room.inputs[0].default_value = (1, 1, 1, 1)
    room.inputs[1].default_value = ROOM

    a, e = math.radians(AZIMUTH), math.radians(ELEVATION)
    toward = mathutils.Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
    lamp = bpy.data.lights.new("softbox", "AREA")
    lamp.shape = "DISK"
    lamp.size = 2 * RADIUS * SOFTNESS
    lamp.energy = POWER * math.pi * math.pi * RADIUS * RADIUS
    softbox = bpy.data.objects.new("softbox", lamp)
    scene.collection.objects.link(softbox)
    softbox.location = toward * DISTANCE
    softbox.rotation_euler = (-toward).to_track_quat("-Z", "Y").to_euler()
    softbox.visible_camera = False

    above = bpy.data.cameras.new("above")
    above.type = "ORTHO"
    above.ortho_scale = SHADOWED
    scene.camera = bpy.data.objects.new("above", above)
    scene.collection.objects.link(scene.camera)
    scene.camera.location = (0, 0, 6)

    scene.render.engine = "CYCLES"
    scene.cycles.samples = 160
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 4
    cards = bpy.context.preferences.addons["cycles"].preferences
    cards.compute_device_type = "METAL"
    cards.get_devices()
    for card in cards.devices:
        card.use = True
    scene.cycles.device = "GPU"
    side = PIXELS // 2
    scene.render.resolution_x = scene.render.resolution_y = side
    scene.view_settings.view_transform = "Raw"
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_depth = "32"

    def picture(name):
        scene.render.filepath = os.path.join(WORK, name)
        bpy.ops.render.render(write_still=True)
        image = bpy.data.images.load(scene.render.filepath)
        return np.array(image.pixels[:], dtype="f").reshape(side, side, 4)[::-1, :, :3].mean(2)

    lit = picture("floor-with-deck.exr")
    for part in deck:
        part.hide_render = True
    return np.clip(lit / np.maximum(picture("floor-alone.exr"), 1e-5), 0, 1.05)


def spread(ratio, at):
    """`ratio`, which covers the middle `SHADOWED` metres, read at the picture's own points."""
    side = ratio.shape[0]
    u = (at + SHADOWED / 2) / SHADOWED * side - 0.5
    i = np.clip(np.floor(u).astype(int), 0, side - 2)
    f = np.clip(u - i, 0, 1).astype("f")
    rows = ratio[i] * (1 - f[:, None]) + ratio[i + 1] * f[:, None]
    return rows[:, i] * (1 - f[None]) + rows[:, i + 1] * f[None]


def linear(v):
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def encoded(v):
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * np.maximum(v, 1e-9) ** (1 / 2.4) - 0.055)


os.makedirs(WORK, exist_ok=True)
at = (np.arange(PIXELS) + 0.5) / PIXELS * FLOOR - FLOOR / 2
x, z = np.meshgrid(at, at)  # the first row is the far edge
t = np.clip((x * AXIS[0] + z * AXIS[1] - STARTS) / (ENDS - STARTS), 0, 1)
t = t * t * (3 - 2 * t) * 0.35 + t * 0.65
across = x * -AXIS[1] + z * AXIS[0]
sweep = (NEAR + (FAR - NEAR) * t) * (1 - SIDES * np.clip(np.abs(across + 0.1) / 0.9, 0, 1.6) ** 2)

reaches = spread(shadow(), at)
# The shadow has all but gone where its bake ends; the rest fades out so no edge shows.
fade = np.clip((SHADOWED / 2 - np.maximum(np.abs(x), np.abs(z))) / 0.25, 0, 1)
reaches = 1 + (reaches - 1) * fade

# Half a step of noise either way, so the slow dark ramp does not fall into bands.
noise = np.random.default_rng(1)
shown = encoded(linear(np.maximum(sweep, 2) / 255) * np.maximum(reaches, 0)) * 255
shown = np.clip(np.round(shown + noise.random(shown.shape) - noise.random(shown.shape)), 0, 255)

pixels = np.ones((PIXELS, PIXELS, 4), "f")
pixels[..., :3] = (shown[::-1] / 255)[..., None]
image = bpy.data.images.new("floor", PIXELS, PIXELS, alpha=False)
image.colorspace_settings.name = "sRGB"
image.pixels.foreach_set(pixels.ravel())
image.filepath_raw = OUT
image.file_format = "PNG"
image.save()
