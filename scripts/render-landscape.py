# Renders the original Zerm river-valley artwork used by the website hero.
#
#   blender -b -noaudio --python scripts/render-landscape.py -- [--preview] [--only wide-day]
#
# A five-line staff flows from the microphone through the meadow, with eighth
# notes and beamed pairs planted along it.
#
# Writes transparent WebP layers (the sky is painted by CSS) and scene.json, the
# projected river and microphone positions the canvas overlay draws on.
# The subpage header strip is a crop of the daytime render:
#   magick docs/river/wide-day.webp -crop 3024x720+0+290 +repage -resize 2560x -quality 78 docs/river/band.webp
#
# Fixed random seed: the same Blender version gives the same valley.

import json
import math
import os
import random
import sys

import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector, noise

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "docs", "river")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
PREVIEW = "--preview" in ARGS
ONLY = ARGS[ARGS.index("--only") + 1] if "--only" in ARGS else None

# river: centreline nodes from the viewer's feet back to the foot of the microphone.
# notes: (y along the river, bank side, gap from the staff, kind, height, tone)
LAYOUTS = {
    "wide": {
        "size": (3024, 1440), "lens": 29, "eye": (0, -34, 12.2), "shift_y": -0.006, "mic": (14.0, 24),
        "river": [(12, -30), (8, -10), (1, 1), (-9, 8), (-8, 15), (1, 18.5), (7, 17.5), (12.8, 20), (14.0, 22.6)],
        "width": 1.18,
        "notes": [
            (5, 1, 2.4, "beam", 4.6, "teal"), (3, -1, 2.0, "eighth", 3.9, "lime"),
            (11.5, -1, 1.6, "eighth", 3.6, "teal"), (10.5, 1, 4.6, "eighth", 3.4, "cream"),
            (15, -1, 2.6, "beam", 3.4, "lime"), (18, -1, 4.6, "eighth", 3.0, "teal"),
            (13.5, 1, 9.5, "beam", 3.6, "lime"), (7, 1, 13.0, "eighth", 3.8, "teal"),
            (20, -1, 10.0, "eighth", 2.8, "cream"),
        ],
        "floating": [(4.8, 8.6, 2.1, "eighth", "lime"), (8.2, 11.6, 2.8, "beam", "mint"),
                     (4.9, 14.4, 1.9, "eighth", "teal")],
    },
    "tall": {
        "size": (1170, 2000), "lens": 40, "eye": (0, -44, 13.4), "shift_y": 0.045, "mic": (3.8, 24),
        "river": [(1, -40), (-1, -20), (3.5, -9), (-2, 0), (-5.5, 9), (-2.5, 16), (2.4, 20.5)],
        "width": 0.7,
        "notes": [
            (0, -1, 1.5, "beam", 2.9, "teal"), (1.5, 1, 1.9, "eighth", 3.1, "lime"),
            (8, 1, 2.2, "beam", 3.0, "lime"), (10, -1, 1.0, "eighth", 2.8, "teal"),
            (15, 1, 2.4, "eighth", 2.6, "cream"),
        ],
        "floating": [(4.2, 9.0, 1.2, "eighth", "lime"), (-4.6, 11.2, 1.6, "beam", "mint")],
    },
}

THEMES = {
    "day": {
        "haze": "#dcefe8", "sun": ("#ffe6b4", 4.6, (56, 0, -52)), "ambient": ("#bfe0e4", 0.62),
        "water": ("#0b6f6c", "#f1ffd6", 0.55), "glow": 0.0,
    },
    "night": {
        "haze": "#12343a", "sun": ("#a9dcff", 1.15, (52, 0, 40)), "ambient": ("#1d5058", 0.5),
        "water": ("#04343a", "#7dffcb", 1.8), "glow": 0.55,
    },
}


