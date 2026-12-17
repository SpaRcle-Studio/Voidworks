"""Renders inventory icons of the items of the Base mod from their prefabs: Voidworks/Textures/Items/<id>.png in the resources
of the mod (Resources/Mods/Base/Resources)

    python Tools/build_item_icons.py [--engine C:/Work/SREngine] [item ...]

Without item names all items of Voidworks/Items/Items.json of the mod are rendered. The meshes, materials and transforms are read
from the prefab of the item, so a new item only needs the "icon" field in Items.json. The camera is the same for all items, long
thin ones are turned along the diagonal; VIEWS and BADGES hold the exceptions. Requires numpy and Pillow."""

import argparse
import json
import math
import os
import struct

import numpy
from PIL import Image, ImageDraw, ImageFilter

PROJECT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
GAME_RESOURCES = os.path.join(PROJECT, "Resources")
RESOURCES = os.path.join(GAME_RESOURCES, "Mods", "Base", "Resources")
OUTPUT = os.path.join(RESOURCES, "Voidworks", "Textures", "Items")

SIZE = 128
SAMPLES = 4
MARGIN = 0.09
OUTLINE = (14, 16, 22)
# the default image type is sRGB: colors of the interface would get darker
META = "sra format\nuse tabs: true\nuse numeric depth: false\n-r:Root\n\t-v:imageType\n\t\t-s:UI\n"

# yaw and pitch of the item in degrees, roll on the screen; None - chosen by the shape
DEFAULT_VIEW = (35.0, 28.0, None)
VIEWS = {
    "campfire": (25.0, 32.0, 0.0),
    "bedroll": (40.0, 35.0, 0.0),
    "log": (50.0, 25.0, None),
    "sand": (35.0, 28.0, 0.0),
    "capsule": (30.0, 15.0, 0.0),
    "note_388": (0.0, 35.0, 0.0),
    "cloth": (30.0, 45.0, 0.0),
    "cord": (30.0, 50.0, 0.0),
    "pot_cooking": (35.0, 42.0, 0.0),
    "pot_porridge": (35.0, 42.0, 0.0),
    "pot_mushroom_soup": (35.0, 42.0, 0.0),
    "pot_stew": (35.0, 42.0, 0.0),
    "pot_compote": (35.0, 42.0, 0.0),
    "bowl": (35.0, 34.0, 0.0),
    "bowl_raw": (35.0, 34.0, 0.0),
    "bowl_porridge": (35.0, 42.0, 0.0),
    "bowl_mushroom_soup": (35.0, 42.0, 0.0),
    "bowl_stew": (35.0, 42.0, 0.0),
    "bowl_compote": (35.0, 42.0, 0.0),
    # the gills and the skirt of mushrooms are seen from the side
    "death_cap": (35.0, 8.0, 0.0),
    "field_mushroom": (35.0, 5.0, 0.0),
    "fly_agaric": (35.0, 14.0, 0.0),
    "bolete": (35.0, 10.0, 0.0),
    "chanterelle": (35.0, 20.0, 0.0),
}

# what is drawn over the corner of the icon to tell apart the items with the same prefab or to show what the item is for
BADGES = {
    "flask_water": ["drop"],
    "flask_boiled": ["drop", "steam"],
    "pot_water": ["drop"],
    "pot_boiled": ["drop", "steam"],
    "pot_porridge": ["steam"],
    "pot_mushroom_soup": ["steam"],
    "pot_stew": ["steam"],
    "pot_compote": ["steam"],
    "bowl_porridge": ["steam"],
    "bowl_mushroom_soup": ["steam"],
    "bowl_stew": ["steam"],
    "bowl_compote": ["steam"],
    "jug_water": ["drop"],
    "jug_boiled": ["drop", "steam"],
    "vase_water": ["drop"],
    "vase_boiled": ["drop", "steam"],
    "campfire": ["fire"],
    "torch": ["torch_fire"],
    "digging_stick": ["soil"],
}

