"""Builds the turntable model and exports it for the app.

Run through scripts/build-model.sh:
    Blender --background --python Models/turntable.py -- <out.usdz> [preview.png]

The layout follows a classic direct-drive DJ deck (reference: Audio-Technica AT-LP140XP), without branding.

Coordinates. The app's table plane is x right, z toward the viewer, y up. Blender is x right, y away, z up,
so a table point (x, tz) is Blender (x, -tz). The top of the plinth is z = 0. Units are metres.

Named parts the app drives (keep in sync with TurntableScene.swift and TurntableGeometry.standard):
    Spin       platter, slipmat and spindle; origin at the spindle
    Arm        the moving tonearm, modelled along the app's +z (Blender -y); origin at the pivot
    BtnStart, BtnPrev, BtnNext   pressable buttons
    StrobeLamp the lamp that lights the strobe dots
Just before export, join_meshes() merges same-material meshes inside each of these groups (and the static rest).
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

# --- Geometry shared with the app -------------------------------------------------------------------------------
SPINDLE = (-0.0452, -0.0006)  # measured on the official top photo (circle fits to the platter rings)
PIVOT = (0.1546, -0.0801)  # the arm's pivot: its bearing screw in the official top photo, 215 mm from the spindle
ARM_BASE = (0.1525, -0.0805)  # centre of the round well the arm base sits in, from the manual's top drawing
ARM_LENGTH = 0.2305
REST_SWING = math.radians(58.3)
PLATTER_RADIUS = 0.166
PLATTER_TOP = 0.0166  # top of the slipmat, from the manual's front drawing
SPINDLE_TOP = PLATTER_TOP + 0.0125  # the tip of the record pin
ARM_AXIS_HEIGHT = PLATTER_TOP + 0.0168  # tube axis above the plinth when the needle is down
STYLUS_DROP = 0.0148

PLINTH = (0.452, 0.352, 0.048)
PITCH = (0.1883, 0.0814)  # the middle of the pitch fader's tray
QUARTZ, REVERSE = (0.1536, 0.1264), (0.1884, 0.0033)  # two round buttons in dishes sunk into the top
DISH = 0.0091
PITCH_TRAY = (0.0236, 0.1277)
PITCH_TRAVEL = 0.0500  # how far the cap runs from the middle to either end of its scale

# The platter's coned rim, as (radius, height) at its top and bottom edge, and the strobe rows on it:
# (radius, count, dot radius). Keep in step with strobeRows and strobeBand in TurntableSpec.swift.
RIM_TOP = (0.1513, 0.0136)
RIM_BOTTOM = (0.1642, 0.0042)
STROBE_ROWS = [(0.1623, 180, 0.00103), (0.1591, 176, 0.00165), (0.1562, 172, 0.00105), (0.1533, 168, 0.00108)]


def rim_height(radius):
    share = (radius - RIM_TOP[0]) / (RIM_BOTTOM[0] - RIM_TOP[0])
    return RIM_TOP[1] + (RIM_BOTTOM[1] - RIM_TOP[1]) * share


def table(x, tz, z=0.0):
    return Vector((x, -tz, z))


# --- Materials --------------------------------------------------------------------------------------------------
GRAIN_TILE = 0.022  # metres covered by one repeat of the grain texture
_grain = None


def grain_image():
    """A tileable normal map of fine pebbly grain, like powder coat or soft-touch plastic."""
    global _grain
    if _grain is not None:
        return _grain
    import numpy as np

    size = 512
    noise = np.random.default_rng(7).standard_normal((size, size))
    fx = np.fft.fftfreq(size)[:, None]
    fy = np.fft.fftfreq(size)[None, :]
    radius = np.sqrt(fx**2 + fy**2)
    band = np.exp(-(((radius - 0.11) / 0.07) ** 2))  # band-pass: grains of similar size, no large blotches
    height = np.real(np.fft.ifft2(np.fft.fft2(noise) * band))
    height /= height.std()
    nx = -(np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.30
    ny = -(np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.30
    length = np.sqrt(nx**2 + ny**2 + 1)
    pixels = np.stack([nx / length * 0.5 + 0.5, ny / length * 0.5 + 0.5, 1 / length * 0.5 + 0.5, np.ones_like(nx)], axis=-1)

    image = bpy.data.images.new("Grain", size, size, alpha=False, is_data=True)
    image.pixels.foreach_set(pixels.astype("float32").ravel())
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "textures")
    os.makedirs(folder, exist_ok=True)
    image.filepath_raw = os.path.join(folder, "grain.png")
    image.file_format = "PNG"
    image.save()
    image.colorspace_settings.name = "Non-Color"
    _grain = image
    return image


_fleck = None


def fleck_image():
    """A tileable near-black colour map with sparse bright flakes, like the sparkling paint around the arm base."""
    global _fleck
    if _fleck is not None:
        return _fleck
    import numpy as np

    size = 96
    rng = np.random.default_rng(11)
    value = np.full((size, size), 0.012)
    hits = rng.random((size, size)) < 0.006
    value[hits] = rng.uniform(0.10, 0.45, hits.sum())
    pixels = np.stack([value, value, value, np.ones_like(value)], axis=-1)
    image = bpy.data.images.new("Fleck", size, size, alpha=False)
    image.pixels.foreach_set(pixels.astype("float32").ravel())
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "textures")
    os.makedirs(folder, exist_ok=True)
    image.filepath_raw = os.path.join(folder, "fleck.png")
    image.file_format = "PNG"
    image.save()
    _fleck = image
    return image


_weave = None


def weave_image():
    """A tileable dark colour map with the mottled fibre of pressed felt."""
    global _weave
    if _weave is not None:
        return _weave
    import numpy as np

    size = 256
    noise = np.random.default_rng(23).standard_normal((size, size))
    fx = np.fft.fftfreq(size)[:, None]
    fy = np.fft.fftfreq(size)[None, :]
    radius = np.sqrt(fx**2 + fy**2)
    band = np.exp(-(((radius - 0.16) / 0.10) ** 2))
    fibre = np.real(np.fft.ifft2(np.fft.fft2(noise) * band))
    fibre /= fibre.std()
    value = np.clip(0.070 + fibre * 0.045, 0.015, 0.25)
    pixels = np.stack([value, value, value, np.ones_like(value)], axis=-1)
    image = bpy.data.images.new("Weave", size, size, alpha=False)
    image.pixels.foreach_set(pixels.astype("float32").ravel())
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "textures")
    os.makedirs(folder, exist_ok=True)
    image.filepath_raw = os.path.join(folder, "weave.png")
    image.file_format = "PNG"
    image.save()
    _weave = image
    return image


def material(name, white, roughness, metallic=0.0, color=None, emission=None, grain=0.0, specular=None, flecks=False,
             weave=False, brushed=False):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    rgb = color or (white, white, white)
    bsdf.inputs["Base Color"].default_value = (*rgb, 1)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    # No part has a clear coat, but the app still works its shine out: at the default near-mirror roughness that
    # fails where a lamp is mirrored exactly, and leaves black specks.
    bsdf.inputs["Coat Roughness"].default_value = 0.5
    if specular is not None:
        bsdf.inputs["Specular IOR Level"].default_value = specular
    if emission:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1)
        bsdf.inputs["Emission Strength"].default_value = 2
    if weave:
        fibre = nodes.new("ShaderNodeTexImage")
        fibre.image = weave_image()
        links.new(fibre.outputs["Color"], bsdf.inputs["Base Color"])
        mat["grain"] = True
    if brushed:
        # Turned metal: the highlight stretches across the turning marks, around the part's own upright axis.
        tangent = nodes.new("ShaderNodeTangent")
        tangent.direction_type, tangent.axis = "RADIAL", "Z"
        bsdf.inputs["Anisotropic"].default_value = 0.85
        links.new(tangent.outputs["Tangent"], bsdf.inputs["Tangent"])
        # The bow-tie sheen of a turned face, as a tone around the axis (stills only; the export keeps the flat colour).
        coords = nodes.new("ShaderNodeTexCoord")
        split = nodes.new("ShaderNodeSeparateXYZ")
        links.new(coords.outputs["Object"], split.inputs[0])
        turn = nodes.new("ShaderNodeMath"); turn.operation = "ARCTAN2"
        links.new(split.outputs["Y"], turn.inputs[0]); links.new(split.outputs["X"], turn.inputs[1])
        twice = nodes.new("ShaderNodeMath"); twice.operation = "MULTIPLY"; twice.inputs[1].default_value = 2.0
        links.new(turn.outputs[0], twice.inputs[0])
        phase = nodes.new("ShaderNodeMath"); phase.operation = "ADD"; phase.inputs[1].default_value = 1.2
        links.new(twice.outputs[0], phase.inputs[0])
        wave = nodes.new("ShaderNodeMath"); wave.operation = "COSINE"
        links.new(phase.outputs[0], wave.inputs[0])
        tone = nodes.new("ShaderNodeMapRange")
        tone.inputs["From Min"].default_value, tone.inputs["From Max"].default_value = -1.0, 1.0
        tone.inputs["To Min"].default_value, tone.inputs["To Max"].default_value = white * 0.35, white * 1.6
        links.new(wave.outputs[0], tone.inputs["Value"])
        links.new(tone.outputs["Result"], bsdf.inputs["Base Color"])
    if flecks:
        flakes = nodes.new("ShaderNodeTexImage")
        flakes.image = fleck_image()
        flakes.interpolation = "Closest"
        links.new(flakes.outputs["Color"], bsdf.inputs["Base Color"])
        mat["grain"] = True
    if grain > 0:
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = grain_image()
        normal = nodes.new("ShaderNodeNormalMap")
        normal.inputs["Strength"].default_value = grain
        links.new(texture.outputs["Color"], normal.inputs["Color"])
        links.new(normal.outputs["Normal"], bsdf.inputs["Normal"])
        mat["grain"] = True
    return mat


M = {}


def make_materials():
    M["plinth"] = material("Plinth", 0.006, 0.36, grain=0.08, specular=0.22)  # satin: it mirrors a soft light as a broad band
    M["panel"] = material("Panel", 0.012, 0.75, grain=0.4)
    M["well"] = material("Well", 0.006, 0.8)
    M["dish"] = material("ButtonDish", 0.003, 0.40, specular=0.25)
    M["led_off"] = material("LedOff", 0.06, 0.5)
    M["tray"] = material("PitchTray", 0.006, 0.55, specular=0.2)
    M["cap"] = material("GlossCap", 0.003, 0.24, specular=0.5)
    M["void"] = material("Void", 0.0, 1.0, specular=0.0)
    M["platter"] = material("Platter", 0.10, 0.38, 1.0)
    M["bright"] = material("BrightMetal", 0.78, 0.26, 1.0)
    M["satin"] = material("SatinMetal", 0.55, 0.42, 1.0)  # the counterweight
    M["rim"] = material("StrobeRim", 0.007, 0.75, specular=0.05)  # charcoal and matte, so no light band crosses the dot rows
    M["dots"] = material("StrobeDot", 0.24, 0.85, specular=0.1)  # satin, so the dots stay light from every side
    M["gunmetal"] = material("Gunmetal", 0.016, 0.42, 0.6)  # the headshell
    M["steel"] = material("Steel", 0.45, 0.35, 1.0)
    M["black_metal"] = material("BlackMetal", 0.022, 0.32, 1.0)
    M["knurl"] = material("Knurl", 0.09, 0.40, 0.7)  # the locking collar's fine beads, which catch light all across
    M["felt"] = material("Felt", 0.004, 0.9, grain=2.6, specular=0.12, weave=True)
    M["rubber"] = material("Rubber", 0.009, 0.6, grain=1.0, specular=0.25)
    M["foot"] = material("FootRubber", 0.005, 0.50, specular=0.35)
    M["button"] = material("Button", 0.012, 0.45, grain=0.7)
    M["arm"] = material("ArmBlack", 0.003, 0.38, specular=0.24)  # satin black paint on the tube; metal there shines at the edges
    M["bowl"] = material("ArmBowl", 0.0015, 0.50, specular=0.10)
    M["speckle"] = material("Speckle", 0.004, 0.55, grain=0.8, specular=0.18, flecks=True)  # the sparkling paint around the arm base
    M["edge"] = material("WornEdge", 0.11, 0.30, 1.0)  # rims that catch the light on the arm base
    M["adapter"] = material("AdapterMetal", 0.60, 0.45, 0.35, brushed=True)  # pale matte aluminium
    M["baseplate"] = material("BasePlate", 0.003, 0.34, specular=0.22)
    M["moulded"] = material("Moulded", 0.003, 0.36, specular=0.18)  # the gimbal frame: satin black, not mirror metal  # moulded dark grey plate under the arm
    M["silver"] = material("SilverBand", 0.62, 0.27, 1.0, brushed=True)  # the counterweight: brushed, so it shades across its width  # the counterweight; part diffuse so it stays bright against black
    M["lip"] = material("PlatterLip", 0.32, 0.55, 0.0, specular=0.6)  # part diffuse, so the ring stays bright all the way round
    M["key"] = material("Key", 0.008, 0.45, specular=0.25)  # flat black keys and buttons
    M["gloss"] = material("GlossBlack", 0.012, 0.22)  # the fader cap
    M["pad"] = material("PadBlack", 0.003, 0.38, specular=0.35)  # the satin black start/stop cap
    M["piano"] = material("PianoBlack", 0.004, 0.20, specular=0.12)  # the knob's glossy black, which mirrors little
    M["dial"] = material("DialFace", 0.006, 0.50, specular=0.18)  # the power knob's satin face, near the plinth's tone
    M["bezel"] = material("Bezel", 0.006, 0.30, specular=0.22)  # black rings and the power knob
    M["keycap"] = material("KeyCap", 0.004, 0.50, specular=0.08)  # the dark keys at the front
    M["post"] = material("Post", 0.05, 0.22, 1.0)  # the dark polished stylus-light post
    M["spun"] = material("SpunBlack", 0.018, 0.30, 1.0, brushed=True)  # the turned black tops of the stylus light and its button
    M["ink"] = material("Ink", 0.9, 0.5)
    M["ink_dark"] = material("InkOnDark", 0.9, 0.5)  # white print on black parts; a theme may recolour the plinth's own ink
    M["print"] = material("Print", 0.52, 0.6)  # the dimmer grey print of the scales around the arm base
    M["lamp"] = material("Lamp", 0.0, 0.3, color=(0.02, 0.04, 0.12))
    M["led"] = material("Led", 0.0, 0.40, color=(0.01, 0.04, 0.42), specular=0.2)
    M["light_cap"] = material("LightCap", 0.42, 0.40)
    M["lens"] = material("Lens", 0.0, 0.08, color=(0.02, 0.025, 0.03))
    M["wire_red"] = material("WireRed", 0.0, 0.5, color=(0.30, 0.01, 0.01))
    M["wire_white"] = material("WireWhite", 0.45, 0.5)
    M["wire_green"] = material("WireGreen", 0.0, 0.5, color=(0.01, 0.16, 0.03))
    M["wire_blue"] = material("WireBlue", 0.0, 0.5, color=(0.0, 0.20, 0.50))
    M["cartridge"] = material("Cartridge", 0.0, 0.30, color=(0.004, 0.007, 0.030))


# --- Mesh helpers -----------------------------------------------------------------------------------------------
def face_outward(mesh):
    """Turn every face of a closed mesh outward: the app draws only the outside of a face, Blender both sides."""
    shape = bmesh.new()
    shape.from_mesh(mesh)
    if shape.faces and all(len(edge.link_faces) == 2 for edge in shape.edges):
        bmesh.ops.recalc_face_normals(shape, faces=shape.faces)
        shape.to_mesh(mesh)
    shape.free()


def finish(obj, mat, parent=None, bevel=0.0, smooth=True):
    face_outward(obj.data)
    obj.data.materials.append(M[mat])
    if M[mat].get("grain"):
        # Grain is laid on from above, at real-world scale, whatever the size of the part.
        mesh = obj.data
        layer = mesh.uv_layers.active or mesh.uv_layers.new(name="UVMap")
        for loop in mesh.loops:
            world = obj.matrix_world @ mesh.vertices[loop.vertex_index].co
            layer.data[loop.index].uv = ((world.x + world.z) / GRAIN_TILE, (world.y + world.z) / GRAIN_TILE)
    if bevel > 0:
        mod = obj.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 3
        mod.limit_method = "ANGLE"
        mod.angle_limit = math.radians(40)
    if smooth:
        for polygon in obj.data.polygons:
            polygon.use_smooth = True
        # Keep hard edges crisp where faces meet at more than 30 degrees; a bevelled part has no such edge left.
        if bevel == 0:
            obj.data.set_sharp_from_angle(angle=math.radians(30))
        mod = obj.modifiers.new("Normals", "WEIGHTED_NORMAL")
        mod.keep_sharp = True
    if parent is not None:
        world = obj.matrix_world.copy()
        obj.parent = parent
        obj.matrix_world = world
    return obj


def cylinder(name, mat, at, radius, bottom, top, parent=None, bevel=0.0, vertices=96, radius_top=None):
    centre = Vector((at.x, at.y, (bottom + top) / 2))
    if radius_top is None:
        bpy.ops.mesh.primitive_cylinder_add(vertices=vertices, radius=radius, depth=top - bottom, location=centre)
    else:
        bpy.ops.mesh.primitive_cone_add(
            vertices=vertices, radius1=radius, radius2=radius_top, depth=top - bottom, location=centre
        )
    obj = bpy.context.object
    obj.name = name
    bpy.context.view_layer.update()
    return finish(obj, mat, parent, bevel)


def box(name, mat, at, size, bottom, top, parent=None, bevel=0.0, yaw=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=(at.x, at.y, (bottom + top) / 2), rotation=(0, 0, yaw))
    obj = bpy.context.object
    obj.name = name
    obj.scale = (size[0], size[1], top - bottom)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bpy.context.view_layer.update()
    return finish(obj, mat, parent, bevel, smooth=bevel > 0)


def knurled(name, mat, at, radius, bottom, top, parent=None, teeth=48, depth=0.0006):
    """A cylinder with a ridged grip, like the edge of a knob."""
    verts, faces = [], []
    steps = teeth * 2
    for i in range(steps):
        angle = 2 * math.pi * i / steps
        r = radius if i % 2 == 0 else radius - depth
        verts.append((at.x + r * math.cos(angle), at.y + r * math.sin(angle), bottom))
        verts.append((at.x + r * math.cos(angle), at.y + r * math.sin(angle), top))
    for i in range(steps):
        a, b = 2 * i, 2 * ((i + 1) % steps)
        faces.append((a, b, b + 1, a + 1))
    faces.append(tuple(range(0, 2 * steps, 2))[::-1])
    faces.append(tuple(range(1, 2 * steps, 2)))
    return from_data(name, mat, verts, faces, parent, smooth=False)


def from_data(name, mat, verts, faces, parent=None, smooth=True, bevel=0.0):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    bpy.context.view_layer.update()
    return finish(obj, mat, parent, bevel, smooth)


def rounded_outline(at, size, radius, steps=6):
    """Corner points of a rounded rectangle, counter-clockwise from above."""
    w, d = size[0] / 2 - radius, size[1] / 2 - radius
    points = []
    for k, (sx, sy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
        for i in range(steps + 1):
            angle = math.radians(90 * k + 90 * i / steps)
            points.append((at.x + sx * w + radius * math.cos(angle), at.y + sy * d + radius * math.sin(angle)))
    return points


def rounded_box(name, mat, at, size, bottom, top, radius, parent=None, bevel=0.0):
    outline = rounded_outline(at, size, radius)
    n = len(outline)
    verts = [(x, y, bottom) for x, y in outline] + [(x, y, top) for x, y in outline]
    faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
    faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return from_data(name, mat, verts, faces, parent, smooth=bevel > 0, bevel=bevel)


def rounded_ring(name, mat, at, outer, inner, bottom, top, radius_outer, radius_inner, parent=None, bevel=0.0):
    """A raised rounded-rectangle lip around an open middle."""
    out, inn = rounded_outline(at, outer, radius_outer), rounded_outline(at, inner, radius_inner)
    n = len(out)
    verts = [(x, y, bottom) for x, y in out] + [(x, y, top) for x, y in out]
    verts += [(x, y, bottom) for x, y in inn] + [(x, y, top) for x, y in inn]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces.append((n + i, n + j, 3 * n + j, 3 * n + i))  # top
        faces.append((i, j, n + j, n + i))  # outer wall
        faces.append((2 * n + j, 2 * n + i, 3 * n + i, 3 * n + j))  # inner wall
    return from_data(name, mat, verts, faces, parent, smooth=bevel > 0, bevel=bevel)


def dome(name, mat, at, radius, base, top, level, parent=None, rings=10, vertices=96):
    """A round button: a straight wall up to `base`, then a top that is level out to radius `level` and falls
    smoothly from there to the wall."""
    profile = [(radius, 0.0), (radius, base)]
    for k in range(1, rings + 1):
        t = k / rings
        profile.append((radius - (radius - level) * t, base + (top - base) * math.sin(t * math.pi / 2)))
    verts, faces, n = [], [], len(profile)
    for r, z in profile:
        for i in range(vertices):
            a = 2 * math.pi * i / vertices
            verts.append((at.x + r * math.cos(a), at.y + r * math.sin(a), z))
    for k in range(n - 1):
        for i in range(vertices):
            j = (i + 1) % vertices
            faces.append((k * vertices + i, k * vertices + j, (k + 1) * vertices + j, (k + 1) * vertices + i))
    faces.append(tuple(range(vertices))[::-1])
    faces.append(tuple(range((n - 1) * vertices, n * vertices)))
    return from_data(name, mat, verts, faces, parent)


def turned(name, mat, at, profile, parent=None, vertices=96):
    """A part turned on a lathe: `profile` is (radius, height) pairs from the outside bottom up to the top middle."""
    verts, faces, n = [], [], len(profile)
    for r, z in profile:
        for i in range(vertices):
            a = 2 * math.pi * i / vertices
            verts.append((at.x + r * math.cos(a), at.y + r * math.sin(a), z))
    for k in range(n - 1):
        for i in range(vertices):
            j = (i + 1) % vertices
            faces.append((k * vertices + i, k * vertices + j, (k + 1) * vertices + j, (k + 1) * vertices + i))
    faces.append(tuple(range(vertices))[::-1])
    faces.append(tuple(range((n - 1) * vertices, n * vertices)))
    return from_data(name, mat, verts, faces, parent)


def grip_ring(name, mat, at, radius, depth, bottom, shoulder, top, radius_top, teeth=90, parent=None):
    """A finely toothed grip ring: upright teeth from `bottom` to `shoulder`, carried over a chamfer up to `top`,
    so the teeth also show from straight above."""
    count = teeth * 2
    rings = [(bottom, radius, radius - depth), (shoulder, radius, radius - depth),
             (top, radius_top, radius_top - depth * 0.8)]
    verts = []
    for z, crest, valley in rings:
        for i in range(count):
            angle = 2 * math.pi * i / count
            r = crest if i % 2 == 0 else valley
            verts.append((at.x + r * math.cos(angle), at.y + r * math.sin(angle), z))
    faces = [tuple(range(count))[::-1], tuple(range(2 * count, 3 * count))]
    for k in range(2):
        a, b = k * count, (k + 1) * count
        faces += [(a + i, a + (i + 1) % count, b + (i + 1) % count, b + i) for i in range(count)]
    return from_data(name, mat, verts, faces, parent, smooth=False)


def sector(centre, inner, outer, a0, a1, steps=16):
    """Outline of a piece of a ring around `centre`, between two angles in degrees (0 is +x, counter-clockwise)."""
    points = [(centre.x + outer * math.cos(math.radians(a0 + (a1 - a0) * i / steps)),
               centre.y + outer * math.sin(math.radians(a0 + (a1 - a0) * i / steps))) for i in range(steps + 1)]
    points += [(centre.x + inner * math.cos(math.radians(a1 - (a1 - a0) * i / steps)),
                centre.y + inner * math.sin(math.radians(a1 - (a1 - a0) * i / steps))) for i in range(steps + 1)]
    return points


def round_corners(points, radii, steps=5):
    """The outline with each corner eased over `radius` (0 leaves it sharp)."""
    out, n = [], len(points)
    for i, (point, radius) in enumerate(zip(points, radii)):
        p, a, b = Vector(point), Vector(points[i - 1]), Vector(points[(i + 1) % n])
        if radius <= 0:
            out.append((p.x, p.y))
            continue
        u, v = (a - p).normalized(), (b - p).normalized()
        reach = min(radius / math.tan(u.angle(v) / 2), (a - p).length * 0.45, (b - p).length * 0.45)
        first, last = p + u * reach, p + v * reach
        for k in range(steps + 1):
            t = k / steps
            q = first * (1 - t) ** 2 + p * (2 * t * (1 - t)) + last * t**2
            out.append((q.x, q.y))
    return out


def tick_ring(name, at, radius, length, count, z, every=5, parent=None, arc=(0, 360), mat="ink"):
    """Printed scale marks around a dial."""
    for i in range(count):
        angle = math.radians(arc[0] + (arc[1] - arc[0]) * i / count)
        long = length * (1.6 if i % every == 0 else 1.0)
        centre = at + Vector((math.cos(angle), math.sin(angle), 0)) * (radius - long / 2)
        box(name, mat, centre, (0.00035, long), z, z + 0.00006, parent, yaw=angle - math.pi / 2)


def tube(name, mat, points, radius, parent=None, segments=24, samples=10):
    """A round tube through `points` (local to `parent`), smoothed with a Catmull-Rom spline."""
    path = []
    padded = [points[0]] + list(points) + [points[-1]]
    for i in range(1, len(padded) - 2):
        p0, p1, p2, p3 = (Vector(p) for p in padded[i - 1 : i + 3])
        for s in range(samples):
            t = s / samples
            path.append(
                0.5
                * (
                    2 * p1
                    + (-p0 + p2) * t
                    + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                    + (-p0 + 3 * p1 - 3 * p2 + p3) * t * t * t
                )
            )
    path.append(Vector(points[-1]))

    verts, faces = [], []
    up = Vector((0, 0, 1))
    for i, point in enumerate(path):
        ahead = path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]
        ahead.normalize()
        side = ahead.cross(up).normalized()
        lift = side.cross(ahead).normalized()
        for s in range(segments):
            angle = 2 * math.pi * s / segments
            verts.append(point + radius * (math.cos(angle) * side + math.sin(angle) * lift))
    for i in range(len(path) - 1):
        for s in range(segments):
            a = i * segments + s
            b = i * segments + (s + 1) % segments
            faces.append((a, b, b + segments, a + segments))
    faces.append(tuple(range(segments))[::-1])
    faces.append(tuple(range((len(path) - 1) * segments, len(path) * segments)))
    obj = from_data(name, mat, [tuple(v) for v in verts], faces)
    if parent is not None:
        obj.parent = parent  # points are already local to the parent
    return obj


def empty(name, at, parent=None):
    obj = bpy.data.objects.new(name, None)
    obj.location = at
    bpy.context.collection.objects.link(obj)
    bpy.context.view_layer.update()
    if parent is not None:
        world = obj.matrix_world.copy()
        obj.parent = parent
        obj.matrix_world = world
    return obj


LABEL_FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"  # bold, so 3 mm print holds up; has ±
LABEL_FONT_REGULAR = "/System/Library/Fonts/Supplemental/Arial.ttf"  # the thin print on the power knob
_label_font = None
_label_font_regular = None


def label(text, at, size, parent=None, z=0.0, mat="ink", yaw=0.0, matrix=None, spacing=1.0, regular=False):
    """Printed lettering: flat text lying on a surface, readable from the front of the deck."""
    global _label_font, _label_font_regular
    if _label_font is None and os.path.exists(LABEL_FONT):
        _label_font = bpy.data.fonts.load(LABEL_FONT)
    if regular and _label_font_regular is None and os.path.exists(LABEL_FONT_REGULAR):
        _label_font_regular = bpy.data.fonts.load(LABEL_FONT_REGULAR)
    curve = bpy.data.curves.new("Text", "FONT")
    font = _label_font_regular if regular and _label_font_regular is not None else _label_font
    if font is not None:
        curve.font = font
    curve.body = text
    curve.size = size
    curve.space_character = spacing
    curve.align_x = "CENTER"
    curve.align_y = "CENTER"
    curve.resolution_u = 3  # plenty for letters a few millimetres tall; lettering was a third of the model
    source = bpy.data.objects.new("Text", curve)
    source.location = (at.x, at.y, z + 0.00009)
    source.rotation_euler = (0, 0, yaw)
    bpy.context.collection.objects.link(source)
    bpy.context.view_layer.update()
    mesh = bpy.data.meshes.new_from_object(source.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    obj = bpy.data.objects.new("Label " + text, mesh)
    obj.matrix_world = source.matrix_world if matrix is None else matrix
    bpy.context.collection.objects.link(obj)
    bpy.data.objects.remove(source)
    bpy.context.view_layer.update()
    return finish(obj, mat, parent, smooth=False)


def glyph(name, at, pointing_right, parent, size=0.0042, z=0.0):
    """Two small raised triangles: the previous or next symbol."""
    verts, faces = [], []
    for k, offset in enumerate((-size * 0.55, size * 0.55)):
        tip = size / 2 if pointing_right else -size / 2
        base = k * 6
        for height in (z, z + 0.0003):
            verts += [
                (at.x + offset - tip, at.y + size * 0.6, height),
                (at.x + offset + tip, at.y, height),
                (at.x + offset - tip, at.y - size * 0.6, height),
            ]
        order = (5, 4, 3) if pointing_right else (3, 4, 5)  # counter-clockwise from above, so the face points up
        faces.append(tuple(base + i for i in order))
        for i in range(3):
            j = (i + 1) % 3
            wall = (base + i, base + j, base + 3 + j, base + 3 + i)
            faces.append(wall[::-1] if pointing_right else wall)
    return from_data(name, "ink", verts, faces, parent, smooth=False)


# --- The deck ---------------------------------------------------------------------------------------------------
def build_plinth():
    w, d, h = PLINTH
    plinth = box("Plinth", "plinth", table(0, 0), (w, d), -h, 0)
    # Cut the round well for the arm base, then round every edge a little, as on the real deck.
    bpy.ops.mesh.primitive_cone_add(
        vertices=128, radius1=WELL_FLOOR[0], radius2=WELL_RIM[0] + 0.0004, depth=0.0050,
        location=table(ARM_BASE[0], ARM_BASE[1], WELL_FLOOR[1] + 0.0025),
    )
    cutter = bpy.context.object
    cut = plinth.modifiers.new("Well", "BOOLEAN")
    cut.operation, cut.object, cut.solver = "DIFFERENCE", cutter, "EXACT"
    bpy.context.view_layer.objects.active = plinth
    bpy.ops.object.modifier_apply(modifier="Well")
    bpy.data.objects.remove(cutter)
    edge = plinth.modifiers.new("Bevel", "BEVEL")
    edge.width, edge.segments, edge.limit_method, edge.angle_limit = 0.0010, 2, "ANGLE", math.radians(40)
    # The pitch fader runs in a tray sunk into the top. It is cut after the edges are rounded, so its rim stays crisp.
    bpy.ops.object.modifier_apply(modifier="Bevel")
    cutters = [rounded_box("TrayCutter", "plinth", table(*PITCH), PITCH_TRAY, -0.0032, 0.0020, 0.0036)]
    cutters += [cylinder("DishCutter", "plinth", table(*spot), DISH, -0.0030, 0.0020, vertices=72) for spot in (QUARTZ, REVERSE)]
    for cutter in cutters:
        cut = plinth.modifiers.new("Tray", "BOOLEAN")
        cut.operation, cut.object, cut.solver = "DIFFERENCE", cutter, "EXACT"
        bpy.context.view_layer.objects.active = plinth
        bpy.ops.object.modifier_apply(modifier="Tray")
        bpy.data.objects.remove(cutter)
    # The top plate is 4 mm thick; where it ends, a fine dark line runs around the sides.
    rounded_box("PlinthSeam", "well", table(0, 0), (w + 0.00006, d + 0.00006), -0.0043, -0.0040, 0.0010)
    # The round well the platter sits in.
    # The platter turns in a narrow groove; the groove's outer edge catches a thin line of light.
    cylinder("PlatterWellEdge", "edge", table(*SPINDLE), 0.1686, 0.0, 0.0003, vertices=160)
    cylinder("PlatterWell", "void", table(*SPINDLE), 0.1681, 0.0, 0.0004, vertices=160)
    # The recessed base under the body, as in the manual's front view.
    box("BaseSkirt", "foot", table(0, 0), (w - 0.0240, d - 0.0240), -h - 0.007, -h, bevel=0.0010)
    # Four round feet under the corners: a narrow neck against the plinth, then a wide rubber body.
    for sx, side in ((-1, "L"), (1, "R")):
        for sz, end in ((1, "F"), (-1, "B")):  # table z toward the viewer is the front
            # Sizes from the manual's dimension drawing: 67 mm across, centred 38 mm in from each side.
            at = table(sx * (w / 2 - 0.038), sz * (d / 2 - 0.038))
            cylinder("FootCollar" + end + side, "black_metal", at, 0.0300, -h - 0.017, -h - 0.007, vertices=96,
                     radius_top=0.0235)
            cylinder("Foot" + end + side, "foot", at, 0.0335, -h - 0.042, -h - 0.017, bevel=0.0014, vertices=96)


def build_platter():
    spin = empty("Spin", table(*SPINDLE))
    at = table(*SPINDLE)
    cylinder("PlatterBody", "black_metal", at, 0.1660, 0.0018, RIM_BOTTOM[1] - 0.0006, spin, vertices=160)
    # The steep coned rim that carries the strobe dots, and the bright machined ring around the mat.
    cylinder(
        "PlatterRim", "rim", at, RIM_BOTTOM[0], RIM_BOTTOM[1], RIM_TOP[1], spin,
        vertices=160, radius_top=RIM_TOP[0],
    )
    cylinder("PlatterEdge", "bright", at, 0.1656, RIM_BOTTOM[1] - 0.0006, RIM_BOTTOM[1], spin, bevel=0.0002, vertices=160)
    cylinder("PlatterLip", "lip", at, RIM_TOP[0], RIM_TOP[1] - 0.0002, PLATTER_TOP - 0.0004, spin, vertices=160, radius_top=0.1509)
    cylinder("PlatterLipTop", "lip", at, 0.15095, PLATTER_TOP - 0.0020, PLATTER_TOP - 0.00036, spin, vertices=160)
    cylinder("Slipmat", "felt", at, 0.1483, PLATTER_TOP - 0.0020, PLATTER_TOP, spin, vertices=160)
    # The spindle: a plain pin with a fluted cone on top.
    cylinder("Spindle", "steel", at, 0.0036, PLATTER_TOP, SPINDLE_TOP - 0.0044, spin, vertices=32)
    verts, count = [], 24
    for r, z, flute in ((0.0036, SPINDLE_TOP - 0.0044, 0.0), (0.0037, SPINDLE_TOP - 0.0040, 0.0007), (0.0008, SPINDLE_TOP - 0.0002, 0.0002), (0.0003, SPINDLE_TOP, 0.0)):
        for i in range(count):
            a = 2 * math.pi * i / count
            radius = r - (flute if i % 3 == 0 else 0.0)
            verts.append((at.x + math.cos(a) * radius, at.y + math.sin(a) * radius, z))
    faces = [(k * count + i, k * count + (i + 1) % count, (k + 1) * count + (i + 1) % count, (k + 1) * count + i) for k in range(3) for i in range(count)]
    faces.append(tuple(range(3 * count, 4 * count)))
    from_data("SpindleTip", "bright", verts, faces, spin, smooth=False)

    # Four rows of round strobe dots, lying on the cone.
    verts, faces = [], []
    run, drop = RIM_BOTTOM[0] - RIM_TOP[0], RIM_TOP[1] - RIM_BOTTOM[1]
    across = run / math.hypot(run, drop)
    for radius, count, dot in STROBE_ROWS:
        for i in range(count):
            angle = 2 * math.pi * i / count
            outward = Vector((math.cos(angle), math.sin(angle), 0))
            along = Vector((-math.sin(angle), math.cos(angle), 0))
            centre = at + outward * radius
            base = len(verts)
            for k in range(14):
                a = 2 * math.pi * k / 14
                p = centre + outward * (math.cos(a) * dot * across) + along * (math.sin(a) * dot)
                r = (Vector((p.x, p.y, 0)) - Vector((at.x, at.y, 0))).length
                verts.append((p.x, p.y, rim_height(r) + 0.00012))
            faces.append(tuple(range(base, base + 14)))
    from_data("StrobeDots", "dots", verts, faces, spin, smooth=False)
    return spin


def build_controls():
    # --- Front left: start/stop pad, strobe tower, previous and next ---
    at = table(-0.1959, 0.1478)
    # Start/stop, measured on the official top photo and the front-left close-up: a tall satin cap with a rounded
    # shoulder and a domed top, standing in a black well with a thin bright rim; thin white lettering.
    cylinder("StartSeat", "void", at, 0.0179, 0.0, 0.0002, vertices=128)
    rim = [(0.0176, 0.0002), (0.0176, 0.0007), (0.0174, 0.0010), (0.0171, 0.0010), (0.0169, 0.0007), (0.0169, 0.0002)]
    turned("StartRing", "bezel", at, rim, vertices=128)
    cylinder("StartGap", "void", at, 0.0169, 0.0002, 0.00035, vertices=128)  # the well between rim and cap is black
    start = empty("BtnStart", at)
    cap = [(0.0150, 0.0004), (0.0150, 0.0038), (0.01488, 0.00415), (0.0146, 0.0043)]
    cap += [(0.0146 * (1 - k / 8), 0.0043 + 0.00125 * (1 - (1 - k / 8) ** 2)) for k in range(1, 8)]
    turned("StartPad", "pad", at, cap, start, vertices=128)
    # Bold print, both words 11.15 mm wide and 2.35 mm tall, either side of an 11.65 mm rule (read off the top photo).
    label("START", at + Vector((0, 0.00178, 0)), 0.0044, start, z=0.00554, spacing=1.086)
    label("STOP", at + Vector((0, -0.00236, 0)), 0.0044, start, z=0.00554, spacing=1.42)
    box("StartRule", "ink", at + Vector((0, -0.00035, 0)), (0.01165, 0.00042), 0.00550, 0.00560, start)

    # Power knob: a glossy drum standing in a low collar. A finely knurled rim surrounds a satin face with thin
    # print, and the strobe lamp is a window let into the wall toward the platter, flush with it.
    tower = table(-0.1983, 0.1050)
    top = 0.0226

    def polar(radius, angle):
        return tower + Vector((radius * math.cos(math.radians(angle)), radius * math.sin(math.radians(angle)), 0))

    cylinder("StrobeSeat", "void", tower, 0.0164, 0.0, 0.0003, vertices=96)
    cylinder("StrobeBase", "piano", tower, 0.0160, 0.0003, 0.0016, bevel=0.0005)
    cylinder("StrobeTower", "piano", tower, 0.0141, 0.0016, 0.0178, vertices=96)
    grip_ring("StrobeGrip", "piano", tower, 0.01425, 0.00025, 0.0178, 0.0215, 0.0222, 0.0134, teeth=120)
    cylinder("StrobeCapTop", "dial", tower, 0.0125, 0.0221, top, bevel=0.0003, vertices=64)
    label("off", polar(0.0099, 100.5), 0.0033, z=top, yaw=math.radians(8), regular=True, mat="ink_dark")
    label("on", polar(0.0101, -24), 0.0033, z=top, yaw=math.radians(-123), regular=True, mat="ink_dark")
    label("Power", polar(0.0105, 223.5), 0.0033, z=top, yaw=math.radians(-52), regular=True, mat="ink_dark")
    print_z = Vector((0, 0, top + 0.00005))
    turn = tower + Vector((0.0005, 0.0010, 0))  # the arc's own centre, a little off the face's

    def on_arc(radius, angle):
        return turn + Vector((radius * math.cos(math.radians(angle)), radius * math.sin(math.radians(angle)), 0))

    prism("StrobeCapArc", "ink_dark", sector(turn, 0.00925, 0.00955, 95, 5), print_z, X, Y, Z, 0.00006, smooth=False)
    for angle, inner, outer in ((95, 0.00900, 0.01010), (37, 0.00915, 0.01030)):  # the off mark and the half-way tick
        mark = on_arc((inner + outer) / 2, angle)
        box("StrobeCapMark", "ink_dark", mark, (outer - inner, 0.0003), top, top + 0.0001, yaw=math.radians(angle))
    head = [on_arc(0.00870, 6), on_arc(0.01010, 6), on_arc(0.00940, -7)]  # the arrow head at "on"
    prism("StrobeCapArrow", "ink_dark", [(q.x, q.y) for q in head], print_z, X, Y, Z, 0.00006, smooth=False)
    lamp = prism("StrobeLamp", "lamp", sector(tower, 0.0136, 0.01425, -24, 56, steps=14), Vector((0, 0, 0.00935)),
                 X, Y, Z, 0.0143, smooth=True)
    lamp["note"] = "The app swaps this material to light the lamp."
    # The speed legend printed beside the lamp: four dots on a diagonal, their values, a bracket and a percent sign.
    def rule(a, b, width=0.00035):
        p, q = table(*a), table(*b)
        mid, span = (p + q) / 2, q - p
        box("LegendRule", "ink", mid, (span.length, width), 0.0, 0.00006, yaw=math.atan2(span.y, span.x))

    for (x, tz), radius in (((-0.1735, 0.1183), 0.0007), ((-0.1764, 0.1212), 0.0007), ((-0.1791, 0.1239), 0.0013),
                            ((-0.1821, 0.1269), 0.0007)):
        cylinder("StrobeMark", "ink", table(x, tz), radius, 0.0, 0.00008, vertices=16)
    slant = math.radians(-45)
    for text, (x, tz) in (("+7.8", (-0.1698, 0.1220)), ("+3.3", (-0.1729, 0.1249)), ("0", (-0.1771, 0.1260)),
                          ("-3.3", (-0.1784, 0.1302)), ("%", (-0.1706, 0.1297))):
        label(text, table(x, tz), 0.0033, yaw=slant)
    rule((-0.1674, 0.1240), (-0.1663, 0.1251)); rule((-0.1663, 0.1251), (-0.1694, 0.1282))
    rule((-0.1723, 0.1310), (-0.1751, 0.1339)); rule((-0.1751, 0.1339), (-0.1760, 0.1330))

    # The two speed buttons of the real deck become previous and next: slim keys in one shared frame.
    rounded_ring("TrackFrame", "black_metal", table(-0.1410, 0.1597), (0.0474, 0.0100), (0.0452, 0.0078), 0.0, 0.0012, 0.0012, 0.0006, bevel=0.0002)
    box("TrackWell", "well", table(-0.1410, 0.1597), (0.0452, 0.0078), 0.0, 0.0003)
    for name, x, right in (("BtnPrev", -0.1521, False), ("BtnNext", -0.1299, True)):
        at = table(x, 0.1597)
        holder = empty(name, at)
        box(name + "Cap", "keycap", at, (0.0214, 0.0070), 0.0003, 0.0024, holder, bevel=0.0006)
        glyph(name + "Glyph", at + Vector((-0.0030, 0, 0)), right, holder, size=0.0032, z=0.0024)
        box(name + "Led", "led", at + Vector((0.0072, 0, 0)), (0.0032, 0.0009), 0.0024, 0.0026, holder)

    # Stylus light, front, right of the platter, measured on the official top photo and the front close-up: a tall
    # glossy black post with a turned top, standing in a socket at one end of a long shallow recess; its release
    # button sits in a dished ring at the other end. The lens is high on the post, toward the spindle.
    at = table(0.0347, 0.1582)
    pill = table(0.0418, 0.1583)
    rounded_box("TargetOutline", "void", pill, (0.0290, 0.0155), 0.0, 0.00015, 0.00775)
    rounded_box("TargetSeat", "plinth", pill, (0.0281, 0.0146), 0.0, 0.0003, 0.0073)
    cylinder("TargetSocketEdge", "void", at, 0.0071, 0.0003, 0.00035, vertices=64)
    turned("TargetSocket", "key", at, [(0.0067, 0.0003), (0.0067, 0.0007), (0.0064, 0.0010), (0.0058, 0.0010), (0.0056, 0.0007)], vertices=64)
    cylinder("TargetSocketGap", "void", at, 0.0056, 0.0003, 0.0006, vertices=64)
    turned("TargetLight", "piano", at, [(0.0052, 0.0), (0.0052, 0.0342), (0.0050, 0.0348), (0.0046, 0.0350)], vertices=64)
    cylinder("TargetLightTop", "spun", at, 0.0046, 0.0350, 0.03505, vertices=64)
    toward = Vector((SPINDLE[0] - 0.0347, -(SPINDLE[1] - 0.1582), 0)).normalized()
    box("TargetLens", "led", at + toward * 0.0049, (0.0032, 0.0010), 0.0292, 0.0330, yaw=math.atan2(toward.y, toward.x) - math.pi / 2)
    button = table(0.0490, 0.1586)
    cylinder("TargetButtonEdge", "void", button, 0.0067, 0.0003, 0.00035, vertices=64)
    turned("TargetButtonRing", "dial", button, [(0.0061, 0.0003), (0.0061, 0.0008), (0.0058, 0.0010), (0.0036, 0.0006), (0.0036, 0.0003)], vertices=64)
    cylinder("TargetButtonGap", "void", button, 0.0034, 0.0003, 0.00065, vertices=48)
    turned("TargetButton", "piano", button, [(0.0026, 0.0), (0.0026, 0.0046), (0.0024, 0.0050)], vertices=48)
    cylinder("TargetButtonTop", "spun", button, 0.0024, 0.0050, 0.00505, vertices=48)

    # 45 rpm adapter in its recess, back left: a machined disc with a small centre hole.
    at = table(-0.1910, -0.1425)
    cylinder("AdapterLip", "edge", at, 0.0222, 0.0, 0.0005, vertices=128)
    cylinder("AdapterRecess", "void", at, 0.0212, 0.0, 0.0006, vertices=128)
    cylinder("Adapter", "adapter", at, 0.0186, 0.0006, 0.0046, bevel=0.0010)
    cylinder("AdapterHole", "void", at, 0.0044, 0.0046, 0.00465, vertices=32)
    cylinder("AdapterHub", "black_metal", at, 0.0038, 0.0040, 0.0052, bevel=0.0005, vertices=6)

    # Socket for a spare headshell, at the back beside the arm.
    at = table(0.091, -0.150)
    cylinder("ShellSocketRing", "black_metal", at, 0.0078, 0.0, 0.0012, bevel=0.0004, vertices=64)
    cylinder("ShellSocket", "void", at, 0.0058, 0.0012, 0.00125, vertices=48)
    box("ShellSocketKey", "void", at + Vector((0.0056, 0, 0)), (0.0022, 0.0020), 0.0012, 0.00125)

    # --- Front right: pitch fader in a rounded trough, scale, two round buttons, range keys ---
    px, mid = PITCH
    trough = table(px, mid)
    # Tray: a narrow sloped rim, a straight wall, and a floor 2.8 mm down with the slot in it.
    levels = [(PITCH_TRAY, 0.0036, 0.0), ((0.0210, 0.1251), 0.0024, -0.0005), ((0.0210, 0.1251), 0.0024, -0.0028)]
    verts, faces, count = [], [], 0
    for size, corner, z in levels:
        ring = rounded_outline(trough, size, corner)
        count = len(ring)
        verts += [(x, y, z) for x, y in ring]
    for k in range(2):
        faces += [(k * count + i, (k + 1) * count + i, (k + 1) * count + (i + 1) % count, k * count + (i + 1) % count) for i in range(count)]
    from_data("PitchTray", "tray", verts, [f[::-1] for f in faces], smooth=False)
    rounded_box("PitchFloor", "tray", trough, (0.0211, 0.1252), -0.0031, -0.0028, 0.0024)
    rounded_box("PitchSlot", "void", trough, (0.0031, 0.1098), -0.0028, -0.0027, 0.0015)

    # Scale beside the trough: 21 marks, a minus above, a plus below, a light at the centre mark.
    edge, step = px - 0.0115, PITCH_TRAVEL / 10
    for i in range(21):
        length = 0.0070 if i % 2 == 0 else 0.0046
        box("PitchTick", "ink", table(edge - length / 2, mid + (i - 10) * step), (length, 0.00045), 0.0, 0.00006)
    for sign, tz in (("-", mid - 10 * step), ("+", mid + 10 * step)):
        at = table(edge - 0.0070 - 0.0022, tz)
        cylinder("PitchSign", "ink", at, 0.0023, 0.0, 0.00006, vertices=32)
        cylinder("PitchSignFill", "plinth", at, 0.0019, 0.0, 0.00009, vertices=32)
        box("PitchSignBar", "ink", at, (0.0021, 0.00036), 0.00009, 0.00013)
        if sign == "+":
            box("PitchSignBar", "ink", at, (0.00036, 0.0021), 0.00009, 0.00013)
    led_x = edge - 0.0068 - 0.0028
    rounded_box("PitchZeroLed", "led", table(led_x, mid), (0.0046, 0.0020), 0.0, 0.0004, 0.0006)

    # Fader cap, read off the top and three-quarter photos: 16.3 x 20 mm, a roofed ridge across the slot 8.6 mm above
    # the plinth with a white line, and hollow flanks that sweep down to a thin lip. It is its own part, so the app
    # can slide it along the tray: PITCH_TRAVEL to either side of the middle.
    half, foot, lip, shoulder, ridge, top = 0.0100, -0.0022, -0.0008, 0.0064, 0.0009, 0.0086
    cap_at = table(0.1882, mid)
    fader = empty("PitchFader", cap_at)
    flank = []
    for i in range(17):
        a = math.pi / 2 * i / 16
        flank.append((half - 0.0002 - (half - 0.0002 - 0.0033) * math.sin(a), lip + (shoulder - lip) * (1 - math.cos(a))))
    side = [(half, foot), (half, lip - 0.0002)] + flank + [(0.0033, 0.0074), (ridge, top - 0.0001), (ridge - 0.0002, top)]
    profile = [(-y, z) for y, z in side] + [(y, z) for y, z in reversed(side)]
    n = len(profile)
    verts = [(cap_at.x + end * 0.00815, cap_at.y + y, z) for end in (-1, 1) for y, z in profile]
    faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
    faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    from_data("PitchKnob", "cap", verts, faces, fader, bevel=0.0002)
    box("PitchStem", "well", cap_at, (0.0022, 0.0040), -0.0028, -0.0020, fader)
    box("PitchKnobLine", "ink", cap_at, (0.0160, 0.0015), top - 0.00005, top + 0.00008, fader)

    # A thin printed line from the centre light to the round button beside the scale.
    quartz = table(*QUARTZ)
    box("QuartzLine", "ink", table((led_x - 0.0024 + 0.1535) / 2, mid), (led_x - 0.0024 - 0.1535, 0.0004), 0.0, 0.00006)
    box("QuartzLine", "ink", table(0.1535, (mid + 0.1171) / 2), (0.0004, 0.1171 - mid), 0.0, 0.00006)
    label("QUARTZ", table(0.1534, 0.1380), 0.0043, regular=True)
    reverse = table(*REVERSE)
    label("REVERSE", table(0.1879, 0.0150), 0.0041, regular=True)

    # Both round buttons sit level with the top in a dish: a thin rim, a cone down, a gap, the button.
    for name, at, mat in (("Quartz", quartz, "key"), ("Reverse", reverse, "light_cap")):
        turned(name + "Rim", "black_metal", at, [(DISH + 0.0001, -0.0004), (DISH + 0.0001, 0.00010), (DISH - 0.0002, 0.00016), (DISH - 0.0004, 0.00006)], vertices=72)
        verts, faces, n = [], [], 72
        for r, z in ((DISH, 0.00012), (DISH - 0.0004, -0.0001), (0.0070, -0.0020), (0.0064, -0.0020), (0.0064, -0.0029)):
            verts += [(at.x + r * math.cos(2 * math.pi * k / n), at.y + r * math.sin(2 * math.pi * k / n), z) for k in range(n)]
        for k in range(4):
            faces += [(k * n + q, (k + 1) * n + q, (k + 1) * n + (q + 1) % n, k * n + (q + 1) % n) for q in range(n)]
        faces.append(tuple(range(4 * n, 5 * n)))
        from_data(name + "Dish", "dish", verts, faces, smooth=False)
        cylinder(name + "Button", mat, at, 0.0058, -0.0028, 0.0002, bevel=0.0006, vertices=64)

    # Range switches: two keys in one sunk black frame, one lit at a time.
    centre = table(0.18805, 0.15925)
    rounded_ring("RangeFrame", "black_metal", centre, (0.0485, 0.0100), (0.0467, 0.0082), 0.0, 0.0006, 0.0008, 0.0004, bevel=0.0002)
    box("RangeWell", "well", centre, (0.0467, 0.0082), 0.0, 0.0002)
    for bx, width, text, tx, lx, lamp in ((0.1766, 0.0216, "±8", 0.1718, 0.1840, "led"), (0.2002, 0.0222, "±16", 0.1962, 0.2075, "led_off")):
        box("RangeButton", "keycap", table(bx, 0.1596), (width, 0.0064), 0.0002, 0.0011, bevel=0.0005)
        label(text, table(tx, 0.1596), 0.0043, z=0.0011, regular=True, mat="ink_dark")
        box("RangeLed", lamp, table(lx, 0.1594), (0.0036, 0.0011), 0.0011, 0.0013)
    label("±24%", table(0.1883, 0.1506), 0.0046, regular=True)
    for x0, x1 in ((0.1764, 0.1822), (0.1942, 0.1999)):
        box("RangeBracket", "ink", table((x0 + x1) / 2, 0.1505), (x1 - x0, 0.00036), 0.0, 0.00006)
    for x in (0.1764, 0.1999):
        box("RangeBracket", "ink", table(x, 0.15235), (0.00036, 0.0037), 0.0, 0.00006)


# --- Tonearm ----------------------------------------------------------------------------------------------------
# The arm seen from above, in its own frame: (to the right, forward) from the pivot, stylus straight ahead at
# ARM_LENGTH. An S: the tube leaves the pivot ARM_BOW to the right, swings a little further out, runs straight,
# then bends back so the headshell points ARM_OFFSET to the left of straight ahead.
# All of these are fitted to the tube in the official top photo, seen through that photo's own camera (the
# manual's plan drawing is too small to carry the curve); the fit follows the tube's edge within 0.2 mm.
ARM_BOW = math.radians(9.0)
ARM_FIRST_STRAIGHT = 0.0501
ARM_SWELL = math.radians(11.3)  # the first bend, away from the platter
ARM_SWELL_RADIUS = 0.060
ARM_OFFSET = math.radians(19.8)
GIMBAL_SKEW = math.radians(24.5)
ARM_BEND_RADIUS = 0.0662
SHELL_REACH = 0.0557  # from the collar's reference point to the stylus, along the headshell
REAR_DROP = 0.0040  # the shaft behind the gimbal and its counterweight hang this far below the tube's axis
REST_TILT = math.radians(1.15)  # on its rest the tube droops this far below level, turning about its side bearings
TUBE_RADIUS = 0.0046


def arm_layout():
    """Returns (tube points, start of the collar, headshell heading, direction of the tube at the pivot)."""

    def toward(angle):
        return Vector((math.sin(angle), math.cos(angle)))

    def bend(point, angle, turn, radius, steps):
        """Points along an arc from `point`, heading `angle`, turning by `turn` (positive is to the right)."""
        points, sign = [], 1 if turn > 0 else -1
        centre = point + Vector((math.cos(angle), -math.sin(angle))) * radius * sign
        for k in range(1, steps + 1):
            a = angle + turn * k / steps
            points.append(centre - Vector((math.cos(a), -math.sin(a))) * radius * sign)
        return points

    run = toward(ARM_BOW)
    heading = toward(-ARM_OFFSET)
    start = Vector((0.0, ARM_LENGTH)) - heading * SHELL_REACH
    points = [run * (ARM_FIRST_STRAIGHT * k / 3) for k in range(4)]
    points += bend(points[-1], ARM_BOW, ARM_SWELL, ARM_SWELL_RADIUS, 6)
    # A straight of length x, the main bend, then a straight of length y that ends at `start`.
    middle = toward(ARM_BOW + ARM_SWELL)
    arc_points = bend(Vector((0, 0)), ARM_BOW + ARM_SWELL, -(ARM_BOW + ARM_SWELL + ARM_OFFSET), ARM_BEND_RADIUS, 16)
    gap = start - points[-1] - arc_points[-1]
    det = middle.x * heading.y - middle.y * heading.x
    x = (gap.x * heading.y - gap.y * heading.x) / det
    y = (middle.x * gap.y - middle.y * gap.x) / det
    assert x > 0 and y > 0.009, (x, y)
    corner = points[-1] + middle * x
    points += [points[-1] + middle * (x * k / 4) for k in range(1, 5)]
    points += [corner + p for p in arc_points]
    points.append(start)
    # Even steps along the path: the smoothing in tube() kinks where a long step follows short ones.
    even, target, travelled, spacing = [points[0].copy()], 0.003, 0.0, 0.003
    for a, b in zip(points, points[1:]):
        step = (b - a).length
        while travelled + step >= target:
            even.append(a + (b - a) * ((target - travelled) / step))
            target += spacing
        travelled += step
    if (even[-1] - start).length < 0.0008:
        even[-1] = start.copy()
    else:
        even.append(start.copy())
    return even, start, heading, run


def rest_direction():
    to_spindle = Vector((SPINDLE[0] - PIVOT[0], SPINDLE[1] - PIVOT[1])).normalized()
    c, s = math.cos(-REST_SWING), math.sin(-REST_SWING)
    return Vector((to_spindle.x * c - to_spindle.y * s, to_spindle.x * s + to_spindle.y * c))


def prism(name, mat, outline, origin, u, v, w, depth, parent=None, bevel=0.0, smooth=None):
    """A flat outline of (a, b) points in the plane origin + a*u + b*v, given thickness `depth` along w (centred)."""
    area = sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(outline, outline[1:] + outline[:1]))
    if (area > 0) != (u.cross(v).dot(w) > 0):
        outline = outline[::-1]
    n = len(outline)
    verts = [tuple(origin + u * a + v * b - w * (depth / 2)) for a, b in outline]
    verts += [tuple(origin + u * a + v * b + w * (depth / 2)) for a, b in outline]
    faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
    faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return from_data(name, mat, verts, faces, parent, smooth=bevel > 0 if smooth is None else smooth, bevel=bevel)


def hoop(name, mat, outer, inner, origin, u, v, w, depth, parent=None, bevel=0.0):
    """Like prism, with an opening: `outer` and `inner` are rounded outlines drawn the same way round."""
    n, m = len(outer), len(inner)
    verts = [tuple(origin + u * a + v * b + w * (depth * s)) for s in (-0.5, 0.5) for a, b in outer + inner]
    obj = from_data(name, mat, verts, [], parent, smooth=False)
    shape = bmesh.new()
    shape.from_mesh(obj.data)
    shape.verts.ensure_lookup_table()
    for base in (0, n + m):
        edges = [shape.edges.new((shape.verts[base + i], shape.verts[base + (i + 1) % n])) for i in range(n)]
        edges += [shape.edges.new((shape.verts[base + n + i], shape.verts[base + n + (i + 1) % m])) for i in range(m)]
        bmesh.ops.triangle_fill(shape, edges=edges, use_beauty=True)
    for first, count in ((0, n), (n, m)):
        for i in range(count):
            j = (i + 1) % count
            shape.faces.new((shape.verts[first + i], shape.verts[first + j], shape.verts[first + j + n + m], shape.verts[first + i + n + m]))
    bmesh.ops.recalc_face_normals(shape, faces=shape.faces)
    bmesh.ops.dissolve_limit(shape, angle_limit=0.001, verts=shape.verts, edges=shape.edges)
    shape.to_mesh(obj.data)
    shape.free()
    if bevel > 0:
        mod = obj.modifiers.new("Bevel", "BEVEL")
        mod.width, mod.segments, mod.limit_method, mod.angle_limit = bevel, 3, "ANGLE", math.radians(40)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    obj.modifiers.new("Normals", "WEIGHTED_NORMAL").keep_sharp = True
    return obj


def arc(cx, cy, radius, a0, a1, steps=6):
    return [(cx + radius * math.cos(math.radians(a0 + (a1 - a0) * i / steps)),
             cy + radius * math.sin(math.radians(a0 + (a1 - a0) * i / steps))) for i in range(steps + 1)]


def printed(text, origin, right, up, normal, size, parent=None, mat="ink", regular=False):
    """Lettering on any flat or gently curved face: `right` and `up` are the text's own directions."""
    matrix = Matrix.Translation(origin + normal * 0.00008) @ Matrix((right, up, normal)).transposed().to_4x4()
    return label(text, Vector((0, 0, 0)), size, parent, mat=mat, matrix=matrix, regular=regular)


