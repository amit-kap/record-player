"""The landing page's hero loop: one full turn of the platter (33 1/3 rpm, 1.8 s) as a seamless loop,
with an album cover on the label and contrasty studio lighting. Reuses render.py's scene.

    Blender --background --factory-startup --python Models/render_hero.py -- \
        <out folder> <label.jpg> 2400 1500 128 02-front-three-quarter 30 [first last]

Frames are written as <out folder>/<shot>/####.png; pass first and last (e.g. 1 1) for a still.
HERO_LIGHTS="key,strip,rim,fill,pool,sheen" overrides the light strengths (default 100,6,40,3,0,0).
HERO_VINYL_SPECKS and HERO_PLINTH_SPECKS add dust (default 0; the landing page uses none).
HERO_CAMERA="x,y,z/tx,ty,tz/lens[/fstop]" replaces the shot's camera (the site's tonearm and label cards).
HERO_TRANSPARENT=1 renders the deck alone on a transparent background (RGBA PNG; the floor only catches
its shadow), and HERO_LENS overrides the lens in mm, e.g. 50 to fit the whole deck: the repo image uses it.

The label image is the cover on a 2048 px square of the cover's own black, scaled to 1760 px and
feathered at its edges, so no square shows on the round label and the title stays inside the circle:
    ffmpeg -f lavfi -i color=c=0x0c0f10:s=2048x2048 -i cover.jpg -filter_complex \
      "[1]scale=1760:1760:flags=lanczos,format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='255*min(1,min(min(X,W-1-X),min(Y,H-1-Y))/200)'[fg];[0][fg]overlay=144:144:format=auto,format=rgb24" \
      -frames:v 1 -q:v 2 label.jpg

Then 1920x1200 H.264 (crf 22) and HEVC (crf 24, -tag:v hvc1) MP4s with +faststart, and frame 1 as the
WebP poster: landing/v3/assets/hero-deck.{mp4,hevc.mp4,webp}.
"""
import math
import os
import sys
import types

import bpy

REPO = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, REPO)

args = sys.argv[sys.argv.index("--") + 1 :]
folder, COVER, width, height, samples, SHOT, FPS = args[:7]
FPS = int(FPS)
FIRST_LAST = (int(args[7]), int(args[8])) if len(args) > 8 else None
sys.argv = sys.argv[: sys.argv.index("--") + 1] + [folder, width, height, samples, SHOT[:2]]

render = types.ModuleType("render")
render.__file__ = os.path.join(REPO, "render.py")
source = open(render.__file__).read().rstrip()
assert source.endswith("main()")
exec(compile(source[: -len("main()")], render.__file__, "exec"), render.__dict__)

original_add_record = render.add_record
state = {}


def add_record_with_cover(spin):
    original_add_record(spin)
    state["spin"] = spin
    for name in ("LabelRing", "LabelInner"):
        obj = bpy.data.objects.get(name)
        if obj:
            bpy.data.objects.remove(obj, do_unlink=True)
    mat = bpy.data.materials.new("Cover")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.45
    coords = nodes.new("ShaderNodeTexCoord")
    image = nodes.new("ShaderNodeTexImage")
    image.image = bpy.data.images.load(COVER)
    image.extension = "CLIP"
    links.new(coords.outputs["Generated"], image.inputs["Vector"])
    links.new(image.outputs["Color"], bsdf.inputs["Base Color"])
    label = bpy.data.objects["Label"]
    label.data.materials.clear()
    label.data.materials.append(mat)


original_shot = render.shot


