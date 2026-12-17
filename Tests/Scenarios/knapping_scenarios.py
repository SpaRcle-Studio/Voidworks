"""Stone knapping (Knapping.as, KnapShapes.as): the mouse aims, turns and strikes, every flake takes a part of the blank, what
looks like a thing becomes an item, and its quality passes to the tool made of it."""

import random
import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchClient, LaunchHost, Port

STATE = re.compile(r"volume (\S+) cm3, faces \d+, strikes (\d+), last (\w+), shape (\w+), size (\S+) x (\S+) x (\S+) cm")


def State(engine, arguments=""):
    """volume in cm3, the last result, the shape in the hands, its thickness in cm, the needed power or None without a target"""
    output = engine.Console(f"knap {arguments}".strip())
    match = STATE.search(output)
    if not match:
        raise AssertionError(f"unexpected 'knap' output: {output}")
    edge = re.search(r"needs ([0-9.]+)", output)
    return {"volume": float(match.group(1)), "result": match.group(3), "shape": match.group(4), "thickness": float(match.group(7)),
            "needed": float(edge.group(1)) if edge else None}


def Slots(engine):
    """[(item, count, {property: value})]"""
    result = []
    for stack in engine.Console("inventory").split(", "):
        words = stack.split()
        if len(words) >= 2:
            result.append((words[0], int(words[1][1:]), dict(zip(words[2::2], words[3::2]))))
    return result


def Count(engine, item):
    return sum(count for name, count, _ in Slots(engine) if name == item)


def Give(session, engine, *items):
    for item in items:
        engine.Console(f"give {item}")
    last = items[-1].split()[0]
    session.Eventually(lambda: Count(engine, last) > 0, timeout=10, message=f"no {last}")


def Start(session, engine):
    engine.Key(f"_{[name for name, _, _ in Slots(engine)].index('flint') + 1}")
    engine.Key("R")
    session.Eventually(lambda: "volume" in engine.Console("knap turn 0 0"), timeout=10, message="knapping did not start")


def KnapBoth(session, host, rng):
    """Strikes at random, as a person who does not know how, until there are a blade and an axe head. Returns how many stones it took"""
    stones, log = 0, []
    while (Count(host, "flint_blade") == 0 or Count(host, "flint_axe_head") == 0) and stones < 12:
        stones += 1
        Start(session, host)
        strikes = 0
        for _ in range(120):
            host.Console(f"knap turn {rng.uniform(-180, 180):.0f} {rng.uniform(-90, 90):.0f}")
            state = State(host, f"aim {rng.uniform(-0.035, 0.035):.3f} {rng.uniform(-0.025, 0.025):.3f}")
            if state["needed"] is None or state["needed"] > 0.9:
                continue
            state = State(host, f"strike {min(max(state['needed'] + 0.05, rng.choice([0.45, 0.65, 0.85])), 1.0):.2f}")
            strikes += 1
            if strikes in (3, 8):
                session.Screenshot("host", f"stone{stones}_strike{strikes}")
            if state["shape"] == "axe" or state["result"] == "snap" or state["thickness"] < 1.5:
                break
        host.WaitFrames(3)
        session.Screenshot("host", f"stone{stones}_done")
        log.append(f"{strikes} strikes -> {state['shape']}")
        heads = Count(host, "flint_axe_head")
        host.Key("E")
        if state["shape"] == "axe":
            session.Eventually(lambda: Count(host, "flint_axe_head") > heads, timeout=10, message="the axe head is not taken")
        host.WaitSeconds(0.3)
    print(f"stones: {log}; {host.Console('inventory')}")
    session.Expect(Count(host, "flint_blade") > 0 and Count(host, "flint_axe_head") > 0, f"no blade or axe head: {log}, {host.Console('inventory')}")
    return stones


def ExpectRichText(session, host, path):
    """Properties of items are written with tags: without richText the player sees them as text"""
    session.Expect(host.GetProperty(path, "m_richText", component="TextMesh") is True, f"{path} shows tags as text")


def Craft(session, host, tool):
    output = host.Console(f"craft {tool}")
    session.Expect(output.startswith("crafting"), f"craft {tool}: {output}")
    session.Eventually(lambda: Count(host, tool) == 1, timeout=10, message=f"no {tool}")


def Hold(engine, item):
    slot = [name for name, _, _ in Slots(engine)].index(item)
    if slot >= 9:
        # out of the hotbar: a digit over a slot of the open backpack swaps it with that slot of the hotbar
        engine.Key("Tab")
        engine.WaitFrames(5)
        engine.Console(f"hover {slot}")
        engine.WaitFrames(3)
        engine.Key("_1")
        engine.WaitFrames(3)
        engine.Console("hover -1")
        engine.Key("Tab")
        engine.WaitSeconds(0.5)
        slot = 0
    engine.Key(f"_{slot + 1}")
    engine.WaitSeconds(0.5)


