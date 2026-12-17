/// Погода и сезоны планеты. Скрипт стоит на объекте поверхности тела, поэтому работает, только пока тело
/// опорное (CelestialSystem включает поверхность только у него). Облака и туман - дочерние объекты поверхности.
///
/// Всё считается от игрового времени (GameClock): погода детерминирована, перемотка дает ту же погоду,
/// что и честное ожидание.
/// Сезоны - по склонению звезды (CelestialBody::GetBodyStarDirectionAt), в южном полушарии - наоборот. Год длится
/// CelestialBody::GetSeasonPeriod: ось планеты поворачивается, поэтому он короче обращения по орбите.
/// Солнце "проходит" сезон с запаздыванием seasonLag.
/// Погода - погодные системы (антициклоны, кучевые, слоистые, фронты, грозы, туманы). Каждая дорожка i порождает
/// систему за системой: слот k = floor((t + фаза_i) / период_i), параметры слота - хэш (seed, i, k).
/// Система дрейфует с зональным ветром, растет и угасает, тип зависит от сезона в месте рождения.
/// Погода в точке - фон сезона, поверх которого по порядку дорожек смешиваются накрывающие точку системы;
/// облакам те же системы уходят зонами (VolumetricClouds::SetZone) с тем же смешиванием.
///
/// Производительность: каждый вызов нативного метода из скрипта дорогой (рефлексия), а погода меняется медленно.
/// Постоянное для дорожки и слота считается один раз, полный пересчет - только когда игровое время ушло на
/// updateInterval или наблюдатель сдвинулся на updateDistance. В горячих циклах - только арифметика скрипта.
///
/// Местная погода считается для камеры игрока.
///
/// Ветер - компонент WorldWind рядом с CelestialSystem: погода задаёт ему скорость и направление, а траву, деревья, воду, облака,
/// туман и частицы качает и сносит движок. Объект не на поверхности тела: ветра нет и там, где нет погоды (Луна).
///
/// Осадки (частицы у наблюдателя) и климат поверхности для шейдеров (снег, влага, сезоны растительности) -
/// WeatherEffects.
///
/// Консоль: weather [kind], season [name], time [hour], skip <hours>.

/// Погода у наблюдателя для других скриптов (PlayerVitals): выставляет Weather при каждом пересчете.
/// isValid false - погоды нет (тело не опорное, сцена без погоды или пересчета еще не было)
namespace LocalWeather
{
    bool isValid = false;
    /// градусы Цельсия
    float temperature = 20.0f;
    float precipitation = 0.0f;
    /// м/с
    float wind = 0.0f;
    bool isSnow = false;
    /// солнечные сутки, секунды игрового времени; 0 - неизвестны
    double solarDay = 0.0;
    /// местное солнечное время, 0..24
    float hour = 12.0f;
}

namespace WeatherKind
{
    const int Clear = 0;
    const int Cumulus = 1;
    const int Overcast = 2;
    const int Rain = 3;
    const int Storm = 4;
    const int Fog = 5;
    const int Count = 6;
}

namespace Season
{
    const int Spring = 0;
    const int Summer = 1;
    const int Autumn = 2;
    const int Winter = 3;
}

class WeatherState
{
    float coverage = 0.0f;
    float density = 1.0f;
    float cloudType = 0.6f;
    float precipitation = 0.0f;
    float fog = 0.0f;
    /// м/с
    float wind = 3.0f;

    void Mix(const WeatherState&in other, float weight)
    {
        coverage += (other.coverage - coverage) * weight;
        density += (other.density - density) * weight;
        cloudType += (other.cloudType - cloudType) * weight;
        precipitation += (other.precipitation - precipitation) * weight;
        fog += (other.fog - fog) * weight;
        wind += (other.wind - wind) * weight;
    }
}

/// Погодная система дорожки
class WeatherSystem
{
    /// постоянное для дорожки
    double period = 1.0;
    double phase = 0.0;

    /// постоянное для слота
    int64 slot = -1;
    double slotStart = 0.0;
    float birthX = 0.0f;
    float birthY = 0.0f;
    float birthZ = 0.0f;
    /// дрейф зональный - широта не меняется
    float latitude = 0.0f;
    /// ослабление сезонов у экватора
    float seasonalScale = 0.0f;
    /// радиан игрового времени в секунду
    float driftRate = 0.0f;
    float baseRadius = 0.0f;
    int kind = 0;
    WeatherState kindState;

    /// на момент последнего расчета: центр - единичный вектор в осях тела
    float centerX = 0.0f;
    float centerY = 0.0f;
    float centerZ = 0.0f;
    float radius = 0.0f;
    /// рост и угасание за жизнь системы, 0..1
    float strength = 0.0f;
}

