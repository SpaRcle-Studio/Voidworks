"""Scenarios of saving and loading worlds and of the debug scenarios of the menu. They work with the real save directory
of the user: every world created here is deleted at the end, other saves are not touched."""

import re
import time

from srengine_automation import scenario

from voidworks_common import (LANDING_ITEMS, PLANET, PROJECT, SPAWN_AREA, SPAWN_TIMEOUT, HarvestNearSpawn, LaunchClient, LaunchHost,
                              ModelPot, Objects, Port, SkipPrologue, WaitLoaded, WaitSpawned)

VITALS_PATTERN = re.compile(r"(\w+) (\d+)")
WORLD_PATTERN = re.compile(r"^(\w+)  -  (.*)$", re.MULTILINE)


def FindWorlds(engine, name):
    """Slots of the saved worlds whose description contains the name"""
    return [slot for slot, description in WORLD_PATTERN.findall(engine.Console("world_list")) if name in description]


def Save(engine):
    engine.Console("world_save")
    engine.WaitFlag("world.saved", timeout=30)


def Load(engine, arguments):
    output = engine.Console(f"world_load {arguments}")
    if not output.startswith("loading"):
        raise AssertionError(f"world_load: {output}")
    engine.WaitFlag("player.spawned", value=False)
    WaitSpawned(engine)


def DeleteWorlds(engine, name):
    for slot in FindWorlds(engine, name):
        engine.Console(f"world_delete {slot}")


def Vitals(engine):
    return {name: int(value) for name, value in VITALS_PATTERN.findall(engine.Console("vitals").split(";")[0])}


def GameTime(engine):
    return float(re.search(r"game time: (\d+)", engine.Console("time")).group(1))


def Inventory(engine):
    return engine.Console("inventory")


def Describe(engine):
    _, checksum, items = Objects(engine, SPAWN_AREA)
    structures = int(re.search(r"structures: (\d+)", engine.Console("structures")).group(1))
    return {"objects": checksum, "items": items, "inventory": Inventory(engine), "edits": engine.Console("edits"), "structures": structures}


def ChangeWorld(session, engine):
    """Harvested objects, dug ground, items in the pockets, a campfire, vitals"""
    HarvestNearSpawn(session, engine)
    engine.Console("dig 4 0 2 2 6")
    engine.Console("give stone 7")
    engine.Console("give campfire")
    session.Eventually(lambda: "campfire" in Inventory(engine), timeout=10, message="no campfire in the inventory")
    engine.Console("use campfire")
    session.Eventually(lambda: "campfire" not in Inventory(engine), timeout=10, message="the campfire is not placed")
    engine.Console("give clay 1")
    session.Eventually(lambda: "clay" in Inventory(engine), timeout=10, message="no clay")
    ModelPot(session, engine, (9, 10, 11, 11, 10, 9))
    engine.Console("vitals hunger 41")
    engine.WaitSeconds(1.0)


def ExpectSameWorld(session, engine, expected, savedTime):
    WaitLoaded(session, engine)
    session.Eventually(lambda: Describe(engine) == expected, timeout=30, message=f"the loaded world differs from {expected}")
    session.Expect(abs(Vitals(engine)["hunger"] - 41) <= 3, f"hunger is not restored: {Vitals(engine)}")
    passed = GameTime(engine) - savedTime
    session.Expect(-5 <= passed <= 200, f"the game time is not restored: {passed} s from the save")