def rgb(hex_color):
    def linear(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    return tuple(linear(int(hex_color[i:i + 2], 16)) for i in (1, 3, 5)) + (1.0,)


def smooth(a, b, x):
    t = min(1.0, max(0.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


def fbm(x, y, scale):
    return noise.fractal(Vector((x * scale, y * scale, 0.37)), 1.0, 2.0, 4)


# ---------- materials ----------

def paint_noise(nodes, links, bsdf, colors, scale):
    """Soft meadow patches: a colour ramp driven by world-space noise."""
    geometry = nodes.new("ShaderNodeNewGeometry")
    patches = nodes.new("ShaderNodeTexNoise")
    patches.inputs["Scale"].default_value = scale
    patches.inputs["Detail"].default_value = 5
    ramp = nodes.new("ShaderNodeValToRGB")
    elements = ramp.color_ramp.elements
    for i, c in enumerate(colors):
        position = 0.36 + 0.28 * i / (len(colors) - 1)
        element = elements[i] if i < 2 else elements.new(position)
        element.position, element.color = position, rgb(c)
    links.new(geometry.outputs["Position"], patches.inputs["Vector"])
    links.new(patches.outputs["Fac"], ramp.inputs["Fac"])
    links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])


def material(name, color, theme, rough=0.85, emit=None, emit_strength=0.0, metallic=0.0, haze=True, patches=None):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    nodes.clear()
    out = nodes.new("ShaderNodeOutputMaterial")
    bsdf = nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = rgb(color)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Specular IOR Level"].default_value = 0.25
    if patches:
        paint_noise(nodes, links, bsdf, patches, 0.055)
    if emit:
        bsdf.inputs["Emission Color"].default_value = rgb(emit)
        bsdf.inputs["Emission Strength"].default_value = emit_strength

    surface = bsdf.outputs["BSDF"]
    if haze:
        # Aerial perspective: distant ground dissolves into the CSS sky.
        cam = nodes.new("ShaderNodeCameraData")
        ramp = nodes.new("ShaderNodeMapRange")
        ramp.inputs["From Min"].default_value = 55
        ramp.inputs["From Max"].default_value = 330
        ramp.inputs["To Max"].default_value = 0.93
        fog = nodes.new("ShaderNodeEmission")
        fog.inputs["Color"].default_value = rgb(theme["haze"])
        mix = nodes.new("ShaderNodeMixShader")
        links.new(cam.outputs["View Distance"], ramp.inputs["Value"])
        links.new(ramp.outputs["Result"], mix.inputs["Fac"])
        links.new(surface, mix.inputs[1])
        links.new(fog.outputs["Emission"], mix.inputs[2])
        surface = mix.outputs["Shader"]
    links.new(surface, out.inputs["Surface"])
    return mat


def mesh_object(name, verts, faces, materials, face_materials=None, shade_smooth=False):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    for mat in materials:
        mesh.materials.append(mat)
    if face_materials:
        mesh.polygons.foreach_set("material_index", face_materials)
    if shade_smooth:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj


# ---------- land and river ----------

def catmull(points, steps=36):
    pts = [points[0]] + points + [points[-1]]
    out = []
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = (Vector(p) for p in pts[i - 1:i + 3])
        for s in range(steps):
            t = s / steps
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                              + (-p0 + 3 * p1 - 3 * p2 + p3) * t ** 3))
    out.append(Vector(points[-1]))
    return out


class Land:
    def __init__(self, layout):
        self.mic = Vector(layout["mic"])
        self.river = catmull(layout["river"])
        self.width = layout["width"]

    def half_width(self, y):
        return (1.9 + 1.0 * smooth(20, -8, y)) * self.width

    def river_distance(self, x, y):
        p = Vector((x, y))
        return min((p - q).length for q in self.river[::2]) - self.half_width(y)

    def height(self, x, y):
        side = smooth(4, 46, abs(x + 2))
        far = smooth(18, 110, y)
        z = 0.55 * fbm(x, y, 0.09) + side * (3.5 + 4.5 * fbm(x + 40, y, 0.028))
        z += far * (1.5 + 7.0 * max(0.0, fbm(x, y + 90, 0.018)) + 9 * smooth(8, 90, abs(x)))
        # The mound the microphone stands on.
        r = (Vector((x, y)) - self.mic).length
        z += 2.4 * math.exp(-(r / 6.5) ** 2)
        d = self.river_distance(x, y) if abs(x) < 30 and y < 30 else 99
        return z * smooth(-0.2, 5.0, d) - 0.55 * (1 - smooth(-0.5, 0.9, d))


