"""Scenario of the wind: the weather drives the WorldWind component of the engine, there is no wind without the weather."""

from srengine_automation import scenario

from voidworks_common import PLANET, PROJECT, LaunchHost, Port


def Speed(engine):
    return engine.GetProperty("Solar System", "m_speed", component="WorldWind")


@scenario(timeout=300, tags=["voidworks", "weather", "wind"], project=PROJECT, scene=PLANET)
def WeatherDrivesWind(session):
    session.WINDOW_SIZE = (1600, 900)
    host = LaunchHost(session, Port())
    host.Console("god on")

    session.Step("a storm is windier than a clear day")
    host.Console("weather clear")
    session.Eventually(lambda: 0.5 < Speed(host) < 6.0, timeout=10, message=f"a clear day: {Speed(host)} m/s")
    host.Console("weather storm")
    session.Eventually(lambda: Speed(host) > 10.0, timeout=10, message=f"a storm: {Speed(host)} m/s")
    host.WaitSeconds(3.0)
    session.Screenshot("host", "storm")

    session.Step("the wind blows along the surface")
    direction = host.GetProperty("Solar System", "m_direction", component="WorldWind")
    x, y, z = (float(value) for value in host.Console("objects 5").split("player at ")[1].split(";")[0].split())
    along = (direction["x"] * x + direction["y"] * y + direction["z"] * z) / (x * x + y * y + z * z) ** 0.5
    session.Expect(abs(along) < 0.05, f"the wind blows up or down: {along}")

    session.Step("no air on the Moon")
    host.Console("tp moon")
    session.Eventually(lambda: Speed(host) == 0.0, timeout=20, message=f"wind on the Moon: {Speed(host)} m/s")
