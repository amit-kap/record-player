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

import bpy
from mathutils import Matrix, Vector

# --- Geometry shared with the app -------------------------------------------------------------------------------
SPINDLE = (-0.048, 0.0)
# The pivot is 214.5 mm from the spindle: the real arm's 230.5 mm effective length less its 16 mm overhang.
PIVOT = (0.1506, -0.0810)
ARM_LENGTH = 0.2305
REST_SWING = math.radians(59)
PLATTER_RADIUS = 0.166
PLATTER_TOP = 0.022  # top of the slipmat
ARM_AXIS_HEIGHT = 0.040  # tube axis above the plinth when the needle is down
STYLUS_DROP = 0.016

PLINTH = (0.452, 0.352, 0.060)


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


def material(name, white, roughness, metallic=0.0, color=None, emission=None, grain=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    rgb = color or (white, white, white)
    bsdf.inputs["Base Color"].default_value = (*rgb, 1)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if emission:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1)
        bsdf.inputs["Emission Strength"].default_value = 2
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
    M["plinth"] = material("Plinth", 0.03, 0.55, grain=0.15)  # smooth satin, the grain barely there
    M["panel"] = material("Panel", 0.012, 0.75, grain=0.4)
    M["well"] = material("Well", 0.006, 0.8)
    M["platter"] = material("Platter", 0.10, 0.38, 1.0)
    M["bright"] = material("BrightMetal", 0.78, 0.26, 1.0)
    M["steel"] = material("Steel", 0.45, 0.35, 1.0)
    M["black_metal"] = material("BlackMetal", 0.035, 0.42, 1.0)
    M["felt"] = material("Felt", 0.010, 1.0)
    M["rubber"] = material("Rubber", 0.028, 0.8, grain=1.0)
    M["button"] = material("Button", 0.012, 0.22)  # gloss black: keys, knobs and round buttons
    M["ink"] = material("Ink", 0.9, 0.5)  # print on the plinth; a pale plinth turns it dark
    M["print"] = material("Print", 0.9, 0.5)  # print on black parts, which stays white
    M["lamp"] = material("Lamp", 0.0, 0.3, color=(0.02, 0.04, 0.12))
    M["led"] = material("Led", 0.0, 0.2, color=(0.03, 0.08, 0.32))  # the deck's lights are blue
    M["light_cap"] = material("LightCap", 0.5, 0.35)
    M["lens"] = material("Lens", 0.0, 0.08, color=(0.02, 0.025, 0.03))
    M["cartridge"] = material("Cartridge", 0.0, 0.45, color=(0.03, 0.06, 0.16))


# --- Mesh helpers -----------------------------------------------------------------------------------------------
def finish(obj, mat, parent=None, bevel=0.0, smooth=True):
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
        # Keep hard edges crisp where faces meet at more than 40 degrees.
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


def rounded_ring(name, mat, at, outer, inner, bottom, top, radius_outer, radius_inner, parent=None, bevel=0.0, closed=False):
    """A raised rounded-rectangle lip around an open middle. `closed` adds the underside, for a ring seen from both sides."""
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
        if closed:
            faces.append((j, i, 2 * n + i, 2 * n + j))  # underside
    return from_data(name, mat, verts, faces, parent, smooth=bevel > 0, bevel=bevel)