@scenario(timeout=400, tags=["voidworks", "knapping"], project=PROJECT, scene=PLANET)
def FlintIsKnapped(session):
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    Give(session, host, "flint 1")

    session.Step("there is nothing to strike with")
    host.Key("_1")
    host.Key("R")
    host.WaitSeconds(0.3)
    session.Expect(host.Console("knap end") == "not knapping", "knapping without a hammer stone")

    session.Step("an untouched stone is not spent")
    Give(session, host, "stone 1")
    host.Drag(0, 200, frames=4)
    Start(session, host)
    session.Expect(State(host, "turn 0 0")["result"] == "none", "the stone is already struck")
    session.Screenshot("host", "blank")
    host.Key("E")
    host.WaitSeconds(0.3)
    session.Expect(Count(host, "flint") == 1, "the flint is spent without a strike")

    session.Step("the mouse turns the blank and strikes, the first flake spends the flint")
    Start(session, host)
    host.Mouse("right", "down")
    host.Drag(200, 60, frames=10)
    host.Mouse("right", "up")
    host.WaitFrames(3)
    host.Drag(90, 60, frames=6)
    for _ in range(5):
        host.Mouse("left", seconds=1.2)
        host.WaitSeconds(0.15)
        session.Screenshot("host", "strike")
        if State(host, "turn 40 25")["result"] == "flake":
            break
    session.Expect(State(host, "turn 0 0")["result"] == "flake", f"nothing came off: {host.Console('knap')}")
    session.Eventually(lambda: Count(host, "flint") == 0, timeout=10, message="the flint is not spent")
    session.Eventually(lambda: "use.flint" in host.Console("journal"), timeout=10, message="flint is not identified")

    session.Step("a weak strike changes nothing")
    before = State(host, "turn 0 0")["volume"]
    after = State(host, "strike 0.05")
    session.Expect((after["volume"], after["result"]) == (before, "tap"), f"a tap changed the blank: {before} -> {after}")

    session.Step("strong strikes wear the stone down until it snaps")
    strikes = 0
    while after["result"] != "snap" and strikes < 150:
        host.Console(f"knap turn {47 + strikes * 13} {31 - strikes * 7}")
        State(host, "aim 0.004 0.004")
        after = State(host, "strike 0.95")
        strikes += 1
    session.Expect(after["result"] == "snap", f"the stone did not snap in {strikes} strikes: {after}")
    session.Screenshot("host", "snapped")

    session.Step("the player walks again afterwards")
    host.Key("E")
    host.WaitSeconds(0.3)
    session.Expect(host.Console("knap end") == "not knapping", "knapping did not end")


@scenario(timeout=600, tags=["voidworks", "knapping", "tools"], project=PROJECT, scene=PLANET)
def ToolsAreMadeOfKnappedStone(session):
    """Strikes at random, as a person who does not know how: both a blade and an axe head come out of a few stones"""
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    Give(session, host, "stone 1", "flint 16")
    rng = random.Random(4)

    session.Step("knap a blade and an axe head")
    stones = KnapBoth(session, host, rng)
    session.Expect(Count(host, "flint") == 16 - stones, f"{stones} stones are knapped, left {Count(host, 'flint')}")

    session.Step("the flake is not in the crafting menu, the axe needs a head")
    session.Expect("crafting" not in host.Console("craft flint_flake"), "a flake is still crafted")

    session.Step("the tools take the quality and the form of their working parts")
    Give(session, host, "stick 4", "fiber 8")
    for part, tool in (("flint_blade", "flint_knife"), ("flint_axe_head", "stone_axe")):
        quality = max((data for name, _, data in Slots(host) if name == part),
                      key=lambda data: int(data.get("sharpness", 100)) + int(data.get("toughness", 100)))
        Craft(session, host, tool)
        made = next(data for name, _, data in Slots(host) if name == tool)
        session.Expect(quality.get("form") and made == quality, f"the quality or the form of {part} is lost: {quality} -> {made}")

    session.Step("the tooltip shows the quality")
    host.Key("Tab")
    host.WaitFrames(5)
    host.Console(f"hover {[name for name, _, _ in Slots(host)].index('stone_axe')}")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "tooltip")
    ExpectRichText(session, host, "UI/ItemTooltip/Panel/Text")
    ExpectRichText(session, host, "UI/Crafting/Panel/Details/Info")
    host.Key("Tab")
    host.WaitFrames(5)

    session.Step("the knapped form is in the hand and on the ground")
    for tool in ("flint_knife", "stone_axe"):
        Hold(host, tool)
        session.Screenshot("host", f"held_{tool}")
    host.Drag(0, 450, frames=4)
    host.Key("Q")
    session.Eventually(lambda: Count(host, "stone_axe") == 0, timeout=10, message="the axe is not dropped")
    host.Drag(150, 0, frames=4)
    if Count(host, "flint_axe_head") > 0:
        Hold(host, "flint_axe_head")
        host.Key("Q")
    host.Drag(150, 0, frames=4)
    if Count(host, "flint_blade") > 0:
        Hold(host, "flint_blade")
        host.Key("Q")
    host.Drag(-150, 0, frames=4)
    host.WaitSeconds(1.0)
    session.Screenshot("host", "ground")


