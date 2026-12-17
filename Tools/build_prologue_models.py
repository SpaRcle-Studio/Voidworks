"""Generates models of the prologue of the Base mod: Resources/Mods/Base/Resources/Voidworks/Models/Prologue/*.obj

    python Tools/build_prologue_models.py

Capsule axes: the origin is the bottom center, +Y up, +Z towards the hatch with the window. The hatch is written in the axes of its
hinge (HINGE). Base axes: the origin is the middle of the catapult at the mean radius of the Moon, the catapult throws towards +Z.
One file is one mesh with one material, meters, UV - meters as well."""

import math
import os
import random

import build_structure_models
from build_structure_models import Mesh, Rods

build_structure_models.OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Mods", "Base", "Resources", "Voidworks", "Models", "Prologue")

OUTER = [(0.0, 0.0), (1.2, 0.02), (1.72, 0.2), (1.8, 0.42), (1.72, 0.64), (1.25, 2.3), (0.85, 2.72), (0.0, 2.82)]
INNER = [(0.0, 0.3), (1.5, 0.3), (1.12, 2.2), (0.7, 2.45), (0.0, 2.5)]
DOOR_ANGLE, DOOR_LOW, DOOR_HIGH = math.radians(26.0), 0.3, 2.12
WINDOW_ANGLE, WINDOW_LOW, WINDOW_HIGH = math.radians(19.5), 1.36, 2.02
HATCH_THICKNESS = 0.11
HINGE = (0.0, 0.3, 1.66)

MOON_RADIUS = 5463.5
RAIL_START, RAIL_END, RAIL_HEIGHT, RAIL_SLOPE = -150.0, 150.0, 5.0, math.tan(math.radians(4.0))


def Radius(profile, y):
    for (r0, y0), (r1, y1) in zip(profile, profile[1:]):
        if y0 <= y <= y1 and y1 > y0:
            return r0 + (r1 - r0) * (y - y0) / (y1 - y0)
    raise ValueError(y)


def OnCone(radius, y, angle):
    return (radius * math.sin(angle), y, radius * math.cos(angle))


def SplitProfile(profile, levels):
    result = [profile[0]]
    for (r0, y0), (r1, y1) in zip(profile, profile[1:]):
        for level in sorted(levels):
            if min(y0, y1) < level < max(y0, y1):
                result.append((r0 + (r1 - r0) * (level - y0) / (y1 - y0), level))
        result.append((r1, y1))
    return result


def Lathe(mesh, profile, angles, isInner, skip=lambda y, angle: False):
    """Smooth around the axis, flat between the rings of the profile"""
    length = 0.0
    for (r0, y0), (r1, y1) in zip(profile, profile[1:]):
        step = math.hypot(r1 - r0, y1 - y0)
        slope = ((y1 - y0) / step, -(r1 - r0) / step)
        sign = -1.0 if isInner else 1.0
        for a, b in zip(angles, angles[1:]):
            if skip((y0 + y1) * 0.5, (a + b) * 0.5):
                continue
            points = [OnCone(r0, y0, a), OnCone(r0, y0, b), OnCone(r1, y1, b), OnCone(r1, y1, a)]
            normals = [tuple(sign * n for n in (slope[0] * math.sin(t), slope[1], slope[0] * math.cos(t))) for t in (a, b, b, a)]
            radius = max(r0, r1)
            uvs = [(a * radius, length), (b * radius, length), (b * radius, length + step), (a * radius, length + step)]
            """At the axis a quad is a triangle"""
            corners = [i for i in range(4) if not ((r0 == 0.0 and i == 1) or (r1 == 0.0 and i == 3))]
            if isInner:
                corners = corners[::-1]
            mesh.Quad([points[i] for i in corners], [uvs[i] for i in corners], [normals[i] for i in corners])
        length += step


def RoundAngles(count):
    """A circle whose vertices include the edges of the door"""
    rest = [DOOR_ANGLE + (2.0 * math.pi - 2.0 * DOOR_ANGLE) * i / count for i in range(count + 1)]
    door = [-DOOR_ANGLE + 2.0 * DOOR_ANGLE * i / 6 for i in range(7)]
    return door + rest[1:]


def IsDoor(y, angle):
    return DOOR_LOW < y < DOOR_HIGH and abs(math.remainder(angle, 2.0 * math.pi)) < DOOR_ANGLE