# an item longer than this many of its widths is drawn thicker, otherwise a stick is a line on a small icon
MAX_LENGTH = 9.0


class Resources:
    def __init__(self, engine):
        self.roots = [RESOURCES, GAME_RESOURCES, os.path.join(engine, "Resources")]
        self.meshes, self.materials, self.textures = {}, {}, {}

    def Find(self, path):
        for root in self.roots:
            full = os.path.join(root, path)
            if os.path.isfile(full):
                return full
        raise FileNotFoundError(path)

    def Mesh(self, path):
        if path not in self.meshes:
            full = self.Find(path)
            self.meshes[path] = LoadGlb(full) if full.endswith(".glb") else LoadObj(full)
        return self.meshes[path]

    def Material(self, path):
        if path not in self.materials:
            data = Unwrap(Unwrap(LoadSra(self.Find(path))["asset"])["data"])["defaultShader"]
            color, emission, texture = (1.0, 1.0, 1.0), (0.0, 0.0, 0.0), None
            intensity, saturation = 0.0, 1.0
            for uniform in data.get("uniforms", []):
                if uniform["id"] == "color":
                    color = tuple(uniform["value"].get(axis, 0.0) for axis in "xyz")
                elif uniform["id"] == "emissionColor":
                    emission = tuple(uniform["value"].get(axis, 0.0) for axis in "xyz")
                elif uniform["id"] == "emissionIntensity":
                    intensity = uniform["value"]
                elif uniform["id"] == "tint":
                    # Structure.srsl multiplies linear colors, the icon is drawn in sRGB
                    color = tuple(uniform["value"].get(axis, 0.0) ** (1.0 / 2.2) for axis in "xyz")
                elif uniform["id"] == "saturation":
                    saturation = uniform["value"]
            for sampler in data.get("samplers", []):
                if sampler["id"] == "diffuse" and sampler.get("value"):
                    texture = self.Texture(sampler["value"])
            if texture is not None and saturation < 1.0:
                luminance = (texture @ numpy.array((0.299, 0.587, 0.114)))[..., None]
                texture = luminance + (texture - luminance) * saturation
            self.materials[path] = (numpy.array(color), numpy.array(emission) * intensity, texture)
        return self.materials[path]

    def Texture(self, path):
        if path not in self.textures:
            try:
                image = Image.open(self.Find(path)).convert("RGB")
            except FileNotFoundError:
                print(f"  texture not found: {path}")
                return None
            image.thumbnail((512, 512))
            self.textures[path] = numpy.asarray(image, dtype=numpy.float64) / 255.0
        return self.textures[path]


# ------------------------------------------------ files ------------------------------------------------

def LoadSra(path):
    """A text file of the engine as dictionaries and lists"""
    with open(path, encoding="utf-8-sig") as file:
        lines = [line for line in file.read().split("\n") if line.strip()]
    lines = [(len(line) - len(line.lstrip("\t")), line.strip("\t")) for line in lines if line.lstrip("\t").startswith("-")]

    def Value(text):
        kind, value = text[1], text[3:]
        if kind == "i":
            return int(value)
        if kind in "fd":
            return float(value)
        return value == "1" or value == "true" if kind == "b" else value

    def Read(index, depth):
        """The node at index: (value, the next index)"""
        kind = lines[index][1][1]
        index += 1
        if kind == "v":
            if index < len(lines) and lines[index][0] == depth + 1:
                return Value(lines[index][1]), index + 1
            return None, index

        result = [] if kind == "a" else {}
        while index < len(lines) and lines[index][0] == depth + 1:
            key = lines[index][1][3:]
            value, index = Read(index, depth + 1)
            if kind == "a":
                result.append(value["d"] if isinstance(value, dict) and "d" in value else value)
            else:
                result[key] = value
        return result, index

    return Read(0, lines[0][0])[0]