def shot_loop(name, location, target, lens, folder, dof=None):
    # HERO_CAMERA="x,y,z/tx,ty,tz/lens[/fstop]" places the camera by hand, for the site's close cards.
    if os.environ.get("HERO_CAMERA"):
        parts = os.environ["HERO_CAMERA"].split("/")
        location = tuple(float(v) for v in parts[0].split(","))
        target = tuple(float(v) for v in parts[1].split(","))
        lens = float(parts[2])
        dof = float(parts[3]) if len(parts) > 3 else None
    scene = bpy.context.scene
    # One turn at 33 1/3 rpm lasts 1.8 s.
    frames = round(1.8 * FPS)
    scene.render.fps = FPS
    spin = state["spin"]
    start = spin.rotation_euler.z
    spin.rotation_euler.z = start
    spin.keyframe_insert("rotation_euler", index=2, frame=1)
    spin.rotation_euler.z = start - 2 * math.pi  # clockwise seen from above
    spin.keyframe_insert("rotation_euler", index=2, frame=frames + 1)
    action = spin.animation_data.action
    curves = action.fcurves if hasattr(action, "fcurves") else [c for layer in action.layers for strip in layer.strips for bag in strip.channelbags for c in bag.fcurves]
    for curve in curves:
        for point in curve.keyframe_points:
            point.interpolation = "LINEAR"
    scene.frame_start, scene.frame_end = FIRST_LAST or (1, frames)
    scene.render.use_motion_blur = True
    scene.render.motion_blur_shutter = 0.25

    if TRANSPARENT:
        scene.render.film_transparent = True
        scene.render.image_settings.color_mode = "RGBA"
        bpy.data.objects["Floor"].is_shadow_catcher = True
    data = bpy.data.cameras.new(name)
    data.lens = float(os.environ.get("HERO_LENS", lens))
    data.sensor_width = 36
    data.clip_start = 0.01
    if dof:
        from mathutils import Vector
        data.dof.use_dof = True
        data.dof.focus_distance = (Vector(location) - Vector(target)).length
        data.dof.aperture_fstop = dof
    from mathutils import Vector
    camera = bpy.data.objects.new(name, data)
    camera.location = location
    camera.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(camera)
    scene.camera = camera
    scene.render.filepath = os.path.join(folder, name, "####")
    bpy.ops.render.render(animation=True)
    print("rendered loop", name, scene.frame_start, scene.frame_end)




import random
import bmesh
from mathutils import Vector, Matrix

tt = render.tt


def studio_hero():
    scene = bpy.context.scene
    world = bpy.data.worlds.new("Studio")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.002, 0.002, 0.0025, 1)
    scene.world = world
    tt.M["floor"] = tt.material("Floor", 0.006, 0.55)
    tt.box("Floor", "floor", tt.table(0, 0), (8, 8), -tt.PLINTH[2] - 0.024, -tt.PLINTH[2] - 0.022)

    def light(name, kind, location, target, energy, color=(1, 1, 1), size=None, spot=None):
        data = bpy.data.lights.new(name, kind)
        data.energy = energy
        data.color = color
        if kind == "AREA":
            data.shape = "RECTANGLE"
            data.size, data.size_y = size
        if kind == "SPOT":
            data.spot_size, data.spot_blend = spot
            data.shadow_soft_size = 0.3
        obj = bpy.data.objects.new(name, data)
        obj.location = location
        obj.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()
        bpy.context.collection.objects.link(obj)

    # Warm, tighter key from behind left: shapes the plinth and puts a bright sheen on the vinyl.
    light("Key", "AREA", (-0.50, 0.70, 0.62), (0, 0, 0), KEY, (1.0, 0.90, 0.78), size=(0.7, 0.22))
    # A thin strip behind the deck: one crisp highlight line across the record and the chrome edges.
    light("Strip", "AREA", (0.05, 0.30, 0.85), (0.0, 0.05, 0), STRIP, (1, 1, 1), size=(1.0, 0.03))
    # A small bright card in the vinyl's mirror direction: the anisotropic grooves pull it into a streak.
    light("Sheen", "AREA", (0.40, 0.58, 0.46), (0, 0, 0.02), SHEEN, (1, 0.97, 0.92), size=(0.30, 0.05))
    # Cool rim from the right edge.
    light("Rim", "AREA", (0.85, 0.20, 0.40), (0.05, 0, 0), RIM, (0.70, 0.82, 1.0), size=(0.2, 0.8))
    # Barely any fill, so the front falls into shadow.
    light("Fill", "AREA", (0.1, -0.95, 0.55), (0, 0, 0), FILL, size=(1.2, 0.5))
    # A soft pool on the floor; the room falls off to black around it.
    light("Pool", "SPOT", (0.0, 0.05, 1.6), (0, 0, -0.08), POOL, (1.0, 0.94, 0.86), spot=(math.radians(42), 1.0))


