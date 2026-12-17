"""Generates what is left of the previous iterations: Models/Sites/*.obj and Prefabs/Sites/*.prefab of the Base mod
(Resources/Mods/Base/Resources/Voidworks)

    python Tools/build_site_models.py

Meshes are built with the same tools as building parts (build_structure_models.py). The origin is a point of the ground, +Y up,
meters. The prefabs are placed as items of the world, see "objects" in Sites/Sites.json of the mod."""

import math
import os
import random

import build_structure_models as building
from build_structure_models import Merge, Mesh, Rods

RESOURCES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Mods", "Base", "Resources")
MODELS = os.path.join(RESOURCES, "Voidworks", "Models", "Sites")
PREFABS = os.path.join(RESOURCES, "Voidworks", "Prefabs", "Sites")
MATERIALS = "Voidworks/Materials/"
MODEL_FOLDER = "Sites"

# the stone with the note stands out of the grass
NOTE_SCALE = 1.35

# strokes of scratched digits in a cell 0..1 x 0..1
DIGITS = {
    "0": [((0, 0), (1, 0)), ((1, 0), (1, 1)), ((1, 1), (0, 1)), ((0, 1), (0, 0))],
    "1": [((0.2, 0.75), (0.6, 1)), ((0.6, 1), (0.6, 0))],
    "2": [((0, 1), (1, 1)), ((1, 1), (1, 0.55)), ((1, 0.55), (0, 0)), ((0, 0), (1, 0))],
    "3": [((0, 1), (1, 0.95)), ((1, 0.95), (0.35, 0.55)), ((0.35, 0.55), (1, 0.4)), ((1, 0.4), (0.8, 0)), ((0.8, 0), (0, 0.05))],
    "4": [((0.7, 0), (0.7, 1)), ((0.7, 1), (0, 0.35)), ((0, 0.35), (1, 0.35))],
    "5": [((1, 1), (0.1, 1)), ((0.1, 1), (0, 0.55)), ((0, 0.55), (1, 0.45)), ((1, 0.45), (0.8, 0)), ((0.8, 0), (0, 0))],
    "6": [((0.9, 1), (0, 0.5)), ((0, 0.5), (0, 0)), ((0, 0), (1, 0)), ((1, 0), (1, 0.5)), ((1, 0.5), (0, 0.45))],
    "7": [((0, 1), (1, 1)), ((1, 1), (0.3, 0))],
    "8": [((0.1, 1), (0.9, 1)), ((0.9, 1), (0.05, 0.05)), ((0.05, 0.05), (1, 0)), ((1, 0), (0.1, 1))],
    "9": [((1, 0.5), (0, 0.55)), ((0, 0.55), (0, 1)), ((0, 1), (1, 1)), ((1, 1), (0.8, 0))],
}


def Ball(mesh, center, radius, squash=(1.0, 1.0, 1.0), rings=6, sides=9):
    def Point(i, j):
        a, b = math.pi * i / rings, 2.0 * math.pi * j / sides
        normal = (math.sin(a) * math.cos(b), math.cos(a), math.sin(a) * math.sin(b))
        return tuple(center[k] + normal[k] * radius * squash[k] for k in range(3)), normal

    for i in range(rings):
        for j in range(sides):
            corners = [Point(i, j), Point(i, j + 1), Point(i + 1, j + 1), Point(i + 1, j)]
            mesh.Quad([point for point, _ in corners], [(j / sides, i / rings)] * 4, [normal for _, normal in corners])


def Bone(mesh, start, end, radius):
    mesh.Rod(start, end, radius, sides=6)
    for point in (start, end):
        Ball(mesh, point, radius * 1.7, rings=4, sides=6)


