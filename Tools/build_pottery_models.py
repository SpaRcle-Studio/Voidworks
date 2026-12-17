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
WATER_HEIGHT = 0.165
WATER_RADIUS = 0.087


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


def Water():
    mesh = Mesh()
    sides = 18
    points = [(WATER_RADIUS * math.cos(-2.0 * math.pi * i / sides), WATER_HEIGHT, WATER_RADIUS * math.sin(-2.0 * math.pi * i / sides)) for i in range(sides)]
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


def Build():
    building.OUTPUT = os.path.join(RESOURCES, "Models", "Items")
    Lathe(POT, wobble=0.035, seed=1).Save("pot")
    Water().Save("pot_water")
    Shards().Save("shards")

    sites.PREFABS = os.path.join(RESOURCES, "Prefabs", "Items")
    sites.MODEL_FOLDER = "Items"
    sites.Prefab("PotRaw", 7340032000000730000, [("Pot", "pot", "Pottery/RawClay")])
    sites.Prefab("Pot", 7340032000000730020, [("Pot", "pot", "Pottery/FiredClay")])
    sites.Prefab("PotWater", 7340032000000730040, [("Pot", "pot", "Pottery/FiredClay"), ("Water", "pot_water", "Items/PotWater")])
    sites.Prefab("Shards", 7340032000000730060, [("Shards", "shards", "Pottery/FiredClay")])


if __name__ == "__main__":
    Build()