def Unwrap(node):
    return node["ptr"] if isinstance(node, dict) and "ptr" in node else node


def LoadObj(path):
    """Triangles: positions (n, 3, 3), normals (n, 3, 3), texture coordinates (n, 3, 2)"""
    positions, normals, coordinates, corners = [], [], [], []
    with open(path, encoding="utf-8", errors="replace") as file:
        for line in file:
            words = line.split()
            if not words:
                continue
            if words[0] == "v":
                positions.append([float(x) for x in words[1:4]])
            elif words[0] == "vn":
                normals.append([float(x) for x in words[1:4]])
            elif words[0] == "vt":
                coordinates.append([float(words[1]), 1.0 - float(words[2])])
            elif words[0] == "f":
                face = [[int(x) if x else 0 for x in (word + "//").split("/")[:3]] for word in words[1:]]
                corners += [corner for i in range(1, len(face) - 1) for corner in (face[0], face[i], face[i + 1])]

    def Pick(values, column, width):
        if not values:
            return None
        return numpy.array([values[c[column] - 1 if c[column] > 0 else c[column]] for c in corners], dtype=numpy.float64).reshape(-1, 3, width)

    return Complete(Pick(positions, 0, 3), Pick(normals, 2, 3), Pick(coordinates, 1, 2))


def LoadGlb(path):
    with open(path, "rb") as file:
        data = file.read()
    length = struct.unpack_from("<I", data, 12)[0]
    document, binary = json.loads(data[20:20 + length]), data[20 + length + 8:]

    def Accessor(index):
        accessor = document["accessors"][index]
        view = document["bufferViews"][accessor["bufferView"]]
        kind = {5121: numpy.uint8, 5123: numpy.uint16, 5125: numpy.uint32, 5126: numpy.float32}[accessor["componentType"]]
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[accessor["type"]]
        offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        stride = view.get("byteStride", 0) or width * numpy.dtype(kind).itemsize
        rows = [numpy.frombuffer(binary, kind, width, offset + i * stride) for i in range(accessor["count"])]
        return numpy.array(rows)

    parts = []
    for mesh in document["meshes"]:
        for primitive in mesh["primitives"]:
            attributes = primitive["attributes"]
            indices = Accessor(primitive["indices"]).reshape(-1)
            values = []
            for name, width in (("POSITION", 3), ("NORMAL", 3), ("TEXCOORD_0", 2)):
                values.append(Accessor(attributes[name])[indices].astype(numpy.float64).reshape(-1, 3, width) if name in attributes else None)
            parts.append(Complete(*values))
    return tuple(numpy.concatenate(values) for values in zip(*parts))


def Complete(positions, normals, coordinates):
    if normals is None:
        faces = numpy.cross(positions[:, 1] - positions[:, 0], positions[:, 2] - positions[:, 0])
        normals = numpy.repeat(faces[:, None, :], 3, axis=1)
    if coordinates is None:
        coordinates = positions[:, :, :2]
    return positions, normals, coordinates


# ------------------------------------------------ prefabs ------------------------------------------------

def Rotation(x, y, z, w):
    return numpy.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])


def CollectMeshes(node, parent, isRoot=True):
    """(mesh path, material path, matrix 4x4) of the enabled objects of the tree"""
    if node.get("isEnabled") is False:
        return []

    matrix = parent
    transform = Unwrap(node.get("transform", {}))
    if not isRoot and transform:
        local = numpy.eye(4)
        rotation = transform.get("quaternion")
        if rotation:
            local[:3, :3] = Rotation(*(rotation.get(axis, 0.0) for axis in "xyzw"))
        scale = transform.get("scale")
        if scale is not None:
            local[:3, :3] = local[:3, :3] @ numpy.diag([scale.get(axis, 0.0) for axis in "xyz"])
        local[:3, 3] = [transform.get("translation", {}).get(axis, 0.0) for axis in "xyz"]
        matrix = parent @ local

    result = []
    for component in node.get("components", []):
        data = Unwrap(component)
        if component.get("type") == "Mesh3D" and data.get("meshPath"):
            material = Unwrap(data.get("material", {})).get("source", {}).get("path")
            result.append((data["meshPath"], material, matrix))
    for child in node.get("children", []):
        result += CollectMeshes(Unwrap(child), matrix, False)
    return result


