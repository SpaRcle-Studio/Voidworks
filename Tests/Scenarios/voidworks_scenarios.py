"""Voidworks scenario tests (engine Automation). Run from the engine repository:

    python C:/Work/SREngine/CI/Automation/run_scenarios.py C:/Work/SREngineProjects/Voidworks/Tests/Scenarios"""

import re

from srengine_automation import scenario

from voidworks_common import (PLANET, PROJECT, SPAWN_AREA, GotoHarvestable, HarvestNearSpawn, LaunchClient, LaunchHost, Objects,
                              Port, WaitLoaded)

WEATHER_PATTERN = re.compile(r"latitude \S+, (\w+).*local time (\d+):.*weather: \w+, (\S+) C", re.DOTALL)


@scenario(timeout=300, tags=["voidworks", "smoke"], project=PROJECT, scene=PLANET)
def SpawnOnPlanet(session):
    host = LaunchHost(session, Port())

    session.Step("the player stands on the planet")
    player = host.Find(component="PlanetPlayer")
    session.Expect(len(player) == 1, f"expected one player, found {player}")
    session.Screenshot("host", "spawned")

    count, _, _ = WaitLoaded(session, host)
    session.Expect(count > 100, f"too few terrain objects around the spawn: {count}")


MATERIAL_PATTERN = re.compile(r" (\d+)=(\d+\.\d+)")


@scenario(timeout=300, tags=["voidworks", "terrain"], project=PROJECT, scene=PLANET)
def GroundHasMaterials(session):
    """Terrain::SampleMaterial under the crosshair: known material ids, shares sum to one"""
    host = LaunchHost(session, Port())
    WaitLoaded(session, host)

    session.Step("look at the ground")
    host.Drag(0, 300, frames=4)
    host.WaitSeconds(1.0)
    session.Screenshot("host", "ground")

    output = host.Console("material 2")
    session.Expect(output.startswith("materials:"), f"material: {output}")
    materials = [(int(id), float(share)) for id, share in MATERIAL_PATTERN.findall(output)]
    session.Expect(len(materials) > 0, f"no materials under the crosshair: {output}")
    session.Expect(all(id in (0, 1, 2, 3) for id, _ in materials), f"unexpected material ids: {output}")
    session.Expect(abs(sum(share for _, share in materials) - 1.0) < 0.05, f"shares do not sum to one: {output}")


# Ground.json: material id -> the item digging it gives
GROUND_ITEMS = {0: "dirt", 1: "stone", 2: "sand", 3: "clay"}
STACK_PATTERN = re.compile(r"(\w+) x(\d+)")


def CountItems(engine, items):
    return sum(int(count) for item, count in STACK_PATTERN.findall(engine.Console("inventory")) if item in items)


def CountEdits(engine):
    return int(engine.Console("edits").split(": ")[1])


def LookAtGround(session, engine):
    """Material ids and shares under the crosshair, looking down"""
    engine.Drag(0, 300, frames=4)
    engine.WaitSeconds(1.0)
    output = engine.Console("material 1")
    session.Expect(output.startswith("materials:"), f"material: {output}")
    return [(int(id), float(share)) for id, share in MATERIAL_PATTERN.findall(output)]


def DigByHand(session, engine):
    """Holds the left button over soft ground: the item of the main material comes into the backpack"""
    materials = LookAtGround(session, engine)
    session.Expect(len(materials) > 0 and materials[0][0] != 1, f"no soft ground under the crosshair: {materials}")
    expected = GROUND_ITEMS[materials[0][0]]

    edits = CountEdits(engine)
    engine.Mouse("left", seconds=3.0)
    session.Eventually(lambda: CountItems(engine, [expected]) > 0, timeout=10, message=f"digging gave no {expected}: {materials}")
    session.Expect(CountEdits(engine) > edits, "the ground was not dug")
    return expected