def build_terrain(land, theme):
    ground = material("ground", "#4d9a4a", theme, 0.95,
                      patches=["#1b5c49", "#2f7f45", "#5c9f45", "#9bbf47"])
    def axis(lo, hi, fine_lo, fine_hi, fine, coarse):
        values, v = [], lo
        while v < hi:
            values.append(v)
            v += fine if fine_lo <= v <= fine_hi else coarse
        return values + [hi]

    xs = axis(-190, 190, -40, 40, 0.45, 2.4)
    ys = axis(-34, 260, -34, 45, 0.45, 2.4)
    verts = [(x, y, land.height(x, y)) for y in ys for x in xs]
    w = len(xs)
    faces = [(a, a + 1, a + w + 1, a + w)
             for j in range(len(ys) - 1) for a in range(j * w, j * w + w - 1)]
    mesh_object("terrain", verts, faces, [ground], None, True)


def build_ranges(theme):
    for n, (y, base, amp, color) in enumerate([(190, 9, 20, "#2d7263"), (265, 16, 30, "#3b7f7c"),
                                               (345, 24, 40, "#4d8b91")]):
        xs = [-420 + i * 6 for i in range(141)]
        verts = []
        for x in xs:
            crest = base + amp * max(0.05, 0.5 + 0.7 * fbm(x + n * 133, n * 9, 0.011))
            crest *= 0.62 + 0.38 * smooth(0, 190, abs(x - 20))
            verts += [(x, y, -10), (x, y + 14, crest)]
        faces = [(i * 2, i * 2 + 2, i * 2 + 3, i * 2 + 1) for i in range(len(xs) - 1)]
        mesh_object(f"range{n}", verts, faces, [material(f"range{n}", color, theme, 1.0)], None, True)


def build_river(land, theme):
    """A dark channel carrying a five-line musical staff, with bar lines."""
    deep, bright, strength = theme["water"]
    water = material("water", deep, theme, 0.14, bright, 0.02 * strength, 0.4)
    line = material("staffline", bright, theme, 0.3, bright, strength, 0.0, False)
    pts = land.river

    def frame(i):
        d = pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]
        return pts[i], Vector((-d.y, d.x)).normalized()

    def ribbon(name, offset, width, z, mat):
        verts, faces = [], []
        for i in range(len(pts)):
            p, nrm = frame(i)
            half = land.half_width(p.y)
            c = p + nrm * (offset * half)
            for side in (-1, 1):
                q = c + nrm * side * width(half)
                verts.append((q.x, q.y, z))
        for i in range(len(pts) - 1):
            a = i * 2
            faces.append((a, a + 1, a + 3, a + 2))
        mesh_object(name, verts, faces, [mat], None, True)

    ribbon("river", 0, lambda h: h * 1.05, -0.2, water)
    for k in range(5):
        offset = (k - 2) * 0.36
        ribbon(f"staff{k}", offset, lambda h: 0.075 * land.width ** 0.5, -0.1, line)

    travelled = 0.0
    for i in range(1, len(pts)):
        travelled += (pts[i] - pts[i - 1]).length
        if travelled > 7.5:
            travelled = 0.0
            p, nrm = frame(i)
            half = land.half_width(p.y) * 0.72
            tube(f"bar{i}", [(*(p + nrm * half), -0.1), (*(p - nrm * half), -0.1)], 0.07, line)

    stone = [material(f"stone{i}", c, theme, 0.9) for i, c in enumerate(["#a9bfa6", "#718f80", "#4a6b62"])]
    shapes = [leaf_blob(f"rock{i}", m, 1.0, 0.3) for i, m in enumerate(stone)]
    for _ in range(520):
        i = random.randrange(len(pts))
        p, nrm = frame(i)
        q = p + nrm * random.choice((-1, 1)) * (land.half_width(p.y) + random.uniform(0.0, 0.45))
        rock = bpy.data.objects.new("pebble", random.choice(shapes).data)
        size = random.uniform(0.05, 0.19)
        rock.location = (q.x, q.y, land.height(q.x, q.y) + size * 0.2)
        rock.scale = (size, size, size * 0.6)
        bpy.context.collection.objects.link(rock)
    for shape in shapes:
        bpy.data.objects.remove(shape)


# ---------- planting ----------