# ------------------------------------------------ rendering ------------------------------------------------

def Turn(axis, degrees):
    half = math.radians(degrees) / 2.0
    return Rotation(*(math.sin(half) if axis == name else 0.0 for name in "xyz"), math.cos(half))


def GetLongAxis(points):
    """Direction of a long item on the screen in degrees and its length in widths; None for a compact item"""
    flat = points[:, :2] - points[:, :2].mean(axis=0)
    _, vectors = numpy.linalg.eigh(flat.T @ flat)
    extents = numpy.ptp(flat @ vectors, axis=0)
    if extents[1] < extents[0] * 1.9:
        return None
    direction = vectors[:, 1] if vectors[1, 1] >= 0.0 else -vectors[:, 1]
    return math.degrees(math.atan2(direction[1], direction[0])), extents[1] / max(extents[0], 1e-9)


def GetSpin(points, roll):
    """Turn on the screen: a long item lies along the diagonal of the icon"""
    axis = GetLongAxis(points) if roll is None else None
    if axis is None:
        return Turn("z", roll or 0.0)
    angle, length = axis
    return Turn("z", 45.0) @ numpy.diag([1.0, max(length / MAX_LENGTH, 1.0), 1.0]) @ Turn("z", -angle)


def Render(resources, parts, view):
    yaw, pitch, roll = view
    rotation = Turn("x", pitch) @ Turn("y", yaw)
    triangles = []
    for mesh, material, matrix in parts:
        positions, normals, coordinates = resources.Mesh(mesh)
        basis = rotation @ matrix[:3, :3]
        world = positions @ basis.T + rotation @ matrix[:3, 3]
        turned = normals @ numpy.linalg.inv(basis)
        triangles.append([world, turned, coordinates, resources.Material(material)])

    points = numpy.concatenate([part[0].reshape(-1, 3) for part in triangles])
    spin = GetSpin(points, roll)
    for part in triangles:
        part[0], part[1] = part[0] @ spin.T, part[1] @ numpy.linalg.inv(spin)
    points = points @ spin.T

    resolution = SIZE * SAMPLES
    low, high = points.min(axis=0), points.max(axis=0)
    scale = resolution * (1.0 - 2.0 * MARGIN) / max(high[0] - low[0], high[1] - low[1])
    center = (low + high) / 2.0

    color = numpy.zeros((resolution, resolution, 3))
    depth = numpy.full((resolution, resolution), -numpy.inf)
    key = numpy.array([-0.45, 0.75, 0.6])
    key /= numpy.linalg.norm(key)

    for world, normals, coordinates, (tint, emission, texture) in triangles:
        screen = numpy.empty_like(world)
        screen[..., 0] = (world[..., 0] - center[0]) * scale + resolution / 2.0
        screen[..., 1] = resolution / 2.0 - (world[..., 1] - center[1]) * scale
        screen[..., 2] = world[..., 2]
        for i in range(len(screen)):
            DrawTriangle(color, depth, screen[i], normals[i], coordinates[i], tint, emission, texture, key)

    alpha = numpy.isfinite(depth).astype(numpy.float64)
    pixels = numpy.dstack([numpy.clip(color, 0.0, 1.0) * alpha[..., None], alpha])
    pixels = pixels.reshape(SIZE, SAMPLES, SIZE, SAMPLES, 4).mean(axis=(1, 3))
    pixels[..., :3] /= numpy.maximum(pixels[..., 3:], 1e-6)
    return Image.fromarray((numpy.clip(pixels, 0.0, 1.0) * 255.0 + 0.5).astype(numpy.uint8), "RGBA")