@scenario(timeout=600, tags=["voidworks", "knapping", "network"], project=PROJECT, scene=PLANET)
def KnappedFormIsShared(session):
    """The other player gets the form of the axe in the hand and of the axe on the ground"""
    port = Port()
    host = LaunchHost(session, port)
    client = LaunchClient(session, port)
    host.Console("god on")
    client.Console("god on")
    Give(session, host, "stone 1", "flint 16")
    KnapBoth(session, host, random.Random(4))
    Give(session, host, "stick 4", "fiber 8")
    Craft(session, host, "stone_axe")

    session.Step("in the hand")
    Hold(host, "stone_axe")
    form = host.GetProperty("Player", "form", component="HeldItem")
    session.Expect(len(form) > 30, f"no form in the hand: {form}")
    session.Eventually(lambda: client.GetProperty("Remote Player", "form", component="HeldItem") == form, timeout=15, message="the other player sees another axe")

    session.Step("dropped and picked up by the other player")
    axe = next(data for name, _, data in Slots(host) if name == "stone_axe")
    host.Drag(0, 500, frames=4)
    client.Drag(0, 500, frames=4)
    host.Key("Q")
    session.Eventually(lambda: Count(host, "stone_axe") == 0, timeout=10, message="the axe is not dropped")
    client.WaitSeconds(1.0)
    session.Screenshot("client", "ground")
    client.Key("E")
    session.Eventually(lambda: Count(client, "stone_axe") == 1, timeout=10, message="the axe is not picked up")
    picked = next(data for name, _, data in Slots(client) if name == "stone_axe")
    session.Expect(picked == axe, f"another axe is picked up: {axe} -> {picked}")


@scenario(timeout=600, tags=["voidworks", "knapping"], project=PROJECT, scene=PLANET)
def NoviceGetsKnife(session):
    """The first minutes: any flake with a stick and fiber is a rough knife, the green line shows where a blade comes off"""
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    Give(session, host, "stone 1", "flint 4")
    rng = random.Random(2)

    session.Step("a flake recalls the knife")
    Start(session, host)
    host.WaitSeconds(0.4)
    session.Screenshot("host", "start")
    strikes = 0
    while Count(host, "flint_flake") == 0 and strikes < 60:
        host.Console(f"knap turn {rng.uniform(-180, 180):.0f} {rng.uniform(-90, 90):.0f}")
        state = State(host, f"aim {rng.uniform(-0.03, 0.03):.3f} {rng.uniform(-0.02, 0.02):.3f}")
        if state["needed"] is not None and state["needed"] < 0.85:
            State(host, f"strike {min(state['needed'] + 0.15, 1.0):.2f}")
            strikes += 1
            host.WaitFrames(3)
    print(f"the first flake after {strikes} strikes")
    session.Expect(Count(host, "flint_flake") > 0, f"no flake in {strikes} strikes")
    Give(session, host, "stick 1", "fiber 2")
    session.Eventually(lambda: "flint_knife" in host.Console("journal").split("recipes:")[1], timeout=10, message="the knife is not recalled")

    session.Step("a green edge promises a blade, the strike keeps the promise")
    shown, kept, aims = 0, 0, 0
    while shown < 6 and aims < 160:
        aims += 1
        host.Console(f"knap turn {rng.uniform(-180, 180):.0f} {rng.uniform(-90, 90):.0f}")
        host.Console(f"knap aim {rng.uniform(-0.03, 0.03):.3f} {rng.uniform(-0.02, 0.02):.3f}")
        host.WaitFrames(16)
        output = host.Console("knap turn 0 0")
        if "volume" not in output:
            Start(session, host)
            continue
        match = re.search(r"blade at ([0-9.]+)", output)
        if not match:
            if aims % 8 == 0 and State(host, "turn 0 0")["volume"] < 60:
                host.Key("E")
                host.WaitSeconds(0.3)
                Start(session, host)
            elif aims % 8 == 0:
                State(host, "strike 0.7")
            continue
        shown += 1
        if shown == 1:
            session.Screenshot("host", "green_edge")
            blades = Count(host, "flint_blade")
            host.Mouse("left", "down")
            session.Eventually(lambda: "release now blade" in host.Console("knap turn 0 0"), timeout=5, interval=0.02, message="the line did not turn green")
            host.Mouse("left", "up")
            session.Eventually(lambda: Count(host, "flint_blade") > blades, timeout=5, message="the release on green gave no blade")
            continue
        blades = Count(host, "flint_blade")
        State(host, f"strike {match.group(1)}")
        host.WaitSeconds(0.3)
        kept += Count(host, "flint_blade") > blades
    print(f"{shown} green edges of {aims} aims, {kept} blades of {shown - 1} promised")
    session.Expect(shown >= 3 and kept >= shown - 2, f"{shown} green edges of {aims} aims, {kept} blades")
    host.Key("E")
    host.WaitSeconds(0.3)

    session.Step("the rough knife is worse than a knife with a blade")
    host.Console("craft flint_knife_rough")
    session.Eventually(lambda: Count(host, "flint_knife") == 1, timeout=10, message=f"no knife: {host.Console('inventory')}")
    knife = next(data for name, _, data in Slots(host) if name == "flint_knife")
    session.Expect(knife == {"sharpness": "80", "toughness": "40"}, f"wrong quality: {knife}")
    Hold(host, "flint_knife")
    session.Screenshot("host", "rough_knife")


