"""Generates models of building parts of the Base mod: Resources/Mods/Base/Resources/Voidworks/Models/Building/*.obj

    python Tools/build_structure_models.py

One file is one mesh with one material, see "visuals" in Building/Parts.json of the mod. The origin is the part center,
meters, UV - meters as well. Part axes: +Y up, a wall lies in XY, roofs and stairs rise towards +Z, a gable towards +X."""

import math
import os
import random

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Mods", "Base", "Resources", "Voidworks", "Models", "Building")


def Sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def Cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def Normalized(v):
    length = math.sqrt(sum(x * x for x in v)) or 1.0
    return (v[0] / length, v[1] / length, v[2] / length)


class Mesh:
    def __init__(self):
        self.positions, self.uvs, self.normals, self.faces = [], [], [], []

    def Quad(self, points, uvs, normals=None):
        if normals is None:
            normals = [Normalized(Cross(Sub(points[1], points[0]), Sub(points[2], points[0])))] * len(points)
        first = len(self.positions) + 1
        self.positions += points
        self.uvs += uvs
        self.normals += normals
        self.faces += [(first, first + i, first + i + 1) for i in range(1, len(points) - 1)]

    def Box(self, low, high, bevel=0.0, transform=lambda p: p, shift=0.0):
        """bevel - the share of the top face narrowing, as of a roughly hewn stone"""
        (x0, y0, z0), (x1, y1, z1) = low, high
        b = bevel
        top = [(x0 + b, y1, z0 + b), (x0 + b, y1, z1 - b), (x1 - b, y1, z1 - b), (x1 - b, y1, z0 + b)]
        bottom = [(x0 + b, y0, z0 + b), (x1 - b, y0, z0 + b), (x1 - b, y0, z1 - b), (x0 + b, y0, z1 - b)]
        levels = [(y0, b), (y0 + b, 0.0), (y1 - b, 0.0), (y1, b)] if b > 0.0 else [(y0, 0.0), (y1, 0.0)]
        faces = [(top, 0, 2), (bottom, 0, 2)]
        for (ya, ba), (yb, bb) in zip(levels, levels[1:]):
            faces += [
                ([(x0 + ba, ya, z1 - ba), (x1 - ba, ya, z1 - ba), (x1 - bb, yb, z1 - bb), (x0 + bb, yb, z1 - bb)], 0, 1),
                ([(x1 - ba, ya, z0 + ba), (x0 + ba, ya, z0 + ba), (x0 + bb, yb, z0 + bb), (x1 - bb, yb, z0 + bb)], 0, 1),
                ([(x1 - ba, ya, z1 - ba), (x1 - ba, ya, z0 + ba), (x1 - bb, yb, z0 + bb), (x1 - bb, yb, z1 - bb)], 2, 1),
                ([(x0 + ba, ya, z0 + ba), (x0 + ba, ya, z1 - ba), (x0 + bb, yb, z1 - bb), (x0 + bb, yb, z0 + bb)], 2, 1),
            ]
        for points, u, v in faces:
            self.Quad([transform(p) for p in points], [(p[u] + shift, p[v] + shift * 0.7) for p in points])

    def Rod(self, start, end, radius, sides=7, endRadius=None, shift=0.0):
        """A log or a stick: the bark texture runs along the axis"""
        endRadius = radius if endRadius is None else endRadius
        axis = Normalized(Sub(end, start))
        length = math.sqrt(sum(x * x for x in Sub(end, start)))
        helper = (0.0, 0.0, 1.0) if abs(axis[2]) < 0.9 else (1.0, 0.0, 0.0)
        side = Normalized(Cross(helper, axis))
        other = Cross(axis, side)

        def Ring(center, ringRadius):
            result = []
            for i in range(sides + 1):
                angle = 2.0 * math.pi * i / sides
                normal = tuple(side[k] * math.cos(angle) + other[k] * math.sin(angle) for k in range(3))
                result.append((tuple(center[k] + normal[k] * ringRadius for k in range(3)), normal))
            return result

        low, high = Ring(start, radius), Ring(end, endRadius)
        around = max(2.0 * math.pi * radius, 0.15)
        for i in range(sides):
            self.Quad(
                [low[i][0], low[i + 1][0], high[i + 1][0], high[i][0]],
                [(shift + around * i / sides, shift), (shift + around * (i + 1) / sides, shift),
                 (shift + around * (i + 1) / sides, shift + length), (shift + around * i / sides, shift + length)],
                [low[i][1], low[i + 1][1], high[i + 1][1], high[i][1]])
        for ring, direction in ((low, -1.0), (high, 1.0)):
            points = [point for point, _ in ring[:-1]]
            uvs = [(0.04 * math.cos(2.0 * math.pi * i / sides), 0.04 * math.sin(2.0 * math.pi * i / sides)) for i in range(sides)]
            if direction < 0.0:
                points, uvs = points[::-1], uvs[::-1]
            self.Quad(points, uvs)

    def Save(self, name):
        """The engine imports models into left-handed axes: Z is written negated"""
        os.makedirs(OUTPUT, exist_ok=True)
        with open(os.path.join(OUTPUT, name + ".obj"), "w", newline="\n") as file:
            file.write(f"o {name}\n")
            for x, y, z in self.positions:
                file.write("v %.5f %.5f %.5f\n" % (x, y, -z))
            for uv in self.uvs:
                file.write("vt %.5f %.5f\n" % uv)
            for x, y, z in self.normals:
                file.write("vn %.4f %.4f %.4f\n" % (x, y, -z))
            for face in self.faces:
                file.write("f " + " ".join(f"{i}/{i}/{i}" for i in reversed(face)) + "\n")