def DrawTriangle(color, depth, corners, normals, coordinates, tint, emission, texture, key):
    (ax, ay, _), (bx, by, _), (cx, cy, _) = corners
    area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
    if abs(area) < 1e-9:
        return

    size = depth.shape[0]
    left, right = max(int(min(ax, bx, cx)), 0), min(int(max(ax, bx, cx)) + 2, size)
    top, bottom = max(int(min(ay, by, cy)), 0), min(int(max(ay, by, cy)) + 2, size)
    if left >= right or top >= bottom:
        return

    x, y = numpy.meshgrid(numpy.arange(left, right) + 0.5, numpy.arange(top, bottom) + 0.5)
    v = ((x - ax) * (cy - ay) - (y - ay) * (cx - ax)) / area
    w = ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) / area
    weights = numpy.stack([1.0 - v - w, v, w], axis=-1)
    inside = (weights >= -1e-6).all(axis=-1)
    z = weights @ corners[:, 2]
    inside &= z > depth[top:bottom, left:right]
    if not inside.any():
        return

    weights = weights[inside]
    normal = weights @ normals
    normal /= numpy.maximum(numpy.linalg.norm(normal, axis=-1, keepdims=True), 1e-9)
    normal[normal[:, 2] < 0.0] *= -1.0

    albedo = numpy.broadcast_to(tint, (len(weights), 3))
    if texture is not None:
        uv = (weights @ coordinates) % 1.0
        height, width = texture.shape[:2]
        albedo = albedo * texture[(uv[:, 1] * (height - 1)).astype(int), (uv[:, 0] * (width - 1)).astype(int)]

    light = 0.62 + 0.95 * numpy.clip(normal @ key, 0.0, None) + 0.18 * (1.0 - normal[:, 2]) ** 2
    depth[top:bottom, left:right][inside] = z[inside]
    color[top:bottom, left:right][inside] = albedo * light[:, None] + emission


def Grade(image):
    """Dark materials stay readable on a dark slot"""
    pixels = numpy.asarray(image, dtype=numpy.float64) / 255.0
    solid = pixels[..., 3] > 0.5
    luminance = pixels[..., :3] @ numpy.array([0.299, 0.587, 0.114])
    bright = numpy.percentile(luminance[solid], 90)
    gain = min(max(0.72 / max(bright, 1e-3), 0.9), 2.2)
    rgb = (pixels[..., :3] * gain) ** 0.88 * 0.94 + 0.05
    gray = (rgb @ numpy.array([0.299, 0.587, 0.114]))[..., None]
    rgb = gray + (rgb - gray) * 1.04
    result = numpy.dstack([numpy.clip(rgb, 0.0, 1.0), pixels[..., 3]])
    return Image.fromarray((result * 255.0 + 0.5).astype(numpy.uint8), "RGBA")


def AddOutline(image):
    grown = image.getchannel("A").filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(0.8))
    result = Image.new("RGBA", image.size, OUTLINE + (0,))
    result.putalpha(grown.point(lambda value: int(value * 0.85)))
    result.alpha_composite(image)
    return result


# ------------------------------------------------ badges ------------------------------------------------

def Curve(points, steps=24):
    """A closed smooth line through the points"""
    result = []
    for i in range(len(points)):
        a, b, c, d = (points[(i + k) % len(points)] for k in (-1, 0, 1, 2))
        for step in range(steps):
            t = step / steps
            result.append(tuple(0.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t
                                       + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3) for k in (0, 1)))
    return result


def DrawShape(draw, points, center, size, color):
    draw.polygon([((center[0] + x * size) * SAMPLES, (center[1] + y * size) * SAMPLES) for x, y in points], fill=color)


