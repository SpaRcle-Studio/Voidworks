"""Generates wild food: plants and mushrooms of the terrain, the items they give and what is cooked of them

    python Tools/build_wild_food_models.py

Resources/Mods/Base/Resources/Voidworks: Models/Nature/Wild*.obj, Models/Items/*.obj, Prefabs/Items/*.prefab, Textures/Nature/WildPalette.png.
All models share one texture of plain colors. The origin is a point of the ground, +Y up, meters. The plants are placed by the layers
of TerrainScatter in Prefabs/Bodies/Earth.prefab. Icons are rendered by build_item_icons.py from the prefabs. Requires Pillow."""

import math
import os
import random

from PIL import Image

import build_pottery_models as pottery
import build_site_models as sites
import build_structure_models as building
from build_pottery_models import Lathe
from build_site_models import Ball
from build_structure_models import Merge, Mesh

RESOURCES = pottery.RESOURCES
CELL = 16

PALETTE = {
    "white": (236, 232, 220),
    "cream": (222, 204, 168),
    "bolete": (122, 74, 40),
    "pores": (206, 190, 132),
    "chanterelle": (232, 160, 44),
    "gills": (150, 104, 92),
    "death_cap": (186, 192, 128),
    "red": (186, 34, 24),
    "leaf": (84, 122, 48),
    "reed": (104, 132, 62),
    "cattail": (92, 56, 32),
    "straw": (206, 172, 92),
    "ear": (224, 188, 104),
    "grain": (190, 142, 74),
    "carrot": (226, 196, 142),
    "rhizome": (176, 132, 92),
    "shoot": (228, 216, 180),
    "water": (70, 104, 118),
    "broth": (128, 88, 48),
    "stew": (172, 104, 44),
    "porridge": (214, 190, 138),
    "compote": (132, 22, 40),
    "berry": (168, 20, 30),
}


def Paint(mesh, color):
    u = (list(PALETTE).index(color) + 0.5) / len(PALETTE)
    mesh.uvs = [(u, 0.5)] * len(mesh.uvs)
    return mesh


def Move(mesh, offset=(0.0, 0.0, 0.0), scale=1.0, yaw=0.0, lean=0.0):
    """lean - around Z before the turn, both in radians"""

    def Turn(p):
        x, y = p[0] * math.cos(lean) - p[1] * math.sin(lean), p[0] * math.sin(lean) + p[1] * math.cos(lean)
        return (x * math.cos(yaw) + p[2] * math.sin(yaw), y, -x * math.sin(yaw) + p[2] * math.cos(yaw))

    mesh.positions = [tuple(value * scale + shift for value, shift in zip(Turn(p), offset)) for p in mesh.positions]
    mesh.normals = [Turn(n) for n in mesh.normals]
    return mesh


def Balls(color, balls, rings=4, sides=6):
    """balls - (center, radius, squash)"""
    mesh = Mesh()
    for center, radius, squash in balls:
        Ball(mesh, center, radius, squash, rings=rings, sides=sides)
    return Paint(mesh, color)


def Rod(color, start, end, radius, endRadius=None, sides=5):
    mesh = Mesh()
    mesh.Rod(start, end, radius, sides=sides, endRadius=endRadius)
    return Paint(mesh, color)


def Stalk(color, start, end, radius, endRadius, sides, segments):
    """The wind bends plants by vertices: a long rod needs some between its ends, parts attached to it follow the same curve"""
    points = [tuple(a + (b - a) * i / segments for a, b in zip(start, end)) for i in range(segments + 1)]
    radii = [radius + (endRadius - radius) * i / segments for i in range(segments + 1)]
    return Merge(*[Rod(color, points[i], points[i + 1], radii[i], radii[i + 1], sides=sides) for i in range(segments)])


def Blade(color, yaw, length, width, bend, rise=1.0):
    """A narrow leaf out of the origin: bend - how far its end goes sideways, a share of the length"""
    mesh = Mesh()
    steps = 4
    points = []
    for i in range(steps + 1):
        t = i / steps
        half = width * 0.5 * (1.0 - t * t) + 0.001
        out, height = length * bend * t * t, length * rise * t * (1.0 - 0.35 * bend * t)
        points.append([(out * math.cos(yaw) - side * half * math.sin(yaw), height, out * math.sin(yaw) + side * half * math.cos(yaw)) for side in (-1, 1)])
    for (a, b), (c, d) in zip(points, points[1:]):
        # vertical normals: a leaf is lit as the ground around it
        mesh.Quad([a, b, d, c], [(0.0, 0.0)] * 4, [(0.0, 1.0, 0.0)] * 4)
    return Paint(mesh, color)