@scenario(timeout=600, tags=["voidworks", "knapping"], project=PROJECT, scene=PLANET)
def AxeIsFinishedOnGreen(session):
    """The edge that finishes the axe head is green, the release on green leaves it in the hands, a bad strike warns before it is ruined"""
    session.WINDOW_SIZE = (1920, 1080)
    host = LaunchHost(session, Port())
    host.Console("god on")
    host.Console("language ru")
    Give(session, host, "stone 1", "flint 16")
    rng = random.Random(6)

    session.Step("look for the edge that finishes the head")
    stones, strikes, finished = 1, 0, False
    Start(session, host)
    for aims in range(400):
        host.Console(f"knap turn {rng.uniform(-180, 180):.0f} {rng.uniform(-90, 90):.0f}")
        host.Console(f"knap aim {rng.uniform(-0.03, 0.03):.3f} {rng.uniform(-0.02, 0.02):.3f}")
        host.WaitFrames(16)
        state = State(host, "turn 0 0")
        if "axe at" in host.Console("knap turn 0 0"):
            session.Screenshot("host", "axe_edge")
            host.Mouse("left", "down")
            session.Eventually(lambda: "release now axe" in host.Console("knap turn 0 0"), timeout=5, interval=0.02, message="the line did not turn green")
            session.Screenshot("host", "axe_green")
            host.Mouse("left", "up")
            session.Eventually(lambda: State(host, "turn 0 0")["shape"] == "axe", timeout=5, message=f"no axe after the green: {host.Console('knap turn 0 0')}")
            finished = True
            break
        if state["shape"] == "axe" or state["volume"] < 60:
            host.Key("E")
            host.WaitSeconds(0.3)
            Start(session, host)
            stones += 1
        elif state["needed"] is not None and state["needed"] < 0.8:
            State(host, f"strike {max(state['needed'] + 0.05, 0.5):.2f}")
            strikes += 1
    print(f"finished {finished}: {stones} stones, {strikes} strikes, {aims + 1} aims; {host.Console('knap turn 0 0')}")
    session.Expect(finished, "no edge finished the axe head")
    host.WaitSeconds(3.0)
    session.Screenshot("host", "axe_ready")

    session.Step("the line is red when the strike ruins it")
    for _ in range(60):
        host.Console(f"knap turn {rng.uniform(-180, 180):.0f} {rng.uniform(-90, 90):.0f}")
        state = State(host, f"aim {rng.uniform(-0.02, 0.02):.3f} {rng.uniform(-0.015, 0.015):.3f}")
        if state["needed"] is not None and state["needed"] < 0.6:
            break
    host.Mouse("left", "down")
    host.WaitSeconds(1.6)
    session.Screenshot("host", "axe_full_swing")
    host.Console("knap end")
    host.Mouse("left", "up")