def Shell():
    mesh = Mesh()
    angles = RoundAngles(34)
    outer = SplitProfile(OUTER, [DOOR_LOW, DOOR_HIGH])
    inner = SplitProfile(INNER, [DOOR_HIGH])
    Lathe(mesh, outer, angles, False, IsDoor)
    Lathe(mesh, inner, angles, True, IsDoor)

    levels = sorted({y for _, y in outer + inner if DOOR_LOW <= y <= DOOR_HIGH})
    for side in (-1.0, 1.0):
        for y0, y1 in zip(levels, levels[1:]):
            points = [OnCone(Radius(INNER[1:], y0), y0, side * DOOR_ANGLE), OnCone(Radius(OUTER, y0), y0, side * DOOR_ANGLE),
                      OnCone(Radius(OUTER, y1), y1, side * DOOR_ANGLE), OnCone(Radius(INNER[1:], y1), y1, side * DOOR_ANGLE)]
            uvs = [(0.0, y0), (0.25, y0), (0.25, y1), (0.0, y1)]
            mesh.Quad(points if side > 0.0 else points[::-1], uvs if side > 0.0 else uvs[::-1])
    for y, isSill in ((DOOR_LOW, True), (DOOR_HIGH, False)):
        for a, b in zip(angles[:7], angles[1:7]):
            points = [OnCone(Radius(INNER[1:], y), y, a), OnCone(Radius(OUTER, y), y, a), OnCone(Radius(OUTER, y), y, b), OnCone(Radius(INNER[1:], y), y, b)]
            uvs = [(a, 0.0), (a, 0.25), (b, 0.25), (b, 0.0)]
            mesh.Quad(points if isSill else points[::-1], uvs if isSill else uvs[::-1])

    """The couch"""
    mesh.Box((-0.36, 0.3, -1.3), (0.36, 0.72, -0.62), bevel=0.04)
    mesh.Box((-0.34, 0.7, -1.34), (0.34, 1.55, -1.0), bevel=0.05)
    for angle in range(60, 301, 40):
        a = math.radians(angle)
        mesh.Rod(OnCone(1.5, 0.3, a), OnCone(1.1, 2.26, a), 0.045, sides=6)
    return mesh


def Hatch():
    """The panel follows the wall, the window is a hole with round corners"""
    mesh = Mesh()
    count = 48
    halfAngle, low, high = DOOR_ANGLE - 0.008, DOOR_LOW + 0.015, DOOR_HIGH - 0.015
    windowY, windowHeight = (WINDOW_LOW + WINDOW_HIGH) * 0.5, (WINDOW_HIGH - WINDOW_LOW) * 0.5

    def Point(angle, y, depth):
        x, _, z = OnCone(Radius(OUTER, y) + 0.01 - depth, y, angle)
        return (x - HINGE[0], y - HINGE[1], z - HINGE[2])

    def Hole(i):
        t = 2.0 * math.pi * i / count
        c, s = math.cos(t), math.sin(t)
        k = (abs(c) ** 5.0 + abs(s) ** 5.0) ** (-1.0 / 5.0)
        return (WINDOW_ANGLE * c * k, windowY + windowHeight * s * k)

    def Border(i):
        """The edge of the panel in the direction from the window center"""
        angle, y = Hole(i)
        dx, dy = angle, y - windowY
        scale = min(halfAngle / abs(dx) if abs(dx) > 1e-6 else 1e9, ((high - windowY) if dy > 0.0 else (windowY - low)) / abs(dy) if abs(dy) > 1e-6 else 1e9)
        return (dx * scale, windowY + dy * scale)

    corners = [(halfAngle, high), (-halfAngle, high), (-halfAngle, low), (halfAngle, low)]
    for i in range(count):
        a, b = Hole(i), Hole(i + 1)
        c, d = Border(i + 1), Border(i)
        ring = [a, b, c, d]
        for corner in corners:
            if abs(c[0] - d[0]) > 1e-4 and abs(c[1] - d[1]) > 1e-4 and abs(corner[0] - c[0]) + abs(corner[1] - d[1]) < 1e-4:
                ring = [a, b, c, corner, d]
            if abs(c[0] - d[0]) > 1e-4 and abs(c[1] - d[1]) > 1e-4 and abs(corner[0] - d[0]) + abs(corner[1] - c[1]) < 1e-4:
                ring = [a, b, c, corner, d]
        rings = [ring]
        if len(ring) == 4:
            """Long quads are divided along the height: the wall is a cone, not a plane"""
            parts = 6
            rings = []
            for k in range(parts):
                def Mix(p, q, t):
                    return (p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t)
                rings.append([Mix(a, d, k / parts), Mix(b, c, k / parts), Mix(b, c, (k + 1) / parts), Mix(a, d, (k + 1) / parts)])
        for part in rings:
            uvs = [(angle * 1.5, y) for angle, y in part]
            mesh.Quad([Point(angle, y, 0.0) for angle, y in part][::-1], uvs[::-1])
            mesh.Quad([Point(angle, y, HATCH_THICKNESS) for angle, y in part], uvs)
        for p, q, isHole in ((a, b, True), (d, c, False)):
            points = [Point(*p, 0.0), Point(*q, 0.0), Point(*q, HATCH_THICKNESS), Point(*p, HATCH_THICKNESS)]
            uvs = [(i * 0.1, 0.0), (i * 0.1 + 0.1, 0.0), (i * 0.1 + 0.1, 0.12), (i * 0.1, 0.12)]
            mesh.Quad(points if isHole else points[::-1], uvs if isHole else uvs[::-1])
    return mesh


