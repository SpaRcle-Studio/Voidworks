"""Clay and heat (Heat.as, Drying.as, Processes.json): a wet pot cracks, a dry one is fired, a hot one burns the hands and cools down.
Clay modelling (Pottery.as): the coil goes where the mouse goes, ring after ring."""

import math
import random
import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, DragStack, LaunchHost, ModelPot, Port


def Build(session, engine, *parts):
    for part in parts:
        output = engine.Console(f"build {part}")
        session.Expect(output.startswith("built"), f"build {part}: {output}")
        engine.WaitFrames(3)


def Slot(engine, item):
    """Everything is given into the first slots of the hotbar"""
    return [stack.split(" x")[0] for stack in engine.Console("inventory").split(", ")].index(item)


def Items(engine, part="furnace"):
    return engine.Console(f"block {part}").split("items:")[1].strip()


def Moisture(engine, item):
    """0..1, None - there is no such item"""
    match = re.search(rf"\b{item} x\d+(?: moisture (\d+))?", engine.Console("inventory"))
    return int(match.group(1) or 0) / 1000000 if match else None


def Health(engine):
    return int(re.search(r"health (\d+)", engine.Console("vitals")).group(1))


def Pots(engine):
    """[(item, {property: value})] of the vessels in the inventory"""
    result = []
    for stack in engine.Console("inventory").split(", "):
        words = stack.split()
        if words[0].startswith("pot"):
            result.append((words[0], {key: words[i + 1] for i, key in enumerate(words) if key in ("form", "evenness", "capacity", "moisture", "servings")}))
    return result


def Own(data):
    """What belongs to the vessel itself"""
    return {key: data.get(key) for key in ("form", "evenness", "capacity")}


# the radii of the rings, cm, and how far the walls go from a circle: an even pot and a crooked one
EVEN, CROOKED = ((9, 10, 11, 11.5, 11, 10, 9), 0.05), ((8, 9, 9.5, 9, 8, 7.5), 0.9)