def blade_material(name, root, tip, theme):
    """Darker at the soil and sunlit at the tip, so clumps read as volume."""
    mat = material(name, tip, theme, 0.75, tip, 0.012)
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    coords = nodes.new("ShaderNodeTexCoord")
    split = nodes.new("ShaderNodeSeparateXYZ")
    ramp = nodes.new("ShaderNodeValToRGB")
    elements = ramp.color_ramp.elements
    elements[0].position, elements[0].color = 0.0, rgb(root)
    elements[1].position, elements[1].color = 0.62, rgb(tip)
    links.new(coords.outputs["Object"], split.inputs["Vector"])
    links.new(split.outputs["Z"], ramp.inputs["Fac"])
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    return mat


def clump_mesh(name, mat, blades):
    """One tuft of curved, tapering blades, instanced across the meadow."""
    verts, faces = [], []
    for _ in range(blades):
        ox, oy = random.gauss(0, 0.16), random.gauss(0, 0.16)
        heading = random.uniform(0, 2 * math.pi)
        side = Vector((math.cos(heading), math.sin(heading), 0))
        bend = Vector((-side.y, side.x, 0)) * random.uniform(0.08, 0.34)
        height, width = random.uniform(0.3, 0.78), random.uniform(0.016, 0.032)
        a = len(verts)
        for t, taper in ((0.0, 1.0), (0.45, 0.82), (0.78, 0.5)):
            c = Vector((ox, oy, height * t)) + bend * t * t
            verts += [tuple(c - side * width * taper), tuple(c + side * width * taper)]
        verts.append(tuple(Vector((ox, oy, height * (1.0 - bend.length * 0.25))) + bend))
        faces += [(a, a + 1, a + 3, a + 2), (a + 2, a + 3, a + 5, a + 4), (a + 4, a + 5, a + 6)]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.materials.append(mat)
    mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.update()
    return mesh


def daisy_mesh(name, petal, heart, stalk):
    verts, faces, idx = [], [], []

    def face(points, mat):
        a = len(verts)
        verts.extend(points)
        faces.append(tuple(range(a, a + len(points))))
        idx.append(mat)

    face([(-0.012, 0, 0), (0.012, 0, 0), (0.008, 0, 0.55), (-0.008, 0, 0.55)], 2)
    for k in range(9):
        a = 2 * math.pi * k / 9
        out, across = Vector((math.cos(a), math.sin(a), 0)), Vector((-math.sin(a), math.cos(a), 0))
        points = [(0.03, 0.012, 0.0), (0.1, 0.042, 0.035), (0.17, 0.03, 0.05), (0.185, 0.0, 0.05),
                  (0.17, -0.03, 0.05), (0.1, -0.042, 0.035), (0.03, -0.012, 0.0)]
        face([tuple(out * r + across * w + Vector((0, 0, 0.55 + z))) for r, w, z in points], 0)
    rim = [(0.055 * math.cos(k * math.pi / 5), 0.055 * math.sin(k * math.pi / 5), 0.57) for k in range(10)]
    for k in range(10):
        face([rim[k], rim[(k + 1) % 10], (0, 0, 0.615)], 1)
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    for mat in (petal, heart, stalk):
        mesh.materials.append(mat)
    mesh.polygons.foreach_set("material_index", idx)
    mesh.update()
    return mesh


def instance(mesh, location, scale, spin, tilt=0.0):
    obj = bpy.data.objects.new(mesh.name, mesh)
    obj.location = location
    obj.scale = (scale, scale, scale)
    obj.rotation_euler = (tilt, 0, spin)
    bpy.context.collection.objects.link(obj)