def WindowFrame():
    rods = []
    count = 40
    windowY, windowHeight = (WINDOW_LOW + WINDOW_HIGH) * 0.5, (WINDOW_HIGH - WINDOW_LOW) * 0.5
    points = []
    for i in range(count + 1):
        t = 2.0 * math.pi * i / count
        c, s = math.cos(t), math.sin(t)
        k = (abs(c) ** 5.0 + abs(s) ** 5.0) ** (-1.0 / 5.0)
        y = windowY + windowHeight * s * k
        x, _, z = OnCone(Radius(OUTER, y) - HATCH_THICKNESS, y, WINDOW_ANGLE * c * k)
        points.append((x - HINGE[0], y - HINGE[1], z - HINGE[2]))
    for a, b in zip(points, points[1:]):
        rods.append((a, b, 0.018))
    return Rods(rods, sides=6)


def Plasma():
    """A dome around the window side: the glow of the entry is seen through the window only"""
    mesh = Mesh()
    angles = [math.radians(-100.0 + 200.0 * i / 20) for i in range(21)]
    Lathe(mesh, [(2.1, -0.2), (2.15, 0.8), (2.0, 1.8), (1.7, 2.6), (1.2, 3.2)], angles, True)
    Lathe(mesh, [(2.1, -0.2), (2.15, 0.8), (2.0, 1.8), (1.7, 2.6), (1.2, 3.2)], angles, False)
    return mesh


def Canopy():
    mesh = Mesh()
    gores, rings, radius, height, bottom = 16, 6, 4.6, 3.1, 12.0

    def Point(i, j):
        t = 0.06 + 0.94 * j / rings
        angle = 2.0 * math.pi * i / (gores * 2)
        r = radius * math.sin(t * math.pi * 0.5) * (1.0 if i % 2 == 0 else 0.93)
        return (r * math.sin(angle), bottom + height * math.cos(t * math.pi * 0.5), r * math.cos(angle))

    for i in range(gores * 2):
        for j in range(rings):
            points = [Point(i, j + 1), Point(i + 1, j + 1), Point(i + 1, j), Point(i, j)]
            uvs = [(p[0], p[2]) for p in points]
            mesh.Quad(points, uvs)
            mesh.Quad(points[::-1], uvs[::-1])
    return mesh


def CanopyLines():
    rods = []
    for i in range(16):
        angle = 2.0 * math.pi * i / 16
        rods.append(((0.35 * math.sin(angle), 2.7, 0.35 * math.cos(angle)), (4.58 * math.sin(angle), 12.0, 4.58 * math.cos(angle)), 0.012))
    return Rods(rods, sides=3)


def Cloth():
    """Folded cloth lying on the ground"""
    mesh = Mesh()
    rng = random.Random(7)
    size = 10
    heights = {}
    for i in range(size + 1):
        for j in range(size + 1):
            edge = min(i, j, size - i, size - j)
            heights[i, j] = 0.01 if edge == 0 else 0.05 + 0.09 * abs(math.sin(i * 1.3 + j * 0.6)) + rng.uniform(0.0, 0.05)

    def Point(i, j):
        angle = math.atan2(j - size / 2, i - size / 2)
        wave = 1.0 + 0.16 * math.sin(angle * 5.0 + 1.0)
        return ((i / size - 0.5) * 1.5 * wave, heights[i, j], (j / size - 0.5) * 1.2 * wave)

    for i in range(size):
        for j in range(size):
            points = [Point(i, j), Point(i, j + 1), Point(i + 1, j + 1), Point(i + 1, j)]
            mesh.Quad(points, [(p[0], p[2]) for p in points])
    return mesh


