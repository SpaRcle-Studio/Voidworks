"""Mods: the mods of Tests/Mods add and change content, the core works without any mod."""

import os
import re
import shutil
import time

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, DragStack, Port, SkipPrologue, WaitSpawned

TEST_MODS = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "Mods"))


def WaitInventory(session, engine, text):
    session.Eventually(lambda: text in engine.Console("inventory"), timeout=10, message=f"no '{text}': {engine.Console('inventory')}")


@scenario(timeout=400, tags=["voidworks", "mods", "network"], project=PROJECT, scene=PLANET)
def ModsAddAndOverrideContent(session):
    port = Port()
    host = session.Launch("host", commands=[f"host {port}"], arguments=["--extra-mods", TEST_MODS])
    WaitSpawned(host)

    session.Step("a dependency is loaded before the mod that needs it")
    mods = host.Console("mods")
    places = [mods.find(name) for name in ("base 1.0.0", "test_content 1.2.0", "test_override 1.0.0")]
    session.Expect(min(places) >= 0 and places == sorted(places), f"wrong order of mods: {mods}")
    session.Expect("NOT LOADED" not in mods, f"a mod is not loaded: {mods}")

    session.Step("data of an item: the last mod wins, the other fields stay")
    host.Console("give stone 24")
    WaitInventory(session, host, "stone x24")

    session.Step("a new item and its recipe")
    host.Console("craft test_gem")
    WaitInventory(session, host, "test_gem")

    session.Step("a removed recipe")
    host.Console("give cloth 1")
    host.Console("give stick 2")
    WaitInventory(session, host, "stick x2")
    host.Console("craft torch_cloth")
    host.WaitSeconds(0.5)
    session.Expect("torch" not in host.Console("inventory"), "the recipe is still there")

    session.Step("a new part")
    host.Console("build_site 6")
    built = host.Console("build test_block 4 4 4")
    session.Expect(built.startswith("built test_block"), f"build: {built}")

    session.Step("a player without these mods can't join")
    client = session.Launch("client", commands=[f"connect 127.0.0.1 {port}"])
    client.WaitSeconds(8.0)
    session.Expect("player.spawned" not in client.Flags(), "joined with other mods")
    session.allowErrors = True

    session.Step("a new body")
    moved = host.Console("tp phobos")
    session.Expect(moved == "teleported to phobos", f"tp: {moved}")
    host.WaitSeconds(2.0)
    body = host.Object("World Content/Phobos/Phobos Surface")
    session.Expect(body["enabled"], f"the surface of the new body is off: {body}")
    session.Screenshot("host", "phobos")


@scenario(timeout=500, tags=["voidworks", "mods", "save"], project=PROJECT, scene=PLANET)
def ItemsOfRemovedModAreKept(session):
    """An item and contents without a description keep their id and state, do nothing and work again when the mod is back"""
    session.WINDOW_SIZE = (1920, 1080)
    name = f"Mods {int(time.time())}"
    arguments = ["--extra-mods", TEST_MODS]

    def LoadWorld(engine):
        worlds = re.findall(r"^(\w+)  -  (.*)$", engine.Console("world_list"), re.MULTILINE)
        engine.Console(f"world_load {next(slot for slot, description in worlds if name in description)}")
        WaitSpawned(engine)

    def Save(engine):
        engine.Console("world_save")
        engine.WaitFlag("world.saved", timeout=30)

    modded = session.Launch("modded", arguments=arguments)
    modded.Console(f"world_new {name}")
    SkipPrologue(modded)
    modded.Console("god on")
    modded.Console("give test_gem 3 fresh")
    modded.Console("give pot:test_milk")
    WaitInventory(session, modded, "test_gem x3 moisture 1000000, pot:test_milk x1")
    Save(modded)
    modded.Stop()

    plain = session.Launch("plain")
    try:
        LoadWorld(plain)
        session.Step("they are shown as unknown ones with their state")
        plain.Console("language ru")
        WaitInventory(session, plain, "test_gem x3 moisture 1000000, pot:test_milk x1")
        plain.Key("Tab")
        plain.Console("hover 0")
        plain.WaitSeconds(1.0)
        session.Screenshot("plain", "item")
        plain.Console("hover 1")
        plain.WaitSeconds(1.0)
        session.Screenshot("plain", "contents")

        session.Step("they are moved like any others")
        DragStack(plain, 0, 2)
        WaitInventory(session, plain, "pot:test_milk x1, test_gem x3 moisture 1000000")
        DragStack(plain, 2, 0)
        WaitInventory(session, plain, "test_gem x3 moisture 1000000, pot:test_milk x1")
        plain.Key("Tab")

        session.Step("they do nothing")
        plain.Console("use test_gem")
        plain.Console("use pot:test_milk")
        plain.WaitSeconds(1.0)
        WaitInventory(session, plain, "test_gem x3 moisture 1000000, pot:test_milk x1")

        session.Step("one is dropped, seen and picked up")
        plain.Drag(0, 300, frames=4)
        plain.Key("_1")
        plain.WaitSeconds(0.3)
        plain.Key("Q")
        session.Eventually(lambda: "test_gem x2" in plain.Console("inventory"), timeout=10, message=f"not dropped: {plain.Console('inventory')}")
        plain.WaitSeconds(0.7)
        session.Screenshot("plain", "dropped")
        for _ in range(8):
            plain.Key("E")
            plain.WaitSeconds(0.5)
            if "test_gem x3" in plain.Console("inventory"):
                break
            plain.Drag(0, 25, frames=3)
        WaitInventory(session, plain, "test_gem x3 moisture 1000000")
        Save(plain)
        plain.Stop()

        session.Step("the mod is back")
        again = session.Launch("again", arguments=arguments)
        LoadWorld(again)
        WaitInventory(session, again, "test_gem x3 moisture 1000000, pot:test_milk x1")
        again.Console("god off")
        again.Console("vitals thirst 20")
        again.Console("use pot:test_milk")
        WaitInventory(session, again, "pot x1")
    finally:
        cleaner = session.Launch("cleaner")
        for slot, description in re.findall(r"^(\w+)  -  (.*)$", cleaner.Console("world_list"), re.MULTILINE):
            if name in description:
                cleaner.Console(f"world_delete {slot}")


