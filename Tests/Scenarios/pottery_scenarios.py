"""Clay and heat (Heat.as, Drying.as, Processes.json): a wet pot cracks, a dry one is fired, a hot one burns the hands and cools down."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchHost, Port


def Build(session, engine, *parts):
    for part in parts:
        output = engine.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        engine.WaitFrames(3)


def Slot(engine, item):
    """Everything is given into the first slots of the hotbar"""
    return [stack.split(" x")[0] for stack in engine.Console("inventory").split(", ")].index(item)


def Items(engine):
    return engine.Console("block furnace").split("items:")[1].strip()


def Moisture(engine, item):
    """0..1, None - there is no such item"""
    match = re.search(rf"\b{item} x\d+(?: moisture (\d+))?", engine.Console("inventory"))
    return int(match.group(1) or 0) / 1000000 if match else None


def Health(engine):
    return int(re.search(r"health (\d+)", engine.Console("vitals")).group(1))


@scenario(timeout=500, tags=["voidworks", "pottery", "blocks"], project=PROJECT, scene=PLANET)
def PotIsDriedAndFired(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("build_site 3")
    Build(session, host, "foundation 4 4 4")
    session.Eventually(lambda: host.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, host, "furnace 4 12 4")

    session.Step("clay is identified by the first pot, the pot is wet")
    host.Console("give clay 8")
    session.Eventually(lambda: "clay" in host.Console("inventory"), timeout=10, message="no clay")
    session.Expect("pot_raw" in host.Console("journal").split("recipes:")[1], "the recipe of the pot is unknown")
    host.Console("craft pot_raw")
    session.Eventually(lambda: Moisture(host, "pot_raw") == 1.0, timeout=10, message=f"no wet pot: {host.Console('inventory')}")
    session.Expect("use.clay" in host.Console("journal"), "clay is not identified")

    session.Step("a wet pot cracks in the fire")
    for item in ("log 4", "flint 1", "fiber 3"):
        host.Console(f"give {item}")
    session.Eventually(lambda: "fiber" in host.Console("inventory"), timeout=10, message="no fiber")
    host.Console("block furnace fuel log 4")
    host.Console("block furnace draft 3")
    host.WaitSeconds(0.5)
    host.Console("block furnace open")
    session.Eventually(lambda: "open" in host.Console("block furnace"), timeout=10, message="the furnace did not open")
    host.Console(f"block furnace move {Slot(host, 'pot_raw')} 3000")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "wet")
    host.Console("block furnace light")
    session.Eventually(lambda: ", lit," in host.Console("block furnace"), timeout=10, message="the furnace is not lit")
    host.Console("timescale 20")
    session.Eventually(lambda: Items(host) == "shards x1", timeout=30, message=f"the wet pot did not crack: {host.Console('block furnace')}")
    host.Console("timescale 1")
    host.Console("block furnace move 1000 3000")
    host.Console("block furnace close")

    session.Step("a pot dries on the ground")
    host.Console("craft pot_raw")
    session.Eventually(lambda: Moisture(host, "pot_raw") == 1.0, timeout=10, message="no second pot")
    host.Key(f"_{Slot(host, 'pot_raw') + 1}")
    host.Drag(0, 300, frames=4)
    host.Drag(500, 0, frames=4)
    host.WaitSeconds(0.3)
    host.Key("Q")
    session.Eventually(lambda: Moisture(host, "pot_raw") is None, timeout=10, message="the pot is still in the backpack")
    host.Console("timescale 60")
    host.WaitSeconds(32.0)
    host.Console("timescale 1")
    host.WaitSeconds(1.5)
    session.Screenshot("host", "dry")
    host.Drag(0, 90, frames=4)
    host.WaitSeconds(0.5)
    host.Key("E")
    session.Eventually(lambda: Moisture(host, "pot_raw") == 0.0, timeout=10, message=f"the pot is not dry: {host.Console('inventory')}")

    session.Step("a dry one is fired")
    host.Console("give log 4")
    host.Console("give log 4")
    host.WaitSeconds(0.5)
    host.Console("block furnace fuel log 4")
    host.WaitSeconds(0.5)
    if ", out," in host.Console("block furnace"):
        host.Console("block furnace light")
    host.Console("block furnace open")
    session.Eventually(lambda: "open" in host.Console("block furnace"), timeout=10, message="the furnace did not open")
    host.Console(f"block furnace move {Slot(host, 'pot_raw')} 3000")
    host.Console("timescale 20")
    session.Eventually(lambda: Items(host) == "pot x1", timeout=90, message=f"the pot is not fired: {host.Console('block furnace')}")
    host.Console("timescale 1")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "fired")

    session.Step("the hot pot burns the hands until it cools down")
    host.Console("god off")
    host.Console("block furnace move 1000 3000")
    session.Eventually(lambda: "pot x1 heat" in host.Console("inventory"), timeout=10, message=f"the pot is cold: {host.Console('inventory')}")
    host.WaitSeconds(2.5)
    burnt = Health(host)
    session.Expect(burnt < 100, "the hot pot does not burn")
    host.Console("god on")
    host.Console("timescale 60")
    host.WaitSeconds(8.0)
    host.Console("timescale 1")
    host.WaitSeconds(0.5)
    host.Console("god off")
    host.WaitSeconds(2.5)
    session.Expect(Health(host) == 100, f"the pot is still hot: {Health(host)}")
