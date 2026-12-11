/// Свет огня: сила PointLight того же объекта колеблется вокруг заданной в нем, а точка света дрожит, поэтому тени
/// от пламени шевелятся. Под дождем (LocalWeather) огонь притухает.

class FireLight : ScriptBehaviour
{
    /// размах колебаний силы, доля intensity
    float flicker = 0.25f;
    /// сколько раз в секунду огонь выбирает новую яркость
    float flickerRate = 10.0f;
    /// на сколько метров дрожит точка света
    float jitter = 0.03f;
    /// доля силы, которую гасит сильный дождь
    float rainDamping = 0.35f;
    /// сила огня: печь меняет её вместе с жаром
    float power = 1.0f;

    private PointLight@ m_light;
    private Random@ m_random;
    /// сила и положение света до мерцания: запоминаются при первом обновлении
    private float m_intensity = -1.0f;
    private FVector3 m_origin;
    private bool m_hasOrigin = false;
    private float m_timer = 0.0f;
    private float m_level = 0.0f;
    private float m_targetLevel = 0.0f;
    private FVector3 m_offset;
    private FVector3 m_targetOffset;

    void Awake()
    {
        gameObject.GetComponent(@m_light);
        @m_random = Random::Instance();
    }

    void Update(float dt)
    {
        if (m_light is null || m_random is null)
            return;

        if (!m_hasOrigin) {
            m_origin = transform.GetTranslation();
            m_intensity = m_light.intensity;
            m_hasOrigin = true;
        }

        m_timer -= dt;
        if (m_timer <= 0.0f) {
            m_timer = m_random.Float(0.5f, 1.5f) / Math::Max(flickerRate, 0.1f);
            m_targetLevel = m_random.Float(-1.0f, 1.0f);
            m_targetOffset = FVector3(m_random.Float(-1.0f, 1.0f), m_random.Float(-0.5f, 1.0f), m_random.Float(-1.0f, 1.0f)) * jitter;
        }

        const float blend = Math::Min(dt * flickerRate * 1.5f, 1.0f);
        m_level += (m_targetLevel - m_level) * blend;
        m_offset = m_offset + (m_targetOffset - m_offset) * blend;

        float damping = 1.0f;
        if (LocalWeather::isValid && !LocalWeather::isSnow)
            damping -= rainDamping * Math::Clamp(LocalWeather::precipitation, 0.0f, 1.0f);

        m_light.intensity = m_intensity * (1.0f + flicker * m_level) * damping * power;
        transform.SetTranslation(m_origin + m_offset);
    }
}