# ------------------------------------------------ mushrooms ------------------------------------------------

def Stem(color, profile, seed):
    return Paint(Lathe([(0.0, 0.0)] + profile, sides=8, wobble=0.06, seed=seed), color)


def Cap(color, under, radius, rim, top, inner, seed, dome=0.8, sides=12):
    """rim and top - heights, inner - the radius of the stem under the cap"""
    below = Paint(Lathe([(inner * 0.5, rim + (top - rim) * 0.25), (radius * 0.96, rim)], sides=sides, wobble=0.04, seed=seed), under)
    arc = [(radius * math.cos(t), rim + (top - rim) * math.sin(t) ** dome) for t in (0.0, 0.3, 0.65, 1.0, 1.3)]
    above = Paint(Lathe([(radius * 0.96, rim)] + arc + [(0.0, top)], sides=sides, wobble=0.04, seed=seed), color)
    return Merge(below, above)


def Bolete():
    return Merge(Stem("cream", [(0.034, 0.005), (0.037, 0.035), (0.026, 0.09), (0.024, 0.115)], 1),
                 Cap("bolete", "pores", 0.078, 0.1, 0.158, 0.026, 2, dome=0.75))


def Chanterelle():
    outside = [(0.0, 0.0), (0.011, 0.004), (0.013, 0.04), (0.026, 0.068), (0.058, 0.094), (0.061, 0.1)]
    inside = [(0.061, 0.1), (0.045, 0.092), (0.02, 0.075), (0.0, 0.068)]
    return Paint(Lathe(outside + inside, sides=14, wobble=0.16, seed=3), "chanterelle")


def FieldMushroom():
    return Merge(Stem("white", [(0.017, 0.004), (0.016, 0.05), (0.015, 0.075)], 4), Cap("white", "gills", 0.056, 0.064, 0.102, 0.016, 5))


def DeathCap():
    ring = Paint(Lathe([(0.0115, 0.102), (0.027, 0.088), (0.0115, 0.106)], sides=10, wobble=0.12, seed=6), "white")
    return Merge(Stem("white", [(0.026, 0.004), (0.029, 0.02), (0.014, 0.034), (0.011, 0.1), (0.011, 0.126)], 7), ring,
                 Cap("death_cap", "white", 0.055, 0.118, 0.152, 0.012, 8, dome=0.9))


def FlyAgaric():
    radius, rim, top = 0.068, 0.116, 0.158
    spots = []
    for tilt, count, shift in ((0.35, 8, 0.2), (0.75, 6, 0.6), (1.15, 4, 0.1), (1.57, 1, 0.0)):
        for i in range(count):
            yaw = 2.0 * math.pi * i / count + shift
            spots.append(((radius * math.cos(tilt) * math.cos(yaw), rim + (top - rim) * math.sin(tilt) ** 0.8, radius * math.cos(tilt) * math.sin(yaw)),
                          0.0085 - 0.002 * (i % 2), (1.0, 0.55, 1.0)))
    ring = Paint(Lathe([(0.0135, 0.1), (0.028, 0.086), (0.0135, 0.104)], sides=10, wobble=0.1, seed=9), "white")
    return Merge(Stem("white", [(0.026, 0.004), (0.025, 0.02), (0.015, 0.035), (0.013, 0.122)], 10), ring, Cap("red", "white", radius, rim, top, 0.014, 11),
                 Balls("white", spots, rings=3, sides=5))


def Group(make, places):
    """places - (x, z, scale, lean)"""
    return Merge(*[Move(make(), (x, -0.012 * size, z), size, yaw=index * 2.2, lean=lean) for index, (x, z, size, lean) in enumerate(places)])


# ------------------------------------------------ plants ------------------------------------------------