def Cord():
    """A coil"""
    points = []
    for i in range(121):
        angle = 2.0 * math.pi * i / 20
        radius = 0.11 + 0.018 * math.sin(i * 0.9)
        points.append((radius * math.cos(angle), 0.015 + 0.0006 * i, radius * math.sin(angle)))
    return Rods([(a, b, 0.009) for a, b in zip(points, points[1:])], sides=5)


def Drop(x, z):
    """How much lower the sphere is at the distance from the origin"""
    return -(x * x + z * z) / (2.0 * MOON_RADIUS)


def RailY(z):
    return RAIL_HEIGHT + (z - RAIL_START) * RAIL_SLOPE


def Dome(mesh, x, z, radius, squash=0.75):
    ground = Drop(x, z)
    rings, sides = 8, 28

    def Point(i, j):
        t = math.pi * 0.5 * j / rings
        angle = 2.0 * math.pi * i / sides
        normal = (math.cos(t) * math.sin(angle), math.sin(t), math.cos(t) * math.cos(angle))
        return (x + radius * normal[0], ground - 1.5 + (radius * squash + 1.5) * normal[1], z + radius * normal[2]), normal

    for i in range(sides):
        for j in range(rings):
            corners = [Point(i, j), Point(i + 1, j), Point(i + 1, j + 1), Point(i, j + 1)]
            arc = 2.0 * math.pi * radius / sides
            uvs = [(i * arc, j * 2.0), ((i + 1) * arc, j * 2.0), ((i + 1) * arc, j * 2.0 + 2.0), (i * arc, j * 2.0 + 2.0)]
            mesh.Quad([p for p, _ in corners], uvs, [n for _, n in corners])


DOMES = [(-46.0, -128.0, 17.0), (-84.0, -104.0, 13.0), (-52.0, -84.0, 10.0), (44.0, -140.0, 12.0), (-104.0, -136.0, 9.0)]


def BaseStone():
    mesh = Mesh()
    for x, z, radius in DOMES:
        Dome(mesh, x, z, radius)
    for (x0, z0), (x1, z1) in (((-46.0, -128.0), (-84.0, -104.0)), ((-46.0, -128.0), (-52.0, -84.0)), ((-84.0, -104.0), (-104.0, -136.0)),
                               ((-46.0, -128.0), (0.0, -158.0)), ((44.0, -140.0), (0.0, -158.0))):
        mesh.Rod((x0, Drop(x0, z0) + 1.2, z0), (x1, Drop(x1, z1) + 1.2, z1), 2.6, sides=14)

    """The hall the capsules leave"""
    ground = Drop(0.0, -168.0)
    for low, high in (((-11.0, -2.0, -190.0), (-5.0, 17.0, RAIL_START)), ((5.0, -2.0, -190.0), (11.0, 17.0, RAIL_START)),
                      ((-11.0, 12.5, -190.0), (11.0, 19.0, RAIL_START)), ((-11.0, -2.0, -196.0), (11.0, 19.0, -189.0)),
                      ((-5.0, -2.0, -190.0), (5.0, 2.6, RAIL_START))):
        mesh.Box((low[0], low[1] + ground, low[2]), (high[0], high[1] + ground, high[2]), bevel=0.4)

    for x, z, height in ((66.0, -120.0, 24.0), (73.0, -112.0, 19.0)):
        mesh.Rod((x, Drop(x, z) - 2.0, z), (x, Drop(x, z) + height, z), 3.0, sides=16, endRadius=1.9)
    mesh.Box((58.0, Drop(66, -104) - 2.0, -110.0), (80.0, Drop(66, -104) + 7.0, -96.0), bevel=0.4)

    z = RAIL_START
    while z <= RAIL_END + 0.1:
        for side in (-1.0, 1.0):
            x = side * 3.4
            mesh.Box((x - 0.8, Drop(x, z) - 3.0, z - 0.8), (x + 0.8, RailY(z) - 0.6, z + 0.8), bevel=0.15)
        z += 25.0
    return mesh


