"""Building (Building.as): placing and dismantling parts with the mallet, support, sharing between players and saving."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchClient, LaunchHost, LeafAngles, Objects, Port, WaitLoaded, WaitSpawned

STRUCTURE_PATTERN = re.compile(r"parts (\d+), unfinished (\d+), on the ground (\d+), weakest support (-?\d+)")


def Structures(engine):
    """[(parts, unfinished, grounded, weakest support)] of every structure"""
    return [tuple(int(value) for value in match) for match in STRUCTURE_PATTERN.findall(engine.Console("structures"))]


def Build(session, engine, *parts):
    for part in parts:
        output = engine.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        engine.WaitFrames(2)


def StartSite(session, engine, forward=6):
    """A new structure with the foundation in the cell (0, 0, 0), in part units a cell is 8"""
    before = len(Structures(engine))
    engine.Console(f"build_site {forward}")
    Build(session, engine, "foundation 4 4 4")
    session.Eventually(lambda: len(Structures(engine)) == before + 1, timeout=10, message="the structure did not appear")


def Hut(session, engine):
    """3 x 4 cells, the door looks at the player"""
    StartSite(session, engine)
    Build(session, engine, *[f"foundation {4 + 8 * x} 4 {4 + 8 * z}" for z in range(4) for x in range(3) if x or z])
    Build(session, engine, "wicker_wall 4 12 0", "door 12 16 0", "wicker_wall 20 12 0", "wicker_wall 4 20 0", "wicker_wall 20 20 0",
          "stairs 12 4 -4")
    for z in range(4, 36, 8):
        Build(session, engine, f"log_wall 0 12 {z} 1", f"log_wall 24 12 {z} 1", f"wicker_wall 0 20 {z} 1", f"wicker_window 24 20 {z} 1")
    Build(session, engine, *[f"wicker_wall {x} {y} 32" for y in (12, 20) for x in (4, 12, 20)])
    for z in range(4, 36, 8):
        Build(session, engine, f"roof 4 28 {z} 1", f"roof 20 28 {z} 3", f"floor 12 32 {z}")
    for z in (0, 32):
        Build(session, engine, f"gable 4 28 {z}", f"gable 20 28 {z} 2", f"wicker_wall 12 28 {z}")


def CountItem(engine, name):
    return sum(int(count) for count in re.findall(name + r" x(\d+)", engine.Console("inventory")))


@scenario(timeout=300, tags=["voidworks", "build", "input"], project=PROJECT, scene=PLANET)
def BuildWithMallet(session):
    """Real input: the frame with the right button, materials with the left one, X takes everything back"""
    host = LaunchHost(session, Port())
    host.Console("give mallet")
    host.Console("give stone 10")
    session.Eventually(lambda: CountItem(host, "stone") == 10, timeout=10, message="no materials")
    host.Key("_1")

    session.Step("place the frame")
    host.Drag(0, 250, frames=4)
    host.WaitSeconds(1.0)
    host.Mouse("right", seconds=0.05)
    session.Eventually(lambda: Structures(host) == [(1, 1, 1, 50)], timeout=10, message="no frame on the ground")
    session.Expect(CountItem(host, "stone") == 9, "the frame did not take a stone")

    session.Step("finish it")
    host.Mouse("left", seconds=2.5)
    session.Eventually(lambda: Structures(host) == [(1, 0, 1, 100)], timeout=10, message="the part is not finished")
    session.Expect(CountItem(host, "stone") == 4, f"wrong amount of stones is left: {CountItem(host, 'stone')}")
    session.Screenshot("host", "finished")

    session.Step("take it apart")
    host.Key("X", seconds=3.0)
    session.Eventually(lambda: not Structures(host), timeout=10, message="the part is still here")
    session.Expect(CountItem(host, "stone") == 10, "dismantling lost materials")

    session.Step("undo the placement")
    host.Mouse("right", seconds=0.05)
    session.Eventually(lambda: Structures(host) == [(1, 1, 1, 50)], timeout=10, message="no second frame")
    host.Mouse("left", seconds=1.0)
    host.Key("U")
    session.Eventually(lambda: not Structures(host), timeout=10, message="the placement is not undone")
    session.Expect(CountItem(host, "stone") == 10, "the undo lost materials")


@scenario(timeout=420, tags=["voidworks", "build", "network", "save"], project=PROJECT, scene=PLANET)
def StructuresAreSharedAndSaved(session):
    port = Port()
    host = LaunchHost(session, port)

    session.Step("the host builds a hut")
    Hut(session, host)
    expected = session.Eventually(lambda: Structures(host)[0][0] > 50 and Structures(host), timeout=10, message="the hut is not finished")
    session.Expect(len(expected) == 1 and expected[0][1] == 0 and expected[0][3] > 0, f"wrong hut: {expected}")

    session.Step("a late client sees the same")
    client = LaunchClient(session, port)
    session.Eventually(lambda: Structures(client) == expected, timeout=20, message="the client sees another hut")
    client.WaitSeconds(2.0)
    session.Screenshot("client", "hut")

    session.Step("the client builds, the host sees it")
    Build(session, client, "stone_small 6 10 14")
    session.Eventually(lambda: Structures(host)[0][0] == expected[0][0] + 1 and Structures(host) == Structures(client), timeout=10,
                       message="the part of the client is not shared")
    expected = Structures(host)

    session.Step("save and load")
    existing = set(re.findall(r"^(\w+)  -  ", host.Console("world_list"), re.MULTILINE))
    host.Console("world_save")
    host.WaitFlag("world.saved", timeout=30)
    slot = (set(re.findall(r"^(\w+)  -  ", host.Console("world_list"), re.MULTILINE)) - existing).pop()
    try:
        host.Console(f"world_load {slot}")
        host.WaitFlag("player.spawned", value=False)
        WaitSpawned(host)
        session.Eventually(lambda: Structures(host) == expected, timeout=20, message="the save lost the hut")
    finally:
        host.Console(f"world_delete {slot}")


@scenario(timeout=300, tags=["voidworks", "build"], project=PROJECT, scene=PLANET)
def WalkIntoTheHut(session):
    """Collisions: the closed door stops the player, the open one does not; the leaf swings open and closed"""
    host = LaunchHost(session, Port())
    Hut(session, host)
    host.WaitSeconds(1.5)

    def DistanceToHut():
        match = re.search(r"player at (\S+) (\S+) (\S+)", host.Console("structures"))
        session.Expect(match, "no position of the player in the 'structures' output")
        return float(match.group(3))

    session.Step("the closed door")
    host.Key("D", seconds=0.3)
    host.Key("W", seconds=2.0)
    host.WaitSeconds(0.3)
    outside = DistanceToHut()
    session.Expect(-1.2 < outside < 0.0, f"the player did not stop at the door: {outside}")
    session.Expect(LeafAngles(host) == [0], f"the door leaf is not closed: {LeafAngles(host)}")

    session.Step("open and enter")
    host.Key("E")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "door")
    host.Key("W", seconds=0.6)
    host.WaitSeconds(0.3)
    session.Screenshot("host", "inside")
    session.Expect(DistanceToHut() > 1.0, f"the player did not enter: {DistanceToHut()}")
    session.Eventually(lambda: LeafAngles(host) == [90], timeout=5, message="the door leaf did not open")

    session.Step("leave")
    host.Key("S", seconds=1.0)
    host.WaitSeconds(0.3)
    session.Expect(DistanceToHut() < -0.5, f"the player is stuck in the door: {DistanceToHut()}")

    session.Step("close")
    output = host.Console("door close")
    session.Expect(output.endswith("closes"), f"door close: {output}")
    session.Eventually(lambda: LeafAngles(host) == [0], timeout=5, message="the door leaf did not close")
    session.Screenshot("host", "closed")


@scenario(timeout=300, tags=["voidworks", "build"], project=PROJECT, scene=PLANET)
def CollapseWithoutSupport(session):
    """Digging under the only support brings the structure down, part of materials stays on the ground"""
    host = LaunchHost(session, Port())
    WaitLoaded(session, host)

    session.Step("a post with a branch")
    StartSite(session, host)
    Build(session, host, "beam 0 12 0", "beam 0 20 0", "beam 4 24 0 9", "log_wall 4 28 0")
    session.Eventually(lambda: Structures(host)[0][:3] == (5, 0, 1), timeout=10, message=f"wrong structure: {Structures(host)}")

    session.Step("a part in the air is refused")
    session.Expect(host.Console("build stone_small 60 60 60") == "no support", "a part hangs in the air")

    session.Step("a shallow pit beside it does no harm")
    host.Console("dig 6 4 1.6 2 4")
    host.WaitSeconds(4.0)
    session.Expect(Structures(host)[0][:3] == (5, 0, 1), f"digging nearby broke the structure: {Structures(host)}")

    session.Step("dig the ground away")
    itemsBefore = Objects(host, "20")[2]
    host.Console("dig 6 0 1.6 3 30")
    session.Eventually(lambda: not Structures(host), timeout=20, message="the structure hangs over the pit")
    session.Eventually(lambda: Objects(host, "20")[2] > itemsBefore, timeout=10, message="no materials are left")


@scenario(timeout=420, tags=["voidworks", "build", "performance"], project=PROJECT, scene=PLANET)
def BigStructure(session):
    """Hundreds of parts: an added part must not freeze the game, a late client gets everything"""
    port = Port()
    host = LaunchHost(session, port)
    StartSite(session, host, 10)
    for x in range(16):
        Build(session, host, *[f"foundation {4 + 8 * x} 4 {4 + 8 * z}" for z in range(16) if x or z])
    for y in range(12, 76, 8):
        Build(session, host, *[f"log_wall {4 + 8 * i} {y} {side}" for i in range(16) for side in (0, 128)])
        Build(session, host, *[f"log_wall {side} {y} {4 + 8 * i} 1" for i in range(16) for side in (0, 128)])

    session.Eventually(lambda: Structures(host)[0][0] == 768, timeout=20, message=f"parts are lost: {Structures(host)}")
    host.WaitSeconds(2.0)
    session.Screenshot("host", "big")

    client = LaunchClient(session, port)
    session.Eventually(lambda: Structures(client) == Structures(host), timeout=30, message="the client did not get the structure")
