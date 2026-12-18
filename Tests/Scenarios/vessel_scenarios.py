"""Clay vessels (Vessels.as, PotteryShapes.as): the shape decides what is modelled, water is poured from one to another,
food is ladled into a bowl, a vase stands on the ground and keeps things or water."""

import re
import time

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, DragStack, LaunchClient, LaunchHost, ModelPot, Port, SkipPrologue, WaitSpawned


WORLD_PATTERN = re.compile(r"^(\w+)  -  (.*)$", re.MULTILINE)


def Stacks(engine):
    """[(item, {property: value})]"""
    result = []
    for stack in engine.Console("inventory").split(", "):
        words = stack.split()
        if len(words) >= 2:
            result.append((words[0], dict(zip(words[2::2], words[3::2]))))
    return result


def Find(engine, item):
    """Properties of the first such item, None - there is none"""
    return next((data for name, data in Stacks(engine) if name == item), None)


def Give(session, engine, *items):
    for item in items:
        engine.Console(f"give {item}")
    last = items[-1].split()[0]
    session.Eventually(lambda: Find(engine, last) is not None, timeout=10, message=f"no {last}")


def Combine(session, engine, start, end, expected):
    """expected - the items of the inventory after it"""
    DragStack(engine, start, end)
    session.Eventually(lambda: [name for name, _ in Stacks(engine)] == expected, timeout=10, message=f"{expected} expected: {engine.Console('inventory')}")


@scenario(timeout=300, tags=["voidworks", "pottery", "vessels"], project=PROJECT, scene=PLANET)
def ShapeDecidesVessel(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    Give(session, host, "clay 4")
    for item, bottom, radii in (("bowl_raw", 8, (9, 10)), ("bowl_raw", 11, (12, 13, 13.5, 13.5)), ("pot_raw", 9, (10, 11, 11.5, 11, 10)), ("pot_raw", 12, (13, 14, 14, 14, 14)),
                                ("jug_raw", 8, (9, 10, 11, 11, 10, 9, 7.9, 6.8)),
                                # the lip of a jug may be wide again
                                ("jug_raw", 8, (9, 10, 11, 11, 10, 9, 7.9, 6.8, 7.9)), ("vase_raw", 11, (12, 13, 14, 14.5, 14.5, 14, 13.5, 13, 12.5, 12, 12))):
        before = sum(name == item for name, _ in Stacks(host))
        ModelPot(session, host, radii, bottom=bottom)
        session.Expect(sum(name == item for name, _ in Stacks(host)) == before + 1, f"not {item} of {radii}: {host.Console('inventory')}")


@scenario(timeout=300, tags=["voidworks", "vessels", "food"], project=PROJECT, scene=PLANET)
def WaterIsPouredAndFoodIsLadled(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    Give(session, host, "jug:water", "pot", "flask", "bowl", "jug:boiled_water")
    host.Key("Tab")
    host.WaitSeconds(0.5)

    session.Step("the jug fills the pot and the flask")
    Combine(session, host, 0, 1, ["jug:water", "pot:water", "flask", "bowl", "jug:boiled_water"])
    session.Expect(Find(host, "jug:water") == {"servings": "2"}, f"two sips of six are left: {host.Console('inventory')}")
    host.Console("hover 0")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "jug")
    Combine(session, host, 0, 2, ["jug:water", "pot:water", "flask:water", "bowl", "jug:boiled_water"])
    session.Expect(Find(host, "jug:water") == {"servings": "1"}, f"one sip is left: {host.Console('inventory')}")

    session.Step("raw water spoils the boiled one, an empty jug fills from the other")
    Combine(session, host, 4, 0, ["jug:water", "pot:water", "flask:water", "bowl", "jug:boiled_water"])
    session.Expect(Find(host, "jug:water") == {} and Find(host, "jug:boiled_water") == {"servings": "1"}, f"the jug is not full: {host.Console('inventory')}")

    session.Step("the rest of the water boils and stays the rest")
    host.Key("Tab")
    for left in (5, 4):
        host.Console("use jug:water")
        session.Eventually(lambda: Find(host, "jug:water") == {"servings": str(left)}, timeout=5, message=f"{left} sips are expected: {host.Console('inventory')}")
    Give(session, host, "campfire")
    host.Drag(0, 300, frames=4)
    host.WaitSeconds(0.3)
    host.Console("use campfire")
    session.Eventually(lambda: Find(host, "campfire") is None, timeout=10, message="the campfire is not placed")
    host.Drag(0, 150, frames=4)
    host.Key("_1")
    host.WaitSeconds(0.5)
    host.Key("R")
    session.Eventually(lambda: Find(host, "jug:water") is None and Stacks(host)[0] == ("jug:boiled_water", {"servings": "4"}), timeout=10,
                       message=f"not four boiled sips: {host.Console('inventory')}")

    session.Step("a serving goes into the bowl, and the pot is free when it is empty")
    Give(session, host, "rye_grain 3")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    DragStack(host, 5, 1)
    session.Eventually(lambda: Find(host, "pot:raw_food") is not None, timeout=10, message=f"no food in the pot: {host.Console('inventory')}")
    host.Key("Tab")
    host.Key("_2")
    host.WaitSeconds(0.5)
    host.Key("R")
    session.Eventually(lambda: Find(host, "pot:porridge") is not None, timeout=10, message=f"not porridge: {host.Console('inventory')}")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    Combine(session, host, 1, 3, ["jug:boiled_water", "pot:porridge", "flask:water", "bowl:porridge", "jug:boiled_water"])
    session.Expect(Find(host, "pot:porridge")["servings"] == "2" and "servings" not in Find(host, "bowl:porridge"), f"wrong servings: {host.Console('inventory')}")
    host.Console("hover 3")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "bowl")
    host.Console("hover -1")
    host.Console("journal open")
    session.Expect("content.water" in host.Console("journal") and "content.porridge" in host.Console("journal"), f"contents are not learned: {host.Console('journal')}")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "journal")
    host.Key("Tab")
    host.Console("god off")
    host.Console("vitals hunger 20")
    host.Console("use bowl:porridge")
    session.Eventually(lambda: Find(host, "bowl") == {}, timeout=10, message=f"the bowl is not empty: {host.Console('inventory')}")
    # three handfuls of grain, 12 each, a third of them
    hunger = int(re.search(r"hunger (\d+)", host.Console("vitals")).group(1))
    session.Expect(30 <= hunger <= 33, f"a bowl is a third of the pot: hunger {hunger}")


