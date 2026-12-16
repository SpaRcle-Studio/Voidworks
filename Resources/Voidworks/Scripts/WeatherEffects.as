/// Проявления погоды для Weather: осадки частицами у наблюдателя и климат для шейдеров поверхности
/// (Voidworks/Shaders/Climate.srsl, поля общего блока через ShaderGlobals).
/// Нативные вызовы - только при пересчете погоды; каждый кадр - лишь перенос активного эмиттера к наблюдателю.

namespace ClimateZones
{
    /// размер массивов climateZones/climateZoneParams в Climate.srsl
    const uint Capacity = 16;
}

/// Эмиттер осадков (Voidworks/Prefabs/Weather/*.prefab): частицы в мировом пространстве, эмиттер летит
/// за наблюдателем, его локальная Y - вверх планеты
class PrecipitationEmitter
{
    /// время, за которое частицы долетают от эмиттера до уровня наблюдателя, с
    float leadTime = 0.0f;
    /// как быстро ветер увлекает частицы, 1/с: externalForces.windInfluence в префабе
    float windInfluence = 0.0f;
    float maxWindDrift = 45.0f;

    private ParticleSystem@ m_particles;
    private Transform@ m_transform;
    private float m_scale = -1.0f;

    bool Initialize(GameObject@ object)
    {
        if (object is null)
            return false;

        @m_particles = cast<ParticleSystem@>(object.GetComponent("ParticleSystem"));
        @m_transform = object.GetTransform();
        if (m_particles is null || m_transform is null)
            return false;

        SetIntensity(0.0f);
        return true;
    }

    bool IsActive() const
    {
        return m_scale > 0.0f;
    }

    /// На сколько ветер сносит частицу, пока она падает до уровня наблюдателя: скорость растет до ветра по экспоненте
    FVector3 GetWindDrift(const FVector3&in wind) const
    {
        if (windInfluence <= 0.0f)
            return FVector3::Zero();

        const FVector3 drift = wind * (leadTime - (1.0f - Math::Pow(2.7182818f, -windInfluence * leadTime)) / windInfluence);
        const float distance = drift.Length();
        return distance > maxWindDrift ? drift * (maxWindDrift / distance) : drift;
    }

    void SetIntensity(float scale)
    {
        if (m_particles is null)
            return;

        const float difference = scale - m_scale;
        if (difference < 0.001f && difference > -0.001f)
            return;

        m_scale = scale;
        m_particles.SetEmissionScale(scale);
    }

    void Follow(const FVector3&in position)
    {
        if (m_transform !is null)
            m_transform.SetGlobalTranslation(position);
    }

    /// Для отчета консоли: интенсивность, число частиц, играет ли эффект
    String Describe() const
    {
        if (m_particles is null)
            return "no ParticleSystem";

        String result = String::FromFloat(m_scale, 2) + ", " + m_particles.GetParticleCount() + " particles";
        if (!m_particles.IsPlaying())
            result = result + ", not playing";
        return result;
    }

    void Orient(const Quaternion&in rotation)
    {
        if (m_transform !is null)
            m_transform.SetQuaternion(rotation);
    }
}

class WeatherEffects
{
    private PrecipitationEmitter m_rain;
    private PrecipitationEmitter m_snow;
    private ShaderGlobals@ m_globals;
    private float m_bodyRadius = 0.0f;
    private float m_localPrecipitation = 0.0f;

    private Vector<int> m_zones;
    private Vector<float> m_zoneDistances;

    /// скорость наблюдателя (сглаженная), м/с
    private float m_velocityX = 0.0f;
    private float m_velocityY = 0.0f;
    private float m_velocityZ = 0.0f;
    private float m_lastOffsetX = 0.0f;
    private float m_lastOffsetY = 0.0f;
    private float m_lastOffsetZ = 0.0f;
    private bool m_hasLastOffset = false;
    private float m_maxLeadDistance = 40.0f;
    /// средний ветер у наблюдателя, м/с
    private FVector3 m_wind;

    private TerrainGrass@ m_grass;
    private float m_grassDensity = -1.0f;

    void Initialize(GameObject@ rainObject, GameObject@ snowObject, float rainLeadTime, float snowLeadTime, float maxLeadDistance, TerrainGrass@ grass)
    {
        @m_grass = grass;
        m_grassDensity = -1.0f;
        @m_globals = ShaderGlobals::Instance();
        m_rain.Initialize(rainObject);
        m_snow.Initialize(snowObject);
        m_rain.leadTime = rainLeadTime;
        m_snow.leadTime = snowLeadTime;
        m_rain.windInfluence = 1.0f;
        m_snow.windInfluence = 2.0f;
        m_maxLeadDistance = maxLeadDistance;
        m_hasLastOffset = false;
    }

    /// Доля рисуемых травинок: трава видна недалеко, поэтому одна на всю траву - по покрову у наблюдателя.
    /// Меняется только заметными шагами: каждая смена пересчитывает LOD всех ячеек травы
    void SetGrassDensity(float density)
    {
        if (m_grass is null)
            return;

        const float difference = density - m_grassDensity;
        if (difference < 0.02f && difference > -0.02f)
            return;

        m_grassDensity = density;
        m_grass.densityScale = density;
    }