def StoneLayer(low, high, columns, seed):
    """A layer of stones filling the box, columns - stones along X of every row"""
    rng = random.Random(seed)
    mesh = Mesh()
    depth = (high[2] - low[2]) / len(columns)
    gap = 0.008
    for row, count in enumerate(columns):
        cuts = [0.0] + sorted((i + rng.uniform(-0.18, 0.18)) / count for i in range(1, count)) + [1.0]
        for a, b in zip(cuts, cuts[1:]):
            x0, x1 = low[0] + (high[0] - low[0]) * a, low[0] + (high[0] - low[0]) * b
            z0, z1 = low[2] + depth * row, low[2] + depth * (row + 1)
            inset = rng.uniform(0.0, 0.012)
            mesh.Box((x0 + gap + inset, low[1] + gap, z0 + gap + inset), (x1 - gap - inset, high[1], z1 - gap - inset),
                     bevel=0.025, shift=rng.uniform(0.0, 3.0))
    return mesh


def WickerRows(levels, left, right, seed, radius=0.022):
    """Rods woven around three uprights: every next row passes them from the other side"""
    rng = random.Random(seed)
    mesh = Mesh()
    for index, y in levels:
        bend = 0.028 if index % 2 == 0 else -0.028
        x0, x1 = left(y), right(y)
        if x1 - x0 < 0.08:
            continue
        points = [(x0 + (x1 - x0) * t, y + rng.uniform(-0.006, 0.006), bend * side) for t, side in ((0.0, 1), (0.25, 0), (0.5, -1), (0.75, 0), (1.0, 1))]
        for a, b in zip(points, points[1:]):
            mesh.Rod(a, b, radius * rng.uniform(0.85, 1.15), sides=5, shift=rng.uniform(0.0, 2.0))
    return mesh


def Rods(rods, sides=7):
    mesh = Mesh()
    for index, (start, end, radius) in enumerate(rods):
        mesh.Rod(start, end, radius, sides=sides, shift=index * 0.37)
    return mesh


def Slope(p):
    """(x, height over the slope, 0..1 along the slope) -> the part space: the slope rises along +Z"""
    x, height, t = p
    return (x, -0.5 + t + height * math.sqrt(0.5), -0.5 + t - height * math.sqrt(0.5))


def ThatchLayers(start, end, count, seed):
    """Overlapping bundles of straw across the slope"""
    rng = random.Random(seed)
    mesh = Mesh()
    for i in range(count):
        t0 = start + (end - start) * i / count
        t1 = start + (end - start) * (i + 1) / count
        strips = 4
        for s in range(strips):
            x0, x1 = -0.5 + s / strips, -0.5 + (s + 1) / strips
            lift = rng.uniform(0.0, 0.015)
            low = [(x0, 0.02, t0 - 0.05), (x1, 0.02, t0 - 0.05), (x1, 0.02, t1), (x0, 0.02, t1)]
            high = [(x0, 0.13 + lift, t0 - 0.06), (x1, 0.13 + lift, t0 - 0.06), (x1, 0.06, t1 + 0.02), (x0, 0.06, t1 + 0.02)]
            shift = rng.uniform(0.0, 4.0)

            def Face(points):
                mesh.Quad([Slope(p) for p in points], [(p[0] + shift, p[2] * 1.41 + shift) for p in points])

            Face([high[0], high[3], high[2], high[1]])
            Face([low[0], low[1], low[2], low[3]])
            Face([low[0], high[0], high[1], low[1]])
            Face([low[1], high[1], high[2], low[2]])
            Face([low[3], low[2], high[2], high[3]])
            Face([low[0], low[3], high[3], high[0]])
    return mesh


