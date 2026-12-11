"""Scenarios of the arrival from the Moon: the full prologue of a new player, the short one after death, the capsule of another player."""

import re
import time

from srengine_automation import scenario

from voidworks_common import (LANDING_ITEMS, PLANET, PROJECT, SPAWN_TIMEOUT, LaunchClient, LaunchHost, Objects, Port, SkipPrologue, WaitSpawned)

WORLD_PATTERN = re.compile(r"^(\w+)  -  (.*)$", re.MULTILINE)
PHASE_PATTERN = re.compile(r"phase (\w+), [\d.]+ s, iteration (\d+)")


def Phase(engine):
    """(phase, iteration) of the "prologue" console command"""
    match = PHASE_PATTERN.search(engine.Console("prologue"))
    if not match:
        raise AssertionError(f"unexpected 'prologue' output: {engine.Console('prologue')}")
    return match.group(1), int(match.group(2))


def Position(engine):
    return engine.Object("Player")["position"]


def Distance(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b)) ** 0.5


@scenario(timeout=600, tags=["voidworks", "prologue", "save"], project=PROJECT, scene=PLANET)
def NewPlayerFliesFromTheMoon(session):
    name = f"Prologue {int(time.time())}"
    host = session.Launch("host")

    try:
        session.Step("the whole flight, sped up")
        host.Console(f"world_new {name}")
        host.WaitFlag("prologue.active", timeout=SPAWN_TIMEOUT)
        session.Expect(Phase(host)[1] == 413, f"the first player is not 413: {Phase(host)}")

        phases = []
        deadline = time.time() + SPAWN_TIMEOUT
        while not phases or phases[-1] != "none":
            session.Expect(time.time() < deadline, f"the flight does not end: {phases}")
            phase = Phase(host)[0]
            if not phases or phases[-1] != phase:
                phases.append(phase)
                if phase not in ("none", "touchdown", "opening", "parachute"):
                    host.Console("prologue speed 5")
                session.Screenshot("host", phase)
                host.Console(f"prologue speed {1 if phase in ('touchdown', 'opening') else 5}")
            host.WaitSeconds(0.1)
        session.Expect([phase for phase in phases if phase not in ("touchdown", "opening")]
                       == ["journal", "launch", "cruise", "approach", "entry", "parachute", "none"], f"wrong phases: {phases}")
        WaitSpawned(host)

        session.Step("the capsule and the parachute are on the ground")
        session.Expect(Objects(host)[2] == LANDING_ITEMS, f"wrong items around the capsule: {host.Console('objects')}")
        session.Expect("413" in host.Console("prologue"), "the number changed after the landing")

        session.Step("the player walks out of the capsule")
        inside = Position(host)
        host.WaitSeconds(1.0)
        session.Expect(Distance(inside, Position(host)) < 0.2, "the capsule does not hold the player")
        host.Key("W", seconds=1.2)
        host.WaitSeconds(0.5)
        session.Expect(Distance(inside, Position(host)) > 2.5, f"the player is stuck: {Distance(inside, Position(host))} m")
        session.Screenshot("host", "outside")

        session.Step("a loaded world has no prologue")
        host.Console("world_save")
        host.WaitFlag("world.saved", timeout=30)
        slots = [slot for slot, description in WORLD_PATTERN.findall(host.Console("world_list")) if name in description]
        host.Console(f"world_load {slots[0]}")
        host.WaitFlag("player.spawned", value=False)
        WaitSpawned(host)
        session.Expect("prologue.active" not in host.Flags(), "the prologue started again")
        session.Eventually(lambda: Objects(host)[2] == LANDING_ITEMS, timeout=20, message="the capsule is lost")
        session.Expect(Phase(host)[1] == 413, f"the number is lost: {Phase(host)}")
    finally:
        for slot, description in WORLD_PATTERN.findall(host.Console("world_list")):
            if name in description:
                host.Console(f"world_delete {slot}")


@scenario(timeout=600, tags=["voidworks", "prologue"], project=PROJECT, scene=PLANET)
def DeathSendsTheNextIteration(session):
    host = LaunchHost(session, Port())
    session.Expect(Phase(host)[1] == 413, f"the first player is not 413: {Phase(host)}")
    host.Console("give stone 3")
    session.Eventually(lambda: "stone" in host.Console("inventory"), timeout=10, message="no stones")

    for iteration in (414, 415):
        session.Step(f"iteration {iteration}")
        items = Objects(host)[2]
        carried = 0 if host.Console("inventory") == "empty" else 1
        host.Console("vitals thirst 0")
        host.Console("vitals health 0")
        host.WaitFlag("prologue.active", timeout=30)
        session.Eventually(lambda: Phase(host)[1] == iteration, timeout=10, message=f"wrong number: {Phase(host)}")
        if iteration == 414:
            host.WaitSeconds(4.0)
            session.Screenshot("host", "record")
        SkipPrologue(host)
        session.Expect(host.Console("inventory") == "empty", "the next iteration kept the inventory")
        session.Eventually(lambda: Objects(host)[2] == items + carried + 1, timeout=10,
                           message=f"expected the capsule without the parachute, items before: {items}")


@scenario(timeout=600, tags=["voidworks", "prologue", "network"], project=PROJECT, scene=PLANET)
def CapsuleIsSeenByOthers(session):
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)

    session.Step("the client comes down")
    client.Console("prologue parachute 34")
    client.Console("prologue speed 0")

    def SeesParachute():
        return any(found.get("active", True) for found in host.Find(name="Canopy"))

    session.Eventually(SeesParachute, timeout=20, message="the host does not see the parachute")
    number = Phase(client)[1]
    session.Expect(number != Phase(host)[1], "two players have the same number")

    session.Step("the capsule stays for both")
    client.Console("prologue speed 1")
    SkipPrologue(client)
    session.Eventually(lambda: not host.Find(name="Canopy"), timeout=20, message="the parachute is still in the air")
    session.Eventually(lambda: Objects(host)[2] == Objects(client)[2] == LANDING_ITEMS, timeout=20, message="the players see different items")
    session.Screenshot("host", "host")
    session.Screenshot("client", "client")