@scenario(timeout=300, tags=["voidworks", "terrain"], project=PROJECT, scene=PLANET)
def DigYieldsGround(session):
    """Digging by hand gives the material under the brush, filling spends it"""
    host = LaunchHost(session, Port())
    WaitLoaded(session, host)

    session.Step("no ground in the backpack - no filling")
    LookAtGround(session, host)
    edits = CountEdits(host)
    host.Mouse("right", seconds=1.0)
    host.WaitSeconds(0.5)
    session.Expect(CountEdits(host) == edits, "the ground was filled from an empty backpack")

    session.Step("dig by hand")
    DigByHand(session, host)
    session.Screenshot("host", "dug")

    session.Step("fill the hole back")
    ground = [item for item in GROUND_ITEMS.values() if item != "stone"]
    before = CountItems(host, ground)
    edits = CountEdits(host)
    host.Mouse("right", seconds=1.0)
    session.Eventually(lambda: CountItems(host, ground) < before, timeout=10, message=f"filling spent no ground: {before}")
    session.Expect(CountEdits(host) > edits, "the ground was not filled")


@scenario(timeout=300, tags=["voidworks", "terrain"], project=PROJECT, scene=PLANET)
def DigStopsAtBedrock(session):
    """Bedrock under the soil is not dug by hand: no edit, nothing in the backpack"""
    host = LaunchHost(session, Port())
    WaitLoaded(session, host)

    session.Step("dig a pit down to the rock with the console")
    # A brush centred at one point digs no deeper than its radius: every pass starts under the fallen player
    materials = []
    for _ in range(8):
        output = host.Console("dig 0 0 1.6 3 12")
        session.Expect(output.startswith("dug"), f"dig: {output}")
        host.WaitSeconds(2.0)
        materials = LookAtGround(session, host)
        if dict(materials).get(1, 0.0) > 0.6:
            break
    session.Expect(dict(materials).get(1, 0.0) > 0.6, f"no rock at the bottom of the pit: {materials}")
    session.Screenshot("host", "pit")

    session.Step("try to dig the rock by hand")
    edits = CountEdits(host)
    host.Mouse("left", seconds=1.5)
    host.WaitSeconds(1.0)
    session.Expect(CountEdits(host) == edits, "the rock was dug by hand")
    session.Expect(CountItems(host, list(GROUND_ITEMS.values())) == 0, f"digging the rock gave items: {host.Console('inventory')}")


@scenario(timeout=420, tags=["voidworks", "network", "terrain"], project=PROJECT, scene=PLANET)
def DigYieldGoesToDigger(session):
    """A client digs: the ground goes to its backpack on the server, the host gets the edit"""
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)
    WaitLoaded(session, host)
    WaitLoaded(session, client)

    session.Step("the client digs")
    edits = CountEdits(host)
    DigByHand(session, client)

    session.Step("the host gets the edit, the ground is only the client's")
    session.Eventually(lambda: CountEdits(host) > edits, timeout=10, message="the host did not get the edit")
    session.Expect(CountItems(host, list(GROUND_ITEMS.values())) == 0, f"the host got ground: {host.Console('inventory')}")


@scenario(timeout=300, tags=["voidworks", "weather"], project=PROJECT, scene=PLANET)
def YearHasFourSeasons(session):
    """The game starts on a summer morning, every season lasts about 12 days, the year - 48"""
    host = LaunchHost(session, Port())

    def Weather():
        match = WEATHER_PATTERN.search(host.Console("weather"))
        session.Expect(match, "unexpected output of the 'weather' command")
        return match.group(1), int(match.group(2)), float(match.group(3))

    session.Step("the first morning")
    season, hour, _ = Weather()
    session.Expect((season, hour) == ("summer", 7), f"the game starts in {season} at {hour} o'clock")

    session.Step("noon of every day of the year")
    host.Console("time 12")
    days = []
    for _ in range(48):
        days.append(Weather())
        host.Console("skip 24")

    seasons = [day[0] for day in days]
    for season in ("summer", "autumn", "winter", "spring"):
        session.Expect(10 <= seasons.count(season) <= 14, f"{season} lasts {seasons.count(season)} days")
    changes = [season for index, season in enumerate(seasons) if index == 0 or seasons[index - 1] != season]
    session.Expect(changes[:4] == ["summer", "autumn", "winter", "spring"], f"wrong order of seasons: {changes}")
    session.Expect(all(hour in (11, 12) for _, hour, _ in days), "the solar day drifts")

    def Average(name):
        return sum(temperature for season, _, temperature in days if season == name) / seasons.count(name)

    session.Expect(Average("summer") > 18.0, f"cold summer: {Average('summer'):.1f} C at noon")
    session.Expect(Average("winter") < 5.0, f"warm winter: {Average('winter'):.1f} C at noon")