def Rye():
    rng = random.Random(21)
    parts = []
    for i in range(11):
        angle, distance = i * 2.4, 0.035 * math.sqrt(i)
        foot = (distance * math.cos(angle), -0.03, distance * math.sin(angle))
        height, lean = rng.uniform(0.82, 1.05), rng.uniform(0.06, 0.2)
        top = (foot[0] + height * lean * math.cos(angle), height, foot[2] + height * lean * math.sin(angle))
        parts.append(Stalk("straw", foot, top, 0.0045, 0.0032, sides=3, segments=4))
        axis = tuple(t - f for t, f in zip(top, foot))
        ear = tuple(t + a * 0.11 for t, a in zip(top, axis))
        parts.append(Rod("ear", top, ear, 0.017, 0.009, sides=5))
        for j in range(5):
            spread = j * 1.26 + i
            tip = (ear[0] + axis[0] * 0.07 + 0.026 * math.cos(spread), ear[1] + 0.055, ear[2] + axis[2] * 0.07 + 0.026 * math.sin(spread))
            middle = tuple(t + a * 0.05 for t, a in zip(top, axis))
            parts.append(Rod("ear", middle, tip, 0.0022, 0.0006, sides=3))
        if i % 2 == 0:
            parts.append(Move(Blade("straw", angle + 1.0, 0.42, 0.016, 0.7), (foot[0], 0.12, foot[2])))
    return Merge(*parts)


def WildCarrot():
    parts = []
    for i in range(9):
        yaw = i * 0.71
        parts.append(Blade("leaf", yaw, 0.3 - 0.04 * (i % 3), 0.03, 0.75))
        for j in range(1, 4):
            t = j / 4.0
            length = 0.3 - 0.04 * (i % 3)
            out, height = length * 0.75 * t * t, length * t * (1.0 - 0.26 * t)
            for side in (-1.1, 1.1):
                parts.append(Move(Blade("leaf", yaw + side, 0.085 * (1.2 - t), 0.02, 0.9, rise=0.5), (out * math.cos(yaw), height, out * math.sin(yaw))))
    for x, z, height in ((0.0, 0.0, 0.62), (0.07, -0.04, 0.5), (-0.05, 0.06, 0.44)):
        top = (x * 1.6, height, z * 1.6)
        parts.append(Rod("leaf", (x * 0.2, -0.02, z * 0.2), top, 0.0065, 0.0045, sides=4))
        flowers = [((top[0], height + 0.026, top[2]), 0.02, (1.0, 0.5, 1.0))]
        for count, radius in ((6, 0.036), (10, 0.068)):
            for i in range(count):
                angle = 2.0 * math.pi * i / count + radius * 9.0
                flowers.append(((top[0] + radius * math.cos(angle), height + 0.03 - radius * 0.16, top[2] + radius * math.sin(angle)), 0.0185, (1.0, 0.5, 1.0)))
        parts.append(Balls("white", flowers, rings=2, sides=4))
        for i in range(5):
            angle = 2.0 * math.pi * i / 5
            parts.append(Rod("leaf", tuple(t - 0.02 * (k == 1) for k, t in enumerate(top)),
                             (top[0] + 0.06 * math.cos(angle), height + 0.012, top[2] + 0.06 * math.sin(angle)), 0.0025, 0.0018, sides=3))
    return Merge(*parts)


def Cattail():
    rng = random.Random(31)
    parts = []
    for i in range(5):
        angle, distance = i * 2.4, 0.06 * math.sqrt(i)
        foot = (distance * math.cos(angle), -0.35, distance * math.sin(angle))
        height = rng.uniform(1.35, 1.75)
        top = (foot[0] * 1.9, height, foot[2] * 1.9)
        parts.append(Stalk("reed", foot, top, 0.009, 0.006, sides=5, segments=8))
        if i < 4:
            head = height - 0.3
            share = (head - foot[1]) / (height - foot[1])
            low = tuple(f + (t - f) * share for f, t in zip(foot, top))
            high = tuple(a + (b - a) * 0.62 for a, b in zip(low, top))
            parts.append(Stalk("cattail", low, high, 0.024, 0.024, sides=8, segments=2))
    for i in range(12):
        angle, distance = i * 2.4 + 0.5, 0.03 + 0.02 * math.sqrt(i)
        length = rng.uniform(1.2, 1.75)
        parts.append(Move(Blade("reed", angle, length, 0.034, rng.uniform(0.15, 0.4)), (distance * math.cos(angle), -0.3, distance * math.sin(angle))))
    return Merge(*parts)