def build_meadow(land, theme, spots):
    tones = [("#0f4a3a", "#2f8350"), ("#1d5c3c", "#63a843"), ("#2b6b34", "#8cc63f"),
             ("#3f7d30", "#bcdc4c"), ("#0b3f3a", "#1f7a58")]
    clumps = []
    for i, (root, tip) in enumerate(tones):
        mat = blade_material(f"blade{i}", root, tip, theme)
        clumps.append([clump_mesh(f"clump{i}_{v}", mat, 34) for v in range(3)])

    def near_note(x, y, radius):
        return any((x - nx) ** 2 + (y - ny) ** 2 < (size * radius) ** 2 for nx, ny, size in spots)

    for _ in range(46000):
        t = random.random() ** 1.35
        y = -16 + 76 * t
        x = random.uniform(-1, 1) * (8 + (y + 36) * 0.72)
        if land.river_distance(x, y) < 0.3:
            continue
        patch = fbm(x, y, 0.12)
        tone = 4 if patch < -0.3 else 0 if patch < -0.05 else 1 if patch < 0.2 else 2 if patch < 0.45 else 3
        # Grass is trodden short around each note so its head stays readable.
        height = 0.45 if near_note(x, y, 0.34) else random.uniform(0.75, 1.3)
        instance(random.choice(clumps[tone]), (x, y, land.height(x, y) - 0.05), height, random.uniform(0, 6.28))

    heart = material("heart", "#f2c233", theme, 0.6, "#f2c233", 0.08)
    stalk = material("stalk", "#2f7a3c", theme, 0.9)
    daisies = []
    for i, color in enumerate(["#fbfdf4", "#e4f77a", "#c9f4e2"]):
        petal = material(f"petal{i}", color, theme, 0.6, color, 0.05 + theme["glow"] * 0.3)
        daisies.append(daisy_mesh(f"daisy{i}", petal, heart, stalk))
    planted = 0
    while planted < 2300:
        t = random.random() ** 1.5
        y = -14 + 58 * t
        x = random.uniform(-1, 1) * (8 + (y + 36) * 0.68)
        if land.river_distance(x, y) < 0.5 or fbm(x + 71, y, 0.16) < 0.04 or near_note(x, y, 0.3):
            continue
        instance(random.choice((daisies[0], daisies[0], daisies[0], daisies[1], daisies[2])),
                 (x, y, land.height(x, y)), random.uniform(0.75, 1.25), random.uniform(0, 6.28),
                 random.uniform(0.1, 0.45))
        planted += 1


# ---------- musical notes ----------

def extrude(name, outline, depth, mat):
    """A flat outline in the x/z plane given thickness and a soft bevel."""
    n = len(outline)
    verts = [(x, -depth / 2, z) for x, z in outline] + [(x, depth / 2, z) for x, z in outline]
    faces = [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))]
    faces += [(i, i + n, (i + 1) % n + n, (i + 1) % n) for i in range(n)]
    obj = mesh_object(name, verts, faces, [mat])
    bevel = obj.modifiers.new("soft", "BEVEL")
    bevel.width, bevel.segments, bevel.limit_method = depth * 0.28, 3, "ANGLE"
    return obj


def note(kind, size, mat):
    """An eighth note or a beamed pair. The origin is the bottom of the lower head."""
    size *= 1.16
    group = bpy.data.objects.new(f"note_{kind}", None)
    bpy.context.collection.objects.link(group)
    a, b, tilt = 0.2 * size, 0.135 * size, math.radians(24)
    head = []
    for k in range(40):
        t = 2 * math.pi * k / 40
        head.append((a * math.cos(t) * math.cos(tilt) - b * math.sin(t) * math.sin(tilt),
                     a * math.cos(t) * math.sin(tilt) + b * math.sin(t) * math.cos(tilt) + 0.16 * size))
    heads = [(0.0, 0.0)] if kind == "eighth" else [(-0.3 * size, 0.0), (0.33 * size, 0.09 * size)]
    stem_x, stem_w = a * 0.86, 0.034 * size
    parts, tops = [], []
    for hx, hz in heads:
        parts.append(extrude("head", [(x + hx, z + hz) for x, z in head], 0.17 * size, mat))
        x, top = hx + stem_x, hz + size * 0.95
        tops.append((x, top))
        parts.append(extrude("stem", [(x - stem_w, hz + 0.18 * size), (x + stem_w, hz + 0.18 * size),
                                      (x + stem_w, top), (x - stem_w, top)], 0.075 * size, mat))
    if kind == "eighth":
        x, top = tops[0]
        curve = [(0.0, 0.0), (0.09, -0.1), (0.22, -0.19), (0.29, -0.31), (0.27, -0.45), (0.22, -0.52),
                 (0.235, -0.4), (0.19, -0.31), (0.1, -0.245), (0.0, -0.22)]
        parts.append(extrude("flag", [(x + px * size, top + pz * size) for px, pz in curve], 0.085 * size, mat))
    else:
        (x0, z0), (x1, z1) = tops
        thick = 0.13 * size
        parts.append(extrude("beam", [(x0 - stem_w, z0 - thick), (x1 + stem_w, z1 - thick),
                                      (x1 + stem_w, z1), (x0 - stem_w, z0)], 0.11 * size, mat))
    for part in parts:
        part.parent = group
    return group