FLAME = Curve([(0.0, 1.0), (-0.55, 0.72), (-0.62, 0.15), (-0.3, -0.2), (-0.22, -0.55), (0.02, -1.0), (0.2, -0.5), (0.5, -0.1), (0.62, 0.35), (0.45, 0.8)])
SOIL = Curve([(-1.0, 0.45), (-0.7, -0.05), (-0.25, -0.2), (0.1, -0.45), (0.55, -0.1), (1.0, 0.45), (0.4, 0.6), (-0.4, 0.6)])
DROP = Curve([(0.0, -1.0), (0.3, -0.35), (0.6, 0.2), (0.5, 0.75), (0.0, 1.0), (-0.5, 0.75), (-0.6, 0.2), (-0.3, -0.35)])


def DrawBadge(image, name):
    layer = Image.new("RGBA", (SIZE * SAMPLES, SIZE * SAMPLES))
    draw = ImageDraw.Draw(layer)
    if name in ("fire", "torch_fire"):
        center, size = ((64, 50), 34) if name == "fire" else ((98, 26), 23)
        DrawShape(draw, FLAME, center, size, (226, 84, 24, 255))
        DrawShape(draw, FLAME, (center[0], center[1] + size * 0.24), size * 0.7, (250, 152, 36, 255))
        DrawShape(draw, FLAME, (center[0], center[1] + size * 0.46), size * 0.42, (255, 226, 120, 255))
    elif name == "drop":
        DrawShape(draw, DROP, (98, 94), 24, (34, 112, 196, 255))
        DrawShape(draw, DROP, (98, 96), 18, (74, 166, 240, 255))
        draw.ellipse([88 * SAMPLES, 98 * SAMPLES, 95 * SAMPLES, 107 * SAMPLES], fill=(206, 236, 255, 255))
    elif name == "soil":
        DrawShape(draw, SOIL, (34, 104), 30, (94, 62, 40, 255))
        DrawShape(draw, SOIL, (36, 107), 22, (128, 88, 58, 255))
    elif name == "steam":
        for x in (86, 98, 110):
            line = [((x + 3.5 * math.sin(i / 20 * 6.3)) * SAMPLES, (38 + i * 1.2) * SAMPLES) for i in range(21)]
            draw.line(line, fill=(236, 242, 248, 255), width=4 * SAMPLES, joint="curve")
    image.alpha_composite(AddOutline(layer.resize((SIZE, SIZE), Image.LANCZOS)))


def Main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("items", nargs="*")
    parser.add_argument("--engine", default=os.environ.get("SRENGINE_DIRECTORY", "C:/Work/SREngine"))
    arguments = parser.parse_args()

    with open(os.path.join(RESOURCES, "Voidworks", "Items", "Items.json"), encoding="utf-8") as file:
        items = json.load(file)["items"]
    unknown = set(arguments.items) - {item["id"] for item in items}
    if unknown:
        parser.error(f"unknown items: {', '.join(sorted(unknown))}")

    os.makedirs(OUTPUT, exist_ok=True)
    resources = Resources(arguments.engine)
    for item in items:
        name = item["id"]
        if arguments.items and name not in arguments.items:
            continue
        if not item.get("prefab"):
            print(f"{name}: no prefab")
            continue

        root = LoadSra(resources.Find(item["prefab"]))["data"]
        image = AddOutline(Grade(Render(resources, CollectMeshes(root, numpy.eye(4)), VIEWS.get(name, DEFAULT_VIEW))))
        for badge in BADGES.get(name, []):
            DrawBadge(image, badge)
        image.save(os.path.join(OUTPUT, name + ".png"), optimize=True)
        with open(os.path.join(OUTPUT, name + ".png.meta"), "w", encoding="utf-8", newline="\n") as file:
            file.write(META)
        print(name + ("" if item.get("icon") else ': no "icon" in Items.json'))


if __name__ == "__main__":
    Main()
