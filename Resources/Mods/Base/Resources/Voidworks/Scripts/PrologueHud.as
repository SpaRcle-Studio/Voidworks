/// Экран пролога (Prefabs/UI/Prologue.prefab): чёрный и белый слои, журнал, слова «Феникса», телеметрия, название игры.
/// Что показывать, решает Prologue.as. Пока пролог идёт, остальной HUD выключен.

class PrologueHud : ScriptBehaviour
{
    private ScreenEffectLayer@ m_black;
    private ScreenEffectLayer@ m_flash;
    private ScreenEffectLayer@ m_journalTime;
    private ScreenEffectLayer@ m_journalText;
    private ScreenEffectLayer@ m_speech;
    private ScreenEffectLayer@ m_telemetry;
    private ScreenEffectLayer@ m_title;
    private ScreenEffectLayer@ m_skipHint;

    /// соседние объекты HUD, выключенные на время пролога
    private bool m_isHudHidden = false;

    void Awake()
    {
        @Prologue::hud = this;
        Find();
    }

    void OnDestroy()
    {
        if (Prologue::hud is this)
            @Prologue::hud = null;
    }

    void Update(float dt)
    {
        @Prologue::hud = this;

        const bool isHidden = Prologue::IsActive();
        if (isHidden != m_isHudHidden) {
            m_isHudHidden = isHidden;
            SetHudEnabled("Inventory", !isHidden);
            SetHudEnabled("Vitals", !isHidden);
            SetHudEnabled("NetworkHud", !isHidden);
        }

        m_black.Apply();
        m_flash.Apply();
        m_journalTime.Apply();
        m_journalText.Apply();
        m_speech.Apply();
        m_telemetry.Apply();
        m_title.Apply();
        m_skipHint.Apply();
    }

    void Clear()
    {
        m_black.value = 0.0f;
        m_flash.value = 0.0f;
        m_journalTime.value = 0.0f;
        m_journalText.value = 0.0f;
        m_speech.value = 0.0f;
        m_telemetry.value = 0.0f;
        m_title.value = 0.0f;
        m_skipHint.value = 0.0f;
    }

    void SetBlack(float value)
    {
        m_black.value = value;
    }

    void SetFlash(float value)
    {
        m_flash.value = value;
    }

    /// Две колонки одинаковых строк
    void SetJournal(const String&in times, const String&in text, float opacity)
    {
        m_journalTime.value = opacity * 0.5f;
        m_journalText.value = opacity * 0.9f;
        SetText(m_journalTime, times);
        SetText(m_journalText, text);
    }

    void SetSpeech(const String&in text, float opacity)
    {
        m_speech.value = opacity;
        if (opacity > 0.0f)
            SetText(m_speech, text);
    }

    void SetTelemetry(const String&in text, float opacity)
    {
        m_telemetry.value = opacity * 0.75f;
        if (opacity > 0.0f)
            SetText(m_telemetry, text);
    }

    void SetTitle(const String&in text, float opacity)
    {
        m_title.value = opacity;
        if (opacity > 0.0f)
            SetText(m_title, text);
    }

    void SetSkipHint(const String&in text, float opacity)
    {
        m_skipHint.value = opacity;
        if (opacity > 0.0f)
            SetText(m_skipHint, text);
    }

    private void SetText(ScreenEffectLayer@ layer, const String&in text)
    {
        TextMesh@ mesh = cast<TextMesh>(layer.render);
        if (mesh !is null && !(mesh.text == text))
            mesh.text = text;
    }

    private void SetHudEnabled(const String&in name, bool isEnabled)
    {
        GameObject@ parent = cast<GameObject>(gameObject.GetParent());
        if (parent !is null)
            Menu::SetEnabled(parent, name, isEnabled);
    }

    private void Find()
    {
        @m_black = FindSprite("Black");
        @m_flash = FindSprite("Flash");
        @m_journalTime = FindText("JournalTime");
        @m_journalText = FindText("JournalText");
        @m_speech = FindText("Speech");
        @m_telemetry = FindText("Telemetry");
        @m_title = FindText("Title");
        @m_skipHint = FindText("SkipHint");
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