def note_materials(theme):
    glow = theme["glow"]
    colors = {"teal": ("#025c50", "#0d8f7a", glow * 0.6), "lime": ("#b9ec22", "#c8f736", 0.04 + glow),
              "cream": ("#f4f8e4", "#f4f8e4", 0.04 + glow * 0.8), "mint": ("#55d99a", "#83f0b4", 0.04 + glow)}
    return {tone: material(f"note_{tone}", base, theme, 0.22, emit, strength, 0.1, False)
            for tone, (base, emit, strength) in colors.items()}


def note_spots(land, layout):
    """Ground positions for the planted notes: beside the staff, on either bank."""
    spots = []
    for y, side, gap, kind, size, tone in layout["notes"]:
        p = min((q for q in land.river if q.y > -30), key=lambda q: abs(q.y - y))
        x = p.x + side * (land.half_width(p.y) + gap)
        spots.append((x, p.y, size, kind, tone))
    return spots


def build_notes(land, layout, theme, spots):
    mats = note_materials(theme)
    eye = Vector(layout["eye"])

    def stand(kind, size, tone, location, roll):
        obj = note(kind, size, mats[tone])
        obj.location = location
        # Turned towards the camera, with a little hand-set irregularity.
        yaw = math.atan2(location[0] - eye.x, location[1] - eye.y)
        obj.rotation_euler = (0, roll, -yaw * 0.6 + random.uniform(-0.12, 0.12))

    for x, y, size, kind, tone in spots:
        stand(kind, size, tone, (x, y, land.height(x, y) - 0.04 * size), random.uniform(-0.09, 0.09))
    mx, my = land.mic
    for dx, z, size, kind, tone in layout["floating"]:
        stand(kind, size, tone, (mx + dx, my - 1.0, land.height(mx, my) + z), random.uniform(-0.28, 0.28))


def leaf_blob(name, mat, radius, roughness):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=4, radius=radius)
    obj = bpy.context.object
    obj.name = name
    for v in obj.data.vertices:
        v.co *= 1 + roughness * noise.noise(v.co * 2.6 / radius) + random.uniform(-0.05, 0.05)
    obj.data.materials.append(mat)
    return obj


def with_leaves(core, mat, count=1400):
    """Scatter small leaves over a crown so its edge is broken up, not smooth."""
    verts = [tuple(v.co) for v in core.vertices]
    faces = [tuple(p.vertices) for p in core.polygons]
    idx = [0] * len(faces)
    for _ in range(count):
        out = Vector((random.gauss(0, 1), random.gauss(0, 1), random.gauss(0, 1))).normalized()
        centre = out * random.uniform(0.88, 1.08)
        u = out.orthogonal().normalized()
        v = out.cross(u)
        r = random.uniform(0.05, 0.1)
        a = len(verts)
        verts += [tuple(centre + u * r), tuple(centre + v * r * 0.5 + out * 0.04),
                  tuple(centre - u * r), tuple(centre - v * r * 0.5 + out * 0.04)]
        faces.append((a, a + 1, a + 2, a + 3))
        idx.append(1)
    mesh = bpy.data.meshes.new("leafed")
    mesh.from_pydata(verts, [], faces)
    mesh.materials.append(core.materials[0])
    mesh.materials.append(mat)
    mesh.polygons.foreach_set("material_index", idx)
    mesh.update()
    return mesh


