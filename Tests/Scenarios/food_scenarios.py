"""Scenarios of wild food and cooking (Cooking.as, Harvest.json): where plants grow, what a pot turns into, what poisons."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, GotoHarvestable, LaunchHost, Port


def Give(session, engine, *items):
    for item in items:
        engine.Console(f"give {item}")
    last = items[-1].split()[0]
    session.Eventually(lambda: last in engine.Console("inventory"), timeout=10, message=f"no {last}")


def Drag(engine, start, end):
    """A stack onto another slot, the backpack is open; "hover" replaces the cursor, scenario windows have none"""
    engine.Console(f"hover {start}")
    engine.WaitFrames(2)
    engine.Mouse("left", "down")
    engine.WaitFrames(2)
    engine.Console(f"hover {end}")
    engine.WaitFrames(2)
    engine.Mouse("left", "up")
    engine.WaitFrames(3)


def Vital(engine, name):
    return int(re.search(rf"{name} (\d+)", engine.Console("vitals")).group(1))


def Use(session, engine, item, expected):
    """expected - a part of the inventory after it"""
    engine.Console(f"use {item}")
    session.Eventually(lambda: expected in engine.Console("inventory"), timeout=10, message=f"use {item}: no '{expected}' in {engine.Console('inventory')}")


def PutFire(session, engine, item):
    """A burning campfire under the crosshair, the item in the first slot of the hotbar is chosen"""
    engine.Drag(0, 300, frames=4)
    engine.WaitSeconds(0.3)
    engine.Console("use campfire")
    session.Eventually(lambda: "campfire" not in engine.Console("inventory"), timeout=10, message="the campfire is not placed")
    # farther than the reach the campfire is put closer than the look
    engine.Drag(0, 150, frames=4)
    engine.Key("_1")
    engine.WaitSeconds(0.5)
    session.Expect(engine.Console("inventory").startswith(item), f"{item} is not in the first slot: {engine.Console('inventory')}")


@scenario(timeout=500, tags=["voidworks", "food", "harvest"], project=PROJECT, scene=PLANET)
def WildFoodGrowsInItsPlaces(session):
    session.WINDOW_SIZE = (1600, 900)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("time 11")

    for kind, item in (("bolete", "bolete x2"), ("death_cap", "death_cap x2"), ("field_mushroom", "field_mushroom x2"), ("rye", "rye_grain x1"),
                       ("wild_carrot", "wild_carrot x1"), ("cattail", "cattail_root x1")):
        session.Step(kind)
        session.Eventually(lambda: host.Console(f"objects_goto 300 {kind}").startswith("moved to"), timeout=60, message=f"no {kind} nearby")
        host.WaitSeconds(3.0)
        GotoHarvestable(session, host, kind)
        session.Screenshot("host", kind)

        if kind in ("bolete", "death_cap"):
            session.Expect(host.Console("objects_goto 25 tree").startswith("moved to"), f"{kind} grows away from trees")
            GotoHarvestable(session, host, kind)

        output = host.Console(f"objects_harvest 10 {kind}")
        session.Expect(output.startswith("harvested"), f"objects_harvest: {output}")
        session.Eventually(lambda: item in host.Console("inventory"), timeout=10, message=f"no {item}: {host.Console('inventory')}")


@scenario(timeout=400, tags=["voidworks", "food", "cooking"], project=PROJECT, scene=PLANET)
def PotIsCookedOnCampfire(session):
    session.WINDOW_SIZE = (1600, 900)
    host = LaunchHost(session, Port())
    host.Console("time 11")
    Give(session, host, "pot_water", "rye_grain 4", "bolete 3", "campfire")

    session.Step("food is dragged onto the pot")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    Drag(host, 1, 0)
    session.Eventually(lambda: host.Console("inventory").startswith("pot_cooking x1 content rye_grain rye_grain rye_grain rye_grain"), timeout=10,
                       message=f"the grain is not in the pot: {host.Console('inventory')}")
    Drag(host, 2, 0)
    session.Eventually(lambda: "bolete x1" in host.Console("inventory"), timeout=10, message=f"a pot holds six pieces: {host.Console('inventory')}")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "pot")
    host.Key("Tab")

    session.Step("it can be taken back")
    Use(session, host, "pot_cooking", "rye_grain x4")
    session.Expect("pot_water" in host.Console("inventory") and "bolete x3" in host.Console("inventory"), f"something is lost: {host.Console('inventory')}")

    session.Step("porridge on the campfire")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    slots = [stack.split(" x")[0] for stack in host.Console("inventory").split(", ")]
    Drag(host, slots.index("rye_grain"), 0)
    host.WaitSeconds(0.5)
    Drag(host, slots.index("bolete"), 0)
    host.WaitSeconds(0.5)
    host.Key("Tab")
    PutFire(session, host, "pot_cooking")
    session.Screenshot("host", "fire")
    host.Key("R")
    session.Eventually(lambda: host.Console("inventory").startswith("pot_porridge"), timeout=10, message=f"not porridge: {host.Console('inventory')}")

    session.Step("three servings, the pot remains")
    host.Console("vitals hunger 20")
    host.Console("vitals warmth 50")
    Use(session, host, "pot_porridge", "servings 2")
    # 4 x 12 + 2 x 11, ten percent more for two kinds, a third of it
    session.Eventually(lambda: 43 <= Vital(host, "hunger") <= 47, timeout=5, message=f"wrong food: {host.Console('vitals')}")
    session.Expect(Vital(host, "warmth") >= 58, f"porridge does not warm: {host.Console('vitals')}")
    session.Expect("use.bolete" in host.Console("journal"), "the mushroom is not identified")
    session.Expect("sick" not in host.Console("vitals"), "porridge is poisonous")
    Use(session, host, "pot_porridge", "servings 1")
    Use(session, host, "pot_porridge", "pot x1")


@scenario(timeout=400, tags=["voidworks", "food", "cooking", "blocks"], project=PROJECT, scene=PLANET)
def PotIsCookedInFurnace(session):
    session.WINDOW_SIZE = (1600, 900)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("build_site 3")
    for part in ("foundation 4 4 4", "furnace 4 12 4"):
        output = host.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        session.Eventually(lambda: host.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")

    session.Step("a pot of roots goes into the chamber with its food")
    Give(session, host, "pot_water", "cattail_root 3", "wild_carrot 2", "log 2", "flint 1", "fiber 3")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    Drag(host, 1, 0)
    host.WaitSeconds(0.5)
    Drag(host, 2, 0)
    session.Eventually(lambda: "cattail_root wild_carrot wild_carrot" in host.Console("inventory"), timeout=10,
                       message=f"not in the pot: {host.Console('inventory')}")
    host.Key("Tab")
    host.Console("block furnace fuel log 2")
    host.WaitSeconds(0.5)
    host.Console("block furnace open")
    session.Eventually(lambda: "open" in host.Console("block furnace"), timeout=10, message="the furnace did not open")
    host.Console("block furnace move 0 3000")
    session.Eventually(lambda: "pot_cooking x1" in host.Console("block furnace"), timeout=10, message=f"not in the furnace: {host.Console('block furnace')}")
    host.Console("block furnace light")
    session.Eventually(lambda: ", lit," in host.Console("block furnace"), timeout=10, message="the furnace is not lit")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "furnace")

    session.Step("stew")
    host.Console("timescale 20")
    session.Eventually(lambda: "pot_stew x1" in host.Console("block furnace"), timeout=60, message=f"no stew: {host.Console('block furnace')}")
    host.Console("timescale 1")
    host.Console("block furnace move 1000 3000")
    session.Eventually(lambda: "pot_stew x1" in host.Console("inventory"), timeout=10, message=f"the stew is lost: {host.Console('inventory')}")
    output = host.Console("inventory")
    session.Expect("content cattail_root cattail_root cattail_root wild_carrot wild_carrot" in output and "servings 3" in output, f"wrong stew: {output}")


@scenario(timeout=400, tags=["voidworks", "food", "cooking"], project=PROJECT, scene=PLANET)
def DeathCapIsNotCookedAway(session):
    session.WINDOW_SIZE = (1600, 900)
    host = LaunchHost(session, Port())
    host.Console("time 11")

    session.Step("one death cap among boletes")
    Give(session, host, "pot_water", "bolete 5", "death_cap 1", "campfire")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    Drag(host, 1, 0)
    host.WaitSeconds(0.5)
    Drag(host, 2, 0)
    session.Eventually(lambda: "bolete death_cap" in host.Console("inventory"), timeout=10, message=f"not in the pot: {host.Console('inventory')}")
    host.Key("Tab")
    PutFire(session, host, "pot_cooking")
    host.Key("R")
    session.Eventually(lambda: host.Console("inventory").startswith("pot_mushroom_soup"), timeout=10, message=f"not soup: {host.Console('inventory')}")

    session.Step("the soup kills")
    Use(session, host, "pot_mushroom_soup", "servings 2")
    session.Eventually(lambda: "sick 2" in host.Console("vitals"), timeout=5, message=f"not poisoned: {host.Console('vitals')}")
    session.Expect("use.death_cap" in host.Console("journal"), "the death cap is not identified")
    session.Screenshot("host", "poisoned")