def BaseMetal():
    mesh = Mesh()
    step = 12.5
    z = RAIL_START
    while z < RAIL_END - 0.1:
        for side in (-1.0, 1.0):
            x = side * 1.5
            mesh.Rod((x, RailY(z), z), (x, RailY(z + step), z + step), 0.22, sides=6)
            mesh.Rod((side * 3.4, RailY(z) - 0.5, z), (side * 3.4, RailY(z + step) - 0.5, z + step), 0.3, sides=6)
        mesh.Rod((-3.4, RailY(z) - 0.5, z), (3.4, RailY(z) - 0.5, z), 0.22, sides=6)
        """A coil of the catapult"""
        points = []
        for i in range(13):
            angle = math.pi * (-0.16 + 1.32 * i / 12)
            points.append((3.4 * math.cos(angle), RailY(z) + 1.5 + 3.4 * math.sin(angle), z))
        for a, b in zip(points, points[1:]):
            mesh.Rod(a, b, 0.2, sides=6)
        z += step

    """The mast with the dish that listens to the Earth"""
    x, z = -132.0, -40.0
    ground = Drop(x, z)
    for dx, dz in ((-3.0, -3.0), (3.0, -3.0), (3.0, 3.0), (-3.0, 3.0)):
        mesh.Rod((x + dx, ground - 2.0, z + dz), (x + dx * 0.25, ground + 34.0, z + dz * 0.25), 0.28, sides=6, endRadius=0.16)
    for level in range(1, 7):
        t = level / 7.0
        size = 3.0 - 2.25 * t
        ring = [(x - size, ground + 34.0 * t, z - size), (x + size, ground + 34.0 * t, z - size), (x + size, ground + 34.0 * t, z + size), (x - size, ground + 34.0 * t, z + size)]
        for a, b in zip(ring, ring[1:] + ring[:1]):
            mesh.Rod(a, b, 0.1, sides=5)
    center = (x, ground + 37.0, z)
    axis = (0.0, math.sin(math.radians(15.0)), math.cos(math.radians(15.0)))
    side, other = (1.0, 0.0, 0.0), (0.0, axis[2], -axis[1])

    def DishPoint(i, j):
        r = 8.5 * j / 5.0
        angle = 2.0 * math.pi * i / 24
        depth = 2.4 * (j / 5.0) ** 2
        return tuple(center[k] + axis[k] * depth + (side[k] * math.cos(angle) + other[k] * math.sin(angle)) * r for k in range(3))

    for i in range(24):
        for j in range(5):
            points = [DishPoint(i, j), DishPoint(i + 1, j), DishPoint(i + 1, j + 1), DishPoint(i, j + 1)]
            uvs = [(i * 0.5, j), (i * 0.5 + 0.5, j), (i * 0.5 + 0.5, j + 1), (i * 0.5, j + 1)]
            mesh.Quad(points, uvs)
            mesh.Quad(points[::-1], uvs[::-1])

    for row in range(5):
        for column in range(4):
            px, pz = 62.0 + column * 17.0, -66.0 + row * 19.0
            ground = Drop(px, pz)
            mesh.Rod((px, ground - 1.0, pz), (px, ground + 3.2, pz), 0.25, sides=6)
            tilt = lambda p, px=px, pz=pz, ground=ground: (px + p[0], ground + 3.4 + p[1] * 0.82 + p[2] * 0.57, pz + p[2] * 0.82 - p[1] * 0.57)
            mesh.Box((-7.0, -0.12, -4.0), (7.0, 0.12, 4.0), transform=tilt)
    return mesh


def BaseLights():
    mesh = Mesh()
    z = RAIL_START
    while z < RAIL_END - 0.1:
        for side in (-1.0, 1.0):
            mesh.Box((side * 3.15 - 0.12, RailY(z) + 2.2, z - 0.28), (side * 3.15 + 0.12, RailY(z) + 2.7, z + 0.28))
        z += 12.5
    for x, z, radius in DOMES:
        ground = Drop(x, z)
        for i in range(12):
            angle = 2.0 * math.pi * i / 12
            px, pz = x + radius * 0.985 * math.sin(angle), z + radius * 0.985 * math.cos(angle)
            mesh.Box((px - 0.45, ground + 1.8, pz - 0.45), (px + 0.45, ground + 2.5, pz + 0.45))
    for x in (-10.0, 10.0):
        mesh.Box((x - 0.4, Drop(x, RAIL_START) + 15.0, RAIL_START - 0.2), (x + 0.4, Drop(x, RAIL_START) + 16.0, RAIL_START + 0.3))
    mesh.Box((-132.4, Drop(-132, -40) + 45.6, -40.4), (-131.6, Drop(-132, -40) + 46.4, -39.6))
    return mesh


if __name__ == "__main__":
    for name, build in (("capsule_shell", Shell), ("capsule_hatch", Hatch), ("capsule_window", WindowFrame), ("capsule_plasma", Plasma),
                        ("parachute_canopy", Canopy), ("parachute_lines", CanopyLines), ("cloth", Cloth), ("cord", Cord),
                        ("base_stone", BaseStone), ("base_metal", BaseMetal), ("base_lights", BaseLights)):
        mesh = build()
        mesh.Save(name)
        print(f"{name}: {len(mesh.faces)} triangles")
