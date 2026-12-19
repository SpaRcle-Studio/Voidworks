"""Camps of the previous iterations (Sites.as): they appear once, are the same for everybody and teach through the journal."""

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchClient, LaunchHost, Objects, Port


def Goto(session, engine, site):
    engine.Console(f"sites goto {site}")
    session.Eventually(lambda: f"{site}: " in engine.Console("sites") and "not placed" not in engine.Console("sites"), timeout=60, interval=1.0,
                       message=f"the site did not appear: {engine.Console('sites')}")
    engine.WaitSeconds(1.5)


@scenario(timeout=600, tags=["voidworks", "sites", "network"], project=PROJECT, scene=PLANET)
def FirstCampTeachesToDryWood(session):
    session.WINDOW_SIZE = (1920, 1080)
    port = Port()
    host = LaunchHost(session, port)
    host.Console("language ru")

    session.Step("the camp appears when a player comes")
    before = Objects(host, "10")[2]
    Goto(session, host, "388")
    count = Objects(host, "15")[2] - before
    session.Expect(count == 4, f"expected the logs, the pile, the remains and the note: {count} items")
    session.Expect(host.Console("structures").startswith("structures: 1"), f"the campfire is not built: {host.Console('structures')}")
    for turn in range(4):
        host.Drag(0 if turn == 0 else 700, 130 if turn == 0 else 0, frames=4)
        host.WaitIdle()
        session.Screenshot("host", f"camp{turn}")

    session.Step("the other player gets the same one")
    client = LaunchClient(session, port)
    Goto(session, client, "388")
    session.Expect(Objects(client, "15")[2] == Objects(host, "15")[2], "the camp is placed twice")

    session.Step("the note is read into the journal")
    host.Console("sites read 388")
    session.Eventually(lambda: "note.388" in host.Console("journal"), timeout=10, message=f"no note: {host.Console('journal')}")
    host.WaitSeconds(0.5)
    session.Screenshot("host", "note")
    session.Expect("note.388" not in client.Console("journal"), "the other player has read it too")
