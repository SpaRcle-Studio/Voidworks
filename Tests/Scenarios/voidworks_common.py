"""Helpers shared by the scenario files. The runner loads *_scenarios.py files by path, so a scenario file must not import
another one: its scenarios would be registered twice.

The planet spawn point is the same for every player, terrain objects around it are compared by the checksum
of the "objects" console command at a fixed terrain point."""

import os
import random
import re

PROJECT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".srproject"))
PLANET = "Voidworks/Scenes/Planet.scene"
SPAWN_AREA = "400 -18234 8414 764"
SPAWN_TIMEOUT = 180.0
# the capsule, two pieces of the parachute cloth and the cord
LANDING_ITEMS = 4

OBJECTS_PATTERN = re.compile(r"objects within \S+ m: (\d+), checksum (\S+); .*world items (\d+)")
LEAF_PATTERN = re.compile(r"leaf \d+ at (-?\d+)")


def LeafAngles(engine):
    """Angles of the animated door leaves and lids of the "structures" console command in degrees, 0 - closed"""
    return [int(value) for value in LEAF_PATTERN.findall(engine.Console("structures"))]


def Objects(engine, arguments="5"):
    """(objects count, checksum, world items) of the "objects" console command"""
    output = engine.Console("objects " + arguments)
    match = OBJECTS_PATTERN.search(output)
    if not match:
        raise AssertionError(f"unexpected 'objects' output: {output}")
    return int(match.group(1)), match.group(2), int(match.group(3))


def Port():
    return random.randint(27100, 27900)


def WaitSpawned(engine):
    engine.WaitFlag("player.spawned", timeout=SPAWN_TIMEOUT)


def SkipPrologue(engine):
    """A new player of a saved world arrives from the Moon, worlds of "host" and of the debug scenarios start on the ground"""
    engine.WaitFlag("prologue.active", timeout=SPAWN_TIMEOUT)
    engine.Console("prologue skip")
    WaitSpawned(engine)


def LaunchHost(session, port, name="host"):
    host = session.Launch(name, commands=[f"host {port}"])
    WaitSpawned(host)
    return host


def LaunchClient(session, port, name="client"):
    client = session.Launch(name, commands=[f"connect 127.0.0.1 {port}"])
    WaitSpawned(client)
    return client


def WaitLoaded(session, engine, timeout=120.0):
    """Objects around the spawn appear with terrain chunks: the area is compared once the count stops changing"""
    history = []

    def IsStable():
        history.append(Objects(engine, SPAWN_AREA)[0])
        return len(history) >= 4 and history[-1] == history[-2] == history[-3] == history[-4] and history[-1] > 0

    session.Eventually(IsStable, timeout=timeout, interval=1.0, message="terrain objects keep loading")
    return Objects(engine, SPAWN_AREA)


def HarvestNearSpawn(session, engine):
    """Harvest without leaving the spawn: chunks around the compared area stay the same as at other players"""
    output = engine.Console("objects_harvest 60")
    session.Expect(output.startswith("harvested"), f"objects_harvest: {output}")
    return output


def GotoHarvestable(session, engine, kind=""):
    """kind - id in Harvest.json, any object by default"""
    output = engine.Console(f"objects_goto 300 {kind}".strip())
    session.Expect(output.startswith("moved to"), f"objects_goto: {output}")
    engine.WaitSeconds(1.0)
    return output
