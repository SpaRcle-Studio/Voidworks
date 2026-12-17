"""Generates the look of the knapped stone of the Base mod: Textures/Knapping/*.png, Materials/Knapping/*.mat, the models and
prefabs of the knapped things (Models/Items, Prefabs/Items)

    python Tools/build_knapping_assets.py

A texture is two square strips side by side: the cortex of a nodule and the fresh fracture (ConvexMesh: surfacesCount).
Icons are rendered by build_item_icons.py from the prefabs."""

import itertools
import math
import os

import numpy as np
from PIL import Image

import build_site_models as sites
import build_structure_models as building

RESOURCES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Mods", "Base", "Resources", "Voidworks")
SIZE = 512


def Noise(seed, low, high, slope):
    """Periodic noise of the waves low..high per side, 0..1"""
    rng = np.random.default_rng(seed)
    axis = np.fft.fftfreq(SIZE, 1.0 / SIZE)
    radius = np.hypot(*np.meshgrid(axis, axis))
    amplitude = np.where((radius >= low) & (radius <= high), np.maximum(radius, 1.0) ** -slope, 0.0)
    signal = np.real(np.fft.ifft2(amplitude * np.exp(2j * np.pi * rng.random((SIZE, SIZE)))))
    return (signal - signal.min()) / (signal.max() - signal.min())


def Mix(a, b, share):
    return np.asarray(a)[None, None, :] * (1.0 - share[..., None]) + np.asarray(b)[None, None, :] * share[..., None]


def Cortex():
    """(color, roughness)"""
    chalk = Mix((150, 136, 112), (206, 197, 176), Noise(1, 2, 60, 1.3))
    stains = np.clip((Noise(2, 2, 14, 1.2) - 0.56) * 5.0, 0.0, 1.0)
    color = chalk * (1.0 - 0.45 * stains[..., None]) + np.array((112, 82, 52)) * 0.45 * stains[..., None]
    pits = np.clip((Noise(3, 30, 120, 0.4) - 0.68) * 7.0, 0.0, 1.0)
    return color * (1.0 - 0.45 * pits[..., None]), 0.82 + 0.16 * Noise(4, 4, 80, 0.8)


def Fresh():
    """(color, roughness)"""
    color = Mix((58, 51, 46), (112, 101, 91), Noise(5, 1, 18, 1.4))
    clouds = np.clip((Noise(6, 2, 22, 1.3) - 0.6) * 4.0, 0.0, 1.0)
    color = color * (1.0 - 0.5 * clouds[..., None]) + np.array((156, 146, 130)) * 0.5 * clouds[..., None]
    specks = np.clip((Noise(7, 50, 200, 0.2) - 0.74) * 8.0, 0.0, 1.0)
    return color + 40.0 * specks[..., None], 0.26 + 0.14 * Noise(8, 2, 40, 1.0)


def Granite():
    color = Mix((96, 96, 98), (138, 135, 130), Noise(9, 3, 60, 1.0))
    for seed, grain in ((10, (58, 56, 58)), (11, (176, 170, 160))):
        share = 0.7 * np.clip((Noise(seed, 25, 90, 0.4) - 0.6) * 8.0, 0.0, 1.0)[..., None]
        color = color * (1.0 - share) + np.array(grain) * share
    return color


def SaveTextures():
    folder = os.path.join(RESOURCES, "Textures", "Knapping")
    os.makedirs(folder, exist_ok=True)
    Image.fromarray(np.clip(Granite(), 0, 255).astype(np.uint8)).save(os.path.join(folder, "granite.png"))
    surfaces = [Cortex(), Fresh()]
    color = np.concatenate([surface[0] for surface in surfaces], axis=1)
    Image.fromarray(np.clip(color, 0, 255).astype(np.uint8)).save(os.path.join(folder, "flint.png"))
    roughness = np.concatenate([surface[1] for surface in surfaces], axis=1)
    orm = np.stack([np.ones_like(roughness), roughness, np.zeros_like(roughness)], axis=2) * 255.0
    Image.fromarray(np.clip(orm, 0, 255).astype(np.uint8)).save(os.path.join(folder, "flint_orm.png"))


def Value(kind, value):
    if kind == "Float":
        return ["-v:value", f"\t-f:{value:g}"]
    lines = ["-o:value"]
    for axis, part in zip("xyzw", value):
        lines += [f"\t-v:{axis}", f"\t\t-f:{part:g}"]
    return lines