@scenario(timeout=300, tags=["voidworks", "harvest"], project=PROJECT, scene=PLANET)
def HarvestGoesToBackpack(session):
    """The harvest is put into the inventory, what does not fit falls on the ground"""
    host = LaunchHost(session, Port())

    session.Step("go to the nearest harvestable object")
    GotoHarvestable(session, host)
    near, _, itemsBefore = Objects(host, "5")
    session.Expect(near >= 1, "no object near the player after objects_goto")

    session.Step("harvest it")
    output = host.Console("objects_harvest 10")
    session.Expect(output.startswith("harvested"), f"objects_harvest: {output}")

    session.Eventually(lambda: host.Console("inventory") != "empty", timeout=10, message="the harvest is lost")
    session.Eventually(lambda: Objects(host, "5")[0] < near, timeout=10, message="the object did not disappear")
    session.Expect(Objects(host, "5")[2] == itemsBefore, "the harvest fell on the ground")
    session.Screenshot("host", "received")

    session.Step("the backpack is full")
    host.Console("give mallet 40")
    host.WaitSeconds(0.5)
    full = host.Console("inventory")
    GotoHarvestable(session, host)
    itemsBefore = Objects(host, "5")[2]
    host.Console("objects_harvest 10")
    session.Eventually(lambda: Objects(host, "5")[2] > itemsBefore or host.Console("inventory") != full, timeout=10, message="the harvest is lost")
    host.Console("objects_harvest 10")
    session.Eventually(lambda: Objects(host, "5")[2] > itemsBefore, timeout=10, message="nothing fell on the ground")
    host.WaitSeconds(1.5)
    session.Screenshot("host", "dropped")


@scenario(timeout=360, tags=["voidworks", "harvest", "input"], project=PROJECT, scene=PLANET)
def ChopWithMouse(session):
    """Real input: turn the camera with the mouse until a trunk is under the crosshair, hold the left button.
    The axe in the hand: trees are not harvested without it"""
    host = LaunchHost(session, Port())
    host.Console("give stone_axe")
    session.Eventually(lambda: host.Console("inventory").startswith("stone_axe"), timeout=10, message="no axe")
    host.Key("_1")
    GotoHarvestable(session, host)

    def HasTarget():
        return "harvest.target" in host.Flags()

    session.Step("aim at the object with the mouse")
    # Full turns (18 x 20 degrees) at the horizon, then lower and higher: the object may stand below or above the eyes
    found = HasTarget()
    pitch = 0
    for targetPitch in (0, -150, -300, 150):
        if found:
            break
        host.Drag(0, targetPitch - pitch, frames=2)
        pitch = targetPitch
        for _ in range(18):
            host.WaitFrames(2)
            found = HasTarget()
            if found:
                break
            host.Drag(200, 0, frames=2)

    session.Screenshot("host", "aimed")
    session.Expect(found, "no harvestable object under the crosshair after turning around")

    session.Step("hold the left mouse button")
    host.Mouse("left", seconds=4.5)

    def HasHarvest():
        return any(not stack.startswith("stone_axe") for stack in host.Console("inventory").split(", "))

    session.Eventually(HasHarvest, timeout=10, message="holding the button harvested nothing")
    session.Screenshot("host", "harvested")