def build_trees(land, theme):
    colors = [("#0f5a43", "#2c8a55"), ("#1d7a4a", "#58a94a"), ("#3f9b47", "#98c84a"), ("#0c4a45", "#1d7a63")]
    sources = []
    for i, (core, leaf) in enumerate(colors):
        blob = leaf_blob(f"crown{i}", material(f"crown{i}", core, theme, 0.95), 0.9, 0.2)
        sources.append(with_leaves(blob.data, material(f"leaf{i}", leaf, theme, 0.8, leaf, 0.01)))
        bpy.data.objects.remove(blob)

    def place(x, y, sx, sz, lift):
        obj = bpy.data.objects.new("tree", random.choice(sources))
        obj.location = (x, y, land.height(x, y) + lift)
        obj.scale = (sx, sx, sz)
        obj.rotation_euler.z = random.uniform(0, 6.28)
        bpy.context.collection.objects.link(obj)

    mx, my = land.mic
    # Groves framing the monument, then a loose scatter up the valley sides.
    for dx, dy, size in [(10.5, 4, 1.15), (12.4, 2, 0.9), (13.6, 6, 0.8), (-10, 8, 0.9), (-11.8, 10, 0.7)]:
        place(mx + dx, my + dy, 0.75 * size, 3.6 * size, 3.0 * size)
    placed = 0
    while placed < 520:
        x, y = random.uniform(-95, 95), random.uniform(-6, 150)
        if abs(x) < 24 + max(0, 18 - y) * 0.3:
            continue
        s = random.uniform(0.5, 1.15)
        tall = random.random() < 0.34
        place(x, y, s * (0.55 if tall else 1.1), s * (2.6 if tall else 0.95), s * (2.1 if tall else 0.6))
        placed += 1
    for _ in range(170):
        y = random.uniform(-20, 34)
        x = random.uniform(-32, 32)
        d = land.river_distance(x, y)
        if abs(x) > 22 and d > 3:
            s = random.uniform(0.18, 0.52)
            place(x, y, s, s * 0.8, s * 0.35)


# ---------- the microphone ----------

def tube(name, points, radius, mat):
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = radius
    curve.bevel_resolution = 12
    curve.use_fill_caps = True
    spline = curve.splines.new("POLY")
    spline.points.add(len(points) - 1)
    for i, p in enumerate(points):
        spline.points[i].co = (*p, 1)
    curve.materials.append(mat)
    obj = bpy.data.objects.new(name, curve)
    bpy.context.collection.objects.link(obj)
    for end in (points[0], points[-1]):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=16, radius=radius, location=end)
        bpy.context.object.data.materials.append(mat)
        bpy.ops.object.shade_smooth()
    return obj


def capsule(x, y, z0, radius, straight, theme):
    """A lathe-turned capsule whose colour bands climb from deep teal to lime."""
    bands = ["#013c3c", "#026748", "#12874c", "#45bc52", "#71e122", "#c8f736"]
    mats = [material(f"capsule{i}", c, theme, 0.28, c, 0.03 + theme["glow"] * 0.6, 0.15, False)
            for i, c in enumerate(bands)]
    rings, segments = 120, 96
    total = straight + 2 * radius
    verts, faces, idx = [], [], []
    for r in range(rings + 1):
        h = total * r / rings
        if h < radius:
            rad = math.sqrt(max(0.0, radius ** 2 - (radius - h) ** 2))
        elif h > radius + straight:
            rad = math.sqrt(max(0.0, radius ** 2 - (h - radius - straight) ** 2))
        else:
            rad = radius
        groove = 0.965 if r % 8 == 0 and 0.12 < h / total < 0.9 else 1.0
        for s in range(segments):
            a = 2 * math.pi * s / segments
            verts.append((x + rad * groove * math.cos(a), y + rad * groove * math.sin(a), z0 + h))
    for r in range(rings):
        band = min(len(bands) - 1, int(r / rings * len(bands)))
        for s in range(segments):
            a = r * segments + s
            b = r * segments + (s + 1) % segments
            faces.append((a, b, b + segments, a + segments))
            idx.append(band)
    mesh_object("capsule", verts, faces, mats, idx, True)


def build_microphone(land, theme):
    # Proportions follow docs/icon.svg so the silhouette stays the Zerm one.
    mx, my = land.mic
    u = 0.0242
    ground = land.height(mx, my) + 0.25

    def at(px, py, depth=0.0):
        return (mx + (px - 512) * u, my + depth, ground + (824 - py) * u)

    capsule(mx, my, at(512, 650)[2], 100 * u, 180 * u, theme)
    for radius, thick, color, depth in [(200, 27, "#026748", 0.0), (200, 11, "#83f0b4", -0.5)]:
        mat = material(f"stand{thick}", color, theme, 0.3, color, 0.03 + theme["glow"] * 0.7, 0.15, False)
        arc = [at(512 - radius * math.cos(math.pi * i / 64), 540 + radius * math.sin(math.pi * i / 64), depth)
               for i in range(65)]
        tube(f"arc{thick}", arc, thick * u, mat)
    stem = material("stem", "#0c5f49", theme, 0.3, "#45bc52", theme["glow"] * 0.2, 0.15, False)
    tube("post", [at(512, 742), at(512, 806)], 24 * u, stem)
    tube("base", [at(392, 806), at(632, 806)], 20 * u, stem)
    return [at(512, 270), at(512, 824), at(312, 540), at(712, 540)]