@scenario(timeout=700, tags=["voidworks", "pottery", "blocks"], project=PROJECT, scene=PLANET)
def PotIsDriedAndFired(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    host.Console("build_site 3")
    Build(session, host, "foundation 4 4 4")
    session.Eventually(lambda: host.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, host, "furnace 4 12 4")

    session.Step("pots are modelled and not crafted")
    host.Console("give clay 8")
    session.Eventually(lambda: "clay" in host.Console("inventory"), timeout=10, message="no clay")
    session.Expect("pot_raw" not in host.Console("journal").split("recipes:")[1] and "crafting" not in host.Console("craft pot_raw"), "a pot is still crafted")
    for radii, wobble in (EVEN, CROOKED, CROOKED, EVEN):
        ModelPot(session, host, radii, wobble)
    made = [data for _, data in Pots(host)]
    print(made)
    session.Expect(int(made[0]["evenness"]) > 90 and int(made[1]["evenness"]) < 78 and made[0]["form"] != made[1]["form"], f"wrong quality: {made}")

    session.Step("they dry on the ground")
    host.Drag(-250, 450, frames=4)
    # from the last one: the list of the inventory has no empty slots
    for slot in (3, 2, 1):
        host.Key(f"_{slot + 1}")
        host.WaitSeconds(0.3)
        host.Key("Q")
        host.WaitSeconds(0.5)
        host.Drag(250, 0, frames=4)
    session.Expect(len(Pots(host)) == 1, f"the pots are still in the backpack: {host.Console('inventory')}")
    host.Console("timescale 60")
    host.WaitSeconds(32.0)
    host.Console("timescale 1")
    host.WaitSeconds(1.5)
    host.Drag(-500, 0, frames=4)
    host.WaitSeconds(0.5)
    session.Screenshot("host", "dry")
    host.Drag(-250, 40, frames=4)
    for left in range(3):
        host.WaitSeconds(0.5)
        host.Key("E")
        session.Eventually(lambda: len(Pots(host)) == 2 + left, timeout=10, message=f"pot {left} is not picked up: {host.Console('inventory')}")
        host.Drag(250, 0, frames=4)
    dry = [Own(data) for _, data in Pots(host) if "moisture" not in data]
    session.Expect(sorted(map(str, dry)) == sorted(str(Own(data)) for data in made[:3]), f"the pots changed while they dried: {made} -> {dry}")

    def Find(isEven, isDry=True):
        for index, stack in enumerate(host.Console("inventory").split(", ")):
            if stack.startswith("pot_raw") and (int(re.search(r"evenness (\d+)", stack).group(1)) >= 78) == isEven and ("moisture" not in stack) == isDry:
                return index
        raise AssertionError(f"no such pot: {host.Console('inventory')}")

    def Fuel(count):
        for item in (f"log {count}", "flint 1", "fiber 3"):
            host.Console(f"give {item}")
        host.WaitSeconds(0.5)
        host.Console(f"block furnace fuel log {count}")
        host.WaitSeconds(0.5)

    def Take(expected):
        host.Console("timescale 1")
        host.WaitSeconds(0.5)
        host.Console("block furnace move 1000 3000")
        session.Eventually(lambda: expected in host.Console("inventory"), timeout=10, message=f"no {expected}: {host.Console('inventory')}")

    session.Step("a crooked one is fired from the cold furnace, slowly")
    Fuel(4)
    host.Console("block furnace draft 1")
    host.WaitSeconds(0.3)
    host.Console("block furnace open")
    session.Eventually(lambda: "open" in host.Console("block furnace"), timeout=10, message="the furnace did not open")
    host.Console(f"block furnace move {Find(False)} 3000")
    host.WaitSeconds(0.5)
    host.Console("block furnace light")
    session.Eventually(lambda: ", lit," in host.Console("block furnace"), timeout=10, message="the furnace is not lit")
    host.WaitSeconds(1.0)
    session.Screenshot("host", "crooked_cold")
    host.Console("timescale 20")
    session.Eventually(lambda: int(re.search(r"walls (\d+)", host.Console("block furnace")).group(1)) > 250, timeout=60, message="the furnace is cold")
    host.Console("block furnace draft 3")
    session.Eventually(lambda: Items(host) == "pot x1", timeout=90, message=f"the crooked pot is not fired: {host.Console('block furnace')}")
    Take("pot x1")
    session.Expect(Own(next(data for item, data in Pots(host) if item == "pot")) == Own(made[1]), f"the fire changed the pot: {made[1]} -> {Pots(host)}")

    session.Step("the other crooked one cracks in the heat, an even one does not care")
    host.Console(f"block furnace move {Find(False)} 3000")
    host.WaitSeconds(2.5)
    session.Screenshot("host", "crooked_hot")
    session.Expect(Items(host) == "pot_raw x1", f"the player has no time to take it out: {host.Console('block furnace')}")
    host.Console("timescale 5")
    session.Eventually(lambda: Items(host) == "shards x1", timeout=20, message=f"the crooked pot did not crack: {host.Console('block furnace')}")
    Take("shards")
    session.Expect("form" not in re.search(r"shards[^,]*", host.Console("inventory")).group(0), "the shards keep the form")
    Fuel(2)
    host.Console(f"block furnace move {Find(True)} 3000")
    host.Console("timescale 20")
    session.Eventually(lambda: Items(host) == "pot x1", timeout=90, message=f"the even pot is not fired: {host.Console('block furnace')}")
    host.Console("timescale 1")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "fired")

    session.Step("the hot pot burns the hands until it cools down")
    host.Console("god off")
    host.Console("block furnace move 1000 3000")
    session.Eventually(lambda: sum(item == "pot" for item, _ in Pots(host)) == 2, timeout=10, message=f"the pot is lost: {host.Console('inventory')}")
    host.WaitSeconds(2.5)
    session.Screenshot("host", "hot")
    burnt = Health(host)
    session.Expect(burnt < 100, "the hot pot does not burn")
    host.Console("god on")
    host.Console("timescale 60")
    host.WaitSeconds(8.0)
    host.Console("timescale 1")
    host.WaitSeconds(0.5)
    host.Console("god off")
    host.WaitSeconds(2.5)
    session.Expect(Health(host) == 100, f"the pot is still hot: {Health(host)}")
    host.Console("god on")

    session.Step("a wet pot cracks in the fire")
    Fuel(2)
    if ", out," in host.Console("block furnace"):
        host.Console("block furnace light")
    host.Console(f"block furnace move {Find(True, False)} 3000")
    host.Console("timescale 20")
    session.Eventually(lambda: Items(host) == "shards x1", timeout=30, message=f"the wet pot did not crack: {host.Console('block furnace')}")
    host.Console("timescale 1")
    host.Console("block furnace close")
    host.WaitSeconds(0.5)

    session.Step("the form is in the hand")
    host.Key(f"_{Slot(host, 'pot') + 1}")
    host.WaitSeconds(0.7)
    session.Screenshot("host", "held")
    session.Expect(len(host.GetProperty("Player", "form", component="HeldItem")) > 100, "no form in the hand")

    session.Step("the form stays while there is water and food in it")
    host.Console("time 11")
    host.Drag(900, 0, frames=4)
    host.Console("dig 2.5 0 2 1.2 4")
    host.WaitSeconds(1.5)
    host.Console("water 6 2 2.5 0 0")
    host.WaitSeconds(5.0)
    for _ in range(8):
        host.Key("R")
        host.WaitSeconds(0.4)
        if "pot:water" in host.Console("inventory"):
            break
        host.Drag(0, 30, frames=3)
    item, filled = Pots(host)[0]
    session.Expect(item == "pot:water" and Own(filled) == Own(made[1]), f"the water is not in the same pot: {made[1]} -> {item} {filled}")
    session.Screenshot("host", "water")

    session.Step("a small pot holds less food and gives fewer servings")
    host.Console("give rye_grain 8")
    session.Eventually(lambda: "rye_grain" in host.Console("inventory"), timeout=10, message="no grain")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    # the grain is in the empty slot of the wet pot
    DragStack(host, 4, 1)
    session.Eventually(lambda: host.Console("inventory").count("rye_grain") == 5, timeout=10, message=f"four pieces are expected: {host.Console('inventory')}")
    session.Screenshot("host", "food")
    host.Key("Tab")
    host.Console("give campfire")
    session.Eventually(lambda: "campfire" in host.Console("inventory"), timeout=10, message="no campfire")
    host.Drag(400, 250, frames=4)
    host.WaitSeconds(0.3)
    host.Console("use campfire")
    session.Eventually(lambda: "campfire" not in host.Console("inventory"), timeout=10, message="the campfire is not placed")
    host.Drag(0, 150, frames=4)
    host.Key("_2")
    host.WaitSeconds(0.5)
    host.Key("R")
    session.Eventually(lambda: "pot:porridge" in host.Console("inventory"), timeout=10, message=f"not porridge: {host.Console('inventory')}")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "porridge")
    item, cooked = Pots(host)[0]
    session.Expect("servings" not in cooked and Own(cooked) == Own(made[1]), f"wrong porridge: {item} {cooked}")
    # two servings instead of three
    for left in (1, 0):
        host.Console("use pot:porridge")
        session.Eventually(lambda: Pots(host)[0][1].get("servings", "0") == str(left), timeout=10, message=f"not eaten: {host.Console('inventory')}")
    session.Expect(Pots(host)[0] == ("pot", Own(made[1])), f"not the same pot is empty: {Pots(host)[0]}")


