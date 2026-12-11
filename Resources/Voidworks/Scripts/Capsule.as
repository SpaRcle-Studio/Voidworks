/// Капсула, в которой летит персонаж: вид - дочерний объект персонажа (Prefabs/Prologue/Capsule.prefab). Состояние своей
/// капсулы ставит Prologue.as, остальным игрокам оно реплицируется: в небе они видят её с парашютом.
/// Приземлившаяся капсула - предмет мира "capsule" (Items.json), не этот объект.

namespace Capsule
{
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
}

class CapsuleView : ScriptBehaviour
{
    [replicated]
    int state = 0;

    private GameObject@ m_visual;
    private GameObject@ m_parachute;
    private GameObject@ m_plasma;
    private Transform@ m_hatch;
    private int m_visualState = 0;
    private float m_plasmaStrength = -1.0f;

    void OnDestroy()
    {
        DestroyVisual();
    }

    void Update(float dt)
    {
        /// после перезагрузки скриптов хендл вида потерян: прежний вид находится по имени и создаётся заново
        if (m_visual is null && m_visualState != Capsule::NONE) {
            GameObject@ stale = gameObject.GetOrCreateChild("Capsule");
            if (stale !is null)
                stale.Destroy();
            m_visualState = Capsule::NONE;
        }

        Refresh();
    }

    /// Вид сразу по состоянию, не дожидаясь своего Update
    void Refresh()
    {
        if (state == m_visualState)
            return;

        if (state == Capsule::NONE) {
            DestroyVisual();
            return;
        }

        if (m_visual is null && !CreateVisual())
            return;

        m_visualState = state;
        if (m_parachute !is null)
            m_parachute.SetEnabled(state == Capsule::PARACHUTE);
    }

    /// Сила пламени за окном, 0..1
    void SetPlasma(float strength)
    {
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
        if (m_hatch !is null)
            m_hatch.SetRotationXYZ(Capsule::HATCH_ANGLE * openness, 0.0f, 0.0f);
    }

    private bool CreateVisual()
    {
        @m_visual = Items::InstanceChild(gameObject.GetScene(), "Voidworks/Prefabs/Prologue/Capsule.prefab", gameObject, "");
        if (m_visual is null)
            return false;

        m_visual.SetName("Capsule");
        m_visual.GetTransform().SetTranslation(FVector3(0.0f, -Capsule::CENTER_HEIGHT, 0.0f));

        @m_parachute = m_visual.GetOrCreateChild("Parachute");
        @m_plasma = m_visual.GetOrCreateChild("Plasma");
        GameObject@ hatch = m_visual.GetOrCreateChild("Hatch");
        @m_hatch = hatch !is null ? hatch.GetTransform() : null;
        m_plasmaStrength = -1.0f;
        return true;
    }

    private void DestroyVisual()
    {
        if (m_visual !is null)
            m_visual.Destroy();

        @m_visual = null;
        @m_parachute = null;
        @m_plasma = null;
        @m_hatch = null;
        m_visualState = Capsule::NONE;
    }
}