def Merge(*meshes):
    result = Mesh()
    for mesh in meshes:
        offset = len(result.positions)
        result.positions += mesh.positions
        result.uvs += mesh.uvs
        result.normals += mesh.normals
        result.faces += [tuple(i + offset for i in face) for face in mesh.faces]
    return result


def Planks(low, high, count, along, seed):
    """A wall of boards stacked along Y (along = 1) or laid along Z (along = 2)"""
    rng = random.Random(seed)
    mesh = Mesh()
    size = (high[along] - low[along]) / count
    for i in range(count):
        a, b = list(low), list(high)
        a[along], b[along] = low[along] + size * i + 0.003, low[along] + size * (i + 1) - 0.003
        mesh.Box(tuple(a), tuple(b), bevel=0.006, shift=rng.uniform(0.0, 3.0))
    # the grain of the texture runs along V, the boards lie horizontally
    mesh.uvs = [(v, u) for u, v in mesh.uvs]
    return mesh


def BuildChest():
    """0.75 x 0.5 x 0.5, the front looks towards -Z, the lid turns around the line y = 0.12, z = 0.24"""
    x, y, z, t, top = 0.36, 0.25, 0.23, 0.03, 0.12
    posts = [((sx * (x - 0.01), -y, sz * (z - 0.01)), (sx * (x - 0.01), top, sz * (z - 0.01)), 0.03) for sx in (-1, 1) for sz in (-1, 1)]
    Rods(posts, sides=6).Save("chest_frame")
    Merge(
        Planks((-x, -y + 0.02, -z), (x, top, -z + t), 3, 1, 30), Planks((-x, -y + 0.02, z - t), (x, top, z), 3, 1, 31),
        Planks((-x, -y + 0.02, -z + t), (-x + t, top, z - t), 3, 1, 32), Planks((x - t, -y + 0.02, -z + t), (x, top, z - t), 3, 1, 33),
        Planks((-x, -y + 0.02, -z), (x, -y + 0.05, z), 4, 2, 34)).Save("chest_body")
    lid = Planks((-x - 0.015, top + 0.005, -z - 0.02), (x + 0.015, top + 0.05, z + 0.01), 4, 2, 35)
    for side in (-0.24, 0.24):
        lid.Box((side - 0.035, top + 0.05, -z - 0.01), (side + 0.035, top + 0.085, z), bevel=0.008, shift=side)
    lid.Save("chest_lid")


def BuildFurnace():
    """A cell of stone with an opening towards -Z: the hearth is under the arch, the flue is at the back"""
    StoneLayer((-0.5, -0.5, -0.5), (0.5, -0.28, 0.5), [2, 3, 2], 40).Save("furnace_base")
    Merge(
        StoneLayer((-0.5, -0.28, -0.46), (-0.2, -0.06, 0.48), [1, 1, 1], 41), StoneLayer((-0.5, -0.06, -0.46), (-0.2, 0.14, 0.48), [1, 1, 1, 1], 42),
        StoneLayer((0.2, -0.28, -0.46), (0.5, -0.06, 0.48), [1, 1, 1, 1], 43), StoneLayer((0.2, -0.06, -0.46), (0.5, 0.14, 0.48), [1, 1, 1], 44),
        StoneLayer((-0.2, -0.28, 0.24), (0.2, 0.14, 0.48), [2], 45)).Save("furnace_walls")
    Merge(
        StoneLayer((-0.48, 0.14, -0.44), (0.48, 0.32, 0.46), [1, 2, 3], 46), StoneLayer((-0.36, 0.32, -0.1), (0.36, 0.42, 0.42), [2, 2], 47),
        StoneLayer((-0.17, 0.42, 0.06), (0.17, 0.5, 0.36), [1], 48)).Save("furnace_top")

    inside = Mesh()
    x, low, high, front, back = 0.195, -0.275, 0.135, -0.42, 0.235
    for points in (
            [(-x, low, back), (x, low, back), (x, high, back), (-x, high, back)],
            [(-x, low, front), (-x, low, back), (-x, high, back), (-x, high, front)],
            [(x, low, back), (x, low, front), (x, high, front), (x, high, back)],
            [(-x, high, front), (-x, high, back), (x, high, back), (x, high, front)],
            [(-x, low, back), (-x, low, front), (x, low, front), (x, low, back)]):
        points = points[::-1]
        inside.Quad(points, [(p[0] + p[2], p[1] + p[2]) for p in points])
    inside.Save("furnace_inside")


