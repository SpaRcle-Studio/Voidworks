"""Generates pottery of the Base mod: Resources/Mods/Base/Resources/Voidworks/Models/Items/*.obj and Prefabs/Items/*.prefab

    python Tools/build_pottery_models.py

The origin is the bottom of the vessel, +Y up, meters. Icons are rendered by build_item_icons.py from the prefabs."""

import math
import os
import random

import build_site_models as sites
import build_structure_models as building
from build_structure_models import Mesh, Normalized

RESOURCES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Mods", "Base", "Resources", "Voidworks")

# (radius, height) from the bottom center over the outside to the rim and down the inside
POT = [(0.0, 0.0), (0.075, 0.0), (0.105, 0.03), (0.128, 0.085), (0.125, 0.135), (0.098, 0.175), (0.09, 0.19), (0.104, 0.212), (0.1, 0.22),
       (0.088, 0.212), (0.077, 0.19), (0.085, 0.17), (0.11, 0.132), (0.112, 0.085), (0.09, 0.035), (0.0, 0.025)]
# the surface of water or food (Contents.json: prefab) is drawn at the origin, the game moves and scales it into the vessel by
# "fill" of Items.json; the same number is in Contents.as
WATER_RADIUS = 0.087

BOWL = [(0.0, 0.0), (0.05, 0.0), (0.078, 0.022), (0.1, 0.055), (0.108, 0.078), (0.103, 0.083), (0.095, 0.078), (0.087, 0.055), (0.066, 0.028), (0.0, 0.016)]
JUG = [(0.0, 0.0), (0.07, 0.0), (0.098, 0.03), (0.112, 0.085), (0.106, 0.135), (0.08, 0.18), (0.056, 0.215), (0.053, 0.245), (0.066, 0.275), (0.061, 0.281),
       (0.054, 0.275), (0.041, 0.245), (0.044, 0.215), (0.066, 0.18), (0.092, 0.135), (0.098, 0.085), (0.083, 0.035), (0.0, 0.02)]
VASE = [(0.0, 0.0), (0.1, 0.0), (0.132, 0.04), (0.158, 0.13), (0.16, 0.2), (0.14, 0.275), (0.118, 0.315), (0.116, 0.335), (0.134, 0.36), (0.128, 0.368),
        (0.115, 0.36), (0.101, 0.335), (0.103, 0.315), (0.125, 0.275), (0.145, 0.2), (0.143, 0.13), (0.117, 0.045), (0.0, 0.025)]


def Lathe(profile, sides=18, wobble=0.0, seed=0, keep=lambda angle, height: True):
    """wobble - how uneven the hand made the walls, a share of the radius"""
    rng = random.Random(seed)
    waves = [(rng.uniform(0.3, 1.0), rng.randint(2, 4), rng.uniform(0.0, 6.28)) for _ in range(3)]
    mesh = Mesh()

    def Radius(radius, angle):
        return radius * (1.0 + wobble * sum(size * math.sin(count * angle + shift) for size, count, shift in waves) / 3.0)

    def Point(index, step):
        angle = 2.0 * math.pi * step / sides
        radius, height = profile[index]
        radius = Radius(radius, angle)
        return (radius * math.cos(angle), height, radius * math.sin(angle))

    def Normal(index, step):
        low, high = profile[max(index - 1, 0)], profile[min(index + 1, len(profile) - 1)]
        angle = 2.0 * math.pi * step / sides
        outward, up = high[1] - low[1], low[0] - high[0]
        return Normalized((outward * math.cos(angle), up, outward * math.sin(angle)))

    length = 0.0
    for i in range(len(profile) - 1):
        step = math.dist(profile[i], profile[i + 1])
        for j in range(sides):
            if not keep(2.0 * math.pi * (j + 0.5) / sides, (profile[i][1] + profile[i + 1][1]) * 0.5):
                continue
            corners = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            mesh.Quad([Point(*corner) for corner in corners],
                      [(c[1] / sides * 0.8, length + (step if c[0] > i else 0.0)) for c in corners], [Normal(*corner) for corner in corners])
        length += step
    return mesh