def Skeleton():
    """Lies on the back along Z, the head towards +Z, one arm over the chest; the ground has taken the lower half"""
    mesh = Mesh()
    Ball(mesh, (0.05, 0.07, 0.74), 0.095, (0.82, 0.95, 1.1), rings=7, sides=10)
    Ball(mesh, (0.06, 0.03, 0.645), 0.05, (1.0, 0.6, 0.8))
    for i in range(13):
        Ball(mesh, (0.012 * math.sin(i * 0.7), 0.02, 0.6 - i * 0.052), 0.024, rings=4, sides=6)
    for i in range(7):
        z = 0.5 - i * 0.048
        width = 0.15 - 0.012 * abs(i - 3)
        for side in (-1, 1):
            if (i, side) in ((5, 1), (2, -1)):
                continue
            points = [(side * width * math.sin(t), 0.02 + 0.1 * (1.0 - math.cos(t)) * 0.55, z - 0.02 * t) for t in (0.1, 0.8, 1.5, 2.2, 2.7)]
            for a, b in zip(points, points[1:]):
                mesh.Rod(a, b, 0.0085, sides=5)
    for side in (-1, 1):
        Ball(mesh, (side * 0.075, 0.025, -0.07), 0.075, (0.9, 0.45, 0.7))
        Bone(mesh, (side * 0.17, 0.035, 0.53), (side * 0.03, 0.05, 0.55), 0.01)
    Bone(mesh, (-0.19, 0.03, 0.52), (-0.29, 0.02, 0.24), 0.016)
    Bone(mesh, (-0.29, 0.02, 0.23), (-0.35, 0.015, 0.0), 0.012)
    Bone(mesh, (0.19, 0.03, 0.52), (0.27, 0.03, 0.26), 0.016)
    Bone(mesh, (0.26, 0.04, 0.25), (0.07, 0.11, 0.3), 0.012)
    Bone(mesh, (-0.1, 0.03, -0.1), (-0.17, 0.05, -0.5), 0.02)
    Bone(mesh, (-0.17, 0.05, -0.52), (-0.13, 0.02, -0.88), 0.016)
    Bone(mesh, (0.1, 0.03, -0.1), (0.24, 0.17, -0.42), 0.02)
    Bone(mesh, (0.24, 0.17, -0.44), (0.12, 0.02, -0.74), 0.016)
    return mesh


def Tilt(p):
    """The slab leans on the ground: its top looks up and towards -Z"""
    angle = math.radians(38.0)
    x, y, z = (value * NOTE_SCALE for value in p)
    return (x, 0.28 + y * math.cos(angle) + z * math.sin(angle), z * math.cos(angle) - y * math.sin(angle))


def NoteStone():
    mesh = Mesh()
    mesh.Box((-0.4, -0.12, -0.3), (0.4, 0.05, 0.3), bevel=0.035, transform=Tilt, shift=0.4)
    mesh.Box((-0.34, -0.15, 0.08), (0.38, 0.3, 0.5), bevel=0.06, shift=1.3)
    return mesh


def Inscription(number):
    """The number and two lines below it, too worn to be more than scratches"""
    rng = random.Random(int(number))
    strokes = []

    def Stroke(a, b, radius=0.007):
        strokes.append((Tilt((a[0], 0.051, a[1])), Tilt((b[0], 0.051, b[1])), radius))

    width, height, step = 0.11, 0.17, 0.17
    left = -step * (len(number) - 1) * 0.5 - width * 0.5
    for i, digit in enumerate(number):
        for (x0, y0), (x1, y1) in DIGITS[digit]:
            jitter = [rng.uniform(-0.006, 0.006) for _ in range(4)]
            Stroke((left + step * i + width * x0 + jitter[0], 0.05 + height * y0 + jitter[1]),
                   (left + step * i + width * x1 + jitter[2], 0.05 + height * y1 + jitter[3]))
    for row, letters in enumerate((5, 5)):
        for i in range(letters):
            x = -0.2 + i * 0.1 + (0.0 if row == 0 else 0.02)
            z = -0.05 - row * 0.11
            for _ in range(3):
                Stroke((x + rng.uniform(0.0, 0.055), z - rng.uniform(0.0, 0.07)), (x + rng.uniform(0.0, 0.055), z - rng.uniform(0.0, 0.07)), 0.0045)
    return Rods(strokes, sides=4)