def BuildWoodpile():
    """1 x 1 x 0.5: rails over the ground, posts at the ends and rows of split logs between them, ends towards -Z"""
    Rods([((-0.48, -0.44, z), (0.48, -0.44, z), 0.045) for z in (-0.15, 0.15)]).Save("woodpile_rails")
    Rods([((x, -0.5, z), (x, 0.42, z), 0.028) for x in (-0.46, 0.46) for z in (-0.15, 0.15)], sides=6).Save("woodpile_frame")

    rng = random.Random(70)
    logs = []
    for row in range(5):
        count = 6 - row % 2
        for i in range(count):
            x = (i - (count - 1) * 0.5) * 0.148
            y = -0.33 + row * 0.128
            length = 0.22 + rng.uniform(-0.02, 0.03)
            logs.append(((x, y, -length), (x + rng.uniform(-0.008, 0.008), y, length), 0.072 * rng.uniform(0.9, 1.02)))
    Rods(logs, sides=8).Save("woodpile_logs")


def Revolve(profile, segments, seed, wobble):
    """A surface of revolution around Y: profile - (radius, height) from the axis outwards, the radius wobbles around the circle"""
    rng = random.Random(seed)
    scales = [1.0 + rng.uniform(-wobble, wobble) for _ in range(segments)]
    mesh = Mesh()

    def Point(index, angle):
        radius, height = profile[index]
        scale = scales[angle % segments]
        turn = 2.0 * math.pi * angle / segments
        return (radius * scale * math.cos(turn), height, radius * scale * math.sin(turn))

    def Normal(index, angle):
        before, after = profile[max(index - 1, 0)], profile[min(index + 1, len(profile) - 1)]
        dr, dy = after[0] - before[0], after[1] - before[1]
        turn = 2.0 * math.pi * angle / segments
        return Normalized((-dy * math.cos(turn), dr, -dy * math.sin(turn)))

    for i in range(len(profile) - 1):
        for a in range(segments):
            corners = [(i, a), (i, a + 1), (i + 1, a + 1), (i + 1, a)]
            points = [Point(index, angle) for index, angle in corners]
            normals = [Normal(index, angle) for index, angle in corners]
            uvs = [(2.0 * math.pi * profile[index][0] * angle / segments, profile[index][0] + profile[index][1]) for index, angle in corners]
            facing = Cross(Sub(points[2], points[0]), Sub(points[3], points[1]))
            if sum(facing[k] * normals[0][k] for k in range(3)) < 0.0:
                points, normals, uvs = points[::-1], normals[::-1], uvs[::-1]
            mesh.Quad(points, uvs, normals)
    return mesh


def BuildFiringPit():
    """A hollow in a bank of dug out earth, the ground is at y = -0.4: the part sinks 0.1 into it"""
    Revolve([(0.24, -0.41), (0.3, -0.3), (0.37, -0.22), (0.44, -0.27), (0.5, -0.43)], 24, 80, 0.06).Save("firing_pit_bank")
    Revolve([(0.0, -0.385), (0.2, -0.39), (0.27, -0.37)], 24, 81, 0.04).Save("firing_pit_ash")


