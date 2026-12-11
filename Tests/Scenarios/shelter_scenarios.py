"""Shelter (Rooms.as, ShelterView.as): a closed room keeps the heat of the furnace and the wind outside."""

import math
import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchHost, Port

ROOM_PATTERN = re.compile(r"room: cells (\d+), loss ([\d.]+), leak ([\d.]+), draft loss ([\d.]+), heat ([\d.]+), furnaces (\d+), quality (\w+), "
                          r"warmth \+([\d.]+), wind (\d+)%")


def Build(session, engine, *parts):
    for part in parts:
        output = engine.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        engine.WaitFrames(3)


def Cabin(session, engine):
    """2 x 2 x 2 cells, open towards the player, the furnace is at the far wall, the panel above it is missing"""
    engine.Console("build_site 3")
    Build(session, engine, "foundation 4 4 4")
    session.Eventually(lambda: engine.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, engine, "foundation 12 4 4", "foundation 4 4 12", "foundation 12 4 12", "furnace 4 12 12", "stairs 4 4 -4")
    for z in (4, 12):
        Build(session, engine, *[f"log_wall {x} {y} {z} 1" for y in (12, 20) for x in (0, 16)], f"floor 4 24 {z}", f"floor 12 24 {z}")
    Build(session, engine, "log_wall 4 12 16", "log_wall 12 12 16", "log_wall 12 20 16")


def Room(session, engine):
    """(cells, loss, leak, draft loss, heat, furnaces, quality, warmth, wind)"""
    output = engine.Console("shelter")
    match = ROOM_PATTERN.search(output)
    session.Expect(match, f"there is no room: {output}")
    return tuple(value if index == 6 else float(value) for index, value in enumerate(match.groups()))


@scenario(timeout=300, tags=["voidworks", "build", "shelter"], project=PROJECT, scene=PLANET)
def ClosedRoomKeepsWarm(session):
    """Holes are found, the closed room is calm and warm, the open door lets the heat out, the wall stops the furnace"""
    host = LaunchHost(session, Port())
    host.Console("time 9")
    Cabin(session, host)

    session.Step("outside")
    session.Expect(host.Console("shelter").startswith("outside"), f"the player is outside: {host.Console('shelter')}")

    session.Step("holes")
    host.Key("D", seconds=0.15)
    host.Key("W", seconds=1.8)
    host.WaitSeconds(0.5)
    output = host.Console("shelter")
    session.Expect(output.startswith("open: hole in the wall"), f"no hole: {output}, {host.Console('structures')}")
    Build(session, host, "door 4 16 0", "log_wall 12 12 0", "log_wall 12 20 0")
    output = host.Console("shelter")
    session.Expect(output.startswith("open: hole in the wall, ahead"), f"wrong hole: {output}")
    Build(session, host, "log_wall 4 20 16")

    session.Step("the closed room")
    cells, loss, leak, _, heat, furnaces, quality, warmth, wind = Room(session, host)
    session.Expect(cells == 7 and furnaces == 1 and heat == 0.0, f"wrong room: {host.Console('shelter')}")
    session.Expect(quality == "tight" and warmth < 6.0 and wind < 5.0, f"wrong air: {host.Console('shelter')}")

    session.Step("heating")
    for line in ("give flint", "give fiber 2", "give log 3"):
        host.Console(line)
    host.WaitSeconds(0.5)
    host.Console("block fuel log 3")
    host.WaitSeconds(0.5)
    host.Console("block light")
    host.Console("timescale 30")
    session.Eventually(lambda: Room(session, host)[7] > 25.0, timeout=40, message=f"it is cold: {host.Console('shelter')}")
    host.Console("timescale 1")
    host.Console("vitals all 100")
    closed = Room(session, host)
    session.Expect("indoors +" in host.Console("vitals"), f"the player does not feel it: {host.Console('vitals')}")

    session.Step("the open door")
    host.Key("_9")
    host.Drag(1850, 0, frames=10)
    host.WaitSeconds(0.5)
    host.Key("E")
    session.Eventually(lambda: Room(session, host)[6] == "open", timeout=5, message="the door is closed")
    opened = Room(session, host)
    session.Expect(opened[7] < closed[7] - 2.0 and opened[8] > closed[8], f"the door changes nothing: {closed}, {opened}")
    session.Screenshot("host", "door")

    session.Step("behind the wall")
    host.Key("W", seconds=0.5)
    host.Key("D", seconds=0.4)
    host.WaitSeconds(1.0)
    vitals = host.Console("vitals")
    position = re.search(r"player at (\S+) (\S+) (\S+)", host.Console("structures"))
    distance = math.dist([float(value) for value in position.groups()], (0.5, 1.5, 1.5))
    session.Expect(distance < 4.5, f"the player is too far from the furnace: {position.group(0)}")
    session.Expect(host.Console("shelter").startswith("outside"), f"the player did not leave: {host.Console('shelter')}")
    session.Expect("fire" not in vitals and "indoors" not in vitals, f"the furnace warms through the wall: {vitals}")