# ------------------------------------------------ items ------------------------------------------------

def CattailRoot():
    rng = random.Random(41)
    points = [(-0.13, 0.024, 0.02), (-0.045, 0.028, -0.012), (0.04, 0.026, 0.014), (0.125, 0.024, -0.016)]
    parts = [Rod("rhizome", a, b, 0.021, 0.023, sides=8) for a, b in zip(points, points[1:])]
    parts.append(Balls("rhizome", [(p, 0.026, (0.9, 1.0, 1.0)) for p in points], rings=5, sides=8))
    for p in points:
        for _ in range(3):
            angle = rng.uniform(-0.6, 0.6) + (math.pi * 0.5 if rng.random() < 0.5 else -math.pi * 0.5)
            parts.append(Rod("rhizome", p, (p[0] + 0.05 * math.sin(angle * 0.4), 0.006, p[2] + 0.06 * math.sin(angle)), 0.0035, 0.0015, sides=4))
    parts.append(Rod("shoot", points[-1], (0.2, 0.06, -0.03), 0.015, 0.004, sides=7))
    parts.append(Rod("shoot", points[1], (-0.06, 0.095, -0.03), 0.012, 0.003, sides=7))
    return Merge(*parts)


def CarrotRoot():
    root = Lathe([(0.0, 0.0), (0.004, 0.012), (0.011, 0.06), (0.019, 0.12), (0.024, 0.155), (0.016, 0.168), (0.0, 0.17)], sides=9, wobble=0.1, seed=51)
    parts = [Paint(root, "carrot")]
    for i in range(6):
        parts.append(Move(Blade("leaf", i * 1.05, 0.085, 0.016, 0.55), (0.0, 0.163, 0.0)))
    # it lies on the side
    return Move(Merge(*parts), (0.1, 0.022, 0.0), lean=1.5)


def RyeGrain():
    rng = random.Random(61)
    grains = []
    for i in range(46):
        distance, angle = 0.062 * math.sqrt(i / 46), i * 2.4
        height = 0.034 * (1.0 - (distance / 0.066) ** 2)
        grains.append(((distance * math.cos(angle), 0.006 + height, distance * math.sin(angle)), 0.0125,
                       (0.5, 0.45, 1.0) if rng.random() < 0.5 else (1.0, 0.45, 0.5)))
    pile = Lathe([(0.0, 0.0), (0.062, 0.0), (0.052, 0.018), (0.03, 0.031), (0.0, 0.035)], sides=12, wobble=0.05, seed=62)
    return Merge(Balls("grain", grains, rings=3, sides=5), Paint(pile, "ear"))


# ------------------------------------------------ pots ------------------------------------------------

def Filling(color, pieces, seed):
    """The surface of the food in a pot and pieces in it: (color, count, size, squash)"""
    rng = random.Random(seed)
    surface = pottery.Water()
    parts = [Paint(surface, color)]
    index = 0
    for piece, count, size, squash in pieces:
        balls = []
        for _ in range(count):
            distance, angle = 0.068 * math.sqrt((index + 0.4) / sum(p[1] for p in pieces)), index * 2.4 + seed
            balls.append(((distance * math.cos(angle), pottery.WATER_HEIGHT + size * 0.15, distance * math.sin(angle)), size * rng.uniform(0.85, 1.15), squash))
            index += 1
        parts.append(Balls(piece, balls, rings=4, sides=7))
    return Merge(*parts)


def InBowl(filling):
    """The same food on the surface of a bowl"""
    height, radius = pottery.BOWL_FILL
    scale = radius / pottery.WATER_RADIUS
    filling.positions = [(x * scale, height + (y - pottery.WATER_HEIGHT) * scale, z * scale) for x, y, z in filling.positions]
    return filling


def SavePalette():
    image = Image.new("RGB", (CELL * len(PALETTE), CELL))
    for index, color in enumerate(PALETTE.values()):
        image.paste(color, (index * CELL, 0, (index + 1) * CELL, CELL))
    image.save(os.path.join(RESOURCES, "Textures", "Nature", "WildPalette.png"), optimize=True)


