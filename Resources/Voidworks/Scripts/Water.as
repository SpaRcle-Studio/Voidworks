/// Вода планеты для скриптов игрока: WaterSystem на объекте поверхности опорного тела CelestialSystem.

namespace PlanetWater
{
    /// вода опорного тела с прошлого поиска: поверхность и ее компонент у тела не меняются, а их поиск дорогой
    CelestialBody@ cachedBody;
    WaterSystem@ cachedWater;

    /// null - у опорного тела нет воды
    WaterSystem@ Find(CelestialSystem@ system)
    {
        if (system is null)
            return null;

        CelestialBody@ body = system.referenceBody.get();
        if (body is null)
            return null;

        if (body is cachedBody && cachedWater !is null)
            return cachedWater;

        GameObject@ surface = body.surface.get();
        if (surface is null)
            return null;

        WaterSystem@ water;
        if (!surface.GetComponent(@water))
            return null;

        @cachedBody = body;
        @cachedWater = water;
        return water;
    }
}