def dust_material():
    mat = bpy.data.materials.new("Dust")
    bsdf = mat.node_tree.nodes["Principled BSDF"] if mat.use_nodes else None
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (0.42, 0.41, 0.39, 1)
    bsdf.inputs["Roughness"].default_value = 0.85
    return mat


def specks(name, points, rng, mat, parent=None):
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    for p, size in points:
        m = Matrix.Translation(p) @ Matrix.Rotation(rng.uniform(0, 6.3), 4, "Z") @ Matrix.Diagonal((size * rng.uniform(0.6, 1.4), size * rng.uniform(0.5, 1.0), size * 0.35, 1))
        bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0, matrix=m)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(mat)
    bpy.context.collection.objects.link(obj)
    if parent:
        obj.parent = parent
        obj.matrix_parent_inverse = parent.matrix_world.inverted()
    return obj


def fibre(name, start, rng, mat, parent):
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = 0.00003
    curve.bevel_resolution = 1
    spline = curve.splines.new("BEZIER")
    n = 5
    spline.bezier_points.add(n - 1)
    angle = rng.uniform(0, 6.3)
    p = Vector(start)
    for point in spline.bezier_points:
        point.co = p
        point.handle_left_type = point.handle_right_type = "AUTO"
        angle += rng.uniform(-0.9, 0.9)
        p = p + Vector((math.cos(angle), math.sin(angle), 0)) * rng.uniform(0.0008, 0.0018)
    obj = bpy.data.objects.new(name, curve)
    obj.data.materials.append(mat)
    bpy.context.collection.objects.link(obj)
    obj.parent = parent
    obj.matrix_parent_inverse = parent.matrix_world.inverted()


def add_dust(spin):
    rng = random.Random(7)
    mat = dust_material()
    at = tt.table(*tt.SPINDLE)
    top = tt.PLATTER_TOP + 0.002 + 0.00006
    vinyl = []
    for i in range(VINYL_SPECKS):
        r = math.sqrt(rng.uniform(0.060 ** 2, 0.148 ** 2))
        a = rng.uniform(0, 2 * math.pi)
        size = 0.0001 * (1 + 4 * rng.random() ** 5)
        vinyl.append((Vector((at.x + r * math.cos(a), at.y + r * math.sin(a), top)), size))
    if vinyl:
        specks("DustVinyl", vinyl, rng, mat, spin)
    for i in range(5 if vinyl else 0):
        r = rng.uniform(0.07, 0.14)
        a = rng.uniform(0, 2 * math.pi)
        fibre(f"Lint{i}", (at.x + r * math.cos(a), at.y + r * math.sin(a), top + 0.00003), rng, mat, spin)
    plinth = []
    half_x, half_y = tt.PLINTH[0] / 2 - 0.004, tt.PLINTH[1] / 2 - 0.004
    centre = tt.table(0, 0)
    while len(plinth) < PLINTH_SPECKS:
        p = Vector((centre.x + rng.uniform(-half_x, half_x), centre.y + rng.uniform(-half_y, half_y), 0.00005))
        if (p.xy - at.xy).length < tt.PLATTER_RADIUS + 0.012:
            continue
        plinth.append((p, 0.00012 * (1 + 4 * rng.random() ** 4)))
    if plinth:
        specks("DustPlinth", plinth, rng, mat)


KEY, STRIP, RIM, FILL, POOL, SHEEN = (float(v) for v in os.environ.get("HERO_LIGHTS", "100,6,40,3,0,0").split(","))
VINYL_SPECKS = int(os.environ.get("HERO_VINYL_SPECKS", "0"))
PLINTH_SPECKS = int(os.environ.get("HERO_PLINTH_SPECKS", "0"))
TRANSPARENT = os.environ.get("HERO_TRANSPARENT") == "1"

render.__dict__["studio"] = studio_hero
_cover = add_record_with_cover


def add_record_cover_dust(spin):
    _cover(spin)
    add_dust(spin)


render.__dict__["add_record"] = add_record_cover_dust
render.__dict__["shot"] = shot_loop
render.main()