@scenario(timeout=400, tags=["voidworks", "vessels", "network"], project=PROJECT, scene=PLANET)
def VaseKeepsThingsAndWater(session):
    session.WINDOW_SIZE = (1920, 1080)
    port = Port()
    host = LaunchHost(session, port)
    host.Console("god on")
    host.Console("language ru")
    host.Console("time 11")
    Give(session, host, "vase", "stone 5", "jug:water")

    session.Step("it stands on the ground and opens")
    host.Drag(0, 350, frames=4)
    host.Key("_1")
    host.WaitSeconds(0.3)
    host.Key("R")
    session.Eventually(lambda: Find(host, "vase") is None, timeout=10, message="the vase is not placed")
    host.Drag(0, 60, frames=4)
    host.Key("_2")
    host.WaitSeconds(0.7)
    session.Screenshot("host", "standing")
    host.Key("E")
    host.WaitSeconds(0.7)
    DragStack(host, 1, 1002)
    session.Eventually(lambda: Find(host, "stone") is None, timeout=10, message=f"the stones are not in the vase: {host.Console('inventory')}")
    session.Screenshot("host", "open")
    host.Key("E")
    host.WaitSeconds(0.5)

    session.Step("a full one is neither taken nor filled")
    host.Key("_3")
    host.WaitSeconds(0.3)
    host.Key("LShift", "down")
    host.Key("E")
    host.Key("LShift", "up")
    host.WaitSeconds(0.7)
    session.Expect(Find(host, "vase") is None, "a vase with things is taken")

    session.Step("another player takes the things out")
    client = LaunchClient(session, port)
    client.Console("god on")
    client.Drag(0, 410, frames=4)
    client.WaitSeconds(0.7)
    client.Key("E")
    client.WaitSeconds(0.7)
    session.Screenshot("client", "open")
    DragStack(client, 1002, 0)
    session.Eventually(lambda: Find(client, "stone") is not None, timeout=10, message=f"no stones: {client.Console('inventory')}")
    client.Key("E")

    session.Step("water is poured in and back, a sip is drunk")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "pour_prompt")
    host.Key("R")
    session.Eventually(lambda: Find(host, "jug") is not None, timeout=10, message=f"the jug is not poured out: {host.Console('inventory')}")
    host.WaitSeconds(0.7)
    session.Screenshot("host", "water")
    host.Key("E")
    host.WaitSeconds(0.7)
    host.Key("R")
    session.Eventually(lambda: Find(host, "jug:water") == {"servings": "5"}, timeout=10, message=f"five sips of six are expected: {host.Console('inventory')}")

    session.Step("an empty one is taken")
    host.WaitSeconds(0.5)
    host.Key("LShift", "down")
    host.Key("E")
    host.Key("LShift", "up")
    session.Eventually(lambda: Find(host, "vase") is not None, timeout=10, message=f"the vase is not taken: {host.Console('inventory')}")


@scenario(timeout=400, tags=["voidworks", "vessels", "save"], project=PROJECT, scene=PLANET)
def VaseIsSaved(session):
    name = f"Vase {int(time.time())}"
    host = session.Launch("host")
    host.Console(f"world_new {name}")
    SkipPrologue(host)
    host.Console("god on")
    Give(session, host, "vase", "stone 5")
    host.Drag(0, 350, frames=4)
    host.Key("_1")
    host.WaitSeconds(0.5)
    host.Key("R")
    session.Eventually(lambda: Find(host, "vase") is None, timeout=10, message="the vase is not placed")
    host.Drag(0, 60, frames=4)
    host.WaitSeconds(0.5)
    host.Key("E")
    host.WaitSeconds(0.7)
    DragStack(host, 1, 1001)
    session.Eventually(lambda: Find(host, "stone") is None, timeout=10, message=f"the stones are not in the vase: {host.Console('inventory')}")
    host.Key("E")

    try:
        host.Console("world_save")
        host.WaitFlag("world.saved", timeout=30)
        slot = next(slot for slot, description in WORLD_PATTERN.findall(host.Console("world_list")) if name in description)
        host.Console(f"world_load {slot}")
        host.WaitFlag("player.spawned", value=False)
        WaitSpawned(host)
        host.WaitSeconds(2.0)
        # the look may be not restored: the vase is below
        for pitch in (0, 410, 60, 60):
            host.Drag(0, pitch, frames=4)
            host.WaitSeconds(0.5)
            host.Key("E")
            host.WaitSeconds(0.7)
            DragStack(host, 1001, 0)
            if Find(host, "stone") is not None:
                break
        session.Screenshot("host", "loaded")
        session.Expect(Find(host, "stone") is not None, f"the things in the vase are lost: {host.Console('inventory')}")
    finally:
        for slot, description in WORLD_PATTERN.findall(host.Console("world_list")):
            if name in description:
                host.Console(f"world_delete {slot}")