# Pottery.as: handSpeed, radialShare, layTilt
HAND_SPEED, RADIAL_SHARE, TILT = 0.00028, 0.6, math.radians(48.0)


def Vessel(engine):
    output = engine.Console("clay")
    match = re.search(r"rings (\d+), laid (\d+) deg.* even (\d+), last ring (\d+), smooth ([0-9.]+), shape (\w+), clay (\d+), hand (-?\d+) deg ([0-9.]+) cm", output)
    if not match:
        raise AssertionError(f"unexpected 'clay' output: {output}")
    return {"rings": int(match.group(1)), "laid": int(match.group(2)), "even": int(match.group(3)), "ring": int(match.group(4)), "smooth": float(match.group(5)),
            "shape": match.group(6), "clay": int(match.group(7)), "angle": math.radians(float(match.group(8))), "radius": float(match.group(9)) * 0.01}


def Circle(engine, turns, noise=0.0, shift=0.0, rng=None):
    """Leads the hand around the rim; noise - how far from the circle it strays, m, shift - how much wider the circle gets in a turn"""
    steps = 40
    middle = Vessel(engine)["radius"]
    step = math.copysign(2.0 * math.pi / steps, turns)
    for i in range(round(abs(turns) * steps)):
        if i % 10 == 0:
            state = Vessel(engine)
            radius, angle = state["radius"], state["angle"]
        middle += shift / steps
        wanted = middle + (rng.uniform(-noise, noise) if rng else 0.0)
        outward, along = (wanted * math.cos(step) - radius) / RADIAL_SHARE, wanted * math.sin(step)
        x, z = outward * math.cos(angle) - along * math.sin(angle), outward * math.sin(angle) + along * math.cos(angle)
        engine.Drag(x / HAND_SPEED, -z * math.sin(TILT) / HAND_SPEED)
        angle, radius = angle + step, wanted


