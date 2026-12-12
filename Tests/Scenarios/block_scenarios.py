"""Working blocks (Blocks.as): the chest and the furnace - sharing between players, saving, fire, charcoal and spilling."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchClient, LaunchHost, LeafAngles, Objects, Port, WaitLoaded, WaitSpawned

FURNACE_PATTERN = re.compile(r"furnace, (\w+), (lit|out), fire (-?\d+), walls (-?\d+), fuel (\d+), draft (\d+), items:(.*)")


def Build(session, engine, *parts):
    for part in parts:
        output = engine.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        engine.WaitFrames(3)


def StartFloor(session, engine):
    """Two foundations ahead of the player, the top is at the height 8"""
    engine.Console("build_site 3")
    Build(session, engine, "foundation 4 4 4")
    session.Eventually(lambda: engine.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, engine, "foundation -4 4 4")


def Give(session, engine, **items):
    for item, count in items.items():
        engine.Console(f"give {item} {count}")
    session.Eventually(lambda: all(Count(engine, item) >= count for item, count in items.items()), timeout=10, message="no items")


def Count(engine, item):
    return sum(int(count) for count in re.findall(rf"\b{item} x(\d+)", engine.Console("inventory")))


def Slot(engine, item):
    """Everything is given into the first slots of the hotbar"""
    return [stack.split(" x")[0] for stack in engine.Console("inventory").split(", ")].index(item)


def Furnace(session, engine):
    """(is lit, fire, walls, fuel, draft, items)"""
    output = engine.Console("block furnace")
    if output.endswith("unused"):
        return False, 10, 10, 0, 1, ""
    match = FURNACE_PATTERN.search(output)
    session.Expect(match, f"unexpected furnace: {output}")
    _, state, fire, walls, fuel, draft, items = match.groups()
    return state == "lit", int(fire), int(walls), int(fuel), int(draft), items.strip()


def SaveAndLoad(session, engine):
    """The world is loaded again, the save is deleted"""
    existing = set(re.findall(r"^(\w+)  -  ", engine.Console("world_list"), re.MULTILINE))
    engine.Console("world_save")
    engine.WaitFlag("world.saved", timeout=30)
    slot = (set(re.findall(r"^(\w+)  -  ", engine.Console("world_list"), re.MULTILINE)) - existing).pop()
    try:
        engine.Console(f"world_load {slot}")
        engine.WaitFlag("player.spawned", value=False)
        WaitSpawned(engine)
    finally:
        engine.Console(f"world_delete {slot}")


@scenario(timeout=420, tags=["voidworks", "blocks", "network", "save"], project=PROJECT, scene=PLANET)
def ChestIsSharedAndSaved(session):
    """Both players see the same chest and its lid open, the contents survive saving and fall out with the chest"""
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)
    WaitLoaded(session, host)

    session.Step("the host puts items away")
    StartFloor(session, host)
    Build(session, host, "chest 3 10 2")
    Give(session, host, stone=10, log=3)
    host.Console("block open")
    session.Eventually(lambda: "open, items:" in host.Console("block"), timeout=10, message="the chest did not open")
    session.Eventually(lambda: LeafAngles(host) == [100], timeout=5, message="the host does not see the lid open")
    session.Eventually(lambda: LeafAngles(client) == [100], timeout=20, message="the client does not see the lid open")
    host.Console(f"block move {Slot(host, 'stone')} 1004 6")
    host.Console(f"block move {Slot(host, 'log')} 3000")
    session.Eventually(lambda: host.Console("block").endswith("items: log x3 stone x6"), timeout=10, message=f"wrong chest: {host.Console('block')}")
    session.Expect(Count(host, "stone") == 4 and Count(host, "log") == 0, f"wrong inventory: {host.Console('inventory')}")

    session.Step("the client takes some of them")
    session.Eventually(lambda: client.Console("block open").startswith("chest"), timeout=20, message="the client has no chest")
    session.Eventually(lambda: client.Console("block").endswith("items: log x3 stone x6"), timeout=10, message=f"the client sees: {client.Console('block')}")
    client.Console("block move 1000 3000 2")
    session.Eventually(lambda: host.Console("block").endswith("items: log x1 stone x6"), timeout=10, message="the host does not see it")
    session.Expect(Count(client, "log") == 2, f"the client got: {client.Console('inventory')}")
    client.Console("block close")
    host.Console("block close")
    session.Eventually(lambda: LeafAngles(host) == [0], timeout=5, message="the lid did not close")

    session.Step("save and load")
    client.Console("disconnect")
    SaveAndLoad(session, host)
    session.Eventually(lambda: host.Console("block open").startswith("chest"), timeout=20, message="the save lost the chest")
    session.Eventually(lambda: host.Console("block").endswith("items: log x1 stone x6"), timeout=10, message=f"the save lost items: {host.Console('block')}")
    host.Console("block close")

    session.Step("the contents fall out")
    itemsBefore = Objects(host, "20")[2]
    for _ in range(3):
        host.Console("dig 3 0 1.6 3 30")
        host.WaitSeconds(1.0)
    session.Eventually(lambda: host.Console("structures").startswith("structures: 0"), timeout=20, message="the structure hangs over the pit")
    session.Eventually(lambda: Objects(host, "20")[2] >= itemsBefore + 4, timeout=10, message="the contents are lost")


@scenario(timeout=420, tags=["voidworks", "blocks", "network", "save"], project=PROJECT, scene=PLANET)
def FurnaceMakesCharcoal(session):
    """Fuel, flint and fiber, the damper: moderate heat makes charcoal, strong heat burns the log, warm walls outlive the fire"""
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)
    StartFloor(session, host)
    Build(session, host, "furnace 4 12 4")

    session.Step("there is nothing to light it with")
    Give(session, host, log=8)
    host.Console(f"block fuel log 3")
    session.Eventually(lambda: Furnace(session, host)[3] == 2700, timeout=10, message="no fuel in the firebox")
    host.Console("block light")
    host.WaitSeconds(0.5)
    session.Expect(not Furnace(session, host)[0], "the furnace is lit without a flint")

    session.Step("light it")
    Give(session, host, flint=1, fiber=2)
    host.Console("block light")
    session.Eventually(lambda: Furnace(session, host)[0], timeout=10, message="the furnace is not lit")
    session.Expect(Count(host, "flint") == 1 and Count(host, "fiber") == 1, f"wrong tinder: {host.Console('inventory')}")
    session.Eventually(lambda: Furnace(session, client)[0], timeout=10, message="the client does not see the fire")

    session.Step("charcoal")
    host.Console("block open")
    session.Eventually(lambda: "open" in host.Console("block"), timeout=10, message="the furnace did not open")
    host.Console(f"block move {Slot(host, 'log')} 1000 1")
    host.Console("vitals all 100")
    host.Console("timescale 30")
    session.Eventually(lambda: Furnace(session, host)[5] == "charcoal x2", timeout=40, message=f"no charcoal: {host.Console('block')}")
    host.Console("timescale 1")
    _, fire, walls, _, _, _ = Furnace(session, host)
    session.Expect(280 <= fire <= 620 and walls > 60, f"wrong heat: fire {fire}, walls {walls}")
    theirs = Furnace(session, client)
    session.Expect(theirs[5] == "charcoal x2" and abs(theirs[1] - fire) < 30, f"the client counts differently: {theirs}, the host has {fire}")
    host.Console("block move 1000 3000")
    session.Eventually(lambda: Count(host, "charcoal") == 2, timeout=10, message="no charcoal in the inventory")

    session.Step("too much air burns the log")
    host.Console("block draft 3")
    host.Console(f"block fuel log")
    host.Console(f"block move {Slot(host, 'log')} 1000 1")
    session.Eventually(lambda: Furnace(session, host)[5] == "log x1", timeout=10, message="no log in the chamber")
    host.Console("timescale 30")
    session.Eventually(lambda: Furnace(session, host)[5] == "", timeout=60, message=f"the log did not burn: {host.Console('block')}")

    session.Step("the walls stay warm after the fire, the save keeps them")
    host.Console("vitals all 100")
    session.Eventually(lambda: not Furnace(session, host)[0], timeout=120, message="the fire does not go out")
    host.Console("block draft 0")
    host.Console("timescale 1")
    walls = Furnace(session, host)[2]
    session.Expect(walls > 200, f"the walls are cold: {walls}")
    host.Console("block close")
    client.Console("disconnect")
    SaveAndLoad(session, host)
    session.Eventually(lambda: "walls" in host.Console("block"), timeout=20, message="the save lost the furnace")
    session.Expect(abs(Furnace(session, host)[2] - walls) < 40, f"walls were {walls}, now {Furnace(session, host)[2]}")
    host.WaitSeconds(1.0)
    heat = re.search(r"fire \+([\d.]+)", host.Console("vitals"))
    session.Expect(heat and float(heat.group(1)) > 1.0, f"the furnace does not warm: {host.Console('vitals')}")