@scenario(timeout=600, tags=["voidworks", "save"], project=PROJECT, scene=PLANET)
def SaveAndLoadWorld(session):
    name = f"Scenario {int(time.time())}"
    host = session.Launch("host")

    session.Step("start a world and change it")
    host.Console(f"world_new {name}")
    SkipPrologue(host)
    untouched = WaitLoaded(session, host)[1]
    host.Console("skip 6")
    ChangeWorld(session, host)
    expected = Describe(host)
    session.Expect(expected["objects"] != untouched and expected["structures"] > 0, f"the world did not change: {expected}")

    try:
        session.Step("save")
        savedTime = GameTime(host)
        Save(host)
        slots = FindWorlds(host, name)
        session.Expect(len(slots) == 1, f"expected one save, found {slots}")

        session.Step("a new world is clean")
        host.Console(f"world_new {name} other")
        host.WaitFlag("player.spawned", value=False)
        SkipPrologue(host)
        WaitLoaded(session, host)
        clean = Describe(host)
        session.Expect(clean == {"objects": untouched, "items": LANDING_ITEMS, "inventory": "empty", "edits": "terrain edits: 0", "structures": 0},
                       f"the new world kept changes: {clean}")
        session.Expect(GameTime(host) < 300, "the new world kept the game time")

        session.Step("load over the running game")
        Load(host, slots[0])
        ExpectSameWorld(session, host, expected, savedTime)
        session.Screenshot("host", "loaded")

        session.Step("load in a new process")
        other = session.Launch("other", commands=[f"world_load {slots[0]}"])
        WaitSpawned(other)
        ExpectSameWorld(session, other, expected, savedTime)
        session.Screenshot("other", "loaded")
    finally:
        DeleteWorlds(host, name)

    session.Expect(not FindWorlds(host, name), "the world is not deleted")


@scenario(timeout=600, tags=["voidworks", "save", "network"], project=PROJECT, scene=PLANET)
def ClientKeepsProgress(session):
    """The server remembers the inventory and the vitals of a player who left, the save keeps them too"""
    port = Port()
    host = LaunchHost(session, port)

    session.Step("the client collects things and leaves")
    client = LaunchClient(session, port)
    client.Console("give flint 5")
    client.Console("vitals thirst 33")
    session.Eventually(lambda: "flint" in Inventory(client), timeout=10, message="the client got no items")
    session.Expect("flint" not in Inventory(host), "the host got items of the client")
    client.WaitSeconds(4.0)
    client.Console("disconnect")
    client.WaitFlag("player.spawned", value=False)

    session.Step("the client returns")
    client.Console(f"connect 127.0.0.1 {port}")
    WaitSpawned(client)
    session.Eventually(lambda: "flint x5" in Inventory(client), timeout=10, message="the inventory of the client is lost")
    session.Expect(abs(Vitals(client)["thirst"] - 33) <= 3, f"thirst is not restored: {Vitals(client)}")

    session.Step("only the host saves")
    session.Expect("only the host" in client.Console("world_save"), "the client is able to save the world")

    existing = FindWorlds(host, "Test world")
    Save(host)
    slots = [slot for slot in FindWorlds(host, "Test world") if slot not in existing]
    session.Expect(len(slots) == 1, f"expected one new save, found {slots}")

    try:
        session.Step("the loaded world knows both players")
        client.Console("disconnect")
        client.WaitFlag("player.spawned", value=False)
        Load(host, f"{slots[0]} {port + 1}")
        client.Console(f"connect 127.0.0.1 {port + 1}")
        WaitSpawned(client)
        session.Eventually(lambda: "flint x5" in Inventory(client), timeout=10, message="the save lost the inventory of the client")
        session.Expect("flint" not in Inventory(host), "the host got the inventory of the client")
    finally:
        host.Console(f"world_delete {slots[0]}")


def Press(engine, path, component="UIButton"):
    """A click on a menu control: focus and Enter"""
    engine.Invoke(f"UI/{path}", "Focus", component=component)
    engine.WaitFrames(2)
    engine.Key("Enter")
    engine.WaitFrames(3)