def StartModelling(session, engine):
    engine.Key(f"_{Slot(engine, 'clay') + 1}")
    engine.Key("R")
    engine.WaitSeconds(0.4)
    engine.Mouse("left", seconds=0.8)
    session.Eventually(lambda: "no bottom" not in engine.Console("clay"), timeout=5, message="no bottom")
    session.Expect(Vessel(engine)["clay"] == 1, "modelling did not start with the clay in the hand")


def ClayCount(engine):
    match = re.search(r"\bclay x(\d+)", engine.Console("inventory"))
    return int(match.group(1)) if match else 0


@scenario(timeout=400, tags=["voidworks", "pottery"], project=PROJECT, scene=PLANET)
def PotIsModelled(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    host.Console("give clay 16")
    session.Eventually(lambda: ClayCount(host) == 16, timeout=10, message="no clay")
    host.Drag(0, 150, frames=4)

    session.Step("a coil is laid where the hand goes, back - it is taken off")
    StartModelling(session, host)
    host.Mouse("left", "down")
    Circle(host, 0.6)
    laid = Vessel(host)["laid"]
    session.Expect(190 < laid < 240, f"laid {laid} degrees of 216")
    Circle(host, -0.4)
    back = Vessel(host)["laid"]
    session.Expect(50 < back < 100, f"{back} degrees are left of {laid}, 72 expected")

    session.Expect("use.clay" in host.Console("journal"), "clay is not identified")

    session.Step("something that is not a thing is crushed, the clay comes back")
    Circle(host, 1.2)
    host.Mouse("left", "up")
    state = Vessel(host)
    session.Expect(state["rings"] == 1 and state["shape"] == "none", f"one closed ring expected: {state}")
    host.Key("E")
    session.Eventually(lambda: ClayCount(host) == 16, timeout=10, message=f"the clay is lost: {host.Console('inventory')}")
    session.Expect("pot_raw" not in host.Console("inventory"), "a pot of one ring")

    session.Step("a steady hand makes a better pot than a shaking one")
    evenness = {}
    for name, noise in (("steady", 0.0005), ("shaking", 0.009)):
        rng = random.Random(1)
        StartModelling(session, host)
        host.Mouse("left", "down")
        turns = 0
        while Vessel(host)["shape"] != "pot" and turns < 12:
            Circle(host, 1.0, noise, shift=0.004 if turns < 3 else -0.004, rng=rng)
            turns += 1
        host.Mouse("left", "up")
        host.WaitSeconds(0.4)
        session.Screenshot("host", name)
        state = Vessel(host)
        print(name, turns, "turns", state)
        session.Expect(state["shape"] == "pot", f"no pot after {turns} turns: {state}")
        evenness[name] = state["even"]

        if name == "steady":
            host.Mouse("right", "down")
            for height in (0, 250, -500):
                host.Drag(0, height, frames=3)
                host.Drag(1030, 0, frames=20)
            host.Mouse("right", "up")
            host.WaitSeconds(0.5)
            session.Expect(Vessel(host)["smooth"] > state["smooth"] + 0.2, f"the seams are not smoothed: {Vessel(host)}")
            session.Screenshot("host", "smoothed")

        clay = ClayCount(host)
        host.Key("E")
        session.Eventually(lambda: host.Console("inventory").count("pot_raw") == len(evenness), timeout=10, message=f"no pot: {host.Console('inventory')}")
        session.Expect(Moisture(host, "pot_raw") == 1.0 and ClayCount(host) == clay, f"the pot is dry or the clay is wrong: {host.Console('inventory')}")
    session.Expect(evenness["steady"] >= evenness["shaking"] + 10, f"the hand does not matter: {evenness}")

    session.Step("without clay the coil stops")
    left = ClayCount(host)
    StartModelling(session, host)
    host.Mouse("left", "down")
    rings = Vessel(host)["rings"]
    for _ in range(14):
        Circle(host, 1.0)
        if ClayCount(host) == 0 and Vessel(host)["laid"] == rings:
            break
        rings = Vessel(host)["laid"]
    host.Mouse("left", "up")
    session.Screenshot("host", "no_clay")
    state = Vessel(host)
    session.Expect(state["clay"] == left and ClayCount(host) == 0, f"not all the clay is used: {state}, {host.Console('inventory')}")
    host.Key("E")
    host.WaitSeconds(0.5)
    session.Expect(host.Console("clay end") == "not modelling", "modelling did not end")


@scenario(timeout=300, tags=["voidworks", "pottery"], project=PROJECT, scene=PLANET)
def GrownVesselStaysVessel(session):
    """Whatever is laid on a thing, up to the last ring: it is still some thing and can be taken"""
    session.WINDOW_SIZE = (1400, 1600)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    for bottom, shifts in ((6, (1.1,) * 13), (6, (-1.1,) * 3 + (0.0,) * 10), (12, (0.0,) * 13), (12, (-1.1,) * 13), (9, (1.1,) * 6 + (-1.1,) * 7)):
        host.Console("clay")
        host.Console(f"clay bottom {bottom}")
        radius, was_thing = bottom, False
        for ring, shift in enumerate(shifts):
            radius = min(max(radius + shift, 3.5), 16.5)
            host.Console(f"clay ring {radius:.1f} 0.1")
            shape = Vessel(host)["shape"]
            session.Expect(shape != "none" or not was_thing, f"bottom {bottom}, ring {ring + 1} of {radius:.1f} cm is not a thing any more: {host.Console('clay')}")
            was_thing = shape != "none"
        host.WaitSeconds(0.6)
        session.Screenshot("host", f"bottom{bottom}_{shifts[0]}")
        session.Expect(was_thing, f"bottom {bottom}, the last ring of {radius:.1f} cm - nothing: {host.Console('clay')}")
        host.Console("clay end")


@scenario(timeout=300, tags=["voidworks", "pottery", "blocks"], project=PROJECT, scene=PLANET)
def ColdFireIsExplained(session):
    """A fire that never reaches the heat of the process says so: without it the timer stands still for no visible reason"""
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    host.Console("build_site 3")
    Build(session, host, "foundation 4 4 4")
    session.Eventually(lambda: host.Console("structures").startswith("structures: 1"), timeout=10, message="no structure")
    Build(session, host, "furnace 4 12 4")
    for item in ("pot_raw", "log 4", "flint 1", "fiber 3"):
        host.Console(f"give {item}")
    session.Eventually(lambda: "fiber" in host.Console("inventory"), timeout=10, message="no fiber")
    host.Console("block furnace fuel log 4")
    host.Console("block furnace draft 1")
    host.WaitSeconds(0.5)
    host.Console("block furnace open")
    session.Eventually(lambda: "open" in host.Console("block furnace"), timeout=10, message="the furnace did not open")
    host.Console("block furnace move 0 3000")
    host.WaitSeconds(0.3)
    host.Console("block furnace light")

    def Hint():
        return host.GetProperty("UI/Block/Furnace/Hint", "m_text", component="TextMesh")

    session.Step("a narrow draft is not enough")
    session.Eventually(lambda: "Открой заслонку" in Hint(), timeout=10, message=f"no advice: {Hint()}")
    host.Console("timescale 20")
    host.WaitSeconds(20.0)
    host.Console("timescale 1")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "cold")
    session.Expect("Открой заслонку" in Hint() and int(re.search(r"fire (\d+)", host.Console("block furnace")).group(1)) < 600, f"wrong advice: {Hint()}")

    session.Step("an open one warms the pot up and fires it")
    host.Console("block furnace draft 3")
    session.Eventually(lambda: "прогрет до" in Hint(), timeout=10, message=f"no progress of warming: {Hint()}")
    session.Screenshot("host", "warming")
    host.Console("timescale 20")
    session.Eventually(lambda: "осталось" in Hint() and "5:00" not in Hint(), timeout=30, message=f"the timer stands: {Hint()}")
    session.Eventually(lambda: Items(host) == "pot x1", timeout=60, message=f"the pot is not fired: {host.Console('block furnace')}")