def OldWoodpile():
    """The place for a pile and the few logs that got there"""
    rails = [((-0.48, 0.05, z), (0.48, 0.05, z), 0.045) for z in (-0.15, 0.15)]
    posts = [((x, -0.1, z), (x + lean, 0.72, z), 0.028) for x, z, lean in ((-0.46, -0.15, 0.0), (-0.46, 0.15, -0.05), (0.46, -0.15, 0.09))]
    rng = random.Random(388)
    logs = []
    for row, count in enumerate((6, 4, 1)):
        for i in range(count):
            x = -0.37 + i * 0.148 + row * 0.074
            y = 0.165 + row * 0.128
            length = 0.22 + rng.uniform(-0.02, 0.03)
            logs.append(((x, y, -length), (x + rng.uniform(-0.008, 0.008), y, length), 0.072 * rng.uniform(0.9, 1.02)))
    return Merge(Rods(rails + posts, sides=7), Rods(logs, sides=8))


def Prefab(name, entity, parts):
    """parts - (object name, model, material)"""
    lines = ["sra format", "use tabs: true", "use numeric depth: false"]

    def Add(depth, *texts):
        for i, text in enumerate(texts):
            lines.append("\t" * (depth + i) + text)

    Add(0, "-r:Root")
    Add(1, "-v:entityId", f"-i:{entity}")
    Add(1, "-o:logic", "-v:type", "-s:ScenePrefabLogic")
    Add(2, "-o:ptr")
    Add(1, "-o:info", "-v:type", "-s:GameObject")
    Add(1, "-o:data")
    Add(2, "-v:entityId", f"-i:{entity + 1}")
    Add(2, "-v:name", f"-s:{name}")
    Add(2, "-a:children")
    for i, (part, model, material) in enumerate(parts):
        Add(3, "-k:i", "-o:d")
        Add(5, "-v:type", "-s:GameObject")
        Add(5, "-o:ptr")
        Add(6, "-v:entityId", f"-i:{entity + 2 + i * 2}")
        Add(6, "-a:components", "-k:i", "-o:d")
        Add(9, "-v:type", "-s:Mesh3D")
        Add(9, "-o:ptr")
        Add(10, "-v:entityId", f"-i:{entity + 3 + i * 2}")
        Add(10, "-o:material")
        Add(11, "-v:type", "-s:Material")
        Add(11, "-o:ptr", "-o:source")
        Add(13, "-v:mode", "-s:File")
        Add(13, "-v:path", f"-s:{MATERIALS}{material}.mat")
        Add(10, "-v:meshPath", f"-s:Voidworks/Models/{MODEL_FOLDER}/{model}.obj")
        Add(6, "-v:name", f"-s:{part}")
        Add(6, "-o:transform")
        Add(7, "-v:type", "-s:Transform3D")
        Add(7, "-o:ptr")
    Add(2, "-o:transform")
    Add(3, "-v:type", "-s:Transform3D")
    Add(3, "-o:ptr")

    os.makedirs(PREFABS, exist_ok=True)
    with open(os.path.join(PREFABS, name + ".prefab"), "w", newline="\n") as file:
        file.write("\n".join(lines) + "\n")


def Build():
    building.OUTPUT = MODELS
    Skeleton().Save("skeleton")
    NoteStone().Save("note_stone")
    Inscription("388").Save("note_388")
    OldWoodpile().Save("old_woodpile")

    Prefab("Skeleton", 7340032000000720000, [("Bones", "skeleton", "Sites/Bone")])
    Prefab("Note388", 7340032000000720020, [("Stone", "note_stone", "Building/Stone"), ("Inscription", "note_388", "Building/Soot")])
    Prefab("OldWoodpile", 7340032000000720040, [("Wood", "old_woodpile", "Building/Log")])


if __name__ == "__main__":
    Build()
    print("models:", len(os.listdir(MODELS)))