def BuildCampfire():
    """A ring of stones around a cone of sticks, the ground is at y = -0.22: the part sinks 0.03 into it"""
    ground = -0.22
    Revolve([(0.0, ground + 0.006), (0.24, ground + 0.004), (0.3, ground - 0.005)], 20, 90, 0.08).Save("campfire_ash")

    rng = random.Random(91)
    stones = Mesh()
    count = 9
    for i in range(count):
        angle = 2.0 * math.pi * (i + rng.uniform(-0.15, 0.15)) / count
        radius = 0.36 + rng.uniform(-0.02, 0.02)
        x, y, z = 0.05 * rng.uniform(0.85, 1.2), 0.045 * rng.uniform(0.8, 1.2), 0.065 * rng.uniform(0.85, 1.2)
        center = (radius * math.cos(angle), ground + y * 0.8, radius * math.sin(angle))

        def Place(p, angle=angle, center=center):
            return (center[0] + p[0] * math.cos(angle) - p[2] * math.sin(angle), center[1] + p[1],
                    center[2] + p[0] * math.sin(angle) + p[2] * math.cos(angle))

        stones.Box((-x, -y, -z), (x, y, z), bevel=0.025, transform=Place, shift=rng.uniform(0.0, 3.0))
    stones.Save("campfire_stones")

    sticks = []
    for i in range(6):
        angle = 2.0 * math.pi * (i + rng.uniform(-0.2, 0.2)) / 6
        foot = 0.2 + rng.uniform(-0.02, 0.03)
        sticks.append(((foot * math.cos(angle), ground + 0.02, foot * math.sin(angle)),
                       (0.03 * math.cos(angle + 2.5), ground + 0.3, 0.03 * math.sin(angle + 2.5)), 0.022 * rng.uniform(0.85, 1.15)))
    Rods(sticks, sides=6).Save("campfire_wood")


def BuildTorch():
    """A stick in the ground with a wrapped head, the ground is at y = -0.225: the part sinks 0.15 into it"""
    Rods([((0.0, -0.375, 0.0), (0.0, 0.26, 0.0), 0.018)], sides=6).Save("torch_stick")
    Rods([((0.0, 0.2, 0.0), (0.0, 0.345, 0.0), 0.036)], sides=8).Save("torch_head")


def BuildEmbers():
    """A heap of coals of the radius 0.26 on the plane y = 0: glowing ones and the burnt out ones over them"""
    rng = random.Random(60)

    def Heap(count, radius, height, size):
        mesh = Mesh()
        for i in range(count):
            distance = radius * math.sqrt((i + 0.5) / count)
            angle = i * 2.39996 + rng.uniform(-0.3, 0.3)
            center = (distance * math.cos(angle), height * (1.0 - (distance / radius) ** 2) + rng.uniform(-0.006, 0.006), distance * math.sin(angle))
            turn = rng.uniform(0.0, math.pi)
            tilt = rng.uniform(-0.5, 0.5)

            def Place(p):
                x, y = p[0] * math.cos(tilt) - p[1] * math.sin(tilt), p[0] * math.sin(tilt) + p[1] * math.cos(tilt)
                return (center[0] + x * math.cos(turn) - p[2] * math.sin(turn), center[1] + y, center[2] + x * math.sin(turn) + p[2] * math.cos(turn))

            x, y, z = (size * rng.uniform(0.7, 1.3) for _ in range(3))
            mesh.Box((-x, -y * 0.7, -z), (x, y * 0.7, z), bevel=size * 0.35, transform=Place, shift=rng.uniform(0.0, 3.0))
        return mesh

    Heap(70, 0.24, 0.035, 0.024).Save("embers_glow")
    Heap(46, 0.26, 0.05, 0.02).Save("embers_coal")