# ---------- camera, light, output ----------

def setup_scene(layout, theme):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    try:
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        for device in prefs.devices:
            device.use = True
        scene.cycles.device = "GPU"
    except TypeError:
        pass
    scene.cycles.samples = 24 if PREVIEW else 72
    scene.cycles.use_denoising = True
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "Standard"
    width, height = layout["size"]
    scale = 0.4 if PREVIEW else 1
    scene.render.resolution_x, scene.render.resolution_y = int(width * scale), int(height * scale)
    scene.render.image_settings.file_format = "WEBP"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.quality = 82

    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = layout["lens"]
    cam_data.shift_y = layout["shift_y"]
    cam_data.sensor_fit = "HORIZONTAL" if width > height else "VERTICAL"
    cam_data.clip_end = 900
    cam = bpy.data.objects.new("cam", cam_data)
    cam.location = layout["eye"]
    cam.rotation_euler = (math.radians(86.5), 0, 0)
    scene.collection.objects.link(cam)
    scene.camera = cam

    color, energy, angles = theme["sun"]
    sun = bpy.data.lights.new("sun", "SUN")
    sun.color = rgb(color)[:3]
    sun.energy = energy
    sun.angle = math.radians(3)
    light = bpy.data.objects.new("sun", sun)
    light.rotation_euler = tuple(math.radians(a) for a in angles)
    scene.collection.objects.link(light)

    world = bpy.data.worlds.new("sky")
    world.use_nodes = True
    background = world.node_tree.nodes["Background"]
    background.inputs["Color"].default_value = rgb(theme["ambient"][0])
    background.inputs["Strength"].default_value = theme["ambient"][1]
    scene.world = world
    return scene, cam


def project(scene, cam, point):
    v = world_to_camera_view(scene, cam, Vector(point))
    return [round(v.x, 4), round(1 - v.y, 4)], v.z


def river_path(scene, cam, land):
    """Screen-space staff centreline, microphone to viewer, with its on-screen half width."""
    path = []
    for p in reversed(land.river[::3]):
        centre, depth = project(scene, cam, (p.x, p.y, -0.1))
        if depth < 8 or not (-0.05 < centre[0] < 1.05 and centre[1] < 1.02):
            continue
        edge, _ = project(scene, cam, (p.x + land.half_width(p.y), p.y, -0.1))
        unit, _ = project(scene, cam, (p.x, p.y, 0.9))
        path.append([*centre, round(abs(edge[0] - centre[0]), 4), round(centre[1] - unit[1], 4)])
    return path


def render(layout_name, theme_name):
    random.seed(1948)
    layout, theme = LAYOUTS[layout_name], THEMES[theme_name]
    scene, cam = setup_scene(layout, theme)
    land = Land(layout)
    spots = note_spots(land, layout)
    build_terrain(land, theme)
    build_ranges(theme)
    build_river(land, theme)
    build_meadow(land, theme, [(x, y, size) for x, y, size, _, _ in spots])
    build_trees(land, theme)
    anchors = build_microphone(land, theme)
    build_notes(land, layout, theme, spots)
    bpy.context.view_layer.update()

    scene.render.filepath = os.path.join(OUT, f"{layout_name}-{theme_name}.webp")
    bpy.ops.render.render(write_still=True)

    top, base, left, right = (project(scene, cam, a)[0] for a in anchors)
    return {
        "size": list(layout["size"]),
        "mic": {"x": top[0], "top": top[1], "bottom": base[1], "width": round(right[0] - left[0], 4)},
        "river": river_path(scene, cam, land),
    }


def main():
    scene_data = {}
    for layout_name in LAYOUTS:
        for theme_name in THEMES:
            if ONLY and ONLY != f"{layout_name}-{theme_name}":
                continue
            scene_data[layout_name] = render(layout_name, theme_name)
    if not ONLY:
        with open(os.path.join(OUT, "scene.json"), "w") as handle:
            json.dump(scene_data, handle, separators=(",", ":"))
    else:
        print("SCENE", json.dumps(scene_data))


main()
