/// Капсула, в которой летит персонаж: вид на нём (CharacterAttachment, Prefabs/Prologue/Capsule.prefab). Состояние своей
/// капсулы ставит Prologue.as, остальным игрокам оно реплицируется: в небе они видят её с парашютом.
/// Приземлившаяся капсула - предмет мира "capsule" (Items.json), не этот объект.

namespace Capsule
{
    const String PREFAB = "Voidworks/Prefabs/Prologue/Capsule.prefab";

    const int NONE = 0;
    const int FLIGHT = 1;
    const int PARACHUTE = 2;

    /// персонаж стоит на полу: его центр выше дна капсулы на столько
    const float CENTER_HEIGHT = 1.2f;
    const float FLOOR_HEIGHT = 0.3f;
    /// на сколько дно уходит в грунт
    const float EMBED = 0.14f;
    const float RADIUS = 1.8f;
    /// откинутый люк лежит под этим углом
    const float HATCH_ANGLE = 99.0f;

    void Place(GameObject@ visual)
    {
        visual.GetTransform().SetTranslation(FVector3(0.0f, -CENTER_HEIGHT, 0.0f));
    }
}

/// Поведение префаба: одинаково у своего персонажа и у чужих
class CapsuleView : ScriptBehaviour
{
    private CharacterAttachment@ m_attachment;
    private GameObject@ m_parachute;

    void Awake()
    {
        @m_parachute = gameObject.GetOrCreateChild("Parachute");
        Capsule::Place(gameObject);
    }

    void Update(float dt)
    {
        if (m_attachment is null && !gameObject.GetParent().GetComponent(@m_attachment))
            return;

        const bool isOpen = m_attachment.state == Capsule::PARACHUTE;
        if (m_parachute !is null && m_parachute.IsEnabled() != isOpen)
            m_parachute.SetEnabled(isOpen);
    }
}

/// Капсула своего персонажа
class CapsuleControl
{
    private CharacterAttachment@ m_attachment;
    private GameObject@ m_visual;
    private GameObject@ m_plasma;
    private Transform@ m_hatch;
    private float m_plasmaStrength = -1.0f;

    bool Initialize(GameObject@ player)
    {
        return player.GetComponent(@m_attachment);
    }

    int GetState() const
    {
        return m_attachment.state;
    }

    void SetState(int state)
    {
        m_attachment.Set(state == Capsule::NONE ? "" : Capsule::PREFAB, state);
        FindParts();
    }

    /// Сила пламени за окном, 0..1
    void SetPlasma(float strength)
    {
        FindParts();
        if (m_plasma is null || Math::Abs(strength - m_plasmaStrength) < 0.004f)
            return;

        const bool isShown = strength > 0.004f;
        if (m_plasma.IsEnabled() != isShown)
            m_plasma.SetEnabled(isShown);

        m_plasmaStrength = strength;
        ShaderGlobals::Instance().SetVector("capsulePlasma", strength, 0.0f, 0.0f, 0.0f);
    }

    /// 0 - закрыт, 1 - откинут на землю
    void SetHatch(float openness)
    {
        FindParts();
        if (m_hatch !is null)
            m_hatch.SetRotationXYZ(Capsule::HATCH_ANGLE * openness, 0.0f, 0.0f);
    }

    /// Вид создаёт заново и перезагрузка скриптов
    private void FindParts()
    {
        GameObject@ visual = m_attachment.GetVisual();
        if (visual is m_visual)
            return;

        @m_visual = visual;
        @m_plasma = null;
        @m_hatch = null;
        m_plasmaStrength = -1.0f;
        if (visual is null)
            return;

        Capsule::Place(visual);
        @m_plasma = visual.GetOrCreateChild("Plasma");
        GameObject@ hatch = visual.GetOrCreateChild("Hatch");
        if (hatch !is null)
            @m_hatch = hatch.GetTransform();
    }
}