def Build():
    BuildChest()
    BuildFurnace()
    BuildWoodpile()
    BuildFiringPit()
    BuildCampfire()
    BuildTorch()
    BuildEmbers()

    third = 1.0 / 3.0
    StoneLayer((-0.5, -0.5, -0.5), (0.5, -0.5 + third, 0.5), [2, 3], 1).Save("foundation_bottom")
    StoneLayer((-0.5, -0.5 + third, -0.5), (0.5, -0.5 + 2 * third, 0.5), [3, 2], 2).Save("foundation_middle")
    StoneLayer((-0.5, -0.5 + 2 * third, -0.5), (0.5, 0.5, 0.5), [2, 2], 3).Save("foundation_top")
    StoneLayer((-0.25, -0.25, -0.25), (0.25, 0.25, 0.25), [1], 4).Save("stone_small")

    Rods([((0.0, -0.56, 0.0), (0.0, 0.56, 0.0), 0.1)], sides=9).Save("beam")

    uprights = [((-0.42, -0.5, 0.0), (-0.42, 0.5, 0.0), 0.035), ((0.0, -0.5, 0.0), (0.0, 0.5, 0.0), 0.03), ((0.42, -0.5, 0.0), (0.42, 0.5, 0.0), 0.035)]
    Rods(uprights, sides=6).Save("wicker_frame")
    rows = [(i, -0.47 + i * 0.052) for i in range(19)]
    Left, Right = (lambda y: -0.5), (lambda y: 0.5)
    WickerRows(rows[:10], Left, Right, 10).Save("wicker_lower")
    WickerRows(rows[10:], Left, Right, 11).Save("wicker_upper")

    window = [row for row in rows if not -0.16 < row[1] < 0.3]
    sides = [row for row in rows if -0.16 < row[1] < 0.3]
    Merge(WickerRows(window, Left, Right, 12), WickerRows(sides, Left, lambda y: -0.24, 13), WickerRows(sides, lambda y: 0.24, Right, 14)).Save("window_wicker")
    Rods([uprights[0], uprights[2], ((-0.24, -0.5, 0.0), (-0.24, 0.5, 0.0), 0.03), ((0.24, -0.5, 0.0), (0.24, 0.5, 0.0), 0.03),
          ((-0.26, -0.17, 0.0), (0.26, -0.17, 0.0), 0.035), ((-0.26, 0.3, 0.0), (0.26, 0.3, 0.0), 0.035)], sides=6).Save("window_frame")

    for i in range(4):
        y = -0.375 + i * 0.25
        overlap = 0.07 if i % 2 == 0 else 0.03
        Rods([((-0.5 - overlap, y, 0.0), (0.5 + overlap, y, 0.0), 0.13)], sides=9).Save(f"log_wall_{i}")

    Rods([((-0.5, -0.06, z), (0.5, -0.06, z), 0.05) for z in (-0.32, 0.32)]).Save("floor_joists")
    for name, first in (("floor_planks_a", 0), ("floor_planks_b", 3)):
        mesh = Mesh()
        for i in range(first, first + 3):
            x = -0.5 + i / 6.0
            mesh.Box((x + 0.006, -0.02, -0.5), (x + 1.0 / 6.0 - 0.006, 0.04, 0.5), bevel=0.008,
                     transform=lambda p: p, shift=i * 0.31)
        mesh.Save(name)

    Rods([((-0.5, -1.0, 0.0), (-0.5, 1.0, 0.0), 0.05), ((0.5, -1.0, 0.0), (0.5, 1.0, 0.0), 0.05), ((-0.5, 0.97, 0.0), (0.5, 0.97, 0.0), 0.05)]).Save("door_frame")
    leaf = [((-0.43, -0.96, 0.0), (-0.43, 0.9, 0.0), 0.03), ((0.42, -0.96, 0.0), (0.42, 0.9, 0.0), 0.03), ((0.0, -0.96, 0.0), (0.0, 0.9, 0.0), 0.025)]
    Rods(leaf, sides=6).Save("door_leaf_frame")
    WickerRows([(i, -0.93 + i * 0.052) for i in range(35)], lambda y: -0.45, lambda y: 0.44, 15).Save("door_leaf_wicker")

    rafters = [(Slope((x, -0.03, -0.04)), Slope((x, -0.03, 1.04)), 0.035) for x in (-0.36, 0.36)]
    rafters += [(Slope((-0.5, 0.01, t)), Slope((0.5, 0.01, t)), 0.02) for t in (0.2, 0.5, 0.8)]
    Rods(rafters, sides=6).Save("roof_frame")
    ThatchLayers(0.0, 0.5, 2, 16).Save("roof_thatch_lower")
    ThatchLayers(0.5, 1.0, 2, 17).Save("roof_thatch_upper")

    Rods([((-0.5, -0.5, 0.0), (0.5, 0.5, 0.0), 0.035), ((0.42, -0.5, 0.0), (0.42, 0.42, 0.0), 0.035), ((0.0, -0.5, 0.0), (0.0, 0.0, 0.0), 0.03)], sides=6).Save("gable_frame")
    WickerRows(rows, lambda y: y + 0.03, Right, 18).Save("gable_wicker")

    Rods([((x, -0.45, -0.5), (x, 0.3, 0.45), 0.05) for x in (-0.36, 0.36)]).Save("stairs_frame")
    for i in range(4):
        mesh = Mesh()
        z, y = -0.5 + i * 0.25, -0.25 + i * 0.25
        mesh.Box((-0.48, y - 0.07, z), (0.48, y, z + 0.27), bevel=0.01, shift=i * 0.43)
        mesh.Save(f"stairs_step_{i}")


if __name__ == "__main__":
    Build()
    print("models:", len(os.listdir(OUTPUT)))