@scenario(timeout=600, tags=["voidworks", "menu"], project=PROJECT, scene=PLANET)
def MenuKeepsWorld(session):
    """New game, pause, save, leave with saving and continue - through the menu buttons"""
    host = session.Launch("host")
    host.WaitSeconds(2.0)
    existing = set(FindWorlds(host, ""))

    try:
        session.Step("new game")
        session.Screenshot("host", "menu_main")
        Press(host, "Menu/NewGameButton")
        Press(host, "NewGameMenu/PublicToggle", "UIToggle")
        session.Screenshot("host", "menu_new_game")
        Press(host, "NewGameMenu/PublicToggle", "UIToggle")
        Press(host, "NewGameMenu/StartButton")
        SkipPrologue(host)
        host.Console("give stone 3")

        session.Step("pause stops the game time")
        host.Key("Escape")
        host.WaitFrames(3)
        session.Screenshot("host", "menu_pause")
        before = GameTime(host)
        host.WaitSeconds(2.0)
        session.Expect(GameTime(host) - before < 0.5, "the game time goes on in the pause menu")

        session.Step("save from the menu")
        Press(host, "PauseMenu/SaveButton")
        host.WaitFlag("world.saved", timeout=30)
        session.Expect(len(set(FindWorlds(host, "")) - existing) == 1, "the menu did not save the world")

        session.Step("settings and the list of worlds")
        Press(host, "PauseMenu/SettingsButton")
        session.Screenshot("host", "menu_settings")
        host.Key("Escape")
        host.WaitFrames(3)
        Press(host, "PauseMenu/LoadButton")
        Press(host, "WorldsMenu/Row0")
        session.Screenshot("host", "menu_worlds")
        host.Key("Escape")
        host.WaitFrames(3)
        host.Key("Escape")
        host.WaitFrames(3)
        before = GameTime(host)
        host.WaitSeconds(2.0)
        session.Expect(GameTime(host) - before > 1.0, "the game time stands after the menu is closed")

        session.Step("save and leave")
        host.Console("give flint 2")
        host.Key("Escape")
        host.WaitFrames(3)
        Press(host, "PauseMenu/LeaveButton")
        session.Screenshot("host", "menu_confirm")
        Press(host, "ConfirmMenu/FirstButton")
        host.WaitFlag("player.spawned", value=False)

        session.Step("scenarios, joining and continue")
        host.WaitSeconds(0.5)
        Press(host, "Menu/ScenariosButton")
        session.Screenshot("host", "menu_scenarios")
        host.Key("Escape")
        host.WaitFrames(3)
        Press(host, "Menu/JoinButton")
        session.Screenshot("host", "menu_join")
        Press(host, "JoinMenu/BackButton")
        Press(host, "Menu/ContinueButton")
        WaitSpawned(host)
        session.Eventually(lambda: Inventory(host) == "stone x3, flint x2", timeout=10, message=f"wrong inventory: {Inventory(host)}")
    finally:
        for slot in set(FindWorlds(host, "")) - existing:
            host.Console(f"world_delete {slot}")


@scenario(timeout=600, tags=["voidworks", "menu"], project=PROJECT, scene=PLANET)
def DebugScenariosRun(session):
    """Every debug scenario starts in its own temporary world and executes known commands"""
    host = session.Launch("host")
    listing = host.Console("scenario")
    ids = listing.split("scenarios: ")[1].split(", ")
    session.Expect(len(ids) > 3, f"unexpected list of scenarios: {listing}")

    for identifier in ids:
        session.Step(f"scenario {identifier}")
        host.Console(f"scenario {identifier}")
        host.WaitFlag("scenario.ready", timeout=SPAWN_TIMEOUT)
        host.WaitSeconds(0.5)
        session.Expect(Vitals(host)["health"] > 50, f"the player is dying in '{identifier}': {Vitals(host)}")
        session.Screenshot("host", f"scenario_{identifier}")

    lines = [line["text"] for line in host.ReadLog(contains="DebugScenarioRunner::Execute()", limit=500)["lines"]]
    session.Expect(lines, "no commands were executed")
    wrong = [line for line in lines if re.search(r"-> (Unknown|unknown|usage|no )|not available", line)]
    session.Expect(not wrong, f"scenario commands failed: {wrong}")
