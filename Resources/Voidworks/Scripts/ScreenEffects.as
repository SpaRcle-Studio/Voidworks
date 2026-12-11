/// Экранные эффекты состояния своего персонажа (PlayerVitals.as) - дети объекта на весь экран:
/// Cold - морозная виньетка, когда уходит тепло; Hurt - красная виньетка при низком здоровье (пульсирует)
/// и вспышка при резкой потере здоровья; Blackout - затемнение во сне (глаза закрываются) и после смерти;
/// Title и Subtitle - надписи сна и смерти. Слой с нулевой прозрачностью выключается.

class ScreenEffectLayer
{
    GameObject@ object;
    UIRenderComponent@ render;
    float value = 0.0f;
    /// -1 - еще не выставлялось
    float shown = -1.0f;
    int isShown = -1;

    void Apply()
    {
        if (object is null)
            return;

        const int state = value > 0.002f ? 1 : 0;
        if (state != isShown) {
            isShown = state;
            object.SetEnabled(state == 1);
        }

        if (state == 1 && render !is null && Math::Abs(value - shown) >= 0.004f) {
            shown = value;
            render.SetSubtreeOpacity(value);
        }
    }
}

class ScreenEffects : ScriptBehaviour
{
    /// тепло ниже - мороз по краям экрана, к нулю - сильнее
    float coldStart = 0.6f;
    float coldMax = 0.9f;
    /// здоровье ниже - красная виньетка
    float hurtStart = 0.35f;
    float hurtMax = 0.7f;
    float hurtPulseSpeed = 4.0f;
    /// потеря здоровья за кадр не меньше этого - вспышка
    float damageFlashThreshold = 0.02f;
    float damageFlash = 0.8f;
    float damageFlashFade = 2.0f;

    float sleepDarkness = 0.93f;
    float deathDarkness = 0.7f;
    /// доля в секунду: глаза закрываются медленно
    float blackoutSpeed = 0.8f;
    float vignetteSpeed = 1.5f;

    private ScreenEffectLayer@ m_cold;
    private ScreenEffectLayer@ m_hurt;
    private ScreenEffectLayer@ m_blackout;
    private ScreenEffectLayer@ m_title;
    private ScreenEffectLayer@ m_subtitle;
    private TextMesh@ m_titleText;
    private TextMesh@ m_subtitleText;
    private String m_shownTitle = "-";
    private String m_shownSubtitle = "-";

    private float m_lastHealth = 1.0f;
    private float m_flash = 0.0f;
    private float m_pulsePhase = 0.0f;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - слои находятся заново по именам
        @m_cold = null;
    }

    void Update(float dt)
    {
        if (m_cold is null)
            Find();

        PlayerVitals@ vitals = Vitals::local;
        const bool isInGame = vitals !is null && Session::IsInGame();

        float coldTarget = 0.0f;
        float hurtTarget = 0.0f;
        float blackoutTarget = 0.0f;
        String title;
        String subtitle;

        if (isInGame) {
            const float health = vitals.Get(Vitals::HEALTH);
            if (m_lastHealth - health >= damageFlashThreshold)
                m_flash = damageFlash;
            m_lastHealth = health;
            m_flash = Math::Max(m_flash - damageFlashFade * dt, 0.0f);

            m_pulsePhase += dt * hurtPulseSpeed;
            if (m_pulsePhase > 6.2831853f)
                m_pulsePhase -= 6.2831853f;

            const float warmth = vitals.Get(Vitals::WARMTH);
            coldTarget = coldMax * Math::Clamp((coldStart - warmth) / coldStart, 0.0f, 1.0f);

            const float wound = Math::Clamp((hurtStart - health) / hurtStart, 0.0f, 1.0f);
            hurtTarget = Math::Max(hurtMax * wound * (0.75f + 0.25f * Math::Sin(m_pulsePhase)), m_flash);

            if (vitals.IsDead()) {
                blackoutTarget = deathDarkness;
                hurtTarget = hurtMax;
                title = Localization::Get("screen.died");
                subtitle = Localization::Get("screen.died_hint");
            }
            else if (vitals.IsSleeping()) {
                blackoutTarget = sleepDarkness;
                title = Localization::Get("screen.sleeping");
                subtitle = Localization::Get("screen.sleeping_hint");
            }
        }
        else {
            m_lastHealth = 1.0f;
            m_flash = 0.0f;
        }

        m_cold.value = MoveTowards(m_cold.value, coldTarget, vignetteSpeed * dt);
        /// вспышка - сразу, затухание - плавно
        m_hurt.value = hurtTarget > m_hurt.value ? hurtTarget : MoveTowards(m_hurt.value, hurtTarget, vignetteSpeed * dt);
        m_blackout.value = MoveTowards(m_blackout.value, blackoutTarget, blackoutSpeed * dt);

        /// надпись проявляется, когда экран уже темный, и уходит первой
        const float textOpacity = blackoutTarget > 0.0f ? Math::Clamp(m_blackout.value / blackoutTarget * 1.5f - 0.5f, 0.0f, 1.0f) : 0.0f;
        m_title.value = textOpacity;
        m_subtitle.value = textOpacity * 0.75f;

        if (!title.empty())
            SetText(m_titleText, title, m_shownTitle);
        if (!subtitle.empty())
            SetText(m_subtitleText, subtitle, m_shownSubtitle);

        m_cold.Apply();
        m_hurt.Apply();
        m_blackout.Apply();
        m_title.Apply();
        m_subtitle.Apply();
    }

    private float MoveTowards(float value, float target, float step)
    {
        if (value < target)
            return Math::Min(value + step, target);
        return Math::Max(value - step, target);
    }

    private void SetText(TextMesh@ mesh, const String&in text, String&inout shown)
    {
        if (mesh is null || text == shown)
            return;

        shown = text;
        mesh.text = text;
    }

    private void Find()
    {
        @m_cold = FindSprite("Cold");
        @m_hurt = FindSprite("Hurt");
        @m_blackout = FindSprite("Blackout");
        @m_title = FindText("Title");
        @m_subtitle = FindText("Subtitle");
        @m_titleText = GetText(m_title);
        @m_subtitleText = GetText(m_subtitle);
        m_shownTitle = "-";
        m_shownSubtitle = "-";
    }

    private TextMesh@ GetText(ScreenEffectLayer@ layer)
    {
        TextMesh@ text;
        if (layer.object !is null)
            layer.object.GetComponent(@text);
        return text;
    }

    private ScreenEffectLayer@ FindSprite(const String&in name)
    {
        ScreenEffectLayer@ layer = ScreenEffectLayer();
        @layer.object = gameObject.GetOrCreateChild(name);

        Sprite@ sprite;
        if (layer.object !is null && layer.object.GetComponent(@sprite))
            @layer.render = sprite;
        return layer;
    }

    private ScreenEffectLayer@ FindText(const String&in name)
    {
        ScreenEffectLayer@ layer = ScreenEffectLayer();
        @layer.object = gameObject.GetOrCreateChild(name);

        TextMesh@ text;
        if (layer.object !is null && layer.object.GetComponent(@text))
            @layer.render = text;
        return layer;
    }
}
