"""Scenarios of the inventory and crafting windows. Scenario windows have no system cursor: the slot under it is set by the
"hover" console command, the mouse buttons are virtual."""

import re

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchHost, Port

HOTBAR_SIZE = 9
STACK_PATTERN = re.compile(r"^(\w+) x(\d+)")


def Open(session, *items):
    """The host with an open backpack, items fall into the slots in this order"""
    host = LaunchHost(session, Port())
    for item in items:
        host.Console(f"give {item}")
    last = items[-1].split()[0]
    session.Eventually(lambda: last in host.Console("inventory"), timeout=10, message=f"no {last} in the inventory")
    host.Key("Tab")
    host.WaitFrames(5)
    return host


def Slots(engine):
    """Stacks of the occupied slots in their order: [(item, count)]"""
    output = engine.Console("inventory")
    if output == "empty":
        return []
    return [(match.group(1), int(match.group(2))) for match in map(STACK_PATTERN.match, output.split(", "))]


def Hover(engine, slot):
    engine.Console(f"hover {slot}")
    engine.WaitFrames(2)


def Click(engine, slot, button="left"):
    Hover(engine, slot)
    engine.Mouse(button, frames=2)
    engine.WaitFrames(3)


def Drag(engine, slots, button="left"):
    """Presses the button over the first slot, releases it over the last one"""
    Hover(engine, slots[0])
    engine.Mouse(button, "down")
    engine.WaitFrames(2)
    for slot in slots[1:]:
        Hover(engine, slot)
    engine.Mouse(button, "up")
    engine.WaitFrames(3)


def ExpectSlots(session, engine, expected, message):
    """The same stacks now and after the answers of the server"""
    session.Expect(Slots(engine) == expected, f"{message}: {Slots(engine)}")
    engine.WaitSeconds(0.7)
    session.Expect(Slots(engine) == expected, f"{message}, the server disagrees: {Slots(engine)}")


@scenario(timeout=400, tags=["voidworks", "inventory"], project=PROJECT, scene=PLANET)
def StacksAreMovedWithMouse(session):
    host = Open(session, "stone 10", "flint 5")

    session.Step("half of the stack with the right button, the rest stays")
    Click(host, 0, "right")
    Click(host, 3)
    ExpectSlots(session, host, [("stone", 5), ("flint", 5), ("stone", 5)], "wrong half")

    session.Step("a drag with the pressed button puts the stack on release")
    Drag(host, [3, 0])
    ExpectSlots(session, host, [("stone", 10), ("flint", 5)], "the drag did not merge the stacks")

    session.Step("a stack put on another item swaps them, the other item is in the hand")
    Click(host, 0)
    Click(host, 1)
    Click(host, 4)
    ExpectSlots(session, host, [("stone", 10), ("flint", 5)], "wrong swap")
    Hover(host, 1)
    host.Key("_5")
    host.WaitFrames(3)
    ExpectSlots(session, host, [("flint", 5), ("stone", 10)], "the number key did not swap with the hotbar")

    session.Step("the left button dragged over slots splits the stack evenly")
    Click(host, 4)
    Drag(host, [10, 11, 12])
    Click(host, 4)
    ExpectSlots(session, host, [("flint", 5), ("stone", 1), ("stone", 3), ("stone", 3), ("stone", 3)], "wrong split")

    session.Step("a double click gathers the same items")
    Hover(host, 10)
    host.Mouse("left", frames=1)
    host.WaitFrames(1)
    host.Mouse("left", frames=1)
    host.WaitFrames(3)
    Click(host, 10)
    ExpectSlots(session, host, [("flint", 5), ("stone", 10)], "the stacks are not gathered")

    session.Step("the right button dragged over slots puts one item into each")
    Click(host, 10)
    Drag(host, [12, 13, 14], "right")
    Click(host, 10)
    ExpectSlots(session, host, [("flint", 5), ("stone", 7), ("stone", 1), ("stone", 1), ("stone", 1)], "wrong drip")

    session.Step("a closed backpack loses nothing")
    Click(host, 10)
    session.Screenshot("host", "held")
    host.Key("Tab")
    host.WaitFrames(5)
    ExpectSlots(session, host, [("flint", 5), ("stone", 7), ("stone", 1), ("stone", 1), ("stone", 1)], "the held stack is lost")


@scenario(timeout=400, tags=["voidworks", "inventory"], project=PROJECT, scene=PLANET)
def ShiftMovesAcrossAndSortOrders(session):
    host = Open(session, "stone 4", "flint_knife", "stick 8", "berries 3", "stone 12")
    start = [("stone", 16), ("flint_knife", 1), ("stick", 8), ("berries", 3)]
    ExpectSlots(session, host, start, "wrong start")

    session.Step("Shift with the pressed button moves every slot under the cursor")
    host.Key("LShift", "down")
    Drag(host, [0, 1, 2, 3])
    host.Key("LShift", "up")
    ExpectSlots(session, host, start, "wrong order in the backpack")
    Hover(host, HOTBAR_SIZE)
    host.Key("_1")
    host.WaitFrames(3)
    session.Expect(Slots(host)[0] == ("stone", 16), f"the hotbar is not empty: {Slots(host)}")

    session.Step("the middle button sorts the backpack and leaves the hotbar")
    Click(host, HOTBAR_SIZE + 5, "middle")
    ExpectSlots(session, host, [("stone", 16), ("flint_knife", 1), ("berries", 3), ("stick", 8)], "wrong order")
    session.Screenshot("host", "sorted")


@scenario(timeout=400, tags=["voidworks", "inventory"], project=PROJECT, scene=PLANET)
def CraftingWindowFindsRecipes(session):
    # recipes are known only after their ingredients have been in the hands
    host = Open(session, "stone 16", "stick 32", "fiber 32", "flint_flake")

    def Menu(arguments=""):
        host.WaitFrames(5)
        output = host.Console(f"craft_menu {arguments}".strip())
        return output, output.split(":")[1].split()

    def Search(text):
        host.Invoke("UI/Crafting/Panel/Search", "SetText", [text], component="UIInputField")

    output, items = Menu()
    session.Expect(len(items) == len(set(items)), f"an item is listed twice: {output}")
    session.Expect("stone_axe" not in items, f"a recipe with an unknown ingredient is shown: {output}")
    host.Console("give flint_knife")
    host.Console("give stone_axe")
    items = Menu()[1]
    session.Expect(items.index("campfire") < items.index("stone_axe"), f"available items are not first: {Menu()[0]}")

    session.Step("search by the item and by the material, in any case")
    host.Console("language ru")
    Search("ЛЕЖАН")
    session.Expect(Menu()[1] == ["bedroll"], f"search by the name: {Menu()[0]}")
    Search("камень")
    items = Menu()[1]
    session.Expect("campfire" in items and "bedroll" not in items, f"search by the material: {items}")
    session.Screenshot("host", "search")
    Search("нет такого")
    session.Expect(Menu()[1] == [], f"something is found: {Menu()[0]}")
    Search("")

    session.Step("an item outside of the search is shown by name")
    Search("факел")
    output, items = Menu("campfire")
    session.Expect("selected campfire, crafts 4" in output and len(items) > 1, f"campfire is not shown: {output}")

    session.Step("craft several at once")
    host.Console("craft torch")
    session.Eventually(lambda: ("torch", 1) in Slots(host), timeout=10, message="no torch")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "crafting")