def slab(name, mat, at, size, bottom, top, radius, chamfer):
    """A slab with rounded corners whose top edge is cut by a flat, crisp chamfer."""
    low = rounded_outline(at, size, radius)
    high = rounded_outline(at, (size[0] - 2 * chamfer, size[1] - 2 * chamfer), max(radius - chamfer, 0.0002))
    n = len(low)
    verts = [(x, y, bottom) for x, y in low] + [(x, y, top - chamfer) for x, y in low] + [(x, y, top) for x, y in high]
    faces = [tuple(range(n))[::-1], tuple(range(2 * n, 3 * n))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
        faces.append((n + i, n + j, 2 * n + j, 2 * n + i))
    return from_data(name, mat, verts, faces, smooth=False)


def lathe(name, mat, at, profile, parent=None, vertices=160):
    """Bands turned about the vertical through `at`. `profile` is (radius, height) points, listed so the faces look
    outward: up an outside wall, then inward over the top. Each band keeps its own edge, so the corners stay crisp."""
    verts, faces = [], []
    for (r0, z0), (r1, z1) in zip(profile, profile[1:]):
        base = len(verts)
        for r, z in ((r0, z0), (r1, z1)):
            for i in range(vertices):
                angle = 2 * math.pi * i / vertices
                verts.append((at.x + r * math.cos(angle), at.y + r * math.sin(angle), z))
        for i in range(vertices):
            j = (i + 1) % vertices
            faces.append((base + i, base + j, base + vertices + j, base + vertices + i))
    return from_data(name, mat, verts, faces, parent)


def arc(name, mat, at, r_in, r_out, a0, a1, bottom, top, parent=None, bevel=0.0, steps=40):
    """A curved bar: the part of a ring between two angles (degrees, 0 to the right, 90 to the back)."""
    verts, faces = [], []
    for i in range(steps + 1):
        angle = math.radians(a0 + (a1 - a0) * i / steps)
        c, s_ = math.cos(angle), math.sin(angle)
        for r in (r_in, r_out):
            for z in (bottom, top):
                verts.append((at.x + r * c, at.y + r * s_, z))
    for i in range(steps):
        a, b = 4 * i, 4 * (i + 1)
        faces += [(a + 1, a + 3, b + 3, b + 1), (a, b, b + 2, a + 2), (a + 2, b + 2, b + 3, a + 3), (a, a + 1, b + 1, b)]
    faces += [(0, 2, 3, 1), (4 * steps, 4 * steps + 1, 4 * steps + 3, 4 * steps + 2)]
    return from_data(name, mat, verts, faces, parent, smooth=bevel > 0, bevel=bevel)


def arc_text(text, at, radius, middle, size, z, parent=None, mat="ink", spacing=0.62, inward=False):
    """Lettering that follows a circle, centred on the angle `middle` (degrees), read from outside the circle
    (or from inside it with `inward`)."""
    step = math.degrees(size * spacing / radius)
    start = middle + step * (len(text) - 1) / 2 * (-1 if inward else 1)
    for i, char in enumerate(text):
        if char == " ":
            continue
        angle = math.radians(start + step * i * (1 if inward else -1))
        where = at + Vector((math.cos(angle), math.sin(angle), 0)) * radius
        label(char, where, size, parent, z=z, mat=mat, yaw=angle + (math.pi / 2 if inward else -math.pi / 2))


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
_label_font = None


def label(text, at, size, parent=None, z=0.0, mat="ink", yaw=0.0):
    """Printed lettering: flat text lying on a surface, readable from the front of the deck."""
    global _label_font
    if _label_font is None and os.path.exists(LABEL_FONT):
        _label_font = bpy.data.fonts.load(LABEL_FONT)
    curve = bpy.data.curves.new("Text", "FONT")
    if _label_font is not None:
        curve.font = _label_font
    curve.body = text
    curve.size = size
    curve.align_x = "CENTER"
    curve.align_y = "CENTER"
    curve.extrude = 0.00004
    source = bpy.data.objects.new("Text", curve)
    source.location = (at.x, at.y, z + 0.00005)
    source.rotation_euler = (0, 0, yaw)
    bpy.context.collection.objects.link(source)
    bpy.context.view_layer.update()
    mesh = bpy.data.meshes.new_from_object(source.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    obj = bpy.data.objects.new("Label " + text, mesh)
    obj.matrix_world = source.matrix_world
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
            faces.append((base + i, base + j, base + 3 + j, base + 3 + i))
    return from_data(name, "ink", verts, faces, parent, smooth=False)


# --- The deck ---------------------------------------------------------------------------------------------------
PLATE = 0.005  # thickness of the plinth's top plate
# The sloped band round the platter that carries the strobe dots: (radius, height) at its inner and outer edge.
PLATTER_EDGE = ((0.1546, 0.0170), (0.1663, 0.0083))
# The rows of dots, from the outside in: radius, count, dot radius. At 100 flashes a second the row of 180 stands
# still at 33 1/3; the others read -3.3, +3.3 and +7.2 percent.
STROBE_ROWS = ((0.1653, 186, 0.00115), (0.1623, 180, 0.00175), (0.1595, 174, 0.00110), (0.1569, 168, 0.00105))


def build_plinth():
    w, d, h = PLINTH
    seam = 0.0008
    # A top plate with a crisp chamfer round its edge, a fine seam, then the body.
    slab("TopPlate", "plinth", table(0, 0), (w, d), -PLATE, 0, 0.0030, 0.0012)
    rounded_box("PlateSeam", "well", table(0, 0), (w - 0.0020, d - 0.0020), -PLATE - seam, -PLATE, 0.0022)
    rounded_box("Plinth", "plinth", table(0, 0), (w, d), -h, -PLATE - seam, 0.0030, bevel=0.0015)
    # The dark floor under the platter. It does not show round it.
    cylinder("PlatterWell", "well", table(*SPINDLE), 0.1645, 0.0, 0.0004, vertices=128)
    # Four round feet under the corners: a black collar against the plinth, then a rubber body.
    for sx, side in ((-1, "L"), (1, "R")):
        for sz, end in ((1, "F"), (-1, "B")):  # table z toward the viewer is the front
            # Large and close to the edges, so they show from the three-quarter view like the real deck's.
            at = table(sx * (w / 2 - 0.048), sz * (d / 2 - 0.048))
            cylinder("FootCollar" + end + side, "black_metal", at, 0.042, -h - 0.008, -h, vertices=96)
            cylinder("Foot" + end + side, "rubber", at, 0.037, -h - 0.030, -h - 0.008, bevel=0.003, vertices=96)
    # The dust cover's hinge holders, on the back face. The top stays clean.
    for hx in (-0.156, 0.077):
        box("Hinge", "black_metal", table(hx, -d / 2 - 0.0028), (0.0300, 0.0056), -0.0200, -0.0022, bevel=0.0010)
        box("HingeSlot", "well", table(hx, -d / 2 - 0.0028), (0.0220, 0.0026), -0.0022, -0.00215)
    # A small round socket behind the platter.
    at = table(0.0905, -0.1505)
    cylinder("SocketRing", "black_metal", at, 0.0080, 0.0, 0.0006, bevel=0.0002, vertices=64)
    cylinder("SocketWell", "well", at, 0.0064, 0.0006, 0.00065, vertices=64)
    cylinder("SocketPin", "black_metal", at, 0.0026, 0.0, 0.0011, bevel=0.0003, vertices=32)
    box("SocketKey", "black_metal", at + Vector((0, -0.0048, 0)), (0.0016, 0.0030), 0.0, 0.0009)


def build_platter():
    spin = empty("Spin", table(*SPINDLE))
    at = table(*SPINDLE)
    (r_in, z_in), (r_out, z_out) = PLATTER_EDGE
    # From the plinth up: a dark skirt, a polished band, the sloped band with the dots, a polished chamfer, the mat.
    cylinder("PlatterBody", "platter", at, 0.1630, 0.0012, z_out - 0.0004, spin, vertices=160)
    lathe("PlatterBand", "bright", at, [(0.1630, 0.0032), (0.1658, 0.0032), (0.1666, 0.0040), (0.1666, 0.0078), (r_out, z_out)], spin)
    lathe("PlatterRim", "black_metal", at, [(r_out, z_out), (r_in, z_in)], spin)
    lathe("PlatterLip", "bright", at, [(r_in, z_in), (0.1511, 0.0204), (0.1500, 0.0204)], spin)
    cylinder("Slipmat", "felt", at, 0.1500, 0.0190, PLATTER_TOP, spin, vertices=160)
    cylinder("Spindle", "bright", at, 0.0036, PLATTER_TOP, 0.0312, spin, vertices=32)
    cylinder("SpindleTip", "bright", at, 0.0036, 0.0312, 0.0362, spin, vertices=32, radius_top=0.0008)

    # Four rows of round strobe dots, lying on the slope.
    verts, faces = [], []
    slope = math.atan2(z_in - z_out, r_out - r_in)
    for radius, count, dot in STROBE_ROWS:
        height = z_in - (radius - r_in) * math.tan(slope) + 0.00008
        for i in range(count):
            angle = 2 * math.pi * i / count
            out = Vector((math.cos(angle), math.sin(angle), 0))
            along = Vector((-math.sin(angle), math.cos(angle), 0))
            down = out * math.cos(slope) - Vector((0, 0, math.sin(slope)))
            centre = at + out * radius + Vector((0, 0, height))
            base = len(verts)
            for k in range(14):
                a = 2 * math.pi * k / 14
                verts.append(tuple(centre + down * (dot * math.cos(a)) + along * (dot * math.sin(a))))
            faces.append(tuple(range(base, base + 14)))
    from_data("StrobeDots", "bright", verts, faces, spin, smooth=False)
    return spin


def build_controls():
    # --- Front left: start/stop button, power knob with the strobe lamp, previous and next ---
    at = table(-0.2000, 0.1507)
    cylinder("StartSeat", "well", at, 0.0177, 0.0, 0.0003, vertices=128)
    arc("StartRing", "black_metal", at, 0.0164, 0.0177, 0, 360, 0.0, 0.0012, bevel=0.0003, steps=128)
    start = empty("BtnStart", at)
    cylinder("StartPad", "button", at, 0.0155, 0.0, 0.0050, start, bevel=0.0016, vertices=128)
    label("START", at + Vector((0, 0.0031, 0)), 0.0044, start, z=0.0050)
    label("STOP", at + Vector((0, -0.0031, 0)), 0.0044, start, z=0.0050)
    box("StartRule", "ink", at, (0.0120, 0.0005), 0.0050, 0.00508, start)

    # The power knob: a smooth black drum with the strobe lamp as a curved window in its side, facing the platter.
    knob = table(-0.2042, 0.1071)
    cylinder("StrobeSeat", "well", knob, 0.0175, 0.0, 0.0003, vertices=96)
    cylinder("StrobeBase", "black_metal", knob, 0.0162, 0.0003, 0.0028, bevel=0.0007)
    cylinder("StrobeTower", "button", knob, 0.0140, 0.0028, 0.0262, bevel=0.0012, vertices=128)
    cylinder("StrobeCapFace", "well", knob, 0.0122, 0.0262, 0.02632, vertices=96)
    lamp = arc("StrobeLamp", "lamp", knob, 0.0138, 0.01415, -8, 48, 0.0075, 0.0215)
    lamp["note"] = "The app swaps this material to light the lamp."
    top = 0.02632
    arc("PowerArc", "print", knob, 0.0093, 0.0096, -35, 78, top, top + 0.00006)
    for angle in (78, 22, -35):
        spot = knob + Vector((math.cos(math.radians(angle)), math.sin(math.radians(angle)), 0)) * 0.0087
        box("PowerTick", "print", spot, (0.0003, 0.0016), top, top + 0.00006, yaw=math.radians(angle - 90))
    spot = knob + Vector((math.cos(math.radians(107)), math.sin(math.radians(107)), 0)) * 0.0090
    label("off", spot, 0.0026, z=top, mat="print", yaw=math.radians(12))
    spot = knob + Vector((math.cos(math.radians(-52)), math.sin(math.radians(-52)), 0)) * 0.0092
    label("on", spot, 0.0026, z=top, mat="print", yaw=math.radians(40))
    arc_text("Power", knob, 0.0094, 228, 0.0026, top, mat="print", inward=True)

    # The speed-check marks printed beside the lamp: four dots like the platter's rows, each with its reading.
    zero = table(-0.1840, 0.1273)
    row, text = Vector((-0.690, -0.724, 0)), Vector((0.724, -0.690, 0))
    turn = math.atan2(text.y, text.x)
    for step, radius, reading in ((-2, 0.0008, "+7.2"), (-1, 0.0008, "+3.3"), (0, 0.0013, "0"), (1, 0.0008, "-3.3")):
        spot = zero + row * (step * 0.00435)
        cylinder("StrobeMark", "ink", spot, radius, 0.0, 0.00008, vertices=20)
        label(reading, spot + text * (0.0026 + 0.0013 * len(reading) / 2), 0.0023, yaw=turn)
    edge = zero + text * 0.0092
    for start_at, end_at in ((-0.0099, -0.0036), (-0.0008, 0.0055)):
        box("StrobeMarkRule", "ink", edge + row * ((start_at + end_at) / 2), (end_at - start_at, 0.0003), 0.0, 0.00006,
            yaw=math.atan2(row.y, row.x))
    for end_at in (-0.0099, 0.0055):
        box("StrobeMarkRule", "ink", edge + row * end_at - text * 0.0008, (0.0016, 0.0003), 0.0, 0.00006, yaw=turn)
    label("%", edge + row * -0.0022, 0.0023, yaw=turn)

    # The two speed keys of the real deck become previous and next: slim gloss keys in one shared frame.
    frame = table(-0.14575, 0.1630)
    rounded_ring("TrackFrame", "black_metal", frame, (0.0497, 0.0102), (0.0473, 0.0078), 0.0, 0.0012, 0.0012, 0.0006, bevel=0.0002)
    box("TrackWell", "well", frame, (0.0473, 0.0078), 0.0, 0.0003)
    for name, x, right in (("BtnPrev", -0.15775, False), ("BtnNext", -0.13375, True)):
        at = table(x, 0.1630)
        holder = empty(name, at)
        box(name + "Cap", "button", at, (0.0222, 0.0068), 0.0003, 0.0028, holder, bevel=0.0006)
        glyph(name + "Glyph", at + Vector((-0.0045, 0, 0)), right, holder, size=0.0032, z=0.0028)
        box(name + "Led", "led", at + Vector((0.0068, 0, 0)), (0.0030, 0.0009), 0.0028, 0.0030, holder)

    # Target light, front, right of the platter: a slim post in an oval recess, with a second socket beside it.
    recess = table(0.04025, 0.16125)
    rounded_ring("TargetLip", "black_metal", recess, (0.0297, 0.0162), (0.0285, 0.0150), 0.0, 0.0008, 0.0081, 0.0075, bevel=0.0002)
    rounded_box("TargetRecess", "well", recess, (0.0285, 0.0150), 0.0, 0.0003, 0.0074)
    post = table(0.0322, 0.1613)
    cylinder("TargetCollar", "black_metal", post, 0.0058, 0.0003, 0.0030, bevel=0.0006, vertices=64)
    cylinder("TargetLight", "black_metal", post, 0.0049, 0.0030, 0.0352, bevel=0.0010, vertices=64)
    # Its lens looks toward where the stylus lands.
    arc("TargetLens", "led", post, 0.0048, 0.00505, 30, 95, 0.0262, 0.0330)
    socket = table(0.0481, 0.1613)
    cylinder("TargetSocket", "black_metal", socket, 0.0056, 0.0003, 0.0009, bevel=0.0002, vertices=64)
    cylinder("TargetSocketWell", "well", socket, 0.0044, 0.0009, 0.00095, vertices=48)
    cylinder("TargetSocketPin", "black_metal", socket, 0.0018, 0.0003, 0.0048, bevel=0.0004, vertices=24)
    cylinder("TargetSocketTip", "bright", socket, 0.0009, 0.0048, 0.0050, vertices=16)

    # 45 rpm adapter in its recess, back left: a flat brushed disc with a small hole.
    at = table(-0.1920, -0.1410)
    arc("AdapterLip", "black_metal", at, 0.0205, 0.0220, 0, 360, 0.0, 0.0006, bevel=0.0002, steps=96)
    cylinder("AdapterRecess", "well", at, 0.0205, 0.0, 0.0003)
    cylinder("Adapter", "bright", at, 0.0185, 0.0003, 0.0036, bevel=0.0006)
    cylinder("AdapterHole", "well", at, 0.0034, 0.0036, 0.0037, vertices=32)

    # --- Front right: pitch fader in a rounded trough, scale, two round buttons, range keys ---
    px, mid = 0.1884, 0.0836
    trough = table(px, mid)
    rounded_ring("PitchLip", "black_metal", trough, (0.0232, 0.1290), (0.0206, 0.1264), 0.0, 0.0011, 0.0036, 0.0024, bevel=0.0003)
    rounded_box("PitchFloor", "panel", trough, (0.0206, 0.1264), 0.0, 0.00025, 0.0024)
    rounded_box("PitchSlot", "well", trough, (0.0030, 0.1130), 0.00025, 0.00032, 0.0014)

    # Scale beside the trough: 21 marks that run up to its lip, a minus above, a plus below, a light at the centre.
    edge, step = px - 0.0118, 0.00507
    for i in range(21):
        length = 0.0070 if i % 2 == 0 else 0.0044
        box("PitchTick", "ink", table(edge - length / 2, mid + (i - 10) * step), (length, 0.0007), 0.0, 0.00006)
    for sign, tz in (("-", mid - 10 * step), ("+", mid + 10 * step)):
        at = table(edge - 0.0070 - 0.0021, tz)
        cylinder("PitchSign", "ink", at, 0.0019, 0.0, 0.00006, vertices=32)
        cylinder("PitchSignFill", "plinth", at, 0.0015, 0.0, 0.00009, vertices=32)
        box("PitchSignBar", "ink", at, (0.0018, 0.0003), 0.00009, 0.00013)
        if sign == "+":
            box("PitchSignBar", "ink", at, (0.0003, 0.0018), 0.00009, 0.00013)
    led_x = edge - 0.0070 - 0.0035
    rounded_box("PitchZeroLed", "led", table(led_x, mid), (0.0050, 0.0025), 0.0, 0.0005, 0.0012)

    # Fader cap: a black block with a dished top and a bright centre line.
    profile = [(-0.0100, 0.0006), (0.0100, 0.0006), (0.0100, 0.0070), (0.0086, 0.0094), (0.0066, 0.0098), (0.0030, 0.0080),
               (0.0010, 0.0076), (-0.0010, 0.0076), (-0.0030, 0.0080), (-0.0066, 0.0098), (-0.0086, 0.0094), (-0.0100, 0.0070)]
    n = len(profile)
    verts = [(trough.x + side * 0.0085, trough.y + y, z) for side in (-1, 1) for y, z in profile]
    faces = [tuple(range(n)), tuple(range(n, 2 * n))[::-1]]
    faces += [((i + 1) % n, i, n + i, n + (i + 1) % n) for i in range(n)]
    from_data("PitchKnob", "button", verts, faces, smooth=False, bevel=0.0005)
    box("PitchStem", "well", trough, (0.0022, 0.0040), 0.0003, 0.0010)
    box("PitchKnobLine", "bright", trough, (0.0162, 0.0012), 0.0076, 0.00775)

    # A thin printed line from the centre light to the round button beside the scale.
    qx, qz = 0.1532, 0.1286
    quartz = table(qx, qz)
    box("QuartzLine", "ink", table((led_x - 0.0032 + qx) / 2, mid), (led_x - 0.0032 - qx, 0.0004), 0.0, 0.00006)
    box("QuartzLine", "ink", table(qx, (mid + qz - 0.0092) / 2), (0.0004, qz - 0.0092 - mid), 0.0, 0.00006)
    cylinder("QuartzSeat", "well", quartz, 0.0090, 0.0, 0.0003, vertices=64)
    arc("QuartzRing", "black_metal", quartz, 0.0078, 0.0090, 0, 360, 0.0, 0.0014, bevel=0.0003, steps=64)
    cylinder("QuartzButton", "button", quartz, 0.00575, 0.0, 0.0026, bevel=0.0008, vertices=64)
    label("QUARTZ", table(qx, qz + 0.0122), 0.0033)

    reverse = table(0.1886, 0.0041)
    cylinder("ReverseSeat", "well", reverse, 0.0089, 0.0, 0.0003, vertices=64)
    arc("ReverseRing", "black_metal", reverse, 0.0077, 0.0089, 0, 360, 0.0, 0.0014, bevel=0.0003, steps=64)
    cylinder("ReverseButton", "light_cap", reverse, 0.00625, 0.0, 0.0026, bevel=0.0008, vertices=64)
    label("REVERSE", table(0.1886, 0.0160), 0.0040)

    rx, rz = 0.18815, 0.16215
    rounded_ring("RangeFrame", "black_metal", table(rx, rz), (0.0485, 0.0102), (0.0461, 0.0078), 0.0, 0.0012, 0.0012, 0.0006, bevel=0.0002)
    box("RangeWell", "well", table(rx, rz), (0.0461, 0.0078), 0.0, 0.0003)
    for bx, text in ((rx - 0.0117, "±8"), (rx + 0.0117, "±16")):
        at = table(bx, rz)
        box("RangeButton", "button", at, (0.0216, 0.0068), 0.0003, 0.0028, bevel=0.0006)
        label(text, at + Vector((-0.0042, 0, 0)), 0.0040, z=0.0028, mat="print")
        box("RangeLed", "led", at + Vector((0.0068, 0, 0)), (0.0030, 0.0009), 0.0028, 0.0030)
    label("±24%", table(rx, 0.1532), 0.0040)
    for side in (-1, 1):
        box("RangeBracket", "ink", table(rx + side * 0.0098, 0.1532), (0.0044, 0.0004), 0.0, 0.00006)
        box("RangeBracket", "ink", table(rx + side * 0.0120, 0.1546), (0.0004, 0.0028), 0.0, 0.00006)


# The arm tube seen from above, in the arm's own frame: (to the right, forward) from the pivot.
# The stylus sits straight ahead at ARM_LENGTH. Traced from the real arm: it leaves the pivot a little to the right,
# bows out to 34 mm and comes back in, to meet the headshell at the 22 degree offset angle.
ARM_TUBE = [(0.0, 0.0), (0.0045, 0.0300), (0.0115, 0.0550), (0.0187, 0.0790), (0.0254, 0.0976), (0.0315, 0.1160),
            (0.0340, 0.1265), (0.0343, 0.1360), (0.0327, 0.1456), (0.0292, 0.1560), (0.0247, 0.1693)]
TUBE_RADIUS = 0.0048
ARM_REAR = math.atan2(ARM_TUBE[1][0], ARM_TUBE[1][1])  # the counterweight continues the tube's first stretch
GIMBAL_YAW = math.radians(-6.7)  # the gimbal's frame stands skewed to the tube, as on the real arm
REST_FORWARD = 0.044  # the arm rest stands this far along the arm from the pivot


def rest_direction():
    to_spindle = Vector((SPINDLE[0] - PIVOT[0], SPINDLE[1] - PIVOT[1])).normalized()
    c, s = math.cos(-REST_SWING), math.sin(-REST_SWING)
    return Vector((to_spindle.x * c - to_spindle.y * s, to_spindle.x * s + to_spindle.y * c))


def tube_at(forward):
    """Where the arm tube runs at a distance along the arm: how far to the right, and its heading in radians."""
    for (r0, f0), (r1, f1) in zip(ARM_TUBE, ARM_TUBE[1:]):
        if f0 <= forward <= f1:
            return r0 + (r1 - r0) * (forward - f0) / (f1 - f0), math.atan2(r1 - r0, f1 - f0)
    return ARM_TUBE[-1][0], 0.0


def build_tonearm_base():
    at = table(*PIVOT)

    def rel(right, front, z=0.0):
        return at + Vector((right, -front, z))

    # A round board let into the plinth, with a pebbled plate on the platter's side.
    cylinder("ArmBoard", "black_metal", at, 0.0575, 0.0, 0.0005, vertices=128)
    arc("ArmBoardGroove", "well", at, 0.0535, 0.0565, 0, 360, 0.0005, 0.00055, steps=128)
    arc("ArmBoardPlate", "panel", at, 0.0440, 0.0525, 135, 215, 0.0005, 0.0009)
    # The height ring: a coarse grip, with the scale printed on its flat top.
    knurled("HeightRing", "black_metal", at, 0.0425, 0.0005, 0.0110, teeth=120, depth=0.0006)
    cylinder("HeightRingTop", "black_metal", at, 0.0420, 0.0110, 0.0122, bevel=0.0004, vertices=128)
    cylinder("HeightRingFloor", "well", at, 0.0345, 0.0122, 0.01225, vertices=128)
    tick_ring("HeightTick", at, 0.0415, 0.0016, 38, 0.0122, arc=(-95, 95), mat="print")
    for k in range(7):
        angle = math.radians(78 - k * 16)
        label(str(k), at + Vector((math.cos(angle), math.sin(angle), 0)) * 0.0367, 0.0019, z=0.0122, mat="print", yaw=angle - math.pi / 2)
    arc_text("HEIGHT ADJUST (mm)", at, 0.0367, -62, 0.0018, 0.0122, mat="print")

    # The turret the arm turns on, with a half collar on the platter's side.
    cylinder("ArmTurret", "black_metal", at, 0.0190, 0.0122, 0.0180, bevel=0.0010, vertices=96)
    cylinder("ArmColumn", "black_metal", at, 0.0140, 0.0180, 0.0265, bevel=0.0008, vertices=96)
    arc("ArmCollar", "black_metal", at, 0.0205, 0.0262, 120, 250, 0.0122, 0.0155, bevel=0.0006)

    # Anti-skate dial, on a bridge that reaches out over the height ring.
    dial = rel(0.0435, 0.0043)
    bridge_yaw = math.atan2(-0.0043, 0.0435)
    box("AntiSkateBridge", "black_metal", rel(0.0300, 0.0030), (0.0420, 0.0175), 0.0122, 0.0180, bevel=0.0016, yaw=bridge_yaw)
    cylinder("AntiSkateSeat", "black_metal", dial, 0.0098, 0.0122, 0.0182, bevel=0.0008, vertices=64)
    knurled("AntiSkate", "black_metal", dial, 0.0083, 0.0182, 0.0262, teeth=40, depth=0.0004)
    cylinder("AntiSkateCap", "well", dial, 0.0078, 0.0262, 0.0266, vertices=64)
    tick_ring("AntiSkateTick", dial, 0.0076, 0.0011, 28, 0.0266, mat="print")
    for k in range(7):
        angle = math.radians(90 - k * 45)
        label(str(k), dial + Vector((math.cos(angle), math.sin(angle), 0)) * 0.0050, 0.0015, z=0.0266, mat="print", yaw=angle - math.pi / 2)
    # The index mark the dial is read against.
    mark = rel(0.0290, 0.0036)
    from_data("AntiSkateIndex", "print", [(mark.x - 0.0012, mark.y + 0.0011, 0.01805), (mark.x - 0.0012, mark.y - 0.0011, 0.01805),
                                        (mark.x + 0.0010, mark.y, 0.01805)], [(0, 1, 2)], smooth=False)

    # The lock of the height ring: a hub with a short lever.
    lock = rel(0.0190, -0.0171)
    cylinder("HeightLock", "black_metal", lock, 0.0056, 0.0122, 0.0165, bevel=0.0008, vertices=48)
    box("HeightLockLever", "black_metal", lock + Vector((0.0085, 0.0006, 0)), (0.0140, 0.0042), 0.0132, 0.0160, bevel=0.0012, yaw=math.radians(-12))

    # The lift: a curved bar under the tube that raises the arm, on its post.
    arc("ArmLift", "panel", at, 0.0305, 0.0365, 200, 282, 0.0312, 0.0346, bevel=0.0008)
    lift_angle = math.radians(240)
    cylinder("ArmLiftPost", "black_metal", at + Vector((math.cos(lift_angle), math.sin(lift_angle), 0)) * 0.0335, 0.0040, 0.0122, 0.0314, vertices=32)

    # The cue lever: a hub in the ring, a bright stem that leans out to the right, a black grip.
    hub = rel(0.0149, 0.0175)
    cylinder("CueBase", "black_metal", hub, 0.0060, 0.0122, 0.0170, bevel=0.0008, vertices=48)
    foot, tip = hub + Vector((0, 0, 0.0160)), rel(0.0420, 0.0156, 0.0345)
    reach = tip - foot
    slanted("CueStem", "bright", foot, foot + reach * 0.62, 0.0011, 0.0011, None)
    slanted("CueGrip", "black_metal", foot + reach * 0.58, tip, 0.0021, 0.0027, None)

    # Arm rest: a post on the board with a cradle under the tube where the arm parks, and a clip.
    direction = rest_direction()
    arm_yaw = math.atan2(direction.x, direction.y)
    lateral, heading = tube_at(REST_FORWARD)
    spot = Matrix.Rotation(arm_yaw, 3, "Z") @ Vector((lateral, -REST_FORWARD, 0))
    post = table(*PIVOT) + spot
    yaw = arm_yaw + heading
    across = Vector((math.cos(yaw), math.sin(yaw), 0))
    rounded_box("RestFoot", "black_metal", post, (0.0170, 0.0130), 0.0005, 0.0058, 0.0030, bevel=0.0006)
    cylinder("RestPost", "black_metal", post, 0.0046, 0.0058, 0.0420, bevel=0.0005, vertices=32)
    box("RestCradle", "black_metal", post, (0.0180, 0.0075), 0.0420, 0.0448, bevel=0.0008, yaw=yaw)
    # One cheek only, on the outside: the arm swings off the cradle toward the platter.
    box("RestCheek", "black_metal", post + across * 0.0075, (0.0030, 0.0075), 0.0448, 0.0545, bevel=0.0006, yaw=yaw)
    # The clip that holds the parked arm: a bright wire up the side, hooked over the tube.
    foot, knee, tip = (post + across * 0.0104 + Vector((0, 0, z)) for z in (0.0455, 0.0585, 0.0605))
    slanted("RestClip", "steel", foot, knee, 0.0006, 0.0006, None)
    slanted("RestClip", "steel", knee, tip - across * 0.0062, 0.0006, 0.0006, None)


def build_tonearm():
    """The moving arm, in the Arm empty's local frame: forward is -y, right is +x, tube axis at z = 0."""
    arm = empty("Arm", table(PIVOT[0], PIVOT[1], ARM_AXIS_HEIGHT))
    origin = arm.location

    def local(right, forward, up=0.0):
        return origin + Vector((right, -forward, up))

    def adopt(obj):
        bpy.context.view_layer.update()
        world = obj.matrix_world.copy()
        obj.parent = arm
        obj.matrix_world = world
        return obj

    def lay(obj, base, heading, start, end):
        """Lays a part built upright about the origin along `heading` (right, forward), centred between
        `start` and `end` metres past `base`."""
        centre = Vector(base) + Vector(heading) * (start + end) / 2
        obj.rotation_euler = (math.radians(90), 0, math.atan2(heading[0], heading[1]))
        obj.location = local(centre.x, centre.y)
        return adopt(obj)

    def rod(name, mat, base, heading, start, end, radius, bevel=0.0006, radius_end=None):
        """A cylinder lying along `heading` (right, forward), from `start` to `end` metres past `base`."""
        half = (end - start) / 2
        obj = cylinder(name, mat, Vector((0, 0, 0)), radius, -half, half, None, bevel=bevel, vertices=48, radius_top=radius_end)
        return lay(obj, base, heading, start, end)

    def grip(name, mat, base, heading, start, end, radius, teeth, depth=0.0004):
        half = (end - start) / 2
        return lay(knurled(name, mat, Vector((0, 0, 0)), radius, -half, half, teeth=teeth, depth=depth), base, heading, start, end)

    rear = (math.sin(ARM_REAR), math.cos(ARM_REAR))
    back = (-rear[0], -rear[1])

    # Gimbal: a thick square hoop the tube passes through, standing skewed to it, on a stem that slides in the
    # turret as the arm is lifted. Bearing caps on both sides and on top.
    cylinder("GimbalStem", "black_metal", local(0, 0), 0.0110, origin.z - 0.0320, origin.z - 0.0150, arm, vertices=64)
    width, height, depth, thick = 0.0440, 0.0360, 0.0130, 0.0075
    hoop = rounded_ring("GimbalHoop", "black_metal", Vector((0, 0, 0)), (width, height), (width - 2 * thick, height - 2 * thick),
                        -depth / 2, depth / 2, 0.0070, 0.0030, bevel=0.0009, closed=True)
    hoop.rotation_euler = (math.radians(90), 0, GIMBAL_YAW)
    hoop.location = local(0, 0, 0.0020)
    adopt(hoop)
    across = (math.cos(GIMBAL_YAW), -math.sin(GIMBAL_YAW))  # the hoop's width, as (right, forward)
    reach = width / 2 + 0.0105
    box("GimbalArm", "black_metal", local(-across[0] * reach, -across[1] * reach), (0.0250, 0.0115), origin.z - 0.0150, origin.z - 0.0085,
        arm, bevel=0.0012, yaw=GIMBAL_YAW)
    for sign in (-1, 1):
        side = (across[0] * sign, across[1] * sign)
        rod("BearingCap", "black_metal", (0, 0), side, width / 2 - 0.0005, width / 2 + 0.0022, 0.0042, bevel=0.0005)
        rod("BearingScrew", "steel", (0, 0), side, width / 2 + 0.0022, width / 2 + 0.0027, 0.0021, bevel=0.0)
    top = origin.z + 0.0020 + height / 2
    cylinder("PivotCap", "black_metal", local(0, 0), 0.0046, top - 0.0004, top + 0.0020, arm, bevel=0.0005, vertices=48)
    cylinder("PivotScrew", "steel", local(0, 0), 0.0023, top + 0.0020, top + 0.0025, arm, vertices=32)
    box("PivotScrewSlot", "well", local(0, 0), (0.0036, 0.0006), top + 0.0025, top + 0.0026, arm, yaw=GIMBAL_YAW)
    box("PivotBlock", "black_metal", local(0, 0), (0.0150, 0.0180), origin.z - 0.0068, origin.z + 0.0068, arm, bevel=0.0014, yaw=ARM_REAR)

    # The tube: a short sleeve out of the gimbal, then the long S to the headshell's collar. Behind the gimbal a
    # thin shaft carries the counterweight.
    stub = (back[0] * 0.008, back[1] * 0.008)
    points = [(stub[0], -stub[1], 0)] + [(right, -forward, 0) for right, forward in ARM_TUBE]
    tube("ArmTube", "black_metal", points, TUBE_RADIUS, arm, samples=14)
    rod("ArmSleeve", "black_metal", (0, 0), rear, 0.0090, 0.0260, 0.0060, radius_end=0.0050, bevel=0.0)
    rod("RearShaft", "black_metal", (0, 0), back, 0.0070, 0.0325, 0.0034, bevel=0.0)

    # Counterweight: a black numbered dial at the front, a bright body, a knurled black grip at the back.
    rod("CounterweightNose", "black_metal", (0, 0), back, 0.0320, 0.0345, 0.0118, radius_end=0.0146, bevel=0.0)
    rod("CounterweightDial", "black_metal", (0, 0), back, 0.0345, 0.0405, 0.0146, bevel=0.0)
    rod("Counterweight", "bright", (0, 0), back, 0.0405, 0.0550, 0.0154, bevel=0.0005)
    grip("CounterweightGrip", "black_metal", (0, 0), back, 0.0550, 0.0605, 0.0154, teeth=72, depth=0.0005)
    rod("CounterweightGroove", "black_metal", (0, 0), back, 0.0605, 0.0615, 0.0146, bevel=0.0)
    grip("CounterweightGrip", "black_metal", (0, 0), back, 0.0615, 0.0670, 0.0154, teeth=72, depth=0.0005)
    rod("CounterweightEnd", "black_metal", (0, 0), back, 0.0670, 0.0684, 0.0100)
    rod("CounterweightBolt", "steel", (0, 0), back, 0.0684, 0.0690, 0.0030, bevel=0.0002)
    # The dial's print wraps round it: a tick every tenth of a gram, a number every half.
    axis = Vector((back[0], -back[1], 0))
    level = axis.cross(Vector((0, 0, 1)))

    def wrap(obj, along, turn, radius):
        """Stands a flat print on the dial: `along` metres down the axis, `turn` radians round it."""
        out = Vector((0, 0, 1)) * math.cos(turn) + level * math.sin(turn)
        x_axis = axis.cross(out)
        where = origin + axis * along + out * radius
        matrix = Matrix(((x_axis.x, axis.x, out.x, where.x), (x_axis.y, axis.y, out.y, where.y),
                         (x_axis.z, axis.z, out.z, where.z), (0, 0, 0, 1)))
        obj.matrix_world = matrix
        return adopt(obj)

    for k in range(40):
        turn = 2 * math.pi * k / 40
        long = k % 5 == 0
        size = 0.0024 if long else 0.0014
        mark = box("CounterweightTick", "ink", Vector((0, 0, 0)), (0.00045, size), 0, 0.00006)
        wrap(mark, 0.0403 - size / 2, turn, 0.0146)
    for k, text in enumerate(("0", "0.5", "1", "1.5", "2", "2.5", "3", "3.5")):
        wrap(label(text, Vector((0, 0, 0)), 0.0032), 0.0362, 2 * math.pi * k / 8, 0.0146)

    # Headshell, angled in from the joint to put the stylus on the arm's axis at ARM_LENGTH.
    stylus = Vector((0.0, ARM_LENGTH))
    start = Vector(ARM_TUBE[-1])
    heading = (stylus - start).normalized()
    yaw = math.atan2(heading.x, heading.y)  # rotation about z for a part modelled along -y
    side = Vector((heading.y, -heading.x))  # to the right of the heading

    def on_shell(distance, lateral=0.0, up=0.0):
        p = start + heading * distance + side * lateral
        return local(p.x, p.y, up)

    # Locking collar with a fine grip, a bright ring, then the headshell's neck.
    grip("ShellCollar", "black_metal", start, heading, -0.0020, 0.0105, 0.0059, teeth=44, depth=0.0003)
    rod("ShellRing", "bright", start, heading, 0.0105, 0.0122, 0.0054, bevel=0.0003)
    rod("ShellNeck", "black_metal", start, heading, 0.0122, 0.0190, 0.0040)

    length = (stylus - start).length + 0.005
    # A beam that flares into a block with eased corners, two slots in it for the cartridge's screws.
    halves = [(0.0165, 0.0050), (length - 0.0255, 0.0060), (length - 0.0225, 0.0078), (length - 0.0195, 0.0096),
              (length - 0.0165, 0.0104), (length - 0.0045, 0.0104), (length - 0.0018, 0.0094), (length, 0.0070)]
    outline = [(-half, distance) for distance, half in halves] + [(half, distance) for distance, half in reversed(halves)]
    plate_verts, plate_faces = [], []
    for z in (origin.z - 0.0016, origin.z + 0.0022):
        for lateral, distance in outline:
            p = on_shell(distance, lateral)
            plate_verts.append((p.x, p.y, z))
    n = len(outline)
    plate_faces.append(tuple(range(n)))
    plate_faces.append(tuple(range(n, 2 * n))[::-1])
    for i in range(n):
        j = (i + 1) % n
        plate_faces.append((j, i, n + i, n + j))
    from_data("Headshell", "black_metal", plate_verts, plate_faces, arm, smooth=False, bevel=0.0007)
    top = origin.z + 0.0022
    for lateral in (-0.0055, 0.0055):
        box("ShellSlot", "well", on_shell(length - 0.0105, lateral), (0.0034, 0.0080), top, top + 0.00015, arm, yaw=yaw)
        for end in (-0.0040, 0.0040):
            cylinder("ShellSlot", "well", on_shell(length - 0.0105 + end, lateral), 0.0017, top, top + 0.00015, arm, vertices=20)
        cylinder("ShellScrew", "steel", on_shell(length - 0.0125, lateral), 0.0016, top, top + 0.0009, arm, bevel=0.0003, vertices=20)
        box("ShellScrewSlot", "well", on_shell(length - 0.0125, lateral), (0.0024, 0.0004), top + 0.0009, top + 0.00096, arm, yaw=yaw + 0.6)

    # Finger lift: a slim blade out to the right, narrowing and rising toward its tip.
    lift_verts = []
    for lateral, half, up in ((0.0040, 0.0026, 0.0002), (0.0300, 0.0013, 0.0042)):
        for distance in (length - 0.0270 - half, length - 0.0270 + half):
            for dz in (-0.0006, 0.0006):
                p = on_shell(distance + (lateral - 0.0040) * 0.07, lateral, up + dz)
                lift_verts.append((p.x, p.y, p.z))
    lift_faces = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (1, 5, 7, 3), (0, 2, 6, 4)]
    from_data("FingerLift", "black_metal", lift_verts, lift_faces, arm, smooth=False, bevel=0.0004)

    # Cartridge under the block: a black body on a bright plate, and at its lower front the small coloured wedge
    # that holds the stylus. It sits back, so the stylus point is in front of the wedge and the thin cantilever is
    # seen on its way down to the diamond in the groove.
    tip_z = origin.z - STYLUS_DROP
    box("CartridgeBody", "black_metal", on_shell(length - 0.0185), (0.0170, 0.0180), tip_z + 0.0066, origin.z - 0.0016, arm, bevel=0.0008, yaw=yaw)
    box("CartridgeBase", "steel", on_shell(length - 0.0183), (0.0160, 0.0160), tip_z + 0.0058, tip_z + 0.0066, arm, yaw=yaw)
    wedge_verts = []
    for lateral in (-0.0068, 0.0068):
        for distance, z in ((length - 0.0200, tip_z + 0.0075), (length - 0.0065, tip_z + 0.0075),
                            (length - 0.0085, tip_z + 0.0024), (length - 0.0200, tip_z + 0.0032)):
            p = on_shell(distance, lateral)
            wedge_verts.append((p.x, p.y, z))
    wedge_faces = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    from_data("StylusGrip", "cartridge", wedge_verts, wedge_faces, arm, smooth=False, bevel=0.0005)
    tip = local(0, ARM_LENGTH, -STYLUS_DROP + 0.0004)
    root = on_shell(length - 0.0095, 0.0, -STYLUS_DROP + 0.0026)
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
    arm.rotation_euler = (0, 0, math.atan2(direction.x, direction.y))
    arm.location.z += 0.010
    bpy.ops.render.render(write_still=True)
    arm.rotation_euler = (0, 0, 0)
    arm.location.z -= 0.010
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


def join_meshes():
    """Fewer draw calls: join meshes that share a parent and a material. Kept apart: the plinth and feet (mirrored
    in the table reflection), StrobeLamp (its material is swapped) and StrobeDots (switched off)."""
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


def export(path):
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
