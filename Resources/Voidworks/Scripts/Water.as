/// Вода планеты для скриптов игрока: WaterSystem на объекте поверхности опорного тела CelestialSystem.

namespace PlanetWater
{
    /// null - у опорного тела нет воды
    WaterSystem@ Find(CelestialSystem@ system)
    {
        if (system is null)
            return null;

        CelestialBody@ body = system.referenceBody.get();
        if (body is null)
            return null;

        GameObject@ surface = body.surface.get();
        if (surface is null)
            return null;

        WaterSystem@ water;
        if (!surface.GetComponent(@water))
            return null;
        return water;
    }
}