    /// Осадки прекращаются, климат в шейдерах выключается
    void Disable()
    {
        SetGrassDensity(1.0f);
        m_rain.SetIntensity(0.0f);
        m_snow.SetIntensity(0.0f);

        if (m_globals !is null) {
            m_globals.SetVector("climateSeason", 0.0f, 0.0f, 0.0f, 0.0f);
            m_globals.SetVector("climateBody", 0.0f, 0.0f, 0.0f, 0.0f);
        }
    }

    String Describe() const
    {
        return "rain " + m_rain.Describe() + "; snow " + m_snow.Describe();
    }

    /// Каждый кадр: эмиттеры идут за наблюдателем с упреждением по его скорости - частицы, рожденные над точкой,
    /// куда он придет за время их падения, встречают его, а не остаются позади - и стоят против ветра.
    /// offset - наблюдатель относительно центра тела: сдвиг начала координат (FloatingOrigin) не дает скачка скорости
    void Follow(const FVector3&in position, float offsetX, float offsetY, float offsetZ, float dt)
    {
        UpdateVelocity(offsetX, offsetY, offsetZ, dt);

        if (m_rain.IsActive())
            m_rain.Follow(LeadPosition(position, m_rain.leadTime) - m_rain.GetWindDrift(m_wind));
        if (m_snow.IsActive())
            m_snow.Follow(LeadPosition(position, m_snow.leadTime) - m_snow.GetWindDrift(m_wind));
    }

    void SetWind(const FVector3&in wind)
    {
        m_wind = wind;
    }

    private void UpdateVelocity(float offsetX, float offsetY, float offsetZ, float dt)
    {
        if (!m_hasLastOffset || dt <= 0.0001f) {
            m_lastOffsetX = offsetX;
            m_lastOffsetY = offsetY;
            m_lastOffsetZ = offsetZ;
            m_hasLastOffset = true;
            return;
        }

        float vx = (offsetX - m_lastOffsetX) / dt;
        float vy = (offsetY - m_lastOffsetY) / dt;
        float vz = (offsetZ - m_lastOffsetZ) / dt;
        m_lastOffsetX = offsetX;
        m_lastOffsetY = offsetY;
        m_lastOffsetZ = offsetZ;

        /// телепорт - не движение
        const float maxSpeed = 300.0f;
        if (vx * vx + vy * vy + vz * vz > maxSpeed * maxSpeed) {
            vx = 0.0f;
            vy = 0.0f;
            vz = 0.0f;
        }

        /// сглаживание за ~0.25 с: шаги и прыжки не дергают эмиттер
        float blend = dt * 4.0f;
        if (blend > 1.0f)
            blend = 1.0f;
        m_velocityX += (vx - m_velocityX) * blend;
        m_velocityY += (vy - m_velocityY) * blend;
        m_velocityZ += (vz - m_velocityZ) * blend;
    }

    private FVector3 LeadPosition(const FVector3&in position, float leadTime)
    {
        float x = m_velocityX * leadTime;
        float y = m_velocityY * leadTime;
        float z = m_velocityZ * leadTime;

        const float lengthSquared = x * x + y * y + z * z;
        if (lengthSquared > m_maxLeadDistance * m_maxLeadDistance) {
            const float scale = m_maxLeadDistance / Math::Sqrt(lengthSquared);
            x *= scale;
            y *= scale;
            z *= scale;
        }

        return FVector3(position.x + x, position.y + y, position.z + z);
    }

    /// up - единичный вектор вверх в точке наблюдателя
    void SetPrecipitation(float rain, float snow, const FVector3&in up)
    {
        m_rain.SetIntensity(rain);
        m_snow.SetIntensity(snow);

        if (rain <= 0.0f && snow <= 0.0f)
            return;

        const Quaternion rotation = RotationFromUp(up);
        if (m_rain.IsActive())
            m_rain.Orient(rotation);
        if (m_snow.IsActive())
            m_snow.Orient(rotation);
    }

    /// seasonPhase - фаза северного сезона с запаздыванием в градусах 0..360 (0 - середина весны),
    /// localPrecipitation - осадки у наблюдателя: по ним шейдеры травы и объектов, видимых недалеко
    void ApplyClimate(float seasonSine, float seasonPhase, float seasonalAmplitude, float equatorTemperature,
        float latitudeCooling, float lapseRate, float snowTemperature, float bodyRadius, float localPrecipitation)
    {
        if (m_globals is null)
            return;

        m_bodyRadius = bodyRadius;
        m_localPrecipitation = localPrecipitation;
        m_globals.SetVector("climateSeason", seasonSine, seasonPhase, seasonalAmplitude, 1.0f);
        m_globals.SetVector("climateTemperature", equatorTemperature, latitudeCooling, lapseRate, snowTemperature);
    }