def Material(name, uniforms, samplers=(), group="Knapping"):
    lines = ["sra format", "use tabs: true", "use numeric depth: false", "-r:Root"]

    def Add(depth, *texts):
        lines.extend("\t" * depth + text for text in texts)

    Add(1, "-o:asset", "\t-v:type", "\t\t-s:FileMaterialResource", "\t-o:ptr", "\t\t-o:data")
    Add(4, "-v:type", "\t-s:MaterialData", "-o:ptr", "\t-o:defaultShader")
    Add(6, "-v:shaderPath", "\t-s:Engine/Shaders/standard.srsl", "-a:uniforms")
    for uniform, kind, value in uniforms:
        Add(7, "-k:i", "\t-o:d")
        Add(9, "-v:id", f"\t-s:{uniform}", "-v:type", f"\t-s:{kind}", *Value(kind, value))
    if samplers:
        Add(6, "-a:samplers")
    for sampler, path in samplers:
        Add(7, "-k:i", "\t-o:d")
        Add(9, "-v:id", f"\t-s:{sampler}", "-v:type", "\t-s:Sampler2D", "-v:value", f"\t-s:{path}")

    folder = os.path.join(RESOURCES, "Materials", group)
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, name + ".mat"), "w", newline="\n") as file:
        file.write("\n".join(lines) + "\n")


# (direction of the face, its distance from the center in cm, surface: 0 - cortex, 1 - fresh), +Y - along the tool, Z - through it
BLADE = [((0.35, 0.05, 1.0), 0.5, 1), ((-0.45, -0.05, 1.0), 0.55, 1), ((0.05, 0.0, -1.0), 0.45, 1), ((0.0, 0.12, 1.0), 0.52, 1),
         ((1.0, 0.0, 0.1), 1.6, 1), ((-1.0, 0.1, 0.0), 1.6, 1), ((0.8, 0.7, 0.0), 3.1, 1), ((-0.5, 1.0, 0.0), 3.7, 1), ((0.3, 1.0, 0.2), 4.1, 1),
         ((0.1, -1.0, 0.1), 4.0, 0), ((0.7, -0.7, 0.1), 3.3, 1)]
AXE_HEAD = [((0.1, -0.1, 1.0), 1.7, 0), ((-0.1, 0.05, -1.0), 1.7, 1), ((0.0, 0.55, 1.0), 2.2, 1), ((0.15, 0.5, -1.0), 2.1, 1), ((-0.35, 0.6, 1.0), 2.5, 1),
            ((1.0, 0.15, 0.1), 3.4, 1), ((-1.0, 0.2, 0.1), 3.5, 1), ((0.85, 0.2, 0.6), 3.3, 1), ((-0.8, -0.1, -0.7), 3.2, 1), ((-0.8, 0.1, 0.7), 3.3, 0),
            ((0.1, 1.0, 0.0), 4.6, 1), ((0.75, 0.8, 0.1), 4.8, 1), ((-0.7, 0.8, 0.0), 4.7, 1), ((0.0, -1.0, 0.1), 4.6, 0), ((0.8, -0.8, 0.0), 4.9, 1), ((-0.8, -0.7, 0.2), 4.7, 0)]


def Convex(planes):
    """The solid inside all the planes, its faces are lit as concave: see ConvexMesh of the engine"""
    normals = np.array([np.array(plane[0]) / np.linalg.norm(plane[0]) for plane in planes])
    distances = np.array([plane[1] * 0.01 for plane in planes])
    corners = []
    for triple in itertools.combinations(range(len(planes)), 3):
        matrix = normals[list(triple)]
        if abs(np.linalg.det(matrix)) < 1e-4:
            continue
        point = np.linalg.solve(matrix, distances[list(triple)])
        if (normals @ point <= distances + 1e-7).all() and not any(np.linalg.norm(point - other) < 1e-6 for other in corners):
            corners.append(point)

    mesh = building.Mesh()
    for normal, distance, (_, _, surface) in zip(normals, distances, planes):
        points = [point for point in corners if abs(normal @ point - distance) < 1e-6]
        if len(points) < 3:
            continue
        helper = np.array((0.0, 1.0, 0.0)) if abs(normal[1]) < 0.9 else np.array((1.0, 0.0, 0.0))
        side = np.cross(helper, normal)
        side /= np.linalg.norm(side)
        other, center = np.cross(normal, side), np.mean(points, axis=0)
        points.sort(key=lambda point: math.atan2((point - center) @ other, (point - center) @ side))

        def Corner(point):
            inward = center - point
            bent = normal + inward / max(np.linalg.norm(inward), 1e-9) * (0.5 if np.linalg.norm(inward) > 1e-9 else 0.0)
            u = min(max(0.5 + point @ side * 7.0, 0.03), 0.97)
            return tuple(point), ((surface + u) / 2.0, 0.5 + point @ other * 7.0), tuple(bent / np.linalg.norm(bent))

        for i in range(len(points)):
            triangle = [Corner(point) for point in (center, points[i], points[(i + 1) % len(points)])]
            mesh.Quad(*[[corner[part] for corner in triangle] for part in range(3)])
    return mesh