class Weather : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> body;
    EntityRef<GameObject> clouds;
    EntityRef<GameObject> fog;
    /// эмиттеры осадков: ParticleSystem в корне, создаются дочерними объектами; пусто - осадков не видно
    String rainPrefab;
    String snowPrefab;

    int seed = 1337;
    int systemCount = 40;
    /// время жизни системы, секунды игрового времени
    float systemLifetimeMin = 2400.0f;
    float systemLifetimeMax = 12000.0f;
    float systemRadiusMin = 2500.0f;
    float systemRadiusMax = 7000.0f;
    /// скорость зонального дрейфа, м/с
    float driftSpeedMin = 0.5f;
    float driftSpeedMax = 2.0f;
    /// доля радиуса, на которой система растворяется к краю
    float systemSoftness = 0.6f;
    /// за сколько секунд игрового времени направление ветра проходит полный круг отклонений
    double windTurnPeriod = 9000.0;

    /// запаздывание сезонов за солнцем, градусы года
    float seasonLag = 20.0f;

    float equatorTemperature = 21.0f;
    /// градусов на градус широты
    float latitudeCooling = 0.6f;
    float seasonalAmplitude = 24.0f;
    float diurnalAmplitude = 12.0f;
    /// градусов на метр высоты над радиусом тела
    float lapseRate = 0.0065f;
    /// ниже - осадки идут снегом
    float snowTemperature = 1.0f;

    float fogDensityMax = 3.0f;
    float overcastCoverage = 0.55f;

    /// осадки слабее - без частиц
    float precipitationStart = 0.15f;
    /// осадки сильнее - частицы в полную силу
    float precipitationFull = 0.6f;
    /// время падения частиц от эмиттера до уровня глаз, с (по префабам: высота рождения / скорость):
    /// эмиттер смещается вперед по скорости наблюдателя на это время
    float rainLeadTime = 1.0f;
    float snowLeadTime = 4.3f;
    /// дальше упреждение не растет: при полете частицы все равно не успевают
    float precipitationMaxLead = 40.0f;

    /// доля травинок под сплошным снегом
    float grassSnowDensity = 0.25f;
    /// зоны осадков дальше от наблюдателя в шейдеры поверхности не передаются, м
    float climateZoneRange = 40000.0f;

    /// погода пересчитывается, когда игровое время ушло на столько секунд...
    float updateInterval = 10.0f;
    /// ...или наблюдатель сдвинулся на столько метров
    float updateDistance = 50.0f;

    /// шаг поиска погоды для чита, секунды игрового времени
    float searchStep = 900.0f;
    /// сколько лет игрового времени просматривать при поиске
    float searchYears = 1.0f;

    private CelestialBody@ m_body;
    private CelestialSystem@ m_system;
    private VolumetricClouds@ m_clouds;
    private VolumetricFog@ m_fog;
    private WorldWind@ m_wind;
    private Transform@ m_observerTransform;
    private GameClock@ m_clock;

    private bool m_isActive = false;
    private bool m_isInitialized = false;

    /// исходные параметры сцены - ясная погода
    private float m_baseFogDensity = 0.02f;
    private FColor m_baseFogAlbedo;

    private float m_bodyRadius = 20000.0f;
    private float m_layerRadius = 22500.0f;
    private float m_maxDeclination = 0.0f;
    /// период смены сезонов: при прецессии оси он короче обращения по орбите
    private double m_year = 0.0;
    private double m_solarDay = 0.0;
    private float m_hourSign = 1.0f;

    private double m_cachedPhaseTime = 0.0;
    private float m_cachedPhase = 0.0f;
    private bool m_hasCachedPhase = false;
    /// sin фазы северного сезона на момент расчета, в южном полушарии - с обратным знаком
    private float m_seasonSine = 0.0f;

    /// последнее примененное состояние
    private bool m_hasUpdate = false;
    private double m_lastUpdateTime = 0.0;
    private float m_lastOffsetX = 0.0f;
    private float m_lastOffsetY = 0.0f;
    private float m_lastOffsetZ = 0.0f;

    private WeatherState m_local;
    private WeatherEffects m_effects;
    private Vector<WeatherSystem@> m_systems;
    private Vector<int> m_chosen;
    private Vector<float> m_chosenDistances;

    /// ------------------------------------------ математика ------------------------------------------
    /// Только арифметика скрипта: нативные вызовы дороже десятков операций

    private float Clamp01(float x)
    {
        if (x < 0.0f)
            return 0.0f;
        if (x > 1.0f)
            return 1.0f;
        return x;
    }

    private float SmoothStep(float edge0, float edge1, float x)
    {
        const float t = Clamp01((x - edge0) / (edge1 - edge0));
        return t * t * (3.0f - 2.0f * t);
    }

    private float Lerp(float a, float b, float t) { return a + (b - a) * t; }

    private float AbsFloat(float x) { return x < 0.0f ? -x : x; }

    private float WrapDegrees(float angle)
    {
        float result = angle;
        while (result < 0.0f)
            result += 360.0f;
        while (result >= 360.0f)
            result -= 360.0f;
        return result;
    }

    /// Целочисленный хэш (lowbias32): одинаковый на всех платформах, в отличие от sin-хэшей
    private uint Hash(uint x)
    {
        x ^= x >> 16;
        x *= 0x7feb352d;
        x ^= x >> 15;
        x *= 0x846ca68b;
        x ^= x >> 16;
        return x;
    }

    private float Random01(uint track, int64 slot, uint channel)
    {
        const uint slotLow = uint(slot & 0xFFFFFFFF);
        const uint slotHigh = uint((slot >> 32) & 0xFFFFFFFF);
        const uint h = Hash(uint(seed) ^ Hash(track * 0x9E3779B9 ^ Hash(slotLow ^ Hash(channel + slotHigh * 31))));
        return float(double(h) / 4294967296.0);
    }

    /// ------------------------------------------ жизненный цикл ------------------------------------------

    void Awake()
    {
        ConsoleCommands::Register("weather", "weather [clear|cloudy|overcast|rain|storm|fog|snow]", "local weather, or skip time to the given weather", this);
        ConsoleCommands::Register("season", "season [spring|summer|autumn|winter]", "local season, or skip time to the middle of the given season", this);
        ConsoleCommands::Register("time", "time [hour]", "game and local time, or skip time to the given local hour", this);
        ConsoleCommands::Register("skip", "skip <hours>", "skip local hours (1/24 of the planet day)", this);

        /// LocalWeather сброшена перезагрузкой скриптов - пересчет в первом же кадре
        m_hasUpdate = false;
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
    }

    void OnEnable()
    {
        m_isActive = true;
        m_hasUpdate = false;
    }

    void OnDisable()
    {
        m_isActive = false;
        m_effects.Disable();
        LocalWeather::isValid = false;
        if (m_wind !is null)
            m_wind.SetSpeed(0.0f);
    }

    /// При перезагрузке скриптов поля-значения (и m_isInitialized) восстанавливаются, а хендлы - нет
    private bool IsReady()
    {
        return m_isInitialized && m_clock !is null && m_observerTransform !is null;
    }

    private bool Initialize()
    {
        GameObject@ bodyObject = body.get();
        GameObject@ observerObject = LocalPlayer::local is null ? null : LocalPlayer::local.camera.get();
        if (bodyObject is null || WorldContent::view is null || observerObject is null)
            return false;

        @m_body = cast<CelestialBody@>(bodyObject.GetComponent("CelestialBody"));
        @m_system = WorldContent::view.GetSystem();
        @m_observerTransform = observerObject.GetTransform();
        if (m_body is null || m_system is null || m_observerTransform is null)
            return false;

        @m_clock = GameClock::Instance();
        m_bodyRadius = float(m_body.GetRadius());

        GameObject@ cloudsObject = clouds.get();
        if (cloudsObject !is null)
            @m_clouds = cast<VolumetricClouds@>(cloudsObject.GetComponent("VolumetricClouds"));
        WorldContent::view.gameObject.GetComponent(@m_wind);

        GameObject@ fogObject = fog.get();
        if (fogObject !is null) {
            @m_fog = cast<VolumetricFog@>(fogObject.GetComponent("VolumetricFog"));
            if (m_fog !is null) {
                m_baseFogDensity = m_fog.density;
                m_baseFogAlbedo = m_fog.albedo;
            }
        }

        TerrainGrass@ grass = null;
        Terrain@ terrain = cast<Terrain@>(gameObject.GetComponent("Terrain"));
        if (terrain !is null)
            @grass = terrain.grass;

        m_effects.Initialize(CreateEmitter(rainPrefab, "Rain"), CreateEmitter(snowPrefab, "Snow"), rainLeadTime, snowLeadTime, precipitationMaxLead, grass);

        InitializeAstronomy();
        RebuildSystems();

        m_isInitialized = true;
        m_hasUpdate = false;
        return true;
    }

    private GameObject@ CreateEmitter(const String&in prefab, const String&in name)
    {
        if (prefab.empty())
            return null;
        return WorldContent::GetOrInstance(gameObject, prefab, name, "Particles", "ParticleSystem");
    }

    private void RebuildSystems()
    {
        m_systems.clear();
        for (int i = 0; i < systemCount; ++i) {
            WeatherSystem@ system = WeatherSystem();
            system.period = double(Lerp(systemLifetimeMin, systemLifetimeMax, Random01(uint(i), 0, 0)));
            system.phase = double(Random01(uint(i), 0, 1)) * system.period;
            m_systems.pushBack(system);
        }
    }

    /// Наклон оси (максимальное склонение) и направление хода часов - численно по самому телу: так верно для любой
    /// орбиты и вращения
    private void InitializeAstronomy()
    {
        const double now = m_system.GetUniverseTime();

        m_year = m_body.GetSeasonPeriod();
        m_maxDeclination = 0.0f;
        if (m_year > 0.0) {
            const int samples = 72;
            for (int i = 0; i < samples; ++i) {
                const FVector3 star = m_body.GetBodyStarDirectionAt(now + m_year * double(i) / double(samples));
                m_maxDeclination = Math::Max(m_maxDeclination, AbsFloat(Math::Asin(Math::Clamp(star.y, -1.0f, 1.0f))));
            }
        }

        m_solarDay = m_body.GetRotationPeriod() > 0.0 ? m_body.GetSolarDay() : 0.0;
        if (m_solarDay > 0.0) {
            const double step = m_solarDay / 8.0;
            const FVector3 meridian = FVector3(1.0f, 0.0f, 0.0f);
            float delta = GetHourAngleHours(meridian, m_body.GetBodyStarDirectionAt(now + step)) - GetHourAngleHours(meridian, m_body.GetBodyStarDirectionAt(now));
            while (delta > 12.0f)
                delta -= 24.0f;
            while (delta <= -12.0f)
                delta += 24.0f;

            m_hourSign = delta < 0.0f ? -1.0f : 1.0f;
        }
    }

    void Update(float dt)
    {
        if (!m_isActive)
            return;

        if (!IsReady() && !Initialize())
            return;

        if (m_systems.size() != uint(systemCount))
            RebuildSystems();

        const FVector3 position = m_observerTransform.GetGlobalTranslation();
        const FVector3 center = m_system.GetReferenceCenter();
        const float offsetX = position.x - center.x;
        const float offsetY = position.y - center.y;
        const float offsetZ = position.z - center.z;
        const double time = m_clock.GetTime();

        m_effects.Follow(position, offsetX, offsetY, offsetZ, dt);

        if (m_hasUpdate) {
            const double elapsed = time - m_lastUpdateTime;
            const float movedX = offsetX - m_lastOffsetX;
            const float movedY = offsetY - m_lastOffsetY;
            const float movedZ = offsetZ - m_lastOffsetZ;
            const bool isTimeChanged = elapsed >= double(updateInterval) || elapsed <= -double(updateInterval);
            const bool isMoved = movedX * movedX + movedY * movedY + movedZ * movedZ >= updateDistance * updateDistance;
            if (!isTimeChanged && !isMoved)
                return;
        }

        m_hasUpdate = true;
        m_lastUpdateTime = time;
        m_lastOffsetX = offsetX;
        m_lastOffsetY = offsetY;
        m_lastOffsetZ = offsetZ;

        const float distance = Math::Sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ);
        if (distance < 1.0f)
            return;

        const FVector3 direction = FVector3(offsetX / distance, offsetY / distance, offsetZ / distance);
        const float altitude = distance - m_bodyRadius;

        m_layerRadius = GetCloudLayerRadius();
        m_local = EvaluateWeather(direction, time);
        const float temperature = GetTemperature(direction, altitude, time, m_local);

        LocalWeather::isValid = true;
        LocalWeather::temperature = temperature;
        LocalWeather::precipitation = m_local.precipitation;
        LocalWeather::wind = m_local.wind;
        LocalWeather::isSnow = temperature < snowTemperature;
        LocalWeather::solarDay = m_solarDay;
        LocalWeather::hour = m_solarDay > 0.0 ? GetLocalHour(direction, time) : 12.0f;

        ApplyWind(direction, time);
        ApplyClouds(direction, time);
        ApplyFog(temperature);
        ApplyPrecipitation(direction, temperature);
        ApplyClimate(direction, time);
        ApplyGrass(direction, altitude);
    }

    /// ------------------------------------------ место и время ------------------------------------------

    /// Направление из центра тела на наблюдателя в осях тела (= оси сцены, пока тело опорное) и высота
    private bool GetObserverLocation(FVector3&out direction, float&out altitude)
    {
        if (m_observerTransform is null || m_system is null)
            return false;

        const FVector3 position = m_observerTransform.GetGlobalTranslation();
        const FVector3 center = m_system.GetReferenceCenter();
        const float x = position.x - center.x;
        const float y = position.y - center.y;
        const float z = position.z - center.z;
        const float distance = Math::Sqrt(x * x + y * y + z * z);
        if (distance < 1.0f)
            return false;

        direction = FVector3(x / distance, y / distance, z / distance);
        altitude = distance - m_bodyRadius;
        return true;
    }

    private double GetUniverseTimeAt(double gameTime)
    {
        return m_system.GetUniverseTimeAt(gameTime);
    }

    private float GetLatitude(const FVector3&in direction)
    {
        return Math::Asin(Math::Clamp(direction.y, -1.0f, 1.0f)) * 57.2957795f;
    }

    /// Часовой угол звезды в часах: 0 - звезда на меридиане точки (полдень)
    private float GetHourAngleHours(const FVector3&in direction, const FVector3&in star)
    {
        const float angle = Math::Atan2(star.z * direction.x - star.x * direction.z, star.x * direction.x + star.z * direction.z);
        return angle * 12.0f / 3.14159265f;
    }

    /// Местное солнечное время 0..24
    private float GetLocalHour(const FVector3&in direction, double gameTime)
    {
        const FVector3 star = m_body.GetBodyStarDirectionAt(GetUniverseTimeAt(gameTime));
        float hour = 12.0f + m_hourSign * GetHourAngleHours(direction, star);
        while (hour < 0.0f)
            hour += 24.0f;
        while (hour >= 24.0f)
            hour -= 24.0f;
        return hour;
    }

    /// Фаза года по склонению звезды, градусы: 0 - весеннее равноденствие севера, 90 - летнее солнцестояние
    private float GetYearPhase(double gameTime)
    {
        if (m_maxDeclination < 0.001f || m_year <= 0.0)
            return 90.0f;

        if (m_hasCachedPhase && m_cachedPhaseTime == gameTime)
            return m_cachedPhase;

        m_cachedPhase = ComputeYearPhase(gameTime);
        m_cachedPhaseTime = gameTime;
        m_hasCachedPhase = true;
        return m_cachedPhase;
    }

    private float ComputeYearPhase(double gameTime)
    {
        if (m_maxDeclination < 0.001f || m_year <= 0.0)
            return 90.0f;

        const double delta = m_year / 720.0;
        const double universe = GetUniverseTimeAt(gameTime);

        const float before = Math::Asin(Math::Clamp(m_body.GetBodyStarDirectionAt(universe - delta).y, -1.0f, 1.0f));
        const float now = Math::Asin(Math::Clamp(m_body.GetBodyStarDirectionAt(universe).y, -1.0f, 1.0f));
        const float after = Math::Asin(Math::Clamp(m_body.GetBodyStarDirectionAt(universe + delta).y, -1.0f, 1.0f));

        /// склонение ~ sin(фазы), его скорость ~ cos(фазы)
        const float sine = Math::Clamp(now / m_maxDeclination, -1.0f, 1.0f);
        const float cosine = (after - before) / (2.0f * m_maxDeclination * float(2.0 * 3.14159265 * delta / m_year));
        return WrapDegrees(Math::Atan2(sine, cosine) * 57.2957795f);
    }

    /// Фаза местного сезона с запаздыванием: 0 - середина весны, 90 - лета, 180 - осени, 270 - зимы
    private float GetLocalSeasonPhase(float latitude, float yearPhase)
    {
        const float hemisphere = latitude < 0.0f ? 180.0f : 0.0f;
        return WrapDegrees(yearPhase + hemisphere - seasonLag);
    }

    private int GetSeason(float seasonPhase)
    {
        return int(WrapDegrees(seasonPhase + 45.0f) / 90.0f) % 4;
    }

    private float GetSeasonalScale(float latitude)
    {
        return SmoothStep(5.0f, 45.0f, AbsFloat(latitude));
    }

    /// Готовит m_seasonSine на момент gameTime: дальше теплота сезона в любой точке - без нативных вызовов
    private void PrepareSeason(double gameTime)
    {
        m_seasonSine = Math::Sin((GetYearPhase(gameTime) - seasonLag) * 0.0174532925f);
    }

    /// -1 - середина зимы, 1 - середина лета (после PrepareSeason)
    private float GetWarmth(float latitude, float seasonalScale)
    {
        return (latitude < 0.0f ? -m_seasonSine : m_seasonSine) * seasonalScale;
    }

    private float GetTemperature(const FVector3&in direction, float altitude, double gameTime, const WeatherState&in state)
    {
        PrepareSeason(gameTime);
        const float latitude = GetLatitude(direction);
        const float warmth = GetWarmth(latitude, GetSeasonalScale(latitude));

        const FVector3 star = m_body.GetBodyStarDirectionAt(GetUniverseTimeAt(gameTime));
        const float sunHeight = star.x * direction.x + star.y * direction.y + star.z * direction.z;

        float temperature = equatorTemperature - latitudeCooling * AbsFloat(latitude);
        temperature += seasonalAmplitude * warmth;
        /// облака сглаживают суточный ход
        temperature += diurnalAmplitude * sunHeight * (1.0f - 0.7f * state.coverage);
        temperature -= lapseRate * (altitude > 0.0f ? altitude : 0.0f);
        temperature -= 3.0f * state.precipitation;
        return temperature;
    }

    /// ------------------------------------------ погодные системы ------------------------------------------

    private void GetKindState(int kind, WeatherState&out state)
    {
        /// покрытие, плотность, тип облаков (0 - слоистые, 1 - кучевые), осадки, туман, ветер
        if (kind == WeatherKind::Clear)         { state.coverage = 0.12f; state.density = 0.8f; state.cloudType = 0.7f; state.precipitation = 0.0f; state.fog = 0.0f;  state.wind = 3.0f; }
        else if (kind == WeatherKind::Cumulus)  { state.coverage = 0.55f; state.density = 1.0f; state.cloudType = 0.95f; state.precipitation = 0.0f; state.fog = 0.0f; state.wind = 5.0f; }
        else if (kind == WeatherKind::Overcast) { state.coverage = 0.88f; state.density = 1.3f; state.cloudType = 0.15f; state.precipitation = 0.0f; state.fog = 0.15f; state.wind = 6.0f; }
        else if (kind == WeatherKind::Rain)     { state.coverage = 0.93f; state.density = 1.9f; state.cloudType = 0.3f; state.precipitation = 0.7f; state.fog = 0.35f; state.wind = 9.0f; }
        else if (kind == WeatherKind::Storm)    { state.coverage = 0.98f; state.density = 2.8f; state.cloudType = 1.0f; state.precipitation = 1.0f; state.fog = 0.25f; state.wind = 16.0f; }
        else                                    { state.coverage = 0.3f;  state.density = 0.8f; state.cloudType = 0.2f; state.precipitation = 0.0f; state.fog = 0.95f; state.wind = 1.0f; }
    }

    /// Вес типа погоды в сезоне: весна, лето, осень, зима
    private float GetKindWeight(int kind, int season)
    {
        if (kind == WeatherKind::Clear)
            return season == Season::Summer ? 3.5f : (season == Season::Autumn ? 1.5f : 2.0f);
        if (kind == WeatherKind::Cumulus)
            return season == Season::Summer ? 3.5f : (season == Season::Winter ? 0.8f : (season == Season::Spring ? 3.0f : 1.5f));
        if (kind == WeatherKind::Overcast)
            return season == Season::Winter ? 3.5f : (season == Season::Autumn ? 3.0f : (season == Season::Spring ? 2.0f : 1.0f));
        if (kind == WeatherKind::Rain)
            return season == Season::Summer ? 1.5f : (season == Season::Winter ? 2.5f : 3.0f);
        if (kind == WeatherKind::Storm)
            return season == Season::Summer ? 2.0f : (season == Season::Spring ? 0.7f : (season == Season::Autumn ? 0.3f : 0.0f));
        return season == Season::Autumn ? 2.5f : (season == Season::Winter ? 1.5f : (season == Season::Spring ? 1.2f : 0.3f));
    }

    private int ChooseKind(int season, float random)
    {
        float total = 0.0f;
        for (int kind = 0; kind < WeatherKind::Count; ++kind)
            total += GetKindWeight(kind, season);

        float threshold = random * total;
        for (int kind = 0; kind < WeatherKind::Count; ++kind) {
            threshold -= GetKindWeight(kind, season);
            if (threshold < 0.0f)
                return kind;
        }
        return WeatherKind::Clear;
    }

    /// Постоянные параметры системы в слоте - раз за жизнь системы
    private void InitializeSlot(WeatherSystem@ system, uint track, int64 slot)
    {
        system.slot = slot;
        system.slotStart = double(slot) * system.period - system.phase;

        /// рождение - равномерно по сфере
        const float y = Random01(track, slot, 2) * 2.0f - 1.0f;
        const float longitude = Random01(track, slot, 3) * 6.2831853f;
        const float ring = Math::Sqrt(1.0f - y * y);
        system.birthX = ring * Math::Cos(longitude);
        system.birthY = y;
        system.birthZ = ring * Math::Sin(longitude);
        system.latitude = Math::Asin(y) * 57.2957795f;
        system.seasonalScale = GetSeasonalScale(system.latitude);

        /// зональный дрейф: у экватора на запад, в умеренных широтах на восток
        const float bandSign = AbsFloat(system.latitude) < 30.0f ? -1.0f : 1.0f;
        const float speed = Lerp(driftSpeedMin, driftSpeedMax, Random01(track, slot, 4));
        system.driftRate = bandSign * speed / (m_bodyRadius * (ring > 0.2f ? ring : 0.2f));

        system.baseRadius = Lerp(systemRadiusMin, systemRadiusMax, Random01(track, slot, 5));

        /// тип - по сезону в месте и в середине жизни системы
        const float middlePhase = ComputeYearPhase(system.slotStart + system.period * 0.5);
        system.kind = ChooseKind(GetSeason(GetLocalSeasonPhase(system.latitude, middlePhase)), Random01(track, slot, 6));
        GetKindState(system.kind, system.kindState);
    }

    /// Система дорожки на момент gameTime: дрейф и сила
    private void UpdateSystem(uint track, double gameTime)
    {
        WeatherSystem@ system = m_systems[track];

        const int64 slot = int64((gameTime + system.phase) / system.period);
        if (slot != system.slot)
            InitializeSlot(system, track, slot);

        const float lifetime = float(gameTime - system.slotStart);
        const float angle = system.driftRate * lifetime;
        const float c = Math::Cos(angle);
        const float s = Math::Sin(angle);
        system.centerX = system.birthX * c + system.birthZ * s;
        system.centerY = system.birthY;
        system.centerZ = -system.birthX * s + system.birthZ * c;

        const float age = lifetime / float(system.period);
        system.strength = SmoothStep(0.0f, 0.2f, age) * (1.0f - SmoothStep(0.8f, 1.0f, age));
        system.radius = system.baseRadius * (0.6f + 0.4f * system.strength);
    }

    /// Фон сезона без систем
    private void SetBackground(float warmth, WeatherState&out state)
    {
        state.coverage = Lerp(0.5f, 0.28f, warmth * 0.5f + 0.5f);
        state.density = 1.0f;
        state.cloudType = 0.6f;
        state.precipitation = 0.0f;
        state.fog = 0.0f;
        state.wind = 4.0f;
    }

    /// Цель системы: ее тип, проявленный по силе системы поверх фона в ее месте (после PrepareSeason)
    private void GetSystemState(const WeatherSystem@ system, WeatherState&out state)
    {
        SetBackground(GetWarmth(system.latitude, system.seasonalScale), state);
        state.Mix(system.kindState, system.strength);
    }

    /// Квадрат расстояния по хорде на высоте облаков от точки до центра системы, метры
    private float GetSystemDistanceSquared(const WeatherSystem@ system, const FVector3&in direction)
    {
        const float dx = direction.x - system.centerX;
        const float dy = direction.y - system.centerY;
        const float dz = direction.z - system.centerZ;
        return (dx * dx + dy * dy + dz * dz) * m_layerRadius * m_layerRadius;
    }

    private float GetCloudLayerRadius()
    {
        float layer = 2500.0f;
        if (m_clouds !is null)
            layer = m_clouds.bottomHeight + m_clouds.thickness * 0.5f;
        return m_bodyRadius + layer;
    }

    /// Погода в точке; заодно обновляет системы в m_systems на момент gameTime
    private WeatherState EvaluateWeather(const FVector3&in direction, double gameTime)
    {
        PrepareSeason(gameTime);

        const float latitude = GetLatitude(direction);
        WeatherState state;
        SetBackground(GetWarmth(latitude, GetSeasonalScale(latitude)), state);

        for (uint i = 0; i < m_systems.size(); ++i) {
            UpdateSystem(i, gameTime);

            WeatherSystem@ system = m_systems[i];
            const float distanceSquared = GetSystemDistanceSquared(system, direction);
            if (distanceSquared >= system.radius * system.radius)
                continue;

            const float weight = 1.0f - SmoothStep(system.radius * (1.0f - systemSoftness), system.radius, Math::Sqrt(distanceSquared));
            if (weight <= 0.0f)
                continue;

            WeatherState target;
            GetSystemState(system, target);
            state.Mix(target, weight);
        }

        return state;
    }

    private float GetOvercast(const WeatherState&in state)
    {
        const float density = state.density < 1.0f ? state.density : 1.0f;
        const float cover = SmoothStep(overcastCoverage, 0.95f, state.coverage) * density;
        const float precipitation = state.precipitation > cover ? state.precipitation : cover;
        const float fogShade = state.fog * 0.7f;
        return precipitation > fogShade ? precipitation : fogShade;
    }

    /// ------------------------------------------ применение ------------------------------------------

    /// Направление ветра: куда дрейфуют системы этой широты (у экватора на запад, в умеренных широтах на восток) с медленными
    /// отклонениями. up - единичный вектор вверх
    private FVector3 GetWindDirection(const FVector3&in up, double gameTime)
    {
        FVector3 east = FVector3(up.z, 0.0f, -up.x);
        const float ring = east.Length();
        east = ring > 0.01f ? east * (1.0f / ring) : FVector3(1.0f, 0.0f, 0.0f);

        const float temperate = SmoothStep(25.0f, 35.0f, AbsFloat(GetLatitude(up)));
        const float turn = 0.9f * float(Math::Sin(float(gameTime % windTurnPeriod / windTurnPeriod * 6.283185307179586)))
            + 0.6f * float(Math::Sin(float(gameTime % (windTurnPeriod * 0.37) / (windTurnPeriod * 0.37) * 6.283185307179586)));
        const float angle = 3.1415927f * (1.0f - temperate) + turn;
        return east * Math::Cos(angle) + up.Cross(east) * Math::Sin(angle);
    }

    private void ApplyWind(const FVector3&in direction, double gameTime)
    {
        const FVector3 windDirection = GetWindDirection(direction, gameTime);
        m_effects.SetWind(windDirection * m_local.wind);
        if (m_wind is null)
            return;

        m_wind.SetDirection(windDirection);
        m_wind.SetSpeed(m_local.wind);
    }

    /// После EvaluateWeather на тот же момент: системы уже посчитаны
    private void ApplyClouds(const FVector3&in direction, double gameTime)
    {
        if (m_clouds is null)
            return;

        const float latitude = GetLatitude(direction);
        WeatherState background;
        SetBackground(GetWarmth(latitude, GetSeasonalScale(latitude)), background);
        m_clouds.coverage = background.coverage;
        m_clouds.cloudType = background.cloudType;
        m_clouds.overcast = GetOvercast(m_local);

        /// ближайшие к наблюдателю системы, затем - в порядке дорожек, как при расчете местной погоды
        const uint capacity = m_clouds.GetZoneCapacity();
        const float visibleDistance = m_clouds.maxDistance;

        m_chosen.clear();
        m_chosenDistances.clear();
        for (uint i = 0; i < m_systems.size(); ++i) {
            WeatherSystem@ system = m_systems[i];
            if (system.strength <= 0.01f)
                continue;

            const float limit = visibleDistance + system.radius;
            const float distanceSquared = GetSystemDistanceSquared(system, direction);
            if (distanceSquared > limit * limit)
                continue;

            const float distance = Math::Sqrt(distanceSquared) - system.radius;

            /// вставка с сортировкой по расстоянию, лишние дальние отбрасываются
            uint position = m_chosen.size();
            while (position > 0 && m_chosenDistances[position - 1] > distance)
                --position;
            if (position >= capacity)
                continue;

            m_chosen.pushBack(0);
            m_chosenDistances.pushBack(0.0f);
            for (uint j = m_chosen.size() - 1; j > position; --j) {
                m_chosen[j] = m_chosen[j - 1];
                m_chosenDistances[j] = m_chosenDistances[j - 1];
            }
            m_chosen[position] = int(i);
            m_chosenDistances[position] = distance;

            if (m_chosen.size() > capacity) {
                m_chosen.resize(capacity);
                m_chosenDistances.resize(capacity);
            }
        }

        /// порядок дорожек
        for (uint i = 1; i < m_chosen.size(); ++i) {
            const int value = m_chosen[i];
            uint j = i;
            while (j > 0 && m_chosen[j - 1] > value) {
                m_chosen[j] = m_chosen[j - 1];
                --j;
            }
            m_chosen[j] = value;
        }

        for (uint i = 0; i < m_chosen.size(); ++i) {
            WeatherSystem@ system = m_systems[uint(m_chosen[i])];

            WeatherState target;
            GetSystemState(system, target);

            const FVector3 center = FVector3(system.centerX * m_layerRadius, system.centerY * m_layerRadius, system.centerZ * m_layerRadius);
            m_clouds.SetZone(i, center, system.radius, target.coverage, target.density, target.cloudType, systemSoftness);
        }
        m_clouds.SetZoneCount(m_chosen.size());
    }

    private void ApplyFog(float temperature)
    {
        if (m_fog is null)
            return;

        const float haze = m_local.fog > m_local.precipitation * 0.4f ? m_local.fog : m_local.precipitation * 0.4f;
        m_fog.density = Lerp(m_baseFogDensity, fogDensityMax, haze * haze);

        /// в дождь воздух серее, в снег и туман - белее
        const bool isSnow = temperature < snowTemperature;
        const float gray = isSnow ? 0.0f : m_local.precipitation * 0.5f;
        FColor albedo = m_baseFogAlbedo;
        albedo.r = Lerp(albedo.r, 0.55f, gray);
        albedo.g = Lerp(albedo.g, 0.57f, gray);
        albedo.b = Lerp(albedo.b, 0.6f, gray);
        m_fog.albedo = albedo;
    }

    /// Дождь и снег смешиваются у температуры снега, чтобы переход не был резким
    private void ApplyPrecipitation(const FVector3&in direction, float temperature)
    {
        const float intensity = Clamp01((m_local.precipitation - precipitationStart) / (precipitationFull - precipitationStart));
        const float snowFraction = 1.0f - SmoothStep(snowTemperature - 1.0f, snowTemperature + 1.0f, temperature);
        m_effects.SetPrecipitation(intensity * (1.0f - snowFraction), intensity * snowFraction, direction);
    }

    /// Снежный покров у наблюдателя - та же модель, что climateBase + climateCover в Voidworks/Shaders/Climate.srsl
    /// (сезонная температура без суточного хода и погоды). После EvaluateWeather: m_seasonSine готов
    private float GetClimateSnow(const FVector3&in direction, float altitude)
    {
        const float latitude = GetLatitude(direction);
        const float amplitude = m_maxDeclination < 0.001f ? 0.0f : seasonalAmplitude;
        float temperature = equatorTemperature - latitudeCooling * AbsFloat(latitude);
        temperature += amplitude * GetWarmth(latitude, GetSeasonalScale(latitude));
        temperature -= lapseRate * (altitude > 0.0f ? altitude : 0.0f);

        const float cover = 1.0f - SmoothStep(snowTemperature - 4.0f, snowTemperature + 4.0f, temperature);
        const float freshSnow = m_local.precipitation * (1.0f - SmoothStep(snowTemperature - 1.0f, snowTemperature + 1.0f, temperature));
        return cover > freshSnow ? cover : freshSnow;
    }

    /// Под снегом травы меньше: густота сходит к grassSnowDensity вместе с тем, как снег прижимает траву в PlanetGrass.srsl
    private void ApplyGrass(const FVector3&in direction, float altitude)
    {
        const float buried = SmoothStep(0.3f, 0.9f, GetClimateSnow(direction, altitude));
        m_effects.SetGrassDensity(Lerp(1.0f, grassSnowDensity, buried));
    }

    /// После EvaluateWeather на тот же момент: системы уже посчитаны
    private void ApplyClimate(const FVector3&in direction, double gameTime)
    {
        const float phase = WrapDegrees(GetYearPhase(gameTime) - seasonLag);
        const float amplitude = m_maxDeclination < 0.001f ? 0.0f : seasonalAmplitude;
        m_effects.ApplyClimate(Math::Sin(phase * 0.0174532925f), phase, amplitude, equatorTemperature, latitudeCooling,
            lapseRate, snowTemperature, m_bodyRadius, m_local.precipitation);
        m_effects.ApplyZones(m_systems, direction, m_layerRadius, systemSoftness, climateZoneRange);
    }

    /// ------------------------------------------ классификация ------------------------------------------

    private String Classify(const WeatherState&in state, float temperature)
    {
        if (state.precipitation > 0.35f) {
            if (temperature < snowTemperature)
                return state.precipitation > 0.85f ? "snowstorm" : "snow";
            return state.precipitation > 0.85f ? "storm" : "rain";
        }
        if (state.fog > 0.5f)
            return "fog";
        if (state.coverage > 0.75f)
            return "overcast";
        if (state.coverage > 0.42f)
            return "cloudy";
        return "clear";
    }

    private bool MatchesKind(const String&in kind, const String&in name)
    {
        if (kind == "snow")
            return name == "snow" || name == "snowstorm";
        if (kind == "storm")
            return name == "storm" || name == "snowstorm";
        return kind == name;
    }

    private String GetSeasonName(int season)
    {
        if (season == Season::Spring) return "spring";
        if (season == Season::Summer) return "summer";
        if (season == Season::Autumn) return "autumn";
        return "winter";
    }

    private String FormatHour(float hour)
    {
        const int hours = int(hour);
        const int minutes = int((hour - float(hours)) * 60.0f);
        return (hours < 10 ? "0" : "") + hours + ":" + (minutes < 10 ? "0" : "") + minutes;
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!m_isActive || (!IsReady() && !Initialize()))
            return false;

        FVector3 direction;
        float altitude;
        if (!GetObserverLocation(direction, altitude))
            return false;

        m_layerRadius = GetCloudLayerRadius();

        const String argument = arguments.ToLower();

        if (command == "weather")
            output = argument.empty() ? GetReport(direction, altitude) : SkipToWeather(direction, altitude, argument);
        else if (command == "season")
            output = argument.empty() ? GetReport(direction, altitude) : SkipToSeason(direction, argument);
        else if (command == "time")
            output = argument.empty() ? GetTimeReport(direction) : SkipToHour(direction, argument);
        else if (command == "skip")
            output = SkipHours(direction, argument);
        else
            return false;

        /// поиск пересчитывал системы на другие моменты - следующий кадр применит погоду заново
        m_hasUpdate = false;
        return true;
    }

    private String GetTimeReport(const FVector3&in direction)
    {
        const double time = m_clock.GetTime();

        String result = "game time: " + String::FromFloat(time, 0) + " s";
        if (m_solarDay > 0.0)
            result = result + ", day " + (int64(time / m_solarDay) + 1) + ", local time " + FormatHour(GetLocalHour(direction, time));
        return result + ", time scale " + String::FromFloat(m_clock.GetTimeScale(), 2);
    }

    private String GetReport(const FVector3&in direction, float altitude)
    {
        const double time = m_clock.GetTime();
        const float latitude = GetLatitude(direction);
        const WeatherState state = EvaluateWeather(direction, time);
        const float temperature = GetTemperature(direction, altitude, time, state);

        String result = "latitude " + String::FromFloat(latitude, 1) + ", " + GetSeasonName(GetSeason(GetLocalSeasonPhase(latitude, GetYearPhase(time))));
        if (m_maxDeclination < 0.001f)
            result = result + " (no axial tilt - no seasons)";
        result = result + "\n" + GetTimeReport(direction);
        result = result + "\nweather: " + Classify(state, temperature) + ", " + String::FromFloat(temperature, 1) + " C";
        result = result + "\nclouds " + String::FromFloat(state.coverage, 2)
            + ", precipitation " + String::FromFloat(state.precipitation, 2)
            + ", fog " + String::FromFloat(state.fog, 2)
            + ", wind " + String::FromFloat(state.wind, 1) + " m/s";
        result = result + "\nparticles: " + m_effects.Describe();
        return result;
    }

    private String SetGameTime(double time, const String&in what)
    {
        const double skipped = time - m_clock.GetTime();
        m_clock.SetTime(time);

        String result = what + ": skipped " + String::FromFloat(skipped, 0) + " s";
        if (m_solarDay > 0.0)
            result = result + " (" + String::FromFloat(skipped / m_solarDay, 1) + " days)";
        return result;
    }

    private String SkipToWeather(const FVector3&in direction, float altitude, const String&in kind)
    {
        if (!(kind == "clear" || kind == "cloudy" || kind == "overcast" || kind == "rain" || kind == "storm" || kind == "fog" || kind == "snow"))
            return "unknown weather '" + kind + "': clear, cloudy, overcast, rain, storm, fog, snow";

        const double now = m_clock.GetTime();
        const double range = m_year > 0.0 ? m_year * double(searchYears) : 30.0 * m_solarDay;
        const double step = double(searchStep > 60.0f ? searchStep : 60.0f);

        for (double offset = step; offset <= range; offset += step) {
            const double time = now + offset;
            const WeatherState state = EvaluateWeather(direction, time);
            if (MatchesKind(kind, Classify(state, GetTemperature(direction, altitude, time, state))))
                return SetGameTime(time, kind);
        }

        return "no '" + kind + "' here within the search range";
    }

    private int ParseSeason(const String&in name)
    {
        if (name == "spring") return Season::Spring;
        if (name == "summer") return Season::Summer;
        if (name == "autumn" || name == "fall") return Season::Autumn;
        if (name == "winter") return Season::Winter;
        return -1;
    }

    private String SkipToSeason(const FVector3&in direction, const String&in name)
    {
        const int season = ParseSeason(name);
        if (season < 0)
            return "unknown season '" + name + "': spring, summer, autumn, winter";

        if (m_maxDeclination < 0.001f || m_year <= 0.0)
            return "this body has no seasons";

        /// ближайшая середина сезона, сдвиг - целыми солнечными сутками, чтобы сохранить время суток
        const float latitude = GetLatitude(direction);
        const double now = m_clock.GetTime();
        const float target = float(season) * 90.0f;
        const double step = m_solarDay > 0.0 ? m_solarDay : m_year / 365.0;

        double best = -1.0;
        float bestError = 1000.0f;
        for (double offset = step; offset <= m_year + step; offset += step) {
            float error = AbsFloat(GetLocalSeasonPhase(latitude, ComputeYearPhase(now + offset)) - target);
            if (error > 180.0f)
                error = 360.0f - error;
            if (error < bestError) {
                bestError = error;
                best = now + offset;
            }
        }

        if (best < 0.0)
            return "season not found";

        return SetGameTime(best, name);
    }

    private String SkipToHour(const FVector3&in direction, const String&in argument)
    {
        if (!argument.IsNumber())
            return "usage: time [hour 0..24]";
        if (m_solarDay <= 0.0)
            return "this body does not rotate";

        const double now = m_clock.GetTime();
        float hours = argument.ToFloat(12.0f) - GetLocalHour(direction, now);
        while (hours <= 0.0f)
            hours += 24.0f;
        while (hours > 24.0f)
            hours -= 24.0f;

        return SetGameTime(now + m_solarDay * double(hours) / 24.0, "time " + argument);
    }

    private String SkipHours(const FVector3&in direction, const String&in argument)
    {
        if (!argument.IsNumber())
            return "usage: skip <hours>";
        if (m_solarDay <= 0.0)
            return "this body does not rotate";

        const double hours = argument.ToDouble(0.0);
        if (hours <= 0.0)
            return "usage: skip <hours>, hours > 0";

        return SetGameTime(m_clock.GetTime() + m_solarDay * hours / 24.0, "skip");
    }
}