@scenario(timeout=300, tags=["voidworks", "pottery", "blocks"], project=PROJECT, scene=PLANET)
def PotIsFiredInPit(session):
    """A pit in the ground fires pottery without stones: no damper, the heat comes from the amount of fuel and stays below the furnace"""
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    host.Console("build_site 3")
    # build puts a new structure 0.6 m into the ground, the half of a cell up leaves the sink of the pit
    Build(session, host, "firing_pit 4 8 4")
    session.Eventually(lambda: host.Console("block firing_pit").startswith("firing_pit"), timeout=10, message="no pit")
    for item in ("pot_raw", "log 3", "flint 1", "fiber 3"):
        host.Console(f"give {item}")
    session.Eventually(lambda: "fiber" in host.Console("inventory"), timeout=10, message="no fiber")
    host.Console("block firing_pit fuel log 3")
    host.WaitSeconds(0.5)
    host.Console("block firing_pit open")
    session.Eventually(lambda: "open" in host.Console("block firing_pit"), timeout=10, message="the pit did not open")
    host.Console(f"block firing_pit move {Slot(host, 'pot_raw')} 3000")
    host.WaitSeconds(0.3)
    host.Console("block firing_pit light")
    session.Eventually(lambda: ", lit," in host.Console("block firing_pit"), timeout=10, message="the pit is not lit")

    def Hint():
        return host.GetProperty("UI/Block/Furnace/Hint", "m_text", component="TextMesh")

    def Fire():
        return int(re.search(r"fire (\d+)", host.Console("block firing_pit")).group(1))

    session.Step("three logs fire a pot, the heat stays below the furnace")
    host.WaitSeconds(1.0)
    session.Screenshot("host", "lit")
    session.Expect("Открой заслонку" not in Hint(), f"the pit has no damper: {Hint()}")
    hottest = 0
    host.Console("timescale 20")
    for _ in range(60):
        hottest = max(hottest, Fire())
        if Items(host, "firing_pit") == "pot x1":
            break
        host.WaitSeconds(1.0)
    host.Console("timescale 1")
    session.Expect(Items(host, "firing_pit") == "pot x1", f"the pot is not fired: {host.Console('block firing_pit')}")
    session.Expect(600 < hottest < 800, f"wrong heat of the pit: {hottest}")
    host.Console("block firing_pit close")
    host.Drag(0, 250, frames=4)
    host.WaitSeconds(0.5)
    session.Screenshot("host", "fired")