def Lie(mesh, height):
    """Z, the thickness, becomes up: the thing lies on the ground"""
    mesh.positions = [(x, z + height, -y) for x, y, z in mesh.positions]
    mesh.normals = [(x, z, -y) for x, y, z in mesh.normals]
    return mesh


def AddForm(name, entity, position, rotation):
    """The child Form of a prefab: how the form of a knapped thing stands in it (KnapForms.as)"""
    path = os.path.join(RESOURCES, "Prefabs", "Items", name + ".prefab")
    with open(path, encoding="utf8") as file:
        lines = file.read().split("\n")
    assert "\t\t\t\t\t\t\t-s:Form" not in lines, f"{name} already has a form"

    child = []

    def Add(depth, *texts):
        child.extend("\t" * (depth + i) + text for i, text in enumerate(texts))

    Add(3, "-k:i", "-o:d")
    Add(5, "-v:type", "-s:GameObject")
    Add(5, "-o:ptr")
    Add(6, "-v:entityId", f"-i:{entity}")
    Add(6, "-v:name", "-s:Form")
    Add(6, "-o:transform")
    Add(7, "-v:type", "-s:Transform3D")
    Add(7, "-o:ptr")
    for key, axes, values in (("translation", "xyz", position), ("quaternion", "xyzw", rotation)):
        Add(8, f"-o:{key}")
        for axis, value in zip(axes, values):
            Add(9, f"-v:{axis}", f"-f:{value:g}")

    end = max(i for i, line in enumerate(lines) if line == "\t\t-o:transform")
    with open(path, "w", encoding="utf8", newline="\n") as file:
        file.write("\n".join(lines[:end] + child + lines[end:]))


def SaveModels():
    building.OUTPUT = os.path.join(RESOURCES, "Models", "Items")
    Lie(Convex(BLADE), 0.005).Save("flint_blade")
    Lie(Convex(AXE_HEAD), 0.017).Save("flint_axe_head")

    sites.PREFABS = os.path.join(RESOURCES, "Prefabs", "Items")
    sites.MODEL_FOLDER = "Items"
    sites.Prefab("FlintBlade", 7340032000000760020, [("Blade", "flint_blade", "Knapping/Flint")])
    sites.Prefab("FlintAxeHead", 7340032000000760040, [("Head", "flint_axe_head", "Knapping/Flint")])
    lying = (-0.70710678, 0.0, 0.0, 0.70710678)
    AddForm("FlintBlade", 7340032000000760030, (0.0, 0.005, 0.0), lying)
    AddForm("FlintAxeHead", 7340032000000760050, (0.0, 0.017, 0.0), lying)


def Build():
    SaveModels()
    SaveTextures()
    Material("Flint", [("specular", "Float", 0.6)],
             [("diffuse", "Voidworks/Textures/Knapping/flint.png"), ("ORM", "Voidworks/Textures/Knapping/flint_orm.png")])
    Material("Hammer", [("specular", "Float", 0.3)], [("diffuse", "Voidworks/Textures/Knapping/granite.png")])
    for name, color in (("EdgeGood", (1.0, 0.5, 0.06)), ("EdgeBad", (1.0, 0.04, 0.02)), ("EdgeTarget", (0.12, 1.0, 0.1)), ("EdgeBest", (0.1, 0.65, 1.0))):
        Material(name, [("color", "Vec4", (0.0, 0.0, 0.0, 1.0)), ("specular", "Float", 0.0), ("emissionColor", "Vec3", color), ("emissionIntensity", "Float", 0.35)])


if __name__ == "__main__":
    Build()