def Build():
    SavePalette()

    building.OUTPUT = os.path.join(RESOURCES, "Models", "Nature")
    Group(Bolete, [(0.0, 0.0, 1.0, 0.04), (0.12, 0.05, 0.6, -0.12)]).Save("WildBolete")
    Group(Chanterelle, [(0.0, 0.0, 1.0, 0.1), (0.1, 0.03, 0.8, -0.1), (0.03, 0.11, 0.65, 0.15), (-0.09, 0.05, 0.75, 0.1), (-0.04, -0.09, 0.55, 0.0)]).Save("WildChanterelle")
    Group(FieldMushroom, [(0.0, 0.0, 1.0, 0.05), (0.11, 0.02, 0.75, -0.1), (-0.05, 0.1, 0.85, 0.08)]).Save("WildFieldMushroom")
    Group(DeathCap, [(0.0, 0.0, 1.0, 0.04), (0.1, -0.05, 0.7, -0.1)]).Save("WildDeathCap")
    Group(FlyAgaric, [(0.0, 0.0, 1.0, 0.05), (-0.1, 0.07, 0.6, 0.12)]).Save("WildFlyAgaric")
    Rye().Save("WildRye")
    WildCarrot().Save("WildCarrot")
    Cattail().Save("WildCattail")

    building.OUTPUT = os.path.join(RESOURCES, "Models", "Items")
    items = [
        ("Bolete", "bolete", Bolete()), ("Chanterelle", "chanterelle", Chanterelle()), ("FieldMushroom", "field_mushroom", FieldMushroom()),
        ("DeathCap", "death_cap", DeathCap()), ("FlyAgaric", "fly_agaric", FlyAgaric()), ("CattailRoot", "cattail_root", CattailRoot()),
        ("WildCarrot", "wild_carrot", CarrotRoot()), ("RyeGrain", "rye_grain", RyeGrain()),
    ]
    pots = [
        ("PotCooking", "pot_fill_cooking", Filling("water", [("carrot", 4, 0.016, (1.0, 0.8, 0.8)), ("cream", 4, 0.015, (1.0, 0.7, 1.0)), ("grain", 5, 0.008, (1.0, 0.5, 0.5))], 1)),
        ("PotPorridge", "pot_fill_porridge", Filling("porridge", [("cream", 12, 0.013, (1.2, 0.45, 0.9)), ("grain", 9, 0.007, (1.0, 0.6, 0.6))], 2)),
        ("PotMushroomSoup", "pot_fill_mushroom", Filling("broth", [("bolete", 5, 0.017, (1.0, 0.45, 1.0)), ("cream", 6, 0.013, (1.0, 0.5, 0.7))], 3)),
        ("PotStew", "pot_fill_stew", Filling("stew", [("carrot", 7, 0.015, (1.0, 0.7, 0.8)), ("leaf", 5, 0.007, (1.0, 0.4, 1.0))], 4)),
        ("PotCompote", "pot_fill_compote", Filling("compote", [("berry", 11, 0.011, (1.0, 0.8, 1.0))], 5)),
    ]
    for _, model, mesh in items + pots:
        mesh.Save(model)

    sites.PREFABS = os.path.join(RESOURCES, "Prefabs", "Items")
    sites.MODEL_FOLDER = "Items"
    entity = 7340032000000740000
    for index, (name, model, _) in enumerate(items):
        sites.Prefab(name, entity + index * 20, [(name, model, "Items/WildFood")])
    for index, (name, model, _) in enumerate(pots):
        sites.Prefab(name, entity + 400 + index * 20, [("Pot", "pot", "Pottery/FiredClay"), ("Food", model, "Items/WildFood")])
    for index, (name, model, mesh) in enumerate(pots[1:]):
        bowl = model.replace("pot_fill", "bowl_fill")
        InBowl(mesh).Save(bowl)
        sites.Prefab(name.replace("Pot", "Bowl"), entity + 500 + index * 20, [("Pot", "bowl", "Pottery/FiredClay"), ("Food", bowl, "Items/WildFood")])


if __name__ == "__main__":
    Build()