    /// Зоны осадков для шейдеров: ближайшие к наблюдателю системы с осадками (после расчета погоды на тот же момент).
    /// В шейдер уходят направление на центр и косинусы угловых радиусов: проверка точки - одно скалярное произведение
    void ApplyZones(const Vector<WeatherSystem@>&in systems, const FVector3&in direction, float layerRadius, float softness, float range)
    {
        if (m_globals is null)
            return;

        m_zones.clear();
        m_zoneDistances.clear();

        for (uint i = 0; i < systems.size(); ++i) {
            WeatherSystem@ system = systems[i];
            if (system.strength * system.kindState.precipitation < 0.05f)
                continue;

            const float dx = direction.x - system.centerX;
            const float dy = direction.y - system.centerY;
            const float dz = direction.z - system.centerZ;
            const float distanceSquared = (dx * dx + dy * dy + dz * dz) * layerRadius * layerRadius;
            const float limit = range + system.radius;
            if (distanceSquared > limit * limit)
                continue;

            /// вставка с сортировкой по расстоянию, лишние дальние отбрасываются
            const float distance = Math::Sqrt(distanceSquared) - system.radius;
            uint position = m_zones.size();
            while (position > 0 && m_zoneDistances[position - 1] > distance)
                --position;
            if (position >= ClimateZones::Capacity)
                continue;

            m_zones.pushBack(0);
            m_zoneDistances.pushBack(0.0f);
            for (uint j = m_zones.size() - 1; j > position; --j) {
                m_zones[j] = m_zones[j - 1];
                m_zoneDistances[j] = m_zoneDistances[j - 1];
            }
            m_zones[position] = int(i);
            m_zoneDistances[position] = distance;

            if (m_zones.size() > ClimateZones::Capacity) {
                m_zones.resize(ClimateZones::Capacity);
                m_zoneDistances.resize(ClimateZones::Capacity);
            }
        }

        /// хорда c на сфере радиуса R: cos угла = 1 - c^2 / (2 R^2)
        const float inverseDoubleSquare = 0.5f / (layerRadius * layerRadius);

        for (uint i = 0; i < m_zones.size(); ++i) {
            WeatherSystem@ system = systems[uint(m_zones[i])];
            const float outer = system.radius;
            const float inner = system.radius * (1.0f - softness);
            m_globals.SetArrayElement("climateZones", i, system.centerX, system.centerY, system.centerZ, 1.0f - outer * outer * inverseDoubleSquare);
            m_globals.SetArrayElement("climateZoneParams", i, system.strength * system.kindState.precipitation, 1.0f - inner * inner * inverseDoubleSquare, 0.0f, 0.0f);
        }

        m_globals.SetVector("climateBody", m_bodyRadius, float(m_zones.size()), m_localPrecipitation, 0.0f);
    }

    /// ------------------------------------------ математика ------------------------------------------

    /// Поворот, переводящий локальную Y в up; поворот вокруг up не важен
    private Quaternion RotationFromUp(const FVector3&in up)
    {
        /// опорная ось, не параллельная up
        float ax = 0.0f;
        float ay = 1.0f;
        if (up.y > 0.9f || up.y < -0.9f) {
            ax = 1.0f;
            ay = 0.0f;
        }

        /// right = normalize(a x up), forward = right x up: базис правый, как у осей объекта
        float rx = ay * up.z;
        float ry = -ax * up.z;
        float rz = ax * up.y - ay * up.x;
        const float length = Math::Sqrt(rx * rx + ry * ry + rz * rz);
        rx /= length;
        ry /= length;
        rz /= length;

        const FVector3 right = FVector3(rx, ry, rz);
        const FVector3 forward = FVector3(ry * up.z - rz * up.y, rz * up.x - rx * up.z, rx * up.y - ry * up.x);
        return QuaternionFromBasis(right, up, forward);
    }

    /// Кватернион из ортонормированного базиса: локальные X = right, Y = up, Z = forward
    private Quaternion QuaternionFromBasis(const FVector3&in right, const FVector3&in up, const FVector3&in forward)
    {
        Quaternion q;
        const float trace = right.x + up.y + forward.z;
        if (trace > 0.0f) {
            const float s = Math::Sqrt(trace + 1.0f) * 2.0f;
            q.w = 0.25f * s;
            q.x = (up.z - forward.y) / s;
            q.y = (forward.x - right.z) / s;
            q.z = (right.y - up.x) / s;
        }
        else if (right.x > up.y && right.x > forward.z) {
            const float s = Math::Sqrt(1.0f + right.x - up.y - forward.z) * 2.0f;
            q.w = (up.z - forward.y) / s;
            q.x = 0.25f * s;
            q.y = (up.x + right.y) / s;
            q.z = (forward.x + right.z) / s;
        }
        else if (up.y > forward.z) {
            const float s = Math::Sqrt(1.0f + up.y - right.x - forward.z) * 2.0f;
            q.w = (forward.x - right.z) / s;
            q.x = (up.x + right.y) / s;
            q.y = 0.25f * s;
            q.z = (forward.y + up.z) / s;
        }
        else {
            const float s = Math::Sqrt(1.0f + forward.z - right.x - up.y) * 2.0f;
            q.w = (right.y - up.x) / s;
            q.x = (forward.x + right.z) / s;
            q.y = (forward.y + up.z) / s;
            q.z = 0.25f * s;
        }
        return q;
    }
}
