"""Scenarios of the journal: what a player learns from items, recipes that follow, identification, saves and other players."""

import re
import time

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchClient, LaunchHost, Port, SkipPrologue, WaitSpawned

WORLD_PATTERN = re.compile(r"^(\w+)  -  (.*)$", re.MULTILINE)


def Journal(engine):
    """(entries, recipes) of the "journal" console command"""
    output = engine.Console("journal")
    entries, recipes = output.split("; recipes:")
    return entries.split(":", 1)[1].split(), recipes.split()


def Give(session, engine, *items):
    for item in items:
        engine.Console(f"give {item}")
    last = "item." + items[-1].split()[0]
    session.Eventually(lambda: last in Journal(engine)[0], timeout=10, message=f"{last} is not in the journal")


@scenario(timeout=400, tags=["voidworks", "knowledge"], project=PROJECT, scene=PLANET)
def ItemsRecallRecipes(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("language en")
    session.Expect(Journal(host) == ([], []), f"a new player knows something: {Journal(host)}")

    session.Step("a recipe appears with the last unknown ingredient")
    Give(session, host, "stone 4")
    session.Expect(Journal(host)[1] == [], f"a stone alone is enough: {Journal(host)}")
    Give(session, host, "stick 4")
    session.Expect(Journal(host)[1] == ["campfire", "digging_stick"], f"wrong recipes of a stone and a stick: {Journal(host)}")
    Give(session, host, "flint 2")
    session.Expect(Journal(host)[1] == ["campfire", "digging_stick"], f"flint alone gave recipes: {Journal(host)}")
    Give(session, host, "flint_axe_head", "fiber 4")
    session.Expect("stone_axe" in Journal(host)[1], f"no axe: {Journal(host)}")
    session.Screenshot("host", "recalled")

    session.Step("flint is not identified in the hands")
    session.Expect("use.flint" not in Journal(host)[0], "flint is identified at once")
    host.Console("journal open flint")
    host.WaitFrames(5)
    session.Screenshot("host", "unidentified")

    session.Step("J and Tab close the journal")
    host.Key("J")
    host.WaitFrames(5)
    session.Expect(host.Console("journal").startswith("unread 0"), "the read entries are still new")
    host.Key("J")
    host.WaitFrames(5)
    host.Key("Tab")
    host.WaitFrames(5)

    session.Step("the first flake identifies flint")
    host.Key("_3")
    host.Key("R")
    host.WaitSeconds(0.3)
    for i in range(20):
        host.Console(f"knap turn {i * 37} {i * 23}")
        if "last flake" in host.Console("knap strike 0.95"):
            break
    session.Eventually(lambda: "use.flint" in Journal(host)[0], timeout=10, message="flint is not identified")
    host.Key("E")
    host.WaitFrames(5)
    session.Screenshot("host", "identified")

    session.Step("berries are identified by the taste")
    Give(session, host, "berries 3")
    host.Console("vitals hunger 50")
    host.Console("use berries")
    session.Eventually(lambda: "use.berries" in Journal(host)[0], timeout=10, message="berries are not identified")


@scenario(timeout=600, tags=["voidworks", "knowledge", "network"], project=PROJECT, scene=PLANET)
def KnowledgeIsPersonal(session):
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)

    session.Step("the other player learns nothing from what the first one has")
    Give(session, host, "stone 4", "stick 4")
    session.Expect(Journal(client) == ([], []), f"knowledge leaked: {Journal(client)}")

    session.Step("a finished thing teaches its recipe")
    Give(session, client, "torch")
    session.Expect("torch" in Journal(client)[1] and "campfire" not in Journal(client)[1], f"wrong recipes: {Journal(client)}")


@scenario(timeout=600, tags=["voidworks", "knowledge", "save"], project=PROJECT, scene=PLANET)
def KnowledgeIsSaved(session):
    name = f"Knowledge {int(time.time())}"
    host = session.Launch("host")
    host.Console(f"world_new {name}")
    SkipPrologue(host)
    Give(session, host, "stone 4", "stick 4")
    expected = Journal(host)

    try:
        session.Step("save and load")
        host.Console("world_save")
        host.WaitFlag("world.saved", timeout=30)
        slot = next(slot for slot, description in WORLD_PATTERN.findall(host.Console("world_list")) if name in description)
        host.Console(f"world_load {slot}")
        host.WaitFlag("player.spawned", value=False)
        WaitSpawned(host)
        session.Eventually(lambda: Journal(host) == expected, timeout=20, message=f"the knowledge is lost, expected {expected}")

        session.Step("the next iteration remembers what the previous one knew")
        host.Console("vitals health 0")
        SkipPrologue(host)
        session.Expect("414" in host.Console("prologue"), f"no next iteration: {host.Console('prologue')}")
        session.Expect(Journal(host) == expected, f"the knowledge died with the character: {Journal(host)}")
    finally:
        for slot, description in WORLD_PATTERN.findall(host.Console("world_list")):
            if name in description:
                host.Console(f"world_delete {slot}")
