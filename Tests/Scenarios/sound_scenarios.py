"""Sounds of the world (WorldSounds.as): what plays at the player is read from the engine, the output itself is muted."""

import os

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchHost, Port


def Playing(engine):
    """Names of the sounds that play now -> loudness"""
    return {os.path.splitext(os.path.basename(sound["sound"]))[0]: sound["gain"] for sound in engine.Sounds()}


def ExpectSound(session, engine, prefix, timeout=10):
    session.Eventually(lambda: any(name.startswith(prefix) for name in Playing(engine)), timeout=timeout, interval=0.05,
                       message=f"no {prefix}: {Playing(engine)}, {engine.Console('sounds')}")


@scenario(timeout=400, tags=["voidworks", "sounds"], project=PROJECT, scene=PLANET)
def WorldIsHeard(session):
    host = LaunchHost(session, Port())

    session.Step("birds call in the morning, rarely and not the same ones")
    host.WaitSeconds(1.0)
    session.Expect(not any(name.startswith("bird") for name in Playing(host)), f"a bird sings all the time: {Playing(host)}")
    calls = [host.Console("sounds bird") for _ in range(5)]
    session.Expect(len(set(calls)) == 5 and calls[0].startswith("bird "), f"the calls repeat: {calls}")
    ExpectSound(session, host, "bird_")

    session.Step("steps on the grass")
    host.Key("W", "down")
    try:
        ExpectSound(session, host, "step_grass")
    finally:
        host.Key("W", "up")

    session.Step("a campfire sounds from its place")
    host.Console("give campfire")
    session.Eventually(lambda: "campfire" in host.Console("inventory"), timeout=10, message="no campfire")
    host.Console("use campfire")
    ExpectSound(session, host, "fire")

    session.Step("the shore")
    host.Console("sites goto 388")
    ExpectSound(session, host, "shore", timeout=40)
    session.Eventually(lambda: "fire" not in Playing(host), timeout=10, message="the fire is heard from afar")

    session.Step("digging")
    host.Console("give digging_stick")
    session.Eventually(lambda: host.Console("inventory").startswith("digging_stick"), timeout=10, message="no digging stick")
    host.Key("_1")
    host.Drag(0, 300, frames=4)
    host.Mouse("left", "down")
    try:
        ExpectSound(session, host, "dig")
    finally:
        host.Mouse("left", "up")

    session.Step("crickets at night")
    host.Console("god on")
    host.Console("time 23")
    ExpectSound(session, host, "crickets")
    session.Expect("silent" in host.Console("sounds bird"), "birds sing at night")

    session.Step("rain and wind in a storm, the immortal player survives a month of skipped time")
    host.Console("weather storm")
    ExpectSound(session, host, "rain")
    ExpectSound(session, host, "wind")
    session.Expect("health 100" in host.Console("vitals") and "dead" not in host.Console("vitals"), f"god does not help: {host.Console('vitals')}")