def Water(radius=WATER_RADIUS):
    mesh = Mesh()
    sides = 18
    points = [(radius * math.cos(-2.0 * math.pi * i / sides), 0.0, radius * math.sin(-2.0 * math.pi * i / sides)) for i in range(sides)]
    mesh.Quad(points, [(p[0], p[2]) for p in points], [(0.0, 1.0, 0.0)] * sides)
    return mesh


def Shards():
    """The lower part of a burst pot and pieces of its walls around"""
    mesh = Lathe(POT[:5] + POT[-4:], wobble=0.05, seed=2, keep=lambda angle, height: height < 0.05 + 0.04 * math.sin(3.0 * angle) + 0.02 * math.sin(7.0 * angle))
    rng = random.Random(5)
    for i in range(6):
        angle, distance = i * 1.05 + rng.uniform(-0.2, 0.2), rng.uniform(0.14, 0.2)
        size = rng.uniform(0.03, 0.055)
        turn, tilt = rng.uniform(0.0, 6.28), rng.uniform(-0.25, 0.25)

        def Place(p):
            x, y = p[0] * math.cos(tilt) - p[1] * math.sin(tilt), p[0] * math.sin(tilt) + p[1] * math.cos(tilt)
            return (distance * math.cos(angle) + x * math.cos(turn) - p[2] * math.sin(turn), 0.012 + y, distance * math.sin(angle) + x * math.sin(turn) + p[2] * math.cos(turn))

        mesh.Box((-size, -0.007, -size * 0.7), (size, 0.007, size * 0.7), bevel=0.004, transform=Place, shift=i * 0.3)
    return mesh


def Brick():
    """A molded brick 20 x 6 x 10 cm lying on its wide side, the edges rounded by hand"""
    mesh = Mesh()
    mesh.Box((-0.1, 0.0, -0.05), (0.1, 0.06, 0.05), bevel=0.008)
    return mesh


def Build():
    building.OUTPUT = os.path.join(RESOURCES, "Models", "Items")
    Lathe(POT, wobble=0.035, seed=1).Save("pot")
    Shards().Save("shards")
    Brick().Save("brick")
    Lathe(BOWL, wobble=0.03, seed=3).Save("bowl")
    Lathe(JUG, wobble=0.03, seed=4).Save("jug")
    Lathe(VASE, sides=24, wobble=0.03, seed=5).Save("vase")

    sites.PREFABS = os.path.join(RESOURCES, "Prefabs", "Items")
    sites.MODEL_FOLDER = "Items"
    sites.Prefab("PotRaw", 7340032000000730000, [("Pot", "pot", "Pottery/RawClay")])
    sites.Prefab("Pot", 7340032000000730020, [("Pot", "pot", "Pottery/FiredClay")])
    for index, (name, model) in enumerate((("Bowl", "bowl"), ("Jug", "jug"), ("Vase", "vase"))):
        sites.Prefab(name + "Raw", 7340032000000730080 + index * 60, [("Pot", model, "Pottery/RawClay")])
        sites.Prefab(name, 7340032000000730100 + index * 60, [("Pot", model, "Pottery/FiredClay")])
    sites.Prefab("Shards", 7340032000000730060, [("Shards", "shards", "Pottery/FiredClay")])
    sites.Prefab("BrickRaw", 7340032000000730300, [("Brick", "brick", "Pottery/RawClay")])
    sites.Prefab("Brick", 7340032000000730320, [("Brick", "brick", "Pottery/FiredClay")])

    SetContents()
    Water().Save("water")
    sites.Prefab("Water", 7340032000000730040, [("Surface", "water", "Items/PotWater")])


def SetContents():
    """Models and prefabs saved after it are the contents of vessels"""
    building.OUTPUT = os.path.join(RESOURCES, "Models", "Items", "Contents")
    sites.PREFABS = os.path.join(RESOURCES, "Prefabs", "Items", "Contents")
    sites.MODEL_FOLDER = "Items/Contents"


if __name__ == "__main__":
    Build()
