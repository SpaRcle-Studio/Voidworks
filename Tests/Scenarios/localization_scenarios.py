"""Scenarios of the text language: the button of the settings screen, texts that are already on the screen, prompts of the game."""

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, SPAWN_TIMEOUT


def Press(engine, path):
    """A click on a menu control: focus and Enter"""
    engine.Invoke(f"UI/{path}", "Focus", component="UIButton")
    engine.WaitFrames(2)
    engine.Key("Enter")
    engine.WaitFrames(3)


def Text(engine, path):
    return engine.GetProperty(f"UI/{path}", "m_text", component="TextMesh")


@scenario(timeout=600, tags=["voidworks", "localization"], project=PROJECT, scene=PLANET)
def LanguageIsSelectedInSettings(session):
    """The language button changes the menu and the texts of the running game, automation starts in English"""
    host = session.Launch("host")
    host.WaitSeconds(2.0)
    session.Expect(host.Console("language").startswith("language en"), "automation does not start in English")

    session.Step("the settings button")
    Press(host, "Menu/SettingsButton")
    session.Expect(Text(host, "SettingsMenu/LanguageButton/Label") == "English", "the button does not show the language")
    session.Screenshot("host", "settings_en")
    Press(host, "SettingsMenu/LanguageButton")
    session.Expect(host.Console("language").startswith("language ru"), "the button did not change the language")
    session.Expect(Text(host, "SettingsMenu/LanguageButton/Label") == "Русский", "the button does not show the new language")
    session.Screenshot("host", "settings_ru")
    host.Key("Escape")
    host.WaitFrames(3)
    session.Screenshot("host", "menu_ru")

    session.Step("texts of the game")
    host.Console("scenario camp")
    host.WaitFlag("scenario.ready", timeout=SPAWN_TIMEOUT)
    host.Console("language en")
    host.Key("Tab")
    host.WaitSeconds(0.5)
    path = "Crafting/Panel/Recipe campfire"
    session.Expect(Text(host, f"{path}/Cost") == "4 stones, 3 sticks", f"wrong recipe: {Text(host, path + '/Cost')}")
    host.Console("language ru")
    host.WaitFrames(5)
    session.Expect(Text(host, f"{path}/Name") == "Костёр", f"wrong name: {Text(host, path + '/Name')}")
    session.Expect(Text(host, f"{path}/Cost") == "4 камня, 3 палки", f"wrong recipe: {Text(host, path + '/Cost')}")
    session.Screenshot("host", "inventory_ru")

    missing = host.ReadLog(contains="no message", limit=50)["lines"]
    session.Expect(not missing, f"texts without translation: {missing}")