@scenario(timeout=300, tags=["voidworks", "tools"], project=PROJECT, scene=PLANET)
def ToolsAreCraftedAndWear(session):
    """A flint flake is knapped by hand, the axe needs a knife: the flake stays and wears by one use"""
    host = LaunchHost(session, Port())
    host.Console("give flint 2")
    host.Console("give stone 1")
    host.Console("give stick 1")
    host.Console("give fiber 3")
    session.Eventually(lambda: "fiber x3" in host.Console("inventory"), timeout=10, message="no materials")

    session.Step("no knife - no axe")
    output = host.Console("craft stone_axe")
    session.Expect(output.startswith("not enough items"), f"the axe is crafted without a knife: {output}")

    session.Step("knap a flake, then craft the axe with it")
    host.Console("craft flint_flake")
    session.Eventually(lambda: "flint_flake x1" in host.Console("inventory"), timeout=10, message="no flake")
    output = host.Console("craft stone_axe")
    session.Expect(output.startswith("crafting"), f"craft stone_axe: {output}")
    session.Eventually(lambda: "stone_axe x1" in host.Console("inventory"), timeout=10, message="no axe")

    inventory = host.Console("inventory")
    session.Expect("flint_flake x1 wear 1" in inventory, f"the flake did not wear: {inventory}")


@scenario(timeout=420, tags=["voidworks", "network"], project=PROJECT, scene=PLANET)
def HarvestIsShared(session):
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)

    session.Step("both see the same objects")
    WaitLoaded(session, host)
    WaitLoaded(session, client)
    initial = Objects(host, SPAWN_AREA)[1]
    session.Expect(Objects(client, SPAWN_AREA)[1] == initial, "host and client see different objects")

    session.Step("the host harvests")
    HarvestNearSpawn(session, host)

    session.Step("the client sees the change, the harvest goes to the host")
    session.Eventually(lambda: Objects(host, SPAWN_AREA)[1] != initial, timeout=10, message="the host area did not change")
    session.Eventually(lambda: Objects(client, SPAWN_AREA)[1] == Objects(host, SPAWN_AREA)[1], timeout=20, message="the client did not get the change")
    session.Expect(host.Console("inventory") != "empty" and client.Console("inventory") == "empty", "the harvest went to a wrong player")


@scenario(timeout=420, tags=["voidworks", "network"], project=PROJECT, scene=PLANET)
def LateJoinSeesChanges(session):
    port = Port()
    host = LaunchHost(session, port)

    session.Step("the host harvests before anyone joins")
    initial = WaitLoaded(session, host)[1]
    HarvestNearSpawn(session, host)
    expected = session.Eventually(lambda: Objects(host, SPAWN_AREA)[1] != initial and Objects(host, SPAWN_AREA)[1], timeout=10,
                                  message="the harvest did not change the area")

    session.Step("a late client gets the changed area")
    client = LaunchClient(session, port)
    WaitLoaded(session, client)
    session.Eventually(lambda: Objects(client, SPAWN_AREA)[1] == expected, timeout=30, message="the late client sees other objects")
    session.Expect(Objects(host, SPAWN_AREA)[1] == expected, "the host area changed by itself")


@scenario(timeout=300, tags=["voidworks", "harvest"], project=PROJECT, scene=PLANET)
def RegrowthRestoresObjects(session):
    host = LaunchHost(session, Port())
    initial = WaitLoaded(session, host)[1]

    session.Step("harvest")
    HarvestNearSpawn(session, host)
    session.Eventually(lambda: Objects(host, SPAWN_AREA)[1] != initial, timeout=10, message="the harvest did not change the area")

    session.Step("regrow")
    output = host.Console("objects_regrow")
    session.Expect(output.startswith("regrown 1"), f"objects_regrow: {output}")
    session.Eventually(lambda: Objects(host, SPAWN_AREA)[1] == initial, timeout=10, message="the area did not return to the generated objects")