@scenario(timeout=300, tags=["voidworks", "mods", "editor"], project=PROJECT)
def EditorShowsContentOfMods(session):
    """Bodies of mods are visible in the editor, but they are not saved with the scene. Edits a copy of the scene in the engine cache"""
    cache = os.path.join(os.environ["LOCALAPPDATA"], "SpaRcle-Studio", "SREngine", "AppCache", "Tests", "Voidworks")
    shutil.rmtree(cache, ignore_errors=True)
    os.makedirs(cache)
    copy = os.path.join(cache, "Planet.scene")
    shutil.copyfile(os.path.join(os.path.dirname(PROJECT), "Resources", *PLANET.split("/")), copy)

    engine = session.Launch("editor")
    engine.WaitFrames(30)
    engine.EditorOpen("Resources/Cache/Tests/Voidworks/Planet.scene", save=False)
    session.Eventually(lambda: engine.EditorState()["scene"].endswith("Voidworks/Planet.scene") and "Cache" in engine.EditorState()["scene"],
                       timeout=60, message="the scene was not opened")

    session.Step("bodies are there without Play")
    session.Eventually(lambda: len(engine.Find(component="CelestialBody")) == 10, timeout=60, message="no bodies in the editor")
    session.Eventually(lambda: engine.Object("World Content/Earth/Planet")["active"], timeout=10, message="the start body has no surface")
    engine.WaitSeconds(5.0)
    session.Screenshot("editor", "edit")

    session.Step("Play saves the scene without them")
    engine.EditorPlay()
    engine.WaitSeconds(3.0)
    session.Expect(len(engine.Find(component="CelestialBody")) == 10, "wrong number of bodies while playing")
    engine.EditorStop()
    session.Eventually(lambda: not engine.EditorState()["playing"], timeout=30, message="the scene did not stop")
    session.Eventually(lambda: len(engine.Find(component="CelestialBody")) == 10, timeout=60, message="no bodies after Stop")
    with open(copy, encoding="utf8") as file:
        saved = file.read()
    session.Expect("World Content" in saved and "CelestialBody" not in saved, "bodies of mods are saved with the scene")


@scenario(timeout=200, tags=["voidworks", "mods"], project=PROJECT, scene=PLANET)
def CoreWorksWithoutMods(session):
    engine = session.Launch("core", arguments=["--no-mods"])
    engine.WaitSeconds(2.0)

    session.Step("the menu is there, the content is not")
    mods = engine.Console("mods")
    session.Expect("base" in mods and "disabled" in mods, f"mods: {mods}")
    session.Expect(len(engine.Find(component="CelestialBody")) == 0, "there are bodies without mods")
    session.Screenshot("core", "menu")

    session.Step("there is nowhere to start")
    session.allowErrors = True
    engine.Console("world_new Nowhere")
    engine.WaitSeconds(2.0)
    session.Expect("player.spawned" not in engine.Flags(), "a world without a place to start is running")
    session.Screenshot("core", "no_world")
