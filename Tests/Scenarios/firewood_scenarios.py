"""Wet firewood (Drying.as): it does not light a fire, dries by a burning one, in a woodpile and in the furnace."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchHost, Port

FULL = 1000000


def Logs(engine):
    """[(count, moisture 0..1)] of the stacks of logs in the inventory"""
    return [(int(count), int(moisture or 0) / FULL) for count, moisture in re.findall(r"\blog x(\d+)(?: moisture (\d+))?", engine.Console("inventory"))]


def PileMoisture(engine):
    """Percents of the first stack in the nearest woodpile, 0 - dry"""
    match = re.search(r"log x\d+(?: wet (\d+)%)?", engine.Console("block woodpile"))
    return int(match.group(1) or 0) if match else None


def Slot(engine, item):
    return [stack.split(" x")[0] for stack in engine.Console("inventory").split(", ")].index(item)


def Build(session, engine, *parts):
    for part in parts:
        output = engine.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        engine.WaitFrames(3)


@scenario(timeout=420, tags=["voidworks", "firewood"], project=PROJECT, scene=PLANET)
def WetLogsDryByTheFire(session):
    host = LaunchHost(session, Port())

    session.Step("wet and dry logs are different stacks")
    host.Console("give log 2 fresh")
    host.Console("give log 1")
    session.Eventually(lambda: sorted(Logs(host)) == [(1, 0.0), (2, 1.0)], timeout=10, message=f"wrong stacks: {Logs(host)}")

    session.Step("logs on the ground by a campfire dry")
    host.Console("give campfire")
    session.Eventually(lambda: "campfire" in host.Console("inventory"), timeout=10, message="no campfire")
    host.Drag(0, 370, frames=4)
    host.WaitSeconds(0.5)
    host.Console("use campfire")
    session.Eventually(lambda: "campfire" not in host.Console("inventory"), timeout=10, message="the campfire is not placed")
    host.Drag(400, 0, frames=4)
    host.WaitSeconds(0.5)
    host.Key("Q")
    host.Key("Q")
    session.Eventually(lambda: Logs(host) == [(1, 0.0)], timeout=10, message=f"wet logs are not on the ground: {Logs(host)}")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "wet")
    host.Console("god on")
    host.Console("timescale 30")
    host.WaitSeconds(16.0)
    host.Console("timescale 1")
    host.WaitSeconds(1.5)
    session.Screenshot("host", "drying")
    for _ in range(3):
        host.Key("E")
        host.WaitSeconds(0.5)
    logs = Logs(host)
    moisture = max(value for _, value in logs)
    session.Expect(sum(count for count, _ in logs) == 3, f"logs are not picked up: {host.Console('inventory')}")
    session.Expect(0.2 < moisture < 0.75, f"480 of 900 s by the fire left {moisture}")


@scenario(timeout=420, tags=["voidworks", "firewood", "blocks"], project=PROJECT, scene=PLANET)
def WoodpileAndFurnace(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("build_site 3")
    Build(session, host, "foundation 4 4 4")
    session.Eventually(lambda: host.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, host, "foundation -4 4 4", "foundation 12 4 4", "foundation 20 4 4", "foundation 28 4 4", "woodpile 4 12 4")

    session.Step("the pile takes only wood")
    host.Console("give log 8 fresh")
    host.Console("give stone 3")
    session.Eventually(lambda: "stone" in host.Console("inventory"), timeout=10, message="no stones")
    host.Console("block woodpile open")
    session.Eventually(lambda: "open, items:" in host.Console("block woodpile"), timeout=10, message="the pile did not open")
    host.Console(f"block woodpile move {Slot(host, 'stone')} 3000")
    # the stacks of logs lie in the first two slots
    for slot in range(2):
        host.Console(f"block woodpile move {slot} 3000")
        host.WaitSeconds(0.5)
    session.Expect(host.Console("block woodpile").endswith("items: log x4 wet 100% log x4 wet 100%"), f"wrong pile: {host.Console('block woodpile')}")
    session.Screenshot("host", "pile")

    session.Step("without a roof it dries slowly")
    host.Console("god on")
    host.Console("timescale 60")
    host.WaitSeconds(10.0)
    host.Console("timescale 1")
    host.WaitSeconds(1.5)
    opened = PileMoisture(host)
    session.Expect(94 <= opened <= 99, f"600 s under the sky: {opened}%")

    session.Step("a roof makes it faster")
    Build(session, host, "wicker_wall -4 12 0", "wicker_wall -4 12 8", "floor 4 16 4", "beam 0 12 0", "beam 8 12 0")
    host.Console("timescale 60")
    host.WaitSeconds(20.0)
    host.Console("timescale 1")
    host.WaitSeconds(1.5)
    roofed = PileMoisture(host)
    session.Expect(10 <= opened - roofed <= 24, f"1200 s under the roof: from {opened}% to {roofed}%")
    host.Console("block woodpile close")

    session.Step("wet wood does not light a furnace")
    Build(session, host, "furnace 28 12 4")
    for item in ("log 2 fresh", "flint 1", "fiber 3", "stick 20"):
        host.Console(f"give {item}")
    session.Eventually(lambda: "stick" in host.Console("inventory"), timeout=10, message="no sticks")
    host.Console("block furnace fuel log 2")
    session.Eventually(lambda: "fuel 720" in host.Console("block furnace"), timeout=10, message=f"wrong fuel: {host.Console('block furnace')}")
    host.Console("block furnace light")
    host.WaitSeconds(0.7)
    session.Expect(", out," in host.Console("block furnace"), "wet wood is lit")
    session.Screenshot("host", "wet_fuel")

    session.Step("dry kindling helps")
    host.Console("block furnace fuel stick 10")
    host.WaitSeconds(0.5)
    host.Console("block furnace light")
    session.Eventually(lambda: ", lit," in host.Console("block furnace"), timeout=10, message=f"the kindling does not help: {host.Console('block furnace')}")


@scenario(timeout=300, tags=["voidworks", "firewood", "build", "input"], project=PROJECT, scene=PLANET)
def BuildingDoesNotDryLogs(session):
    """A log of a wall that has just been put up is still wet"""
    host = LaunchHost(session, Port())
    host.Console("build_site 2.5")
    Build(session, host, "foundation 4 4 4")
    session.Eventually(lambda: host.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, host, "log_wall 4 12 0")
    host.Console("give mallet")
    session.Eventually(lambda: "mallet" in host.Console("inventory"), timeout=10, message="no mallet")
    host.Key("_1")
    host.Drag(80, 190, frames=4)
    host.WaitSeconds(0.5)
    session.Screenshot("host", "aim")
    host.Key("X", seconds=1.0)
    session.Eventually(lambda: Logs(host), timeout=5, message=f"nothing is taken down: {host.Console('inventory')}")
    session.Expect(min(moisture for _, moisture in Logs(host)) > 0.95, f"the logs are dry: {Logs(host)}")