X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))

# The arm base sits in a round well cut into the plinth: (radius, height) at the rim and at the floor.
WELL_RIM = (0.0578, 0.0)
WELL_FLOOR = (0.0566, -0.0040)
DIAL_RADIUS = 0.0440
DIAL_TOP = 0.0045  # the height dial stands this far out of the plinth
PLATE_BOTTOM, PLATE_TOP = 0.0068, 0.0140
SECTOR_TOP = 0.0098  # the sunk part of the plate, between its two arms, where the lift lever is


def base_point(angle, radius, z=0.0):
    """A point on the arm base: `angle` degrees from straight toward the front, positive toward the right."""
    a = math.radians(angle)
    return table(ARM_BASE[0] + radius * math.sin(a), ARM_BASE[1] + radius * math.cos(a), z)


def build_tonearm_base():
    at = table(*ARM_BASE)
    # The well in the plinth; in it a smooth sloped ring that carries the height scale, and inside that the
    # toothed height dial, a drum that stands out of the plinth and carries the base plate.
    cylinder("ArmWellFloor", "speckle", at, WELL_FLOOR[0], WELL_FLOOR[1], WELL_FLOOR[1] + 0.0003, vertices=128)
    # Around the drum the well is a bowl that slopes down to the drum's foot, except on the platter side, where it
    # is filled up level with the plinth.
    ring_in, ring_out = (DIAL_RADIUS + 0.0008, WELL_FLOOR[1] + 0.0003), (0.0562, -0.0006)
    fill = (150, 249)  # degrees anticlockwise from straight right, seen from above
    verts, faces, n = [], [], 96
    for i in range(n + 1):
        a = math.radians(fill[1] + (360 - fill[1] + fill[0]) * i / n)
        for radius, z in ((0.0570, -0.0004), ring_out, ring_in):
            verts.append((at.x + math.cos(a) * radius, at.y + math.sin(a) * radius, z))
    for i in range(n):
        faces += [(i * 3 + k, i * 3 + 3 + k, i * 3 + 4 + k, i * 3 + 1 + k) for k in range(2)]
    from_data("HeightScaleRing", "bowl", verts, faces)
    shelf = [(math.cos(math.radians(a)), math.sin(math.radians(a))) for a in range(fill[0], fill[1] + 1, 3)]
    outline = [(at.x + c * 0.0571, at.y + d * 0.0571) for c, d in shelf] + [(at.x + c * 0.0449, at.y + d * 0.0449) for c, d in reversed(shelf)]
    prism("WellShelf", "speckle", outline, Vector((0, 0, -0.0024)), X, Y, Z, 0.0040, bevel=0.0004)
    grip_ring("HeightDial", "bezel", at, DIAL_RADIUS, 0.0011, WELL_FLOOR[1], DIAL_TOP - 0.0008, DIAL_TOP - 0.0002, DIAL_RADIUS - 0.0006, teeth=170)
    cylinder("HeightDialCap", "speckle", at, DIAL_RADIUS - 0.0020, DIAL_TOP - 0.0010, DIAL_TOP, bevel=0.0004, vertices=128)
    # Height scale on the sloped ring, read off the top photos: 30 degrees to the millimetre with a short mark at
    # each half, zero where the anti-skate dial hides it, marks by the teeth, numbers outside them, and
    # "ADJUST(mm)" between 0 and 1. Angles here run anticlockwise from straight right, seen from above.
    run_out, drop = ring_out[0] - ring_in[0], ring_out[1] - ring_in[1]

    def on_ring(theta, v):
        """A point on the sloped ring, `v` out from its middle, with the directions for print there."""
        angle = math.radians(theta)
        out = Vector((math.cos(angle), math.sin(angle), 0))
        around = Vector((-math.sin(angle), math.cos(angle), 0))
        slope = (out * run_out + Z * drop).normalized()
        normal = (Z * run_out - out * drop).normalized()
        middle = at + out * (ring_in[0] + run_out * 0.5) + Z * (ring_in[1] + drop * 0.5) + normal * 0.00008
        return middle + slope * v, around, slope, normal

    for k in range(-5, 7):
        theta, major = -3 + 15 * k, k % 2 == 0
        spot, around, slope, normal = on_ring(theta, -0.0041)
        long = 0.0030 if major else 0.0013
        prism("HeightTick", "print", [(-0.00022, 0.0), (0.00022, 0.0), (0.00022, long), (-0.00022, long)],
              spot, around, slope, normal, 0.00006, smooth=False)
        if major:
            spot, around, slope, normal = on_ring(theta, 0.0010)
            printed(str(k // 2), spot, around, -slope, normal, 0.0022, mat="print")
    for i, letter in enumerate("ADJUST(mm)"):
        spot, around, slope, normal = on_ring(5.5 + 16.5 * i / 9, 0.0002)
        printed(letter, spot, around, -slope, normal, 0.0015, mat="print")

    def offset(dx, dtz, z=0.0):
        """A point on the base, millimetres right of and in front of its middle."""
        return table(ARM_BASE[0] + dx / 1000, ARM_BASE[1] + dtz / 1000, z)

    # The moulded plate on the drum, read off the three-quarter and top photos. A thick upper level covers most of the
    # round and reaches past the drum with two arms: one to the right for the anti-skate dial, one to the front for the
    # arm rest. Between the two arms the plate is sunk, and the lift lever comes out of it there.
    def round_part(cx, cy, radius, a0, a1, steps):
        return [(cx + radius * math.cos(math.radians(a0 + (a1 - a0) * i / steps)), cy + radius * math.sin(math.radians(a0 + (a1 - a0) * i / steps)))
                for i in range(steps + 1)]

    round_radius, inner = 39.5, (10.1, 16.2)
    reach = math.degrees(math.asin(4.1 / round_radius))
    back = 180 + math.degrees(math.acos(8.8 / round_radius))
    plate = [inner, (41.7, 15.9)] + round_part(41.7, 5.9, 10.0, 90, -90, 14)[1:]
    plate += round_part(0, 0, round_radius, -reach, -back, 56)
    plate += [(-8.8, 43.0)] + round_part(0.0, 50.0, 8.2, 178, 4, 14) + [(10.1, 41.0)]
    outline = [(offset(dx, dtz).x, offset(dx, dtz).y) for dx, dtz in plate]
    prism("BasePlate", "baseplate", outline, Vector((0, 0, (PLATE_BOTTOM + PLATE_TOP) / 2)), X, Y, Z, PLATE_TOP - PLATE_BOTTOM, bevel=0.0008)
    cylinder("BasePlateFoot", "baseplate", at, 0.0385, DIAL_TOP - 0.0002, PLATE_BOTTOM + 0.0004, vertices=96)
    low = round_part(0, 0, 41.2, 20, 78, 20) + [(9.0, 15.0)]
    outline = [(offset(dx, dtz).x, offset(dx, dtz).y) for dx, dtz in low]
    prism("BaseSector", "baseplate", outline, Vector((0, 0, (DIAL_TOP + SECTOR_TOP) / 2)), X, Y, Z, SECTOR_TOP - DIAL_TOP, bevel=0.0007)
    bar_top = PLATE_TOP

    # The pillar the arm turns on: a collar on the plate, and inside it the foot of the yoke.
    pivot = table(*PIVOT)  # the pillar stands a little off the middle of the base
    turned("PillarCollar", "black_metal", pivot, [(0.0192, PLATE_TOP - 0.0004), (0.0192, PLATE_TOP + 0.0022), (0.0187, PLATE_TOP + 0.0027),
                                                  (0.0176, PLATE_TOP + 0.0027), (0.0172, PLATE_TOP + 0.0022), (0.0172, PLATE_TOP + 0.0004)], vertices=96)
    cylinder("PillarHousing", "black_metal", pivot, 0.0164, PLATE_TOP, 0.0186, bevel=0.0008, vertices=96)

    # The yoke, fixed to the base: an upright on the platter side with an arm at its foot and one at its top. The top
    # arm ends over the pivot in a round boss with the bearing screw. The ring that turns with the arm hangs inside it.
    parked = rest_direction()
    turn = Matrix.Rotation(math.atan2(parked.x, parked.y), 3, "Z")
    skew = ARM_BOW - GIMBAL_SKEW
    bar = turn @ Vector((math.cos(skew), math.sin(skew), 0))  # along the yoke, toward the right
    across_bar = turn @ Vector((math.sin(skew), -math.cos(skew), 0))
    yoke = [(0.0, 0.0140), (0.0, 0.0204)] + arc(-0.0235, 0.0234, 0.0030, 270, 180, 5) + arc(-0.0232, 0.0407, 0.0032, 180, 90, 5)
    yoke += [(0.0, 0.0439), (0.0, 0.0492)] + arc(-0.0282, 0.0444, 0.0048, 90, 172, 7) + [(-0.0362, 0.0140)]
    foot = Vector((pivot.x, pivot.y, 0))
    prism("Yoke", "moulded", yoke, foot, bar, Z, across_bar, 0.0100, bevel=0.0010)
    cylinder("YokeBoss", "moulded", pivot, 0.0050, 0.0439, 0.0492, bevel=0.0009, vertices=48)
    turned("PivotWasher", "steel", pivot, [(0.0032, 0.0490), (0.0032, 0.0496), (0.0029, 0.0499), (0.0023, 0.0499), (0.0021, 0.0494)], vertices=40)
    turned("PivotScrew", "steel", pivot, [(0.0018, 0.0492), (0.0018, 0.0500), (0.0015, 0.0503)], vertices=32)
    box("PivotScrewSlot", "well", pivot, (0.0005, 0.0030), 0.0502, 0.05035, yaw=0.5)

    # Anti-skate dial on the bar's end: a black drum with a white scale and its name printed on top.
    dial = offset(41.7, 5.9)
    cylinder("AntiSkateSeat", "keycap", dial, 0.0078, PLATE_TOP, bar_top + 0.0012, vertices=48)
    knurled("AntiSkate", "keycap", dial, 0.0084, bar_top + 0.0010, 0.0204, teeth=60, depth=0.0004)
    cylinder("AntiSkateCap", "keycap", dial, 0.0078, 0.0204, 0.0210, vertices=48)
    tick_ring("AntiSkateTick", dial, 0.0076, 0.0014, 32, 0.0210, every=4, arc=(100, 332), mat="ink_dark")
    for i in range(8):
        angle = math.radians(107 + 29 * i)
        printed(str(i), dial + Vector((math.cos(angle), math.sin(angle), 0)) * 0.0046 + Z * 0.0210,
                Vector((math.sin(angle), -math.cos(angle), 0)), Vector((math.cos(angle), math.sin(angle), 0)), Z, 0.0021, regular=True, mat="ink_dark")
    name = "ANTI-SKATING"
    for i, letter in enumerate(name):
        angle = math.radians(76 - 110 * i / (len(name) - 1))
        printed(letter, dial + Vector((math.cos(angle), math.sin(angle), 0)) * 0.0066 + Z * 0.0210,
                Vector((math.sin(angle), -math.cos(angle), 0)), Vector((math.cos(angle), math.sin(angle), 0)), Z, 0.0021, regular=True, mat="ink_dark")
    # The arm it stands on is a step above the rest of the plate.
    step = [(15.5, -3.6), (41.7, -3.2)] + round_part(41.7, 5.9, 9.1, -90, 90, 14)[1:] + [(41.7, 15.0), (13.5, 15.3)]
    outline = [(offset(dx, dtz).x, offset(dx, dtz).y) for dx, dtz in reversed(step)]
    prism("BaseStep", "baseplate", outline, Vector((0, 0, PLATE_TOP + 0.0001)), X, Y, Z, 0.0010, bevel=0.0003)
    marker = offset(29.7, 5.3)
    for size, mat, lift in ((0.0012, "print", 0.00064), (0.00085, "baseplate", 0.00070)):
        prism("AntiSkatePointer", mat, [(-size, -size), (size, 0.0), (-size, size)],
              Vector((marker.x, marker.y, bar_top + lift)), X, Y, Z, 0.00006, smooth=False)

    # Height lock, behind the bar: a low round knob with a tapered lever lying out to the right.
    lock = offset(18.2, -16.5)
    cylinder("HeightLockSeat", "baseplate", lock, 0.0052, PLATE_TOP, PLATE_TOP + 0.0025, bevel=0.0006, vertices=40)
    cylinder("HeightLock", "baseplate", lock, 0.0042, PLATE_TOP + 0.0025, PLATE_TOP + 0.0070, bevel=0.0010, vertices=40)
    lever = [(0.0, -0.0022), (0.0115, -0.0009), (0.0115, 0.0009), (0.0, 0.0022)]
    prism("HeightLockLever", "baseplate", lever, Vector((lock.x, lock.y, PLATE_TOP + 0.0042)),
          Vector((math.cos(-0.12), math.sin(-0.12), 0)), Vector((-math.sin(-0.12), math.cos(-0.12), 0)), Z, 0.0030, bevel=0.0006)
    label("LOCK", base_point(158, 0.0340, PLATE_TOP + 0.0001), 0.0023, yaw=math.radians(8), mat="ink_dark")

    # Lift lever, in front of the bar: a slot in the plate, a wire out of it, a black teardrop handle lying to the right.
    slot = offset(18.3, 24.2)
    box("LiftSlot", "void", slot, (0.0028, 0.0125), SECTOR_TOP, SECTOR_TOP + 0.00008)
    elbow, wire_top = offset(18.9, 20.0, 0.0155), offset(23.0, 17.8, 0.0180)
    slanted("LiftWire", "steel", offset(18.3, 21.5, SECTOR_TOP - 0.0010), elbow, 0.0008, 0.0008, None)
    slanted("LiftWire", "steel", elbow, wire_top, 0.0008, 0.0008, None)
    handle_tip = offset(39.5, 16.8, 0.0190)
    slanted("LiftHandle", "bezel", wire_top, handle_tip, 0.0013, 0.0028, None)
    slanted("LiftHandleTip", "bezel", handle_tip, handle_tip + (handle_tip - wire_top).normalized() * 0.0028, 0.0028, 0.0017, None)

    # Tonearm lift: a curved, ridged pad under the tube, concentric with the pivot, on two stems.
    def band(inner, outer, a0, a1):
        points = []
        for i in range(17):
            p = base_point(a0 + (a1 - a0) * i / 16, outer)
            points.append((p.x, p.y))
        for i in range(17):
            p = base_point(a1 - (a1 - a0) * i / 16, inner)
            points.append((p.x, p.y))
        return points

    prism("LiftPad", "black_metal", band(0.0348, 0.0392, -64, -12), Vector((0, 0, 0.0250)), X, Y, Z, 0.0034, bevel=0.0010)
    prism("LiftPadTop", "rubber", band(0.0356, 0.0384, -62, -14), Vector((0, 0, 0.0270)), X, Y, Z, 0.0008, bevel=0.0003)
    cylinder("LiftStem", "black_metal", offset(-23.0, 23.0), 0.0026, PLATE_TOP, 0.0245, vertices=24)
    cylinder("LiftStemFoot", "baseplate", offset(-23.0, 23.0), 0.0040, PLATE_TOP - 0.0002, PLATE_TOP + 0.0014, bevel=0.0004, vertices=32)
    # The lift's crossbar passes under the tube and shows its rounded end on the other side.
    rounded_box("LiftBar", "baseplate", offset(0.6, 35.0), (0.0190, 0.0042), PLATE_TOP - 0.0002, PLATE_TOP + 0.0024, 0.0020, bevel=0.0004)

    # Arm rest with clamp, under the tube where it lies at rest.
    direction = rest_direction()
    arm_yaw = math.atan2(direction.x, direction.y)
    # It stands on the plate's front arm, 49 mm along the tube from the pivot, square to the tube there.
    points = arm_layout()[0]
    travelled, reach = 0.0, 0.0490
    for a, b in zip(points, points[1:]):
        step = (b - a).length
        if travelled + step >= reach:
            where, along = a + (b - a) * ((reach - travelled) / step), (b - a).normalized()
            break
        travelled += step
    spot = Matrix.Rotation(arm_yaw, 3, "Z") @ Vector((where.x, -where.y, 0))
    post = table(*PIVOT) + spot
    yaw = arm_yaw + math.atan2(along.x, along.y)
    across = Vector((math.cos(yaw), math.sin(yaw), 0))
    ahead = Vector((math.sin(yaw), -math.cos(yaw), 0))
    tube_bottom = ARM_AXIS_HEIGHT - where.y * math.sin(REST_TILT) - TUBE_RADIUS
    boss = offset(0.0, 50.0)
    turned("RestFoot", "black_metal", boss, [(0.0056, PLATE_TOP - 0.0002), (0.0056, PLATE_TOP + 0.0010), (0.0050, PLATE_TOP + 0.0016), (0.0046, PLATE_TOP + 0.0016),
                                             (0.0046, PLATE_TOP + 0.0036), (0.0040, PLATE_TOP + 0.0042)], vertices=48)
    cylinder("RestPin", "steel", boss, 0.0022, WELL_FLOOR[1], PLATE_BOTTOM + 0.0002, vertices=24)
    box("RestPost", "key", (post + boss) / 2, (0.0072, 0.0060), PLATE_TOP + 0.0030, tube_bottom - 0.0036, bevel=0.0009, yaw=yaw)
    box("RestCradle", "key", post - across * 0.0010, (0.0186, 0.0068), tube_bottom - 0.0040, tube_bottom - 0.0006, bevel=0.0007, yaw=yaw)
    box("RestCheek", "key", post - across * 0.0062, (0.0022, 0.0068), tube_bottom - 0.0010, tube_bottom + 0.0026, bevel=0.0007, yaw=yaw)
    box("RestCheek", "key", post + across * 0.0064, (0.0022, 0.0068), tube_bottom - 0.0010, tube_bottom + 0.0052, bevel=0.0007, yaw=yaw)
    # The clamp: a hook hinged on the outer cheek, hanging open.
    hook = arc(0.0, 0.0, 0.0064, 100, -150, 14) + arc(0.0, 0.0, 0.0048, -150, 100, 14)
    prism("RestClamp", "key", hook, post + across * 0.0104 + Z * (tube_bottom - 0.0012), across, Z, ahead, 0.0050, bevel=0.0005)


def build_tonearm():
    """The moving arm, in the Arm empty's local frame: forward is -y, right is +x, tube axis at z = 0."""
    arm = empty("Arm", table(PIVOT[0], PIVOT[1], ARM_AXIS_HEIGHT))
    origin = arm.location
    points, start, heading, run = arm_layout()

    def local(right, forward, up=0.0):
        return origin + Vector((right, -forward, up))

    def flat(direction):
        """An arm-frame (right, forward) direction as a Blender vector."""
        return Vector((direction[0], -direction[1], 0))

    def adopt(obj):
        bpy.context.view_layer.update()
        world = obj.matrix_world.copy()
        obj.parent = arm
        obj.matrix_world = world
        return obj

    def rod(name, mat, base, along, first, last, radius, bevel=0.0006, radius_end=None, teeth=0, up=0.0):
        """A cylinder lying along `along` (right, forward), from `first` to `last` metres past `base`."""
        centre = Vector(base) + Vector(along) * (first + last) / 2
        at = local(centre.x, centre.y, up)
        if teeth:
            obj = knurled(name, mat, Vector((0, 0, 0)), radius, -(last - first) / 2, (last - first) / 2, teeth=teeth, depth=0.00035)
        else:
            obj = cylinder(name, mat, at, radius, 0, last - first, None, bevel=bevel, vertices=48, radius_top=radius_end)
        obj.rotation_euler = (math.radians(90), 0, math.atan2(along[0], along[1]))
        obj.location = at
        return adopt(obj)

    def lathe(name, mat, base, along, profile, vertices=56):
        """A turned part lying along `along`: `profile` is (radius, distance past `base`) pairs in millimetres."""
        obj = turned(name, mat, Vector((0, 0, 0)), [(r / 1000, d / 1000) for r, d in profile], None, vertices=vertices)
        obj.rotation_euler = (math.radians(90), 0, math.atan2(along[0], along[1]))
        obj.location = local(base[0], base[1])
        return adopt(obj)

    back = -run
    # The gimbal frame is skewed from the tube: its long axis, pointing right, and the direction square to it.
    square = Vector((math.sin(ARM_BOW - GIMBAL_SKEW), math.cos(ARM_BOW - GIMBAL_SKEW)))
    bar = Vector((square.y, -square.x))
    yaw = math.atan2(heading.x, heading.y)
    z = origin.z

    # Gimbal: a rounded frame around the tube that hangs in the yoke and turns with the arm. The tube tips up and
    # down on two side bearings in it; the right one shows its bright screw.
    left, right, top, low = -0.0242, 0.0165, 0.0430 - z, 0.0215 - z
    frame = arc(right - 0.0050, top - 0.0050, 0.0050, 0, 90) + arc(left + 0.0030, top - 0.0030, 0.0030, 90, 180, 5)
    frame += arc(left + 0.0030, low + 0.0030, 0.0030, 180, 270, 5) + arc(right - 0.0030, low + 0.0030, 0.0030, 270, 360, 5)
    window = arc(right - 0.0043 - 0.0024, top - 0.0045 - 0.0024, 0.0024, 0, 90, 5) + arc(left + 0.0044 + 0.0024, top - 0.0045 - 0.0024, 0.0024, 90, 180, 5)
    window += arc(left + 0.0044 + 0.0024, low + 0.0045 + 0.0024, 0.0024, 180, 270, 5) + arc(right - 0.0043 - 0.0024, low + 0.0045 + 0.0024, 0.0024, 270, 360, 5)
    hoop("GimbalRing", "moulded", frame, window, local(0, 0), flat(bar), Z, flat(square), 0.0097, arm, bevel=0.0008)
    cylinder("GimbalBase", "black_metal", local(0, 0), 0.0135, 0.0184, 0.0220, arm, bevel=0.0006, vertices=64)
    rod("BearingShaft", "moulded", (0, 0), -bar, 0.0050, -left - 0.0040, 0.0026, bevel=0.0)
    rod("BearingShaft", "moulded", (0, 0), bar, 0.0050, right - 0.0040, 0.0026, bevel=0.0)
    rod("BearingWasher", "steel", (0, 0), bar, right - 0.0004, right + 0.0005, 0.0030, bevel=0.0003)
    rod("BearingScrew", "steel", (0, 0), bar, right + 0.0004, right + 0.0009, 0.0019, bevel=0.0003)
    for tilt in (0.6, 0.6 + math.pi / 2):
        slot = [(-0.0016, -0.00025), (0.0016, -0.00025), (0.0016, 0.00025), (-0.0016, 0.00025)]
        u = flat(square) * math.cos(tilt) + Z * math.sin(tilt)
        v = Z * math.cos(tilt) - flat(square) * math.sin(tilt)
        prism("BearingSlot", "well", slot, local(*(bar * (right + 0.00092))), u, v, flat(bar), 0.0001, arm, smooth=False)

    # The tube: a thick sleeve out of the gimbal that thins toward its end, then the long S to the headshell collar.
    tube("ArmTube", "arm", [(p.x, -p.y, 0) for p in points], TUBE_RADIUS, arm, samples=1)
    lathe("ArmSleeve", "arm", (0, 0), run, [(5.0, -6.0), (5.0, 5.3), (6.3, 5.6), (6.7, 6.2), (6.7, 18.0), (6.6, 22.0), (6.15, 32.6), (5.95, 33.2), (5.5, 33.4), (4.9, 33.0)])

    # Rear shaft and counterweight: black gauge ring with its scale on the side, bright body, black grip, black end.
    rod("RearShaft", "arm", (0, 0), back, 0.0058, 0.0205, 0.0067, bevel=0.0005, up=-REAR_DROP)
    rod("RearShaft", "arm", (0, 0), back, 0.0209, 0.0640, 0.0064, up=-REAR_DROP)
    rod("RearShaftGap", "well", (0, 0), back, 0.0200, 0.0215, 0.0062, bevel=0.0, up=-REAR_DROP)
    box("RearMark", "ink", local(*(back * 0.0252)), (0.0007, 0.0076), z + 0.0063 - REAR_DROP, z + 0.00646 - REAR_DROP, arm, yaw=math.atan2(back.x, back.y))
    gauge = 0.0143
    cone = (0.0293, 0.0100, 0.0338, gauge)  # the numbered cone: where it starts, its radius there, where it ends, its radius
    rod("GaugeFace", "key", (0, 0), back, cone[0], cone[2], cone[1], radius_end=cone[3], bevel=0.0, up=-REAR_DROP)
    rod("GaugeRing", "black_metal", (0, 0), back, cone[2], 0.0383, gauge + 0.0004, teeth=72, up=-REAR_DROP)
    rod("Counterweight", "silver", (0, 0), back, 0.0383, 0.0524, 0.0150, bevel=0.0007, up=-REAR_DROP)
    rod("CounterweightGrip", "black_metal", (0, 0), back, 0.0524, 0.0560, 0.0153, teeth=96, up=-REAR_DROP)
    rod("CounterweightGrip", "black_metal", (0, 0), back, 0.0568, 0.0603, 0.0153, teeth=96, up=-REAR_DROP)
    rod("CounterweightCore", "black_metal", (0, 0), back, 0.0558, 0.0570, 0.0148, bevel=0.0, up=-REAR_DROP)
    rod("CounterweightRim", "silver", (0, 0), back, 0.0603, 0.0613, 0.0153, bevel=0.0005, up=-REAR_DROP)
    rod("CounterweightEnd", "black_metal", (0, 0), back, 0.0610, 0.0638, 0.0118, bevel=0.0010, up=-REAR_DROP)
    rod("CounterweightDot", "black_metal", (0, 0), back, 0.0638, 0.0660, 0.0045, bevel=0.0008, up=-REAR_DROP)
    # Gauge marks at the front of the cone, numbers behind them.
    values = ("0", "0.5", "1", "1.5", "2", "2.5", "3", "3.5")
    length, rise = cone[2] - cone[0], cone[3] - cone[1]
    for i in range(40):
        a = math.pi / 2 + 2 * math.pi * (i - 20) / 40  # the 2 sits on top, as in the photos
        out = flat(Vector((back.y, -back.x))) * math.cos(a) + Z * math.sin(a)
        around = flat(Vector((back.y, -back.x))) * -math.sin(a) + Z * math.cos(a)
        slope = (flat(back) * length + out * rise).normalized()
        normal = (out * length - flat(back) * rise).normalized()

        def on_cone(share):
            return local(*(back * (cone[0] + length * share)), -REAR_DROP) + out * (cone[1] + rise * share) + normal * 0.00006

        long = 0.0030 if i % 5 == 0 else 0.0018
        prism("GaugeMark", "ink", [(-0.00018, 0.0), (0.00018, 0.0), (0.00018, long), (-0.00018, long)],
              on_cone(0.04), around, slope, normal, 0.00006, arm, smooth=False)
        if i % 5 == 0:
            printed(values[i // 5], on_cone(0.70) + normal * 0.00022, around, slope, normal, 0.0036, arm, regular=True)

    # Locking collar, measured on the close-up top photo: a band, three rows of knurling, a long smooth collar, then a
    # bright ring in a narrow gap where the headshell plugs in.
    rod("ShellBand", "black_metal", start, heading, -0.0101, -0.0075, 0.0066, bevel=0.0004)
    rod("ShellKnurlCore", "bezel", start, heading, -0.0076, -0.0036, 0.0064, bevel=0.0)
    for row in range(3):
        first = -0.0075 + 0.00130 * row
        rod("ShellKnurl", "knurl", start, heading, first, first + 0.00108, 0.0070, teeth=44)
    rod("ShellCollar", "bezel", start, heading, -0.0037, 0.0029, 0.0066, bevel=0.0005)
    rod("ShellLip", "bright", start, heading, 0.0028, 0.0033, 0.0059, bevel=0.0002)
    rod("ShellPlug", "key", start, heading, 0.0030, 0.0075, 0.0054, bevel=0.0)
    rod("ShellRing", "bright", start, heading, 0.0041, 0.0058, 0.0059, bevel=0.0004)

    side = Vector((heading.y, -heading.x))  # square to the headshell, toward the right
    mount = SHELL_REACH - 0.0094  # the screws' line; the stylus sits 9.4 mm ahead of it

    def on_shell(distance, lateral=0.0, up=0.0):
        p = start + heading * distance + side * lateral
        return local(p.x, p.y, up)

    def on_mount(along, lateral, up):
        """The same frame in millimetres, counted from the middle between the two cartridge screws."""
        return on_shell(mount + along / 1000, lateral / 1000, up / 1000)

    # Headshell, measured on the close-up top photo and the three-quarter photo. Sections from the collar to the nose:
    # along; flat top's left edge, wall's left and right, flat top's right edge; heights of the top, the foot of the
    # sloped flank, and the underside. The stem is deep at the collar and thins to a plate under the paddle.
    sections = [
        (-39.6, -2.7, -8.0, 7.9, 4.3, 4.8, -0.3, -8.0), (-35.5, -3.0, -8.0, 7.9, 4.5, 4.9, 0.1, -8.0),
        (-33.0, -3.2, -7.9, 7.9, 4.55, 4.9, 0.4, -7.2), (-31.0, -3.4, -7.9, 7.9, 4.6, 4.95, 0.6, -5.4),
        (-28.5, -3.55, -7.8, 7.9, 4.7, 5.0, 0.9, -2.9), (-25.0, -3.8, -7.8, 7.9, 4.9, 5.0, 1.4, -1.0),
        (-19.0, -4.2, -7.8, 7.9, 5.2, 5.1, 2.1, 0.4), (-14.0, -4.6, -7.8, 7.9, 5.4, 5.2, 3.2, 1.8),
        (-12.3, -5.0, -8.1, 8.2, 5.6, 5.2, 3.5, 2.3), (-10.8, -5.6, -9.2, 9.0, 6.1, 5.2, 3.7, 2.7),
        (-9.6, -6.4, -10.3, 10.1, 6.9, 5.2, 3.9, 2.8), (-8.4, -7.7, -10.8, 10.6, 7.9, 5.2, 4.1, 2.8),
        (-7.2, -9.2, -10.9, 10.6, 9.0, 5.2, 4.2, 2.8), (-5.0, -9.8, -10.9, 10.6, 9.7, 5.2, 4.4, 2.8),
        (3.7, -10.3, -10.9, 10.6, 10.0, 5.2, 4.4, 2.8), (6.0, -9.7, -10.3, 10.0, 9.4, 4.9, 4.1, 2.7),
        (7.3, -8.5, -9.3, 9.0, 8.2, 4.5, 3.6, 2.5), (8.2, -6.9, -7.8, 7.6, 6.6, 4.0, 3.2, 2.3),
        (8.8, -4.8, -5.8, 5.6, 4.6, 3.4, 2.9, 2.2)]
    verts, faces = [], []
    for along, flat_l, wall_l, wall_r, flat_r, high, knee, under in sections:
        for lateral, up in ((flat_l, high), (wall_l, knee), (wall_l, under), (wall_r, under), (wall_r, knee), (flat_r, high)):
            verts.append(tuple(on_mount(along, lateral, up)))
    for k in range(len(sections) - 1):
        faces += [(k * 6 + i, k * 6 + (i + 1) % 6, k * 6 + 6 + (i + 1) % 6, k * 6 + 6 + i) for i in range(6)]
    faces += [tuple(range(6))[::-1], tuple(range(len(verts) - 6, len(verts)))]
    mesh = bpy.data.meshes.new("Headshell")
    mesh.from_pydata(verts, [], faces)
    shape = bmesh.new()
    shape.from_mesh(mesh)
    bmesh.ops.recalc_face_normals(shape, faces=shape.faces)
    shape.to_mesh(mesh)
    shape.free()
    body = bpy.data.objects.new("Headshell", mesh)
    bpy.context.collection.objects.link(body)
    # Two slots right through the paddle for the cartridge screws, each with a sunk rim.
    for lateral in (-6.5, 6.3):
        for half, reach, floor in ((2.1, 6.1, 3.9), (1.5, 5.5, -2.0)):
            slot = [(a, b) for a, b in arc(lateral, reach - half, half, 0, 180, 8) + arc(lateral, half - reach, half, 180, 360, 8)]
            cutter = prism("SlotCutter", "void", [(a / 1000, b / 1000) for a, b in slot], on_mount(0, 0, (floor + 8.0) / 2), flat(side), flat(heading), Z,
                           (8.0 - floor) / 1000, smooth=False)
            cut = body.modifiers.new("Slot", "BOOLEAN")
            cut.operation, cut.object, cut.solver = "DIFFERENCE", cutter, "EXACT"
            bpy.context.view_layer.objects.active = body
            bpy.ops.object.modifier_apply(modifier="Slot")
            bpy.data.objects.remove(cutter)
    body.data.materials.clear()  # the cutters leave theirs behind
    for polygon in body.data.polygons:
        polygon.material_index = 0
    # Round only the edges that run along it, its two ends and the slots; the sections themselves blend.
    shape = bmesh.new()
    shape.from_mesh(body.data)
    weight = shape.edges.layers.float.new("bevel_weight_edge")
    way = flat(heading)
    for edge in shape.edges:
        if len(edge.link_faces) == 2:
            bend = math.degrees(edge.calc_face_angle(0.0))
            across = abs((edge.verts[0].co - edge.verts[1].co).dot(way)) < 0.00001
            edge[weight] = 1.0 if bend > (60 if across else 18) else 0.0
    shape.to_mesh(body.data)
    shape.free()
    bpy.context.view_layer.update()
    finish(body, "gunmetal", arm, bevel=0.0003)
    body.modifiers["Bevel"].limit_method = "WEIGHT"
    for lateral, turn in ((-6.4, 0.35), (6.4, 0.15)):
        turned("ShellScrew", "steel", on_mount(0, lateral, 0) - Z * z, [(0.0021, z + 0.0036), (0.0021, z + 0.0047), (0.0018, z + 0.0053), (0.0010, z + 0.0056)], arm, vertices=28)
        box("ShellScrewSlot", "well", on_mount(0, lateral, 0), (0.0005, 0.0036), z + 0.0054, z + 0.00572, arm, yaw=yaw + 1.2 + turn)
        cylinder("ShellNut", "steel", on_mount(0, lateral, 0), 0.0009, z - 0.0068, z + 0.0036, arm, vertices=12)
        cylinder("ShellNut", "steel", on_mount(0, lateral, 0), 0.0019, z - 0.0068, z - 0.0048, arm, bevel=0.0003, vertices=6)

    # Finger lift: a thin curved blade out of the stem's flank that rises steeply, then levels out to its tip.
    verts, faces, stations = [], [], 16
    for k in range(stations):
        u = k / (stations - 1)
        lateral, along = 5.6 + 24.2 * u, -17.9 + 0.5 * u
        half, thick = 1.45 - 0.80 * u, 3.4 - 1.7 * u
        crest = 5.0 + 6.6 * (1 - (1 - u) ** 2.2)
        for da, dz in ((-half, -0.5), (half, 0.0), (half * 0.8, -thick), (-half * 0.8, -thick)):
            verts.append(tuple(on_mount(along + da, lateral, crest + dz)))
    for k in range(stations - 1):
        faces += [(k * 4 + i, k * 4 + (i + 1) % 4, k * 4 + 4 + (i + 1) % 4, k * 4 + 4 + i) for i in range(4)]
    faces += [(0, 1, 2, 3), tuple(range((stations - 1) * 4, stations * 4))[::-1]]
    lift_blade = from_data("FingerLift", "bezel", verts, faces, arm, bevel=0.0003)
    mesh = bmesh.new()
    mesh.from_mesh(lift_blade.data)
    bmesh.ops.recalc_face_normals(mesh, faces=mesh.faces)
    mesh.to_mesh(lift_blade.data)
    mesh.free()

    # Cartridge, measured on the three-quarter photo: a black body under the paddle, a hood that slopes down in front of
    # it, the blue stylus guard below, tapering forward to the diamond, and a pale shank along its rear.
    def slab(name, mat, outline, width, lateral=0.0, bevel=0.0006):
        """A side view (along, up) in millimetres, given a width across the headshell."""
        return prism(name, mat, [(a / 1000, u / 1000) for a, u in outline], on_mount(0, lateral, 0), flat(heading), Z, flat(side), width / 1000, arm, bevel=bevel)

    slab("CartridgeBody", "keycap", [(-9.2, 2.6), (-2.6, 2.6), (-2.6, -7.8), (-9.2, -9.1)], 14.4)
    slab("CartridgeCore", "keycap", [(-3.0, 2.6), (6.4, 2.6), (6.4, -7.4), (-3.0, -7.6)], 10.6)
    slab("CartridgeMount", "gunmetal", [(2.6, 2.7), (6.9, 2.7), (6.9, 0.9), (2.6, 0.9)], 15.6, bevel=0.0003)
    slab("CartridgeHood", "bezel", [(5.6, 0.6), (7.0, -0.4), (10.9, -4.0), (11.3, -4.8), (11.0, -8.6), (5.6, -8.4)], 10.6, bevel=0.0009)
    slab("CartridgeHoodSide", "keycap", [(5.0, -0.6), (6.6, -1.4), (9.6, -4.6), (9.4, -8.4), (5.0, -8.2)], 13.6, bevel=0.0009)
    slab("StylusGrip", "cartridge", [(-1.8, -7.8), (9.6, -8.0), (10.2, -10.6), (8.4, -13.6), (6.4, -13.9), (-1.8, -12.4)], 11.6, bevel=0.0010)
    slab("StylusShank", "satin", [(-9.0, -6.6), (-1.6, -8.6), (-1.6, -9.6), (-9.0, -9.1)], 14.7, bevel=0.0002)
    # Four coloured leads: bright clips on the body's pins, then insulated wire up into the stem.
    for lateral, low, colour in ((-3.6, -5.4, "wire_red"), (-1.4, -2.4, "wire_white"), (1.6, -2.4, "wire_green"), (4.4, -5.4, "wire_blue")):
        clip, bend, end = on_mount(-9.0, lateral, low), on_mount(-16.8, lateral * 0.95, low + 0.2), on_mount(-25.0, lateral * 0.7, -1.4)
        slanted("ShellClip", "bright", clip, bend, 0.0011, 0.0009, arm)
        slanted("ShellLead", colour, bend, end, 0.0008, 0.0008, arm)
    tip_z = z - STYLUS_DROP
    tip = local(0, ARM_LENGTH, -STYLUS_DROP + 0.0004)
    root = on_mount(7.0, 0.0, -12.9)
    slanted("Cantilever", "bright", root, tip, 0.0005, 0.0003, arm)
    cylinder("StylusTip", "bright", local(0, ARM_LENGTH), 0.00008, tip_z, tip_z + 0.0005, arm, vertices=8, radius_top=0.0003)
    return arm


def slanted(name, mat, a, b, radius, radius_end, parent):
    """A thin tapered rod from point a to point b."""
    direction = b - a
    obj = cylinder(name, mat, Vector((0, 0, 0)), radius, -direction.length / 2, direction.length / 2, None, vertices=12, radius_top=radius_end)
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = direction.normalized().to_track_quat("Z", "Y")
    obj.location = (a + b) / 2
    bpy.context.view_layer.update()
    if parent is not None:
        world = obj.matrix_world.copy()
        obj.parent = parent
        obj.matrix_world = world
    return obj


# --- Preview and export -----------------------------------------------------------------------------------------
def render_preview(path, arm):
    scene = bpy.context.scene
    for engine in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
        try:
            scene.render.engine = engine
            break
        except TypeError:
            continue
    scene.render.resolution_x = 1400
    scene.render.resolution_y = 1100
    scene.render.filepath = path
    scene.view_settings.view_transform = "Standard"

    world = bpy.data.worlds.new("Preview")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.05, 0.05, 0.05, 1)
    scene.world = world

    camera = bpy.data.objects.new("PreviewCamera", bpy.data.cameras.new("PreviewCamera"))
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = 0.60
    camera.location = (0, 0, 2)
    bpy.context.collection.objects.link(camera)
    scene.camera = camera

    for name, location, energy, size in (("Key", (-0.5, 0.5, 1.2), 60, 0.8), ("Fill", (0.6, -0.5, 1.0), 20, 1.2)):
        light = bpy.data.objects.new(name, bpy.data.lights.new(name, "AREA"))
        light.data.energy = energy
        light.data.size = size
        light.location = location
        direction = Vector((0, 0, 0)) - Vector(location)
        light.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        bpy.context.collection.objects.link(light)

    # Pose the arm on its rest for the picture only.
    direction = rest_direction()
    arm.rotation_euler = (REST_TILT, 0, math.atan2(direction.x, direction.y))
    bpy.ops.render.render(write_still=True)
    arm.rotation_euler = (0, 0, 0)
    for obj in [camera] + [o for o in bpy.data.objects if o.type == "LIGHT"]:
        bpy.data.objects.remove(obj)


def bake(obj):
    """Apply the modifiers (bevel, weighted normals) so the mesh can be joined as it is."""
    if obj.modifiers:
        mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        old = obj.data
        obj.modifiers.clear()
        obj.data = mesh
        bpy.data.meshes.remove(old)


# Materials the app treats one by one: refinished by a theme, textured, swapped, or with a shine of their own.
OWN_MATERIAL = ("Plinth", "Ink", "Lamp", "StrobeDot", "PadBlack", "FootRubber")
# Every other plain material becomes a cell of a palette, one palette for each strength of mirroring. The names and
# strengths are repeated in the app's `TurntableSpec.specular`, since RealityKit does not read that value.
PALETTES = (("PaletteMatte", 0.08, 0.15), ("PaletteSatin", 0.22, 0.30), ("PaletteShiny", 0.5, 9))


def paint_palettes():
    """Fewer draw calls: the app draws every parent-and-material pair on its own, and that, not triangles, is what
    costs CPU. So parts of plain materials share a palette: small images of base colour, roughness and metalness,
    with each part's surface coordinates all on its own cell."""
    import numpy as np

    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "textures")
    os.makedirs(folder, exist_ok=True)
    plain = {}
    for obj in bpy.data.objects:
        if obj.type != "MESH":
            continue
        mat = obj.data.materials[0]
        if mat.get("grain") or (mat.name in OWN_MATERIAL and not (mat.name == "Ink" and obj.parent)):
            continue
        bsdf = mat.node_tree.nodes["Principled BSDF"].inputs
        shine = bsdf["Specular IOR Level"].default_value if bsdf["Metallic"].default_value < 0.5 else 0.5
        name = next(name for name, _, limit in PALETTES if shine < limit)
        plain.setdefault(name, {}).setdefault(mat.name, []).append(obj)
    side, cell = 8, 8  # cells across, pixels in a cell
    for name, members in plain.items():
        colour, finish = np.zeros((side * cell, side * cell, 4)), np.zeros((side * cell, side * cell, 4))
        colour[..., 3] = finish[..., 3] = 1
        spots = {}
        for i, old in enumerate(sorted(members)):
            bsdf = bpy.data.materials[old].node_tree.nodes["Principled BSDF"].inputs
            row, column = divmod(i, side)
            block = (slice(row * cell, (row + 1) * cell), slice(column * cell, (column + 1) * cell))
            linear = np.array(bsdf["Base Color"].default_value[:3])
            colour[block][..., :3] = np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.maximum(linear, 1e-9) ** (1 / 2.4) - 0.055)
            finish[block][..., 1], finish[block][..., 2] = bsdf["Roughness"].default_value, bsdf["Metallic"].default_value
            spots[old] = ((column + 0.5) / side, (row + 0.5) / side)
        mat = material(name, 0.5, 0.5)
        nodes, links = mat.node_tree.nodes, mat.node_tree.links
        bsdf = nodes["Principled BSDF"]
        for part, pixels, data in (("colour", colour, False), ("finish", finish, True)):
            image = bpy.data.images.new(f"{name}-{part}", side * cell, side * cell, alpha=False, is_data=data)
            image.pixels.foreach_set(pixels.astype("float32").ravel())
            image.filepath_raw = os.path.join(folder, f"{name}-{part}.png")
            image.file_format = "PNG"
            image.save()
            texture = nodes.new("ShaderNodeTexImage")
            texture.image = image
            if data:
                split = nodes.new("ShaderNodeSeparateColor")
                links.new(texture.outputs["Color"], split.inputs["Color"])
                links.new(split.outputs["Green"], bsdf.inputs["Roughness"])
                links.new(split.outputs["Blue"], bsdf.inputs["Metallic"])
            else:
                links.new(texture.outputs["Color"], bsdf.inputs["Base Color"])
        for old, objs in members.items():
            for obj in objs:
                bake(obj)
                while obj.data.uv_layers:
                    obj.data.uv_layers.remove(obj.data.uv_layers[0])
                layer = obj.data.uv_layers.new(name="UVMap")
                for loop in layer.data:
                    loop.uv = spots[old]
                obj.data.materials.clear()
                obj.data.materials.append(mat)
                obj.data.polygons.foreach_set("material_index", [0] * len(obj.data.polygons))


def join_meshes():
    """Fewer draw calls: join meshes that share a parent and a material. Kept apart: the plinth and feet (mirrored
    in the table reflection), StrobeLamp (its material is swapped) and StrobeDots (switched off)."""
    paint_palettes()
    apart = ("Plinth", "Foot", "FootCollar", "StrobeLamp", "StrobeDots")
    groups = {}
    for obj in list(bpy.data.objects):
        if obj.type != "MESH" or obj.name.startswith(apart):
            continue
        groups.setdefault((obj.parent, obj.data.materials[0].name), []).append(obj)
    for (parent, mat), objs in groups.items():
        for obj in objs:
            bake(obj)
        bpy.context.view_layer.update()
        bpy.ops.object.select_all(action="DESELECT")
        for obj in objs:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        if len(objs) > 1:
            bpy.ops.object.join()
        joined = bpy.context.object
        # Put the mesh in the parent's frame, so the joined object sits at the group's origin.
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        joined.name = joined.data.name = ("Static_" if parent is None else parent.name + "_") + mat


def split_faces():
    """Split faces of more than four corners here: RealityKit fans them from one corner, which breaks concave ones."""
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            split = obj.modifiers.new("Triangulate", "TRIANGULATE")
            split.min_vertices = 5
            split.keep_custom_normals = True


def export(path):
    split_faces()
    bpy.ops.object.select_all(action="DESELECT")
    bpy.ops.wm.usd_export(
        filepath=path,
        export_materials=True,
        generate_preview_surface=True,
        export_normals=True,
        export_uvmaps=True,
        export_animation=False,
        convert_world_material=False,
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        evaluation_mode="RENDER",
        root_prim_path="/Turntable",
    )


def main():
    args = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    if not args:
        raise SystemExit("usage: Blender --background --python turntable.py -- <out.usdz> [preview.png]")

    bpy.ops.wm.read_factory_settings(use_empty=True)
    make_materials()
    build_plinth()
    build_platter()
    build_controls()
    build_tonearm_base()
    arm = build_tonearm()

    if len(args) > 1:
        render_preview(args[1], arm)
    join_meshes()
    export(args[0])


if __name__ == "__main__":
    main()
