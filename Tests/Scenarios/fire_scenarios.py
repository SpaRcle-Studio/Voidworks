"""Fires are working blocks of structures (Blocks.as): a campfire and a torch are placed from the hand, every fire dries what lies
near it, a pit fires bricks, a fire next to a boulder heats it and water cracks it (TerrainObjects.as)."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, GotoHarvestable, LaunchHost, Objects, Port


def Give(session, engine, *items):
    for item in items:
        engine.Console(f"give {item}")
    last = items[-1].split()[0]
    session.Eventually(lambda: last in engine.Console("inventory"), timeout=10, message=f"no {last}")


def Slot(engine, item):
    """Everything is given into the first slots of the hotbar"""
    return [stack.split(" x")[0] for stack in engine.Console("inventory").split(", ")].index(item)


def Select(engine, item):
    engine.Key(f"_{Slot(engine, item) + 1}")
    engine.WaitSeconds(0.5)


def Moisture(engine, item):
    """0..1, None - there is no such item"""
    match = re.search(rf"\b{item} x\d+(?: moisture (\d+))?", engine.Console("inventory"))
    return int(match.group(1) or 0) / 1000000 if match else None


def Structures(engine):
    return int(re.search(r"structures: (\d+)", engine.Console("structures")).group(1))


def Build(session, engine, part):
    engine.Console("build_site 3")
    # build puts a new structure 0.6 m into the ground, the half of a cell up leaves the sink of the part
    output = engine.Console(f"build {part} 4 8 4")
    session.Expect(output.startswith("built"), f"build {part}: {output}")
    name = part.split()[0]
    session.Eventually(lambda: engine.Console(f"block {name}").startswith(name), timeout=10, message=f"no {name}")


def Light(session, engine, part, fuel):
    Give(session, engine, fuel, "flint 1", "fiber 3")
    engine.Console(f"block {part} fuel {fuel}")
    engine.WaitSeconds(0.5)
    engine.Console(f"block {part} light")
    session.Eventually(lambda: ", lit," in engine.Console(f"block {part}"), timeout=10, message=f"the {part} is not lit")


@scenario(timeout=300, tags=["voidworks", "blocks", "fire"], project=PROJECT, scene=PLANET)
def CampfireAndTorchAreStructures(session):
    host = LaunchHost(session, Port())
    host.Console("god on")
    Give(session, host, "campfire", "torch 2")

    session.Step("both are placed from the hand and burn at once")
    host.Drag(0, 250, frames=4)
    host.WaitSeconds(0.3)
    host.Console("use campfire")
    session.Eventually(lambda: "campfire" not in host.Console("inventory"), timeout=10, message="the campfire is not placed")
    host.Drag(400, 0, frames=4)
    host.WaitSeconds(0.3)
    host.Console("use torch")
    session.Eventually(lambda: "torch x1" in host.Console("inventory"), timeout=10, message="the torch is not placed")
    session.Expect(Structures(host) == 2, f"not two structures: {host.Console('structures')}")
    session.Expect(", lit," in host.Console("block campfire") and ", lit," in host.Console("block torch"), "the fires do not burn")
    host.WaitSeconds(1.0)
    session.Screenshot("host", "placed")

    session.Step("the torch burns away, the campfire stays")
    host.Console("timescale 100")
    session.Eventually(lambda: Structures(host) == 1, timeout=30, interval=1.0, message=f"the torch stays: {host.Console('structures')}")
    host.Console("timescale 1")
    session.Expect(host.Console("block campfire").startswith("campfire"), "the campfire is gone")


@scenario(timeout=300, tags=["voidworks", "pottery", "blocks", "fire"], project=PROJECT, scene=PLANET)
def ClayDriesByTheFurnace(session):
    """Not only a campfire dries the clay lying near it: any burning block does"""
    host = LaunchHost(session, Port())
    host.Console("god on")
    Build(session, host, "furnace")
    Light(session, host, "furnace", "log 3")
    Give(session, host, "pot_raw 1 fresh")
    session.Expect(Moisture(host, "pot_raw") == 1.0, f"the pot is not wet: {host.Console('inventory')}")

    session.Step("the pot lies by the burning furnace")
    # at the feet: the crosshair stays on the pot to pick it up
    host.Drag(0, 600, frames=6)
    Select(host, "pot_raw")
    host.Key("Q")
    session.Eventually(lambda: "pot_raw" not in host.Console("inventory"), timeout=10, message="the pot is not dropped")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "drying")

    session.Step("five minutes are enough, the air alone would take half an hour")
    host.Console("timescale 20")
    host.WaitSeconds(15.0)
    host.Console("timescale 1")
    host.Key("E")
    session.Eventually(lambda: Moisture(host, "pot_raw") is not None, timeout=10, message="the pot is not picked up")
    session.Expect(Moisture(host, "pot_raw") == 0.0, f"the pot is still wet: {host.Console('inventory')}")


@scenario(timeout=300, tags=["voidworks", "pottery", "blocks", "fire"], project=PROJECT, scene=PLANET)
def BricksAreFiredInPit(session):
    host = LaunchHost(session, Port())
    host.Console("god on")

    session.Step("a brick is molded wet")
    Give(session, host, "clay 1")
    host.Console("craft brick_raw")
    session.Eventually(lambda: Moisture(host, "brick_raw") == 1.0, timeout=10, message=f"no wet brick: {host.Console('inventory')}")
    Select(host, "brick_raw")
    host.Key("Q")
    session.Eventually(lambda: "brick_raw" not in host.Console("inventory"), timeout=10, message="the brick is not dropped")

    session.Step("four dry bricks are fired in the pit at once")
    Build(session, host, "firing_pit")
    Give(session, host, "brick_raw 4")
    host.Console("block firing_pit open")
    session.Eventually(lambda: "open" in host.Console("block firing_pit"), timeout=10, message="the pit did not open")
    host.Console(f"block firing_pit move {Slot(host, 'brick_raw')} 3000")
    session.Eventually(lambda: host.Console("block firing_pit").count("brick_raw x1") == 4, timeout=10,
                       message=f"not four bricks in the pit: {host.Console('block firing_pit')}")
    Light(session, host, "firing_pit", "log 3")
    host.Console("timescale 20")
    session.Eventually(lambda: host.Console("block firing_pit").count("brick x1") == 4, timeout=60, interval=1.0,
                       message=f"the bricks are not fired: {host.Console('block firing_pit')}")
    host.Console("timescale 1")
    host.Console("block firing_pit close")
    host.Drag(0, 250, frames=4)
    host.WaitSeconds(0.5)
    session.Screenshot("host", "fired")


@scenario(timeout=360, tags=["voidworks", "harvest", "fire"], project=PROJECT, scene=PLANET)
def FireCracksBoulder(session):
    """A boulder is too big for the maul until a fire heats it and water cracks it"""
    session.WINDOW_SIZE = (1600, 900)
    host = LaunchHost(session, Port())
    host.Console("god on")
    GotoHarvestable(session, host, "rock")
    Give(session, host, "stone_maul", "pot:water", "campfire")
    area = "12 " + " ".join(re.search(r"player at (\S+) (\S+) (\S+);", host.Console("objects 12")).groups())
    before = Objects(host, area)[1]

    session.Step("a campfire at the foot of the boulder heats it")
    host.Console("use campfire")
    session.Eventually(lambda: "campfire" not in host.Console("inventory"), timeout=10, message="the campfire is not placed")
    host.Console("timescale 60")
    host.WaitSeconds(13.0)
    host.Console("timescale 1")

    session.Step("water cracks the hot boulder")
    Select(host, "pot:water")
    session.Screenshot("host", "hot")
    host.Key("R")
    session.Eventually(lambda: "pot x1" in host.Console("inventory"), timeout=10, message=f"the water is not poured: {host.Console('inventory')}")
    session.Eventually(lambda: Objects(host, area)[1] != before, timeout=10, message="the boulder did not change")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "cracked")

    session.Step("the maul breaks the cracked boulder")
    Select(host, "stone_maul")
    host.Mouse("left", seconds=10)
    session.Eventually(lambda: "stone x" in host.Console("inventory"), timeout=10, message=f"no stone: {host.Console('inventory')}")
    session.Screenshot("host", "broken")
